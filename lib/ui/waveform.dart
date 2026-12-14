import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'tokens.dart';

/// The outline of a sound: the loudest point in each of [count] slices, 0–1.
class Peaks {
  Peaks._();

  static List<double> of(Float32List samples, {int count = 600, int channels = 1}) {
    if (samples.isEmpty) return [];
    final frames = samples.length ~/ channels;
    final out = List<double>.filled(count, 0);
    final per = max(1, frames ~/ count);
    for (var b = 0; b < count; b++) {
      final from = (b * frames / count).floor();
      final to = min(frames, from + per);
      var m = 0.0;
      for (var f = from; f < to; f++) {
        for (var c = 0; c < channels; c++) {
          final v = samples[f * channels + c].abs();
          if (v > m) m = v;
        }
      }
      out[b] = m;
    }
    return normalize(out);
  }

  static List<double> normalize(List<double> p) {
    var m = 0.0;
    for (final v in p) {
      if (v > m) m = v;
    }
    if (m <= 0) return p;
    return [for (final v in p) (v / m).clamp(0.0, 1.0)];
  }
}

/// How a waveform is drawn.
enum WaveStyle {
  /// Mirrored bars (sample previews).
  bars,

  /// A filled outline (stems, long audio).
  filled,
}

/// A waveform with an optional playhead, a start/end region (crop or loop, draggable) and tap-to-seek.
///
/// [viewStart]/[viewEnd] (0–1) show part of the sound: zoom.
class WaveformView extends StatelessWidget {
  const WaveformView({
    super.key,
    required this.peaks,
    this.color, // defaults to the theme green
    this.background,
    this.progress,
    this.regionStart,
    this.regionEnd,
    this.onRegionChanged,
    this.onSeek,
    this.height = 80,
    this.style = WaveStyle.bars,
    this.viewStart = 0,
    this.viewEnd = 1,
    this.dimOutsideRegion = true,
    this.regionLabels = const ('START', 'END'),
  });

  final List<double> peaks;
  final Color? color;
  final Color? background;
  final double? progress;
  final double? regionStart;
  final double? regionEnd;
  final void Function(double start, double end)? onRegionChanged;
  final ValueChanged<double>? onSeek;
  final double height;
  final WaveStyle style;
  final double viewStart;
  final double viewEnd;
  final bool dimOutsideRegion;
  final (String, String) regionLabels;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: height,
        child: LayoutBuilder(builder: (context, box) {
          final w = box.maxWidth;
          double toPos(double dx) => (viewStart + (dx / w).clamp(0.0, 1.0) * (viewEnd - viewStart)).clamp(0.0, 1.0);
          double toX(double p) => (p - viewStart) / (viewEnd - viewStart) * w;

          final painter = CustomPaint(
            size: Size(w, height),
            painter: _WavePainter(
              peaks: peaks,
              color: color ?? Qs.green,
              background: background,
              progress: progress,
              regionStart: regionStart,
              regionEnd: regionEnd,
              style: style,
              viewStart: viewStart,
              viewEnd: viewEnd,
              dim: dimOutsideRegion,
            ),
          );

          final hasRegion = regionStart != null && regionEnd != null;
          return Stack(clipBehavior: Clip.none, children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: onSeek == null ? null : (d) => onSeek!(toPos(d.localPosition.dx)),
              onHorizontalDragUpdate: onSeek == null ? null : (d) => onSeek!(toPos(d.localPosition.dx)),
              child: painter,
            ),
            if (hasRegion && onRegionChanged != null) ...[
              _Handle(
                x: toX(regionStart!),
                height: height,
                label: regionLabels.$1,
                onDrag: (dx) => onRegionChanged!(min(toPos(toX(regionStart!) + dx), regionEnd! - 0.005), regionEnd!),
              ),
              _Handle(
                x: toX(regionEnd!),
                height: height,
                label: regionLabels.$2,
                end: true,
                onDrag: (dx) => onRegionChanged!(regionStart!, max(toPos(toX(regionEnd!) + dx), regionStart! + 0.005)),
              ),
            ],
          ]);
        }),
      );
}

class _Handle extends StatelessWidget {
  const _Handle({required this.x, required this.height, required this.label, required this.onDrag, this.end = false});

