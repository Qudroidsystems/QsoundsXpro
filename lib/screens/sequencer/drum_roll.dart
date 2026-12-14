import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../../audio/audio_engine.dart';
import '../../audio/drum_pads.dart';
import '../../audio/drum_voice.dart';
import '../../audio/pattern.dart';
import '../../controllers/sequencer.dart';
import '../../services/midi_input.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets.dart';

/// The drum roll: the pattern as a piano roll for drums. One row per kit piece (with its MIDI
/// note), hits as blocks shaded by how hard they are, a velocity lane underneath, finer grids
/// (down to 32nds and 16th triplets), and live recording from an e-kit.
///
/// Click an empty cell to add a hit; drag a hit to move it (in time or to another kit piece);
/// click a selected hit again (or press Delete) to remove it; arrow keys nudge it; drag in the velocity lane to shape the dynamics.
class DrumRoll extends StatefulWidget {
  const DrumRoll({super.key, this.compact = false});

  /// Smaller header and velocity lane (the Pro window's bottom editor).
  final bool compact;

  @override
  State<DrumRoll> createState() => _DrumRollState();
}

class _DrumRollState extends State<DrumRoll> {
  Sequencer get _s => Sequencer.to;

  double _zoom = 26; // px per step
  bool _all = false;
  (DrumVoice, int)? _sel;
  (DrumVoice, int)? _dragFrom;
  (DrumVoice, int)? _dragTo;
  final _focus = FocusNode();
  final _hScroll = ScrollController();

  static const _labelW = 118.0;

  List<DrumVoice> _rows(DrumPattern p) {
    if (_all) return DrumVoice.kitVoices;
    final used = Sequencer.rowsOf(p).toSet();
    return [for (final v in DrumVoice.kitVoices) if (used.contains(v)) v];
  }

