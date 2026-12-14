import 'dart:math';

import 'package:flutter/material.dart';

import '../core/storage.dart';
import 'tokens.dart';

/// How much the app moves (Settings › Appearance › Motion): full, fast or off.
class QsMotion {
  QsMotion._();

  static double get _k => switch (Store.motion) { 'off' => 0.0, 'fast' => 0.5, _ => 1.0 };

  /// A duration scaled by the motion setting.
  static Duration d(int ms) => Duration(milliseconds: (ms * _k).round());

  static const curve = Curves.easeOutCubic;
  static const spring = Curves.easeOutBack;
}

/// Presses in when tapped and lights up under the mouse: every button in the app uses it.
class QsPressable extends StatefulWidget {
  const QsPressable({super.key, required this.child, this.onTap, this.onLongPress, this.scale = 0.94, this.hoverLift = true});

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double scale;
  final bool hoverLift;

  @override
  State<QsPressable> createState() => _QsPressableState();
}

class _QsPressableState extends State<QsPressable> {
  bool _down = false;
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null || widget.onLongPress != null;
    final s = _down ? widget.scale : (_hover && widget.hoverLift && enabled ? 1.03 : 1.0);
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: enabled ? (_) => setState(() => _down = true) : null,
        onTapUp: enabled ? (_) => setState(() => _down = false) : null,
        onTapCancel: enabled ? () => setState(() => _down = false) : null,
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: AnimatedScale(scale: s, duration: QsMotion.d(_down ? 70 : 160), curve: QsMotion.curve, child: widget.child),
      ),
    );
  }
}

/// A surface: panel, card or bar.
class QsBox extends StatelessWidget {
  const QsBox({super.key, required this.child, this.padding = const EdgeInsets.all(12), this.color, this.border = true, this.radius, this.margin});

  final Widget child;
  final EdgeInsets padding;
  final EdgeInsets? margin;
  final Color? color;
  final bool border;
  final double? radius;

  @override
  Widget build(BuildContext context) => Container(
        margin: margin,
        padding: padding,
        decoration: BoxDecoration(
          color: color ?? Qs.panel,
          borderRadius: BorderRadius.circular(radius ?? Qs.radius),
          border: border ? Border.all(color: Qs.line) : null,
        ),
        child: child,
      );
}

/// "SAMPLE CATEGORIES": a small spaced-capitals label.
class QsCaps extends StatelessWidget {
  const QsCaps(this.text, {super.key, this.color, this.size = 11.5, this.padding = EdgeInsets.zero});

  final String text;
  final Color? color;
  final double size;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Padding(padding: padding, child: Text(text.toUpperCase(), style: Qs.caps(color: color ?? Qs.muted, size: size)));
}

/// A square (or round) icon button. [active] fills it with [color].
class QsIconButton extends StatelessWidget {
  const QsIconButton(this.icon, {super.key, this.onPressed, this.tooltip, this.active = false, this.color, this.size = 36, this.iconSize = 18, this.round = false});

  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final bool active;
  final Color? color;
  final double size;
  final double iconSize;
  final bool round;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Qs.purple;
    final enabled = onPressed != null;
    final b = QsPressable(
      onTap: onPressed,
      child: AnimatedContainer(
        duration: QsMotion.d(180),
        curve: QsMotion.curve,
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: active ? c : Qs.raised,
          shape: round ? BoxShape.circle : BoxShape.rectangle,
          borderRadius: round ? null : BorderRadius.circular(min(8, Qs.radius)),
          border: Border.all(color: active ? c : Qs.line),
          boxShadow: active ? [BoxShadow(color: c.withValues(alpha: 0.35), blurRadius: 12, spreadRadius: -2)] : null,
        ),
        child: AnimatedSwitcher(
          duration: QsMotion.d(160),
          transitionBuilder: (w, a) => ScaleTransition(scale: a, child: FadeTransition(opacity: a, child: w)),
          child: Icon(icon, key: ValueKey(icon), size: iconSize, color: !enabled ? Qs.faint : (active ? Qs.on(c) : Qs.text)),
        ),
      ),
    );
    return tooltip == null ? b : Tooltip(message: tooltip!, child: b);
  }
}