  final double x;
  final double height;
  final String label;
  final ValueChanged<double> onDrag;
  final bool end;

  @override
  Widget build(BuildContext context) => Positioned(
        left: x - 10,
        top: 0,
        bottom: 0,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragUpdate: (d) => onDrag(d.delta.dx),
          child: MouseRegion(
            cursor: SystemMouseCursors.resizeLeftRight,
            child: SizedBox(
              width: 20,
              child: Stack(children: [
                Center(child: Container(width: 2, color: Qs.purple)),
                Positioned(
                  top: end ? null : 2,
                  bottom: end ? 2 : null,
                  left: end ? null : 11,
                  right: end ? 11 : null,
                  child: Text(label, style: TextStyle(color: Qs.purple, fontSize: 8, fontWeight: FontWeight.w700)),
                ),
              ]),
            ),
          ),
        ),
      );
}

class _WavePainter extends CustomPainter {
  _WavePainter({
    required this.peaks,
    required this.color,
    required this.background,
    required this.progress,
    required this.regionStart,
    required this.regionEnd,
    required this.style,
    required this.viewStart,
    required this.viewEnd,
    required this.dim,
  });

  final List<double> peaks;
  final Color color;
  final Color? background;
  final double? progress;
  final double? regionStart;
  final double? regionEnd;
  final WaveStyle style;
  final double viewStart;
  final double viewEnd;
  final bool dim;

  @override
  void paint(Canvas canvas, Size s) {
    if (background != null) {
      canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & s, Radius.circular(6)), Paint()..color = background!);
    }
    final mid = s.height / 2;
    final n = peaks.length;
    if (n == 0) {
      canvas.drawLine(Offset(0, mid), Offset(s.width, mid), Paint()..color = color.withValues(alpha: 0.4));
      return;
    }
    final span = viewEnd - viewStart;
    double xOf(double p) => (p - viewStart) / span * s.width;
    double at(double p) {
      final i = (p * (n - 1)).clamp(0, n - 1).toDouble();
      return peaks[i.round()];
    }

    bool inRegion(double p) => regionStart == null || regionEnd == null || (p >= regionStart! && p <= regionEnd!);
    final bright = Paint()..color = color;
    final faded = Paint()..color = color.withValues(alpha: 0.28);

    if (style == WaveStyle.bars) {
      const gap = 1.0;
      const bw = 2.0;
      for (var x = 0.0; x < s.width; x += bw + gap) {
        final p = viewStart + x / s.width * span;
        final h = max(1.0, at(p) * (s.height / 2 - 2));
        final paint = dim && !inRegion(p) ? faded : bright;
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, mid - h, bw, h * 2), Radius.circular(1)), paint);
      }
    } else {
      final top = Path()..moveTo(0, mid);
      final steps = s.width.ceil();
      for (var x = 0; x <= steps; x++) {
        final p = viewStart + x / s.width * span;
        top.lineTo(x.toDouble(), mid - at(p) * (s.height / 2 - 2));
      }
      for (var x = steps; x >= 0; x--) {
        final p = viewStart + x / s.width * span;
        top.lineTo(x.toDouble(), mid + at(p) * (s.height / 2 - 2));
      }
      top.close();
      canvas.drawPath(top, bright);
    }

    if (regionStart != null && regionEnd != null) {
      final r = Rect.fromLTRB(xOf(regionStart!), 0, xOf(regionEnd!), s.height);
      canvas.drawRect(r, Paint()..color = Qs.purple.withValues(alpha: 0.10));
    }
    if (progress != null && progress! >= viewStart && progress! <= viewEnd) {
      final x = xOf(progress!);
      canvas.drawLine(Offset(x, 0), Offset(x, s.height), Paint()
        ..color = Qs.text
        ..strokeWidth = 1.5);
    }
  }

  @override
  bool shouldRepaint(_WavePainter o) =>
      o.peaks != peaks ||
      o.progress != progress ||
      o.regionStart != regionStart ||
      o.regionEnd != regionEnd ||
      o.viewStart != viewStart ||
      o.viewEnd != viewEnd ||
      o.color != color;
}

/// Time ruler above lanes: "0:00  0:30  1:00 …", with the playhead marker.
/// Tap to seek; drag to set a loop (A–B).
class TimeRuler extends StatefulWidget {
  const TimeRuler({super.key, required this.duration, this.progress, this.viewStart = 0, this.viewEnd = 1, this.onSeek, this.loopStart, this.loopEnd, this.onLoop});