  @override
  void dispose() {
    _focus.dispose();
    _hScroll.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode n, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final sel = _sel;
    if (sel != null && (e.logicalKey == LogicalKeyboardKey.delete || e.logicalKey == LogicalKeyboardKey.backspace)) {
      _s.setVelocity(sel.$1, sel.$2, null);
      setState(() => _sel = null);
      return KeyEventResult.handled;
    }
    if (sel != null && (e.logicalKey == LogicalKeyboardKey.arrowLeft || e.logicalKey == LogicalKeyboardKey.arrowRight)) {
      final to = sel.$2 + (e.logicalKey == LogicalKeyboardKey.arrowLeft ? -1 : 1);
      _s.moveHit(sel.$1, sel.$2, sel.$1, to);
      if (to >= 0 && to < _s.pattern.value.totalSteps) setState(() => _sel = (sel.$1, to));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final rowH = widget.compact ? 18.0 : 22.0;
    final velH = widget.compact ? 46.0 : 70.0;
    return Focus(
      focusNode: _focus,
      onKeyEvent: _onKey,
      child: Container(
        color: Qs.bg,
        child: Obx(() {
          _s.version.value;
          final p = _s.pattern.value;
          final rows = _rows(p);
          final step = _s.playingThis ? AudioEngine.to.step.value : null;
          final gridW = p.totalSteps * _zoom;
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _header(p),
            Expanded(
              child: rows.isEmpty
                  ? Center(child: Text('Add a kit piece, or show all of them.', style: Qs.small))
                  : SingleChildScrollView(
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        // Kit pieces with their MIDI notes, like a piano roll's keyboard.
                        SizedBox(
                          width: _labelW,
                          child: Column(children: [
                            for (final v in rows) _RowLabel(voice: v, height: rowH, selected: _s.selected.value == v),
                          ]),
                        ),
                        Expanded(
                          child: Scrollbar(
                            controller: _hScroll,
                            child: SingleChildScrollView(
                              controller: _hScroll,
                              scrollDirection: Axis.horizontal,
                              child: SizedBox(width: gridW, height: rows.length * rowH, child: _grid(p, rows, rowH, step)),
                            ),
                          ),
                        ),
                      ]),
                    ),
            ),
            // Velocity lane of the selected kit piece.
            Container(
              height: velH,
              decoration: BoxDecoration(border: Border(top: BorderSide(color: Qs.line))),
              child: Row(children: [
                SizedBox(
                  width: _labelW,
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: Text('Velocity\n${_s.selected.value.label}', style: TextStyle(color: Qs.muted, fontSize: 10.5)),
                  ),
                ),
                Expanded(child: _velocityLane(p, velH)),
              ]),
            ),
          ]);
        }),
      ),
    );
  }

  Widget _header(DrumPattern p) => Container(
        height: widget.compact ? 30 : 38,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(color: Qs.panel, border: Border(bottom: BorderSide(color: Qs.line))),
        child: Row(children: [
          Text('Grid', style: TextStyle(color: Qs.muted, fontSize: 11.5)),
          const SizedBox(width: 6),
          QsDropdown<int>(
            value: p.stepsPerBeat,
            items: const {2: '8ths', 3: '8th triplets', 4: '16ths', 6: '16th triplets', 8: '32nds'},
            onChanged: _s.setStepsPerBeat,
          ),
          const SizedBox(width: 12),
          Icon(Icons.zoom_out, size: 15, color: Qs.faint),
          SizedBox(width: 110, child: QsSlider(value: _zoom, min: 12, max: 60, onChanged: (v) => setState(() => _zoom = v))),
          Icon(Icons.zoom_in, size: 15, color: Qs.faint),
          const SizedBox(width: 12),
          QsPill('All kit pieces', dense: true, selected: _all, onTap: () => setState(() => _all = !_all)),
          const Spacer(),
          Obx(() => QsPill(
                _s.midiRec.value ? 'Recording' : 'Record from kit',
                icon: Icons.fiber_manual_record,
                dense: true,
                color: Qs.red,
                selected: _s.midiRec.value,
                onTap: _s.toggleMidiRec,
              )),
          const SizedBox(width: 6),
          QsIconButton(_s.playingThis ? Icons.stop_rounded : Icons.play_arrow_rounded, size: 28, iconSize: 16, active: _s.playingThis, color: Qs.green, onPressed: _s.togglePlay),
        ]),
      );

  (DrumVoice, int)? _cellAt(Offset o, List<DrumVoice> rows, double rowH, DrumPattern p) {
    final r = (o.dy / rowH).floor(), c = (o.dx / _zoom).floor();
    if (r < 0 || r >= rows.length || c < 0 || c >= p.totalSteps) return null;
    return (rows[r], c);
  }

  Widget _grid(DrumPattern p, List<DrumVoice> rows, double rowH, int? step) => GestureDetector(
        onTapUp: (d) {
          _focus.requestFocus();
          final cell = _cellAt(d.localPosition, rows, rowH, p);
          if (cell == null) return;
          final (v, s) = cell;
          _s.selectTrack(v);
          if (p.hit(v, s) != null) {
            if (_sel == cell) {
              // A second click on the selected hit removes it.
              _s.setVelocity(v, s, null);
              setState(() => _sel = null);
            } else {
              setState(() => _sel = cell);
            }
          } else {
            _s.setVelocity(v, s, 96);
            DrumPads.to.hit(v, 96);
            setState(() => _sel = cell);
          }
        },
        onPanStart: (d) {
          final cell = _cellAt(d.localPosition, rows, rowH, p);
          if (cell != null && p.hit(cell.$1, cell.$2) != null) setState(() => _dragFrom = _dragTo = cell);
        },
        onPanUpdate: (d) {
          if (_dragFrom == null) return;
          final cell = _cellAt(d.localPosition, rows, rowH, p);
          if (cell != null && cell != _dragTo) setState(() => _dragTo = cell);
        },
        onPanEnd: (_) {
          final a = _dragFrom, b = _dragTo;
          setState(() {
            _dragFrom = null;
            _dragTo = null;
          });
          if (a != null && b != null && a != b) {
            _s.moveHit(a.$1, a.$2, b.$1, b.$2);
            setState(() => _sel = b);
          }
        },
        child: CustomPaint(
          painter: _RollPainter(
            p: p,
            rows: rows,
            rowH: rowH,
            stepW: _zoom,
            playStep: step,
            selected: _sel,
            dragFrom: _dragFrom,
            dragTo: _dragTo,
            version: _s.version.value,
          ),
        ),
      );

  Widget _velocityLane(DrumPattern p, double h) {
    final v = _s.selected.value;
    void set(Offset o, {bool remember = false}) {
      final s = (o.dx + (_hScroll.hasClients ? _hScroll.offset : 0)) ~/ _zoom;
      if (s < 0 || s >= p.totalSteps || p.hit(v, s) == null) return;
      final vel = ((1 - (o.dy / h).clamp(0.0, 1.0)) * 126 + 1).round();
      _s.setVelocity(v, s, vel, remember: remember);
    }

    return ClipRect(
      child: GestureDetector(
        onTapDown: (d) => set(d.localPosition, remember: true),
        onPanStart: (d) => set(d.localPosition, remember: true),
        onPanUpdate: (d) => set(d.localPosition),
        child: AnimatedBuilder(
          animation: _hScroll,
          builder: (context, _) => CustomPaint(
            size: Size.infinite,
            painter: _VelocityPainter(p: p, voice: v, stepW: _zoom, offset: _hScroll.hasClients ? _hScroll.offset : 0, version: _s.version.value),
          ),
        ),
      ),
    );
  }
}