/// A pill button / chip ("Kick", "Snare"). [selected] fills it.
class QsPill extends StatelessWidget {
  const QsPill(this.label, {super.key, this.onTap, this.selected = false, this.color, this.icon, this.dense = false});

  final String label;
  final VoidCallback? onTap;
  final bool selected;
  final Color? color;
  final IconData? icon;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Qs.purple;
    return QsPressable(
      onTap: onTap,
      child: AnimatedContainer(
        duration: QsMotion.d(200),
        curve: QsMotion.curve,
        padding: EdgeInsets.symmetric(horizontal: dense ? 10 : 16, vertical: dense ? 5 : 8),
        decoration: ShapeDecoration(
          color: selected ? c.withValues(alpha: Qs.dark ? 0.22 : 0.14) : Qs.raised,
          shape: StadiumBorder(side: BorderSide(color: selected ? c : Qs.line)),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[Icon(icon, size: 15, color: selected ? c : Qs.muted), const SizedBox(width: 6)],
          Text(label, style: TextStyle(color: Qs.text, fontSize: dense ? 12 : 13.5, fontWeight: selected ? FontWeight.w600 : FontWeight.w500)),
        ]),
      ),
    );
  }
}

/// A filled primary button ("Export", "Import Audio").
class QsButton extends StatelessWidget {
  const QsButton(this.label, {super.key, this.onPressed, this.icon, this.color, this.outlined = false, this.expand = false, this.height = 40});

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final Color? color;
  final bool outlined;
  final bool expand;
  final double height;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Qs.purple;
    final fill = outlined ? Qs.raised : (onPressed == null ? Qs.field : c);
    final fg = outlined ? Qs.text : (onPressed == null ? Qs.faint : Qs.on(c));
    return QsPressable(
      onTap: onPressed,
      scale: 0.97,
      child: AnimatedContainer(
        duration: QsMotion.d(200),
        height: height,
        width: expand ? double.infinity : null,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(min(10, Qs.radius)),
          border: outlined ? Border.all(color: Qs.line) : null,
          boxShadow: !outlined && onPressed != null ? [BoxShadow(color: c.withValues(alpha: 0.3), blurRadius: 14, offset: const Offset(0, 4), spreadRadius: -4)] : null,
        ),
        child: Row(mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
          if (icon != null) ...[Icon(icon, size: 17, color: fg), const SizedBox(width: 8)],
          Flexible(child: Text(label, overflow: TextOverflow.ellipsis, style: TextStyle(color: fg, fontWeight: FontWeight.w600, fontSize: 14))),
        ]),
      ),
    );
  }
}

/// M / S / R toggle squares for tracks and stems.
class QsToggleBox extends StatelessWidget {
  const QsToggleBox(this.label, {super.key, required this.on, required this.onTap, this.color, this.size = 26});

  final String label;
  final bool on;
  final VoidCallback onTap;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Qs.purple;
    return QsPressable(
      onTap: onTap,
      scale: 0.86,
      hoverLift: false,
      child: AnimatedContainer(
        duration: QsMotion.d(150),
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: on ? c : Qs.field,
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: on ? c : Qs.line),
        ),
        child: Text(label, style: TextStyle(color: on ? Qs.on(c) : Qs.muted, fontSize: 12, fontWeight: FontWeight.w700)),
      ),
    );
  }
}

/// A coloured slider (stem volume, master volume…).
class QsSlider extends StatelessWidget {
  const QsSlider({super.key, required this.value, required this.onChanged, this.color, this.min = 0, this.max = 1, this.width});

  final double value;
  final ValueChanged<double>? onChanged;
  final Color? color;
  final double min;
  final double max;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Qs.purple;
    final s = SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: 4,
        activeTrackColor: c,
        inactiveTrackColor: Qs.line,
        thumbColor: c,
        overlayColor: c.withValues(alpha: 0.15),
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
      ),
      child: Slider(value: value.clamp(min, max).toDouble(), min: min, max: max, onChanged: onChanged),
    );
    return width == null ? s : SizedBox(width: width, child: s);
  }
}