  final Duration duration;
  final double? progress;
  final double viewStart;
  final double viewEnd;
  final ValueChanged<double>? onSeek;
  final double? loopStart;
  final double? loopEnd;

  /// Drag on the ruler to set a loop (A–B), as shares of the whole.
  final void Function(double start, double end)? onLoop;

  @override
  State<TimeRuler> createState() => _TimeRulerState();
}

class _TimeRulerState extends State<TimeRuler> {
  double? _dragFrom;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 40,
        child: LayoutBuilder(builder: (context, box) {
          final w = box.maxWidth;
          final t = widget;
          double toPos(double dx) => (t.viewStart + (dx / w).clamp(0.0, 1.0) * (t.viewEnd - t.viewStart)).clamp(0.0, 1.0);
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: t.onSeek == null ? null : (d) => t.onSeek!(toPos(d.localPosition.dx)),
            onHorizontalDragStart: t.onLoop == null ? null : (d) => _dragFrom = toPos(d.localPosition.dx),
            onHorizontalDragUpdate: t.onLoop == null
                ? null
                : (d) {
                    final a = _dragFrom ?? 0, b = toPos(d.localPosition.dx);
                    t.onLoop!(min(a, b), max(a, b));
                  },
            child: CustomPaint(
              size: Size(w, 40),
              painter: _RulerPainter(t.duration, t.progress, t.viewStart, t.viewEnd, t.loopStart, t.loopEnd),
            ),
          );
        }),
      );
}

class _RulerPainter extends CustomPainter {
  _RulerPainter(this.d, this.progress, this.vs, this.ve, this.ls, this.le);

  final Duration d;
  final double? progress;
  final double vs;
  final double ve;
  final double? ls;
  final double? le;

  @override
  void paint(Canvas canvas, Size s) {
    final total = d.inMilliseconds / 1000.0;
    if (total <= 0) return;
    final visible = total * (ve - vs);
    // A label every 1, 5, 10, 15, 30 or 60 s, whichever gives about 8–10 labels.
    const choices = [1, 2, 5, 10, 15, 30, 60, 120];
    final every = choices.firstWhere((c) => visible / c <= 10, orElse: () => 300);
    final t0 = total * vs;
    double xOf(double sec) => (sec - t0) / visible * s.width;
    final tick = Paint()..color = Qs.faint;
    for (var sec = (t0 / every).ceil() * every.toDouble(); sec <= t0 + visible; sec += every) {
      final x = xOf(sec);
      canvas.drawLine(Offset(x, s.height - 8), Offset(x, s.height), tick);
      final m = sec ~/ 60, ss = (sec % 60).round();
      final tp = TextPainter(
        text: TextSpan(text: '$m:${ss.toString().padLeft(2, '0')}', style: TextStyle(color: Qs.muted, fontSize: 11.5)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(x + 3, 6));
    }
    if (ls != null && le != null) {
      final a = (ls! - vs) / (ve - vs) * s.width, b = (le! - vs) / (ve - vs) * s.width;
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTRB(a, s.height - 12, b, s.height - 2), Radius.circular(3)), Paint()..color = Qs.purple.withValues(alpha: 0.6));
    }
    if (progress != null && progress! >= vs && progress! <= ve) {
      final x = (progress! - vs) / (ve - vs) * s.width;
      final path = Path()
        ..moveTo(x - 6, s.height - 14)
        ..lineTo(x + 6, s.height - 14)
        ..lineTo(x, s.height - 4)
        ..close();
      canvas.drawPath(path, Paint()..color = Qs.purple);
    }
  }

  @override
  bool shouldRepaint(_RulerPainter o) => o.progress != progress || o.vs != vs || o.ve != ve || o.ls != ls || o.le != le || o.d != d;
}

/// "01:22.734"
String formatTime(Duration d, {bool millis = true}) {
  final m = d.inMinutes.toString().padLeft(2, '0');
  final s = (d.inSeconds % 60).toString().padLeft(2, '0');
  if (!millis) return '$m:$s';
  final ms = (d.inMilliseconds % 1000).toString().padLeft(3, '0');
  return '$m:$s.$ms';
}