class _RowLabel extends StatelessWidget {
  const _RowLabel({required this.voice, required this.height, required this.selected});

  final DrumVoice voice;
  final double height;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final notes = MidiInput.to.notesFor(voice);
    return GestureDetector(
      onTap: () {
        Sequencer.to.selectTrack(voice);
        DrumPads.to.hit(voice, 100);
      },
      child: AnimatedContainer(
        duration: QsMotion.d(140),
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          color: selected ? Qs.voice(voice).withValues(alpha: 0.2) : Qs.panel,
          border: Border(bottom: BorderSide(color: Qs.lineSoft), right: BorderSide(color: Qs.line)),
        ),
        child: Row(children: [
          Container(width: 3, height: height - 6, color: Qs.voice(voice)),
          const SizedBox(width: 5),
          Expanded(child: Text(voice.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: selected ? Qs.text : Qs.muted, fontSize: 10.5))),
          if (notes.isNotEmpty) Text('${notes.first}', style: TextStyle(color: Qs.faint, fontSize: 9.5, fontFeatures: const [FontFeature.tabularFigures()])),
        ]),
      ),
    );
  }
}

class _RollPainter extends CustomPainter {
  _RollPainter({
    required this.p,
    required this.rows,
    required this.rowH,
    required this.stepW,
    required this.playStep,
    required this.selected,
    required this.dragFrom,
    required this.dragTo,
    required this.version,
  });

  final DrumPattern p;
  final List<DrumVoice> rows;
  final double rowH;
  final double stepW;
  final int? playStep;
  final (DrumVoice, int)? selected;
  final (DrumVoice, int)? dragFrom;
  final (DrumVoice, int)? dragTo;
  final int version;