/// A rotary knob: drag up or down to turn. Value 0–1.
class QsKnob extends StatelessWidget {
  const QsKnob({super.key, required this.value, required this.onChanged, this.size = 38, this.color, this.label});

  final double value;
  final ValueChanged<double> onChanged;
  final double size;
  final Color? color;
  final String? label;

  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, children: [
        GestureDetector(
          onVerticalDragUpdate: (d) => onChanged((value - d.delta.dy / 150).clamp(0.0, 1.0)),
          onDoubleTap: () => onChanged(0.5),
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: value),
            duration: QsMotion.d(120),
            builder: (context, v, _) => CustomPaint(size: Size.square(size), painter: _KnobPainter(v, color ?? Qs.cyan)),
          ),
        ),
        if (label != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text(label!, style: TextStyle(color: Qs.muted, fontSize: 10))),
      ]);
}

class _KnobPainter extends CustomPainter {
  _KnobPainter(this.v, this.color);

  final double v;
  final Color color;

  @override
  void paint(Canvas canvas, Size s) {
    final c = s.center(Offset.zero);
    final r = s.width / 2 - 3;
    const start = pi * 0.75, sweep = pi * 1.5;
    final track = Paint()
      ..color = Qs.line
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(Rect.fromCircle(center: c, radius: r), start, sweep, false, track);
    canvas.drawArc(Rect.fromCircle(center: c, radius: r), start, sweep * v, false, track..color = color);
    canvas.drawCircle(c, r - 5, Paint()..color = Qs.raised);
    final a = start + sweep * v;
    canvas.drawLine(c + Offset(cos(a), sin(a)) * (r - 13), c + Offset(cos(a), sin(a)) * (r - 6), Paint()
      ..color = Qs.text
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round);
  }

  @override
  bool shouldRepaint(_KnobPainter o) => o.v != v || o.color != color;
}

/// A channel fader with a level meter beside it, like a mixer strip.
class QsFader extends StatelessWidget {
  const QsFader({super.key, required this.value, required this.onChanged, this.level = 0, this.color, this.height = 220});

  /// Fader position 0–1 (0.8 ≈ 0 dB).
  final double value;
  final ValueChanged<double> onChanged;

  /// Meter level 0–1.
  final double level;
  final Color? color;
  final double height;

  static String db(double v) {
    if (v <= 0.001) return '-inf';
    final d = 20 * log(v / 0.8) / ln10;
    return d.toStringAsFixed(1);
  }

  @override
  Widget build(BuildContext context) {
    final c = color ?? Qs.cyan;
    return SizedBox(
      height: height,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        LayoutBuilder(builder: (context, box) {
          final h = box.maxHeight;
          return GestureDetector(
            onVerticalDragUpdate: (d) => onChanged((value - d.delta.dy / (h - 24)).clamp(0.0, 1.0)),
            onDoubleTap: () => onChanged(0.8),
            child: SizedBox(
              width: 26,
              height: h,
              child: Stack(children: [
                Center(child: Container(width: 3, decoration: BoxDecoration(color: Qs.line, borderRadius: BorderRadius.circular(2)))),
                AnimatedPositioned(
                  duration: QsMotion.d(90),
                  left: 0,
                  right: 0,
                  top: (1 - value) * (h - 24),
                  child: Container(
                    height: 24,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: Qs.dark ? const [Color(0xFFD5D3E3), Color(0xFF8E8BA6)] : const [Color(0xFFFFFFFF), Color(0xFFC9C6D8)],
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                      ),
                      borderRadius: BorderRadius.circular(3),
                      boxShadow: const [BoxShadow(color: Color(0x55000000), blurRadius: 4, offset: Offset(0, 2))],
                    ),
                    child: Center(child: Container(height: 2, color: Qs.bg)),
                  ),
                ),
              ]),
            ),
          );
        }),
        const SizedBox(width: 6),
        Container(
          width: 6,
          height: height,
          decoration: BoxDecoration(color: Qs.field, borderRadius: BorderRadius.circular(3)),
          alignment: Alignment.bottomCenter,
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: level.clamp(0.0, 1.0)),
            duration: QsMotion.d(level > 0.05 ? 40 : 260), // fast attack, slow fall
            builder: (context, v, _) => FractionallySizedBox(
              heightFactor: v,
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: [c, c, Qs.yellow, Qs.red], stops: const [0, 0.7, 0.88, 1], begin: Alignment.bottomCenter, end: Alignment.topCenter),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

/// A dropdown that looks like a pill ("128 BPM ▾", "A Minor ▾").
class QsDropdown<T> extends StatelessWidget {
  const QsDropdown({super.key, required this.value, required this.items, required this.onChanged, this.label});

  final T value;
  final Map<T, String> items;
  final ValueChanged<T> onChanged;
  final String? label;

  @override
  Widget build(BuildContext context) => Container(
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(color: Qs.raised, borderRadius: BorderRadius.circular(min(9, Qs.radius)), border: Border.all(color: Qs.line)),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<T>(
            value: items.containsKey(value) ? value : null,
            hint: Text(label ?? '', style: Qs.body),
            dropdownColor: Qs.raised,
            borderRadius: BorderRadius.circular(10),
            iconEnabledColor: Qs.muted,
            style: TextStyle(color: Qs.text, fontSize: 14, fontWeight: FontWeight.w500),
            items: [for (final e in items.entries) DropdownMenuItem<T>(value: e.key, child: Text(e.value))],
            onChanged: (v) {
              if (v != null) onChanged(v);
            },
          ),
        ),
      );
}

/// Five stars, tappable.
class QsStars extends StatelessWidget {
  const QsStars({super.key, required this.value, this.onChanged, this.size = 15});

  final int value;
  final ValueChanged<int>? onChanged;
  final double size;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        for (var i = 1; i <= 5; i++)
          QsPressable(
            onTap: onChanged == null ? null : () => onChanged!(value == i ? 0 : i),
            scale: 0.75,
            hoverLift: false,
            child: AnimatedSwitcher(
              duration: QsMotion.d(220),
              transitionBuilder: (w, a) => ScaleTransition(scale: a, child: w),
              child: Icon(i <= value ? Icons.star_rounded : Icons.star_outline_rounded, key: ValueKey(i <= value), size: size, color: i <= value ? Qs.yellow : Qs.faint),
            ),
          ),
      ]);
}

/// "Duration / 0.47s": one cell of a metadata strip.
class QsStat extends StatelessWidget {
  const QsStat(this.label, this.value, {super.key, this.color});

  final String label;
  final String value;
  final Color? color;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(label.toUpperCase(), style: Qs.caps(size: 10.5)),
        const SizedBox(height: 3),
        AnimatedSwitcher(
          duration: QsMotion.d(220),
          transitionBuilder: (w, a) => FadeTransition(opacity: a, child: SlideTransition(position: Tween(begin: const Offset(0, 0.3), end: Offset.zero).animate(a), child: w)),
          child: Text(value, key: ValueKey(value), style: TextStyle(color: color ?? Qs.green, fontSize: 14, fontWeight: FontWeight.w700)),
        ),
      ]);
}

/// Fades and slides a child in when it first appears; [index] staggers items in a list.
class QsAppear extends StatelessWidget {
  const QsAppear({super.key, required this.child, this.index = 0, this.offset = 14});

  final Widget child;
  final int index;
  final double offset;

  @override
  Widget build(BuildContext context) {
    final delay = min(index, 12) * 35;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: QsMotion.d(320 + delay),
      curve: Interval(delay / (320 + delay + 1), 1, curve: QsMotion.curve),
      builder: (context, t, c) => Opacity(opacity: t, child: Transform.translate(offset: Offset(0, (1 - t) * offset), child: c)),
      child: child,
    );
  }
}