  @override
  void paint(Canvas canvas, Size size) {
    // Beats shaded in turn, lines on steps, beats and bars.
    for (var s = 0; s < p.totalSteps; s++) {
      final beat = s ~/ p.stepsPerBeat;
      if (beat.isOdd) canvas.drawRect(Rect.fromLTWH(s * stepW, 0, stepW, size.height), Paint()..color = Qs.cellAlt.withValues(alpha: 0.35));
    }
    for (var r = 0; r <= rows.length; r++) {
      canvas.drawLine(Offset(0, r * rowH), Offset(size.width, r * rowH), Paint()..color = Qs.lineSoft);
    }
    for (var s = 0; s <= p.totalSteps; s++) {
      final bar = s % p.stepsPerBar == 0, beat = s % p.stepsPerBeat == 0;
      canvas.drawLine(
        Offset(s * stepW, 0),
        Offset(s * stepW, size.height),
        Paint()
          ..color = bar ? Qs.muted.withValues(alpha: 0.7) : (beat ? Qs.line : Qs.lineSoft.withValues(alpha: 0.6))
          ..strokeWidth = bar ? 1.4 : 1,
      );
    }
    // Playhead.
    if (playStep != null) {
      canvas.drawRect(Rect.fromLTWH(playStep! * stepW, 0, stepW, size.height), Paint()..color = Qs.yellow.withValues(alpha: 0.12));
      canvas.drawLine(Offset(playStep! * stepW, 0), Offset(playStep! * stepW, size.height), Paint()
        ..color = Qs.yellow
        ..strokeWidth = 1.5);
    }
    // Hits.
    for (var r = 0; r < rows.length; r++) {
      final v = rows[r];
      final c = Qs.voice(v);
      final row = p.tracks[v];
      if (row == null) continue;
      row.forEach((s, vel) {
        if (s >= p.totalSteps) return;
        final dragging = dragFrom != null && dragFrom!.$1 == v && dragFrom!.$2 == s;
        final rect = RRect.fromRectAndRadius(Rect.fromLTWH(s * stepW + 1.5, r * rowH + 2, max(4.0, stepW - 3), rowH - 4), const Radius.circular(3));
        canvas.drawRRect(rect, Paint()..color = c.withValues(alpha: (dragging ? 0.25 : 1) * (0.3 + 0.7 * vel / 127)));
        // A notch shows the velocity, like a velocity bar inside the note.
        canvas.drawRect(Rect.fromLTWH(s * stepW + 1.5, r * rowH + 2 + (rowH - 4) * (1 - vel / 127), 2.5, (rowH - 4) * vel / 127), Paint()..color = Colors.white.withValues(alpha: 0.7));
        final sel = selected;
        if (sel != null && sel.$1 == v && sel.$2 == s) {
          canvas.drawRRect(rect, Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6
            ..color = Qs.text);
        }
      });
    }
    // Where a dragged hit will land.
    final to = dragTo;
    if (to != null && dragFrom != null && to != dragFrom) {
      final r = rows.indexOf(to.$1);
      if (r >= 0) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(to.$2 * stepW + 1.5, r * rowH + 2, max(4.0, stepW - 3), rowH - 4), const Radius.circular(3)),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6
            ..color = Qs.voice(to.$1),
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _RollPainter o) =>
      o.version != version || o.playStep != playStep || o.selected != selected || o.dragTo != dragTo || o.dragFrom != dragFrom || o.stepW != stepW || o.rows.length != rows.length;
}

class _VelocityPainter extends CustomPainter {
  _VelocityPainter({required this.p, required this.voice, required this.stepW, required this.offset, required this.version});

  final DrumPattern p;
  final DrumVoice voice;
  final double stepW;
  final double offset;
  final int version;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Qs.panel);
    final c = Qs.voice(voice);
    final row = p.tracks[voice] ?? const <int, int>{};
    for (var s = 0; s < p.totalSteps; s++) {
      final x = s * stepW - offset;
      if (x + stepW < 0 || x > size.width) continue;
      if (s % p.stepsPerBeat == 0) canvas.drawLine(Offset(x, 0), Offset(x, size.height), Paint()..color = Qs.lineSoft);
      final vel = row[s];
      if (vel == null) continue;
      final h = (size.height - 6) * vel / 127;
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(x + stepW * 0.25, size.height - 3 - h, max(3.0, stepW * 0.5), h), const Radius.circular(2)),
        Paint()..color = c,
      );
      canvas.drawCircle(Offset(x + stepW * 0.5, size.height - 3 - h), 3, Paint()..color = Qs.text);
    }
  }

  @override
  bool shouldRepaint(covariant _VelocityPainter o) => o.version != version || o.offset != offset || o.voice != voice || o.stepW != stepW;
}

/// The drum roll as a full page (from the step sequencer).
class DrumRollPage extends StatelessWidget {
  const DrumRollPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Qs.bg,
        appBar: AppBar(
          backgroundColor: Qs.panel,
          title: Obx(() => Text('Drum roll · ${Sequencer.to.pattern.value.name}', style: TextStyle(color: Qs.text, fontSize: 15))),
        ),
        body: const DrumRoll(),
      );
}
