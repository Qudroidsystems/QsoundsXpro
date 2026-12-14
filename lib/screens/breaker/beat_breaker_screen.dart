import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../audio/beat_breaker.dart';
import '../../audio/drum_voice.dart';
import '../../audio/recorder.dart';
import '../../audio/stem_player.dart';
import '../../audio/wav_reader.dart';
import '../../controllers/nav.dart';
import '../../services/file_chooser.dart';
import '../../ui/tokens.dart';
import '../../ui/toast.dart';
import '../../ui/waveform.dart';
import '../../ui/widgets.dart';

/// Beat Breaker: cut a break into slices, rearrange them, play them as pads, keep the result as a
/// take, or put the slices on the kit.
class BeatBreakerScreen extends StatefulWidget {
  const BeatBreakerScreen({super.key});

  @override
  State<BeatBreakerScreen> createState() => _BeatBreakerScreenState();
}

class _BeatBreakerScreenState extends State<BeatBreakerScreen> {
  BeatBreaker get _b => BeatBreaker.to;
  List<double> _peaks = const [];
  int _peaksFor = -1;

  Color _kindColor(int slice) => switch (_b.kindOf(slice)) {
        'kick' => Qs.voice(DrumVoice.kick),
        'hihat' => Qs.voice(DrumVoice.hatClosed),
        _ => Qs.voice(DrumVoice.snare),
      };

  List<double> _sourcePeaks() {
    if (_peaksFor != identityHashCode(_b.source)) {
      _peaksFor = identityHashCode(_b.source);
      _peaks = _b.source.isEmpty ? const [] : Peaks.of(_b.source, count: 700);
    }
    return _peaks;
  }

  // ---------------------------------------------------------------- sources

  Future<void> _fromTake() async {
    final r = RecorderService.to;
    final t = r.take.value;
    if (t == null || r.samples.isEmpty) {
      QsToast.show('Open a take in Recorder first.', icon: Icons.info_outline, color: Qs.muted, action: 'Recorder', onAction: () => Nav.go(Nav.recorder));
      return;
    }
    final s = r.hasSelection ? Float32List.fromList(r.samples.sublist(r.selStart.value, r.selEnd.value)) : r.samples;
    await _b.load(s, r.hasSelection ? '${t.name} (selection)' : t.name, bpm: t.bpm);
  }

  Future<void> _fromStem(int i) async {
    final song = StemPlayer.to.song.value;
    if (song == null) return;
    final st = song.stems[i];
    try {
      await _b.loadFile(st.path, '${song.title} · ${st.name}', start: song.loopStart, end: song.loopEnd, bpm: song.bpm);
    } catch (e) {
      QsToast.error('That stem could not be read: $e');
    }
  }

  Future<void> _fromFile() async {
    final paths = await FileChooser.pickPaths(extensions: const ['wav'], prompt: 'Choose a WAV file to break', multiple: false);
    if (paths.isEmpty) return;
    try {
      final bytes = await File(paths.first).readAsBytes();
      final info = WavReader.info(bytes);
      var mono = WavReader.mono(bytes);
      if (info == null || mono == null) throw 'Only WAV files can be opened here.';
      if (info.sampleRate != BeatBreaker.rate) mono = WavReader.resample(mono, info.sampleRate, BeatBreaker.rate);
      await _b.load(mono, paths.first.split(RegExp(r'[\\/]')).last.replaceAll(RegExp(r'\.wav$', caseSensitive: false), ''));
    } catch (e) {
      QsToast.error(e);
    }
  }

  // ---------------------------------------------------------------- keeping

  Future<void> _saveTake() async {
    try {
      final t = await _b.saveAsTake();
      QsToast.show('"${t.name}" saved in Recorder.', action: 'Open', onAction: () => Nav.go(Nav.recorder));
    } catch (e) {
      QsToast.error(e);
    }
  }

  Future<void> _makeKit() async {
    final map = Map<DrumVoice, int>.of(_b.suggestKit());
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          backgroundColor: Qs.raised,
          title: Text('Put slices on the kit', style: Qs.title),
          content: SizedBox(
            width: 380,
            child: ListView(shrinkWrap: true, children: [
              Text('Each kit piece will play the slice you choose, in the sequencer, Live Loops and from an e-kit.', style: Qs.small),
              const SizedBox(height: 10),
              for (final v in const [DrumVoice.kick, DrumVoice.snare, DrumVoice.hatClosed, DrumVoice.hatOpen, DrumVoice.tomHigh, DrumVoice.tomMid, DrumVoice.tomFloor, DrumVoice.crash, DrumVoice.ride, DrumVoice.clap])
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(children: [
                    Container(width: 8, height: 8, decoration: BoxDecoration(color: Qs.voice(v), borderRadius: BorderRadius.circular(2))),
                    const SizedBox(width: 8),
                    Expanded(child: Text(v.label, style: Qs.body)),
                    QsDropdown<int>(
                      value: map[v] ?? -1,
                      items: {-1: 'Keep its sound', for (var i = 0; i < _b.slices.length; i++) i: 'Slice ${i + 1} (${_b.kindOf(i)})'},
                      onChanged: (x) => set(() => x < 0 ? map.remove(v) : map[v] = x),
                    ),
                    QsIconButton(Icons.play_arrow_rounded, size: 26, iconSize: 15, onPressed: map[v] == null ? null : () => _b.audition(map[v]!)),
                  ]),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Put on the kit')),
          ],
        ),
      ),
    );
    if (ok != true || map.isEmpty) return;
    try {
      final n = await _b.makeKit(map);
      QsToast.show('$n slice${n == 1 ? '' : 's'} now on the kit. Play them from the sequencer or your e-kit.', action: 'Drum Kit', onAction: () => Nav.go(Nav.kit));
    } catch (e) {
      QsToast.error(e);
    }
  }

  // ---------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) => Container(
        color: Qs.bg,
        child: Obx(() {
          _b.version.value;
          _b.busy.value;
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _header(),
            if (!_b.hasSource)
              Expanded(child: _empty())
            else
              Expanded(
                child: ListView(padding: const EdgeInsets.all(14), children: [
                  _wave(),
                  const SizedBox(height: 14),
                  _arrangement(),
                  const SizedBox(height: 16),
                  _pads(),
                ]),
              ),
          ]);
        }),
      );

  Widget _header() {
    final song = StemPlayer.to.song.value;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(color: Qs.panel, border: Border(bottom: BorderSide(color: Qs.line))),
      child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Icon(Icons.content_cut, size: 18, color: Qs.magenta),
        Text('Beat Breaker', style: TextStyle(color: Qs.text, fontSize: 15, fontWeight: FontWeight.w700)),
        if (_b.hasSource) Text('· ${_b.sourceName.value}', style: TextStyle(color: Qs.muted, fontSize: 12)),
        const SizedBox(width: 12),
        QsButton('From Recorder', icon: Icons.mic_none, height: 30, outlined: true, onPressed: _fromTake),
        if (song != null)
          PopupMenuButton<int>(
            tooltip: 'A stem of "${song.title}" (its A–B loop if one is set)',
            color: Qs.raised,
            onSelected: _fromStem,
            itemBuilder: (_) => [for (var i = 0; i < song.stems.length; i++) PopupMenuItem(value: i, child: Text(song.stems[i].name))],
            child: IgnorePointer(child: QsButton('From a stem', icon: Icons.call_split, height: 30, outlined: true, onPressed: () {})),
          ),
        QsButton('Open WAV', icon: Icons.folder_open, height: 30, outlined: true, onPressed: _fromFile),
        if (_b.busy.value) const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
      ]),
    );
  }

  Widget _empty() => Center(
        child: QsAppear(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.content_cut, size: 44, color: Qs.faint),
            const SizedBox(height: 12),
            Text('Break a groove into pieces', style: Qs.title),
            const SizedBox(height: 6),
            SizedBox(
              width: 420,
              child: Text(
                'Bring in a take from Recorder, a stem of a song (the drums, with its A–B loop) or a WAV file. It is cut at every hit; rearrange the pieces, or put them on the kit and play them.',
                textAlign: TextAlign.center,
                style: Qs.small,
              ),
            ),
          ]),
        ),
      );

  Widget _wave() => QsBox(
        color: Qs.panel,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Obx(() => QsIconButton(_b.playing.value ? Icons.stop_rounded : Icons.play_arrow_rounded,
                active: _b.playing.value, color: Qs.green, tooltip: 'Play the arrangement (loops)', onPressed: _b.togglePlay)),
            const SizedBox(width: 8),
            Text('Cut at', style: Qs.small),
            const SizedBox(width: 6),
            QsPill('Hits', dense: true, selected: _b.mode.value == 'hits', onTap: () => _b.setMode('hits')),
            const SizedBox(width: 4),
            QsPill('Even grid', dense: true, selected: _b.mode.value == 'grid', onTap: () => _b.setMode('grid')),
            const SizedBox(width: 8),
            if (_b.mode.value == 'grid')
              QsDropdown<int>(value: _b.gridCount.value, items: const {4: '4', 8: '8', 16: '16', 32: '32'}, onChanged: _b.setGridCount)
            else ...[
              Text('Sensitivity', style: Qs.small),
              SizedBox(
                width: 120,
                child: QsSlider(value: _b.sensitivity.value, onChanged: (v) => _b.sensitivity.value = v),
              ),
              QsIconButton(Icons.refresh, size: 26, iconSize: 15, tooltip: 'Cut again', onPressed: _b.reslice),
            ],
            const Spacer(),
            Text('${_b.slices.length} slices', style: Qs.small),
          ]),
          const SizedBox(height: 8),
          SizedBox(
            height: 110,
            child: Obx(() => CustomPaint(
                  painter: _SlicesPainter(
                    version: _b.version.value,
                    peaks: _sourcePeaks(),
                    slices: _b.slices,
                    length: _b.source.length,
                    colors: [for (var i = 0; i < _b.slices.length; i++) _kindColor(i)],
                    playing: _b.playStep.value >= 0 && _b.playStep.value < _b.steps.length ? _b.steps[_b.playStep.value].slice : -1,
                  ),
                )),
          ),
        ]),
      );

  Widget _arrangement() {
    final sel = _b.selectedStep.value;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Text('Arrangement', style: TextStyle(color: Qs.text, fontSize: 14, fontWeight: FontWeight.w700)),
        const SizedBox(width: 10),
        Text('Drag to swap · select a slot, then tap a pad to put that slice in it', style: TextStyle(color: Qs.faint, fontSize: 11)),
        const Spacer(),
        QsIconButton(Icons.undo, size: 28, iconSize: 15, tooltip: 'Undo', onPressed: _b.canUndo ? _b.undo : null),
        QsButton('Shuffle', icon: Icons.shuffle, height: 28, outlined: true, onPressed: () => _b.shuffle()),
        const SizedBox(width: 6),
        QsButton('Reverse order', icon: Icons.swap_horiz, height: 28, outlined: true, onPressed: _b.reverseOrder),
        const SizedBox(width: 6),
        QsButton('Reset', icon: Icons.restart_alt, height: 28, outlined: true, onPressed: _b.resetOrder),
      ]),
      const SizedBox(height: 10),
      Obx(() {
        final playStep = _b.playStep.value;
        return Wrap(spacing: 6, runSpacing: 6, children: [
          for (var i = 0; i < _b.steps.length; i++)
            DragTarget<int>(
              onAcceptWithDetails: (d) => _b.move(d.data, i),
              builder: (context, cand, _) => Draggable<int>(
                data: i,
                feedback: Material(color: Colors.transparent, child: _StepTile(step: _b.steps[i], index: i, color: _kindColor(_b.steps[i].slice), selected: true, playing: false)),
                childWhenDragging: Opacity(opacity: 0.3, child: _StepTile(step: _b.steps[i], index: i, color: _kindColor(_b.steps[i].slice), selected: false, playing: false)),
                child: GestureDetector(
                  onTap: () => _b.selectedStep.value = sel == i ? -1 : i,
                  child: _StepTile(
                    step: _b.steps[i],
                    index: i,
                    color: _kindColor(_b.steps[i].slice),
                    selected: sel == i || cand.isNotEmpty,
                    playing: playStep == i,
                  ),
                ),
              ),
            ),
        ]);
      }),
      AnimatedSize(
        duration: QsMotion.d(220),
        curve: QsMotion.curve,
        child: sel < 0 || sel >= _b.steps.length
            ? const SizedBox(width: double.infinity)
            : Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Row(children: [
                  Text('Slot ${sel + 1}:', style: Qs.small),
                  const SizedBox(width: 8),
                  QsPill('Reverse', icon: Icons.swap_horiz, dense: true, selected: _b.steps[sel].reversed, onTap: () => _b.toggleReverse(sel)),
                  const SizedBox(width: 6),
                  QsPill('Stutter ×${_b.steps[sel].stutter}', icon: Icons.repeat, dense: true, selected: _b.steps[sel].stutter > 1, onTap: () => _b.cycleStutter(sel)),
                  const SizedBox(width: 6),
                  QsPill('Mute', icon: Icons.volume_off, dense: true, selected: _b.steps[sel].muted, onTap: () => _b.toggleMute(sel)),
                ]),
              ),
      ),
    ]);
  }

  Widget _pads() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Text('Slices as pads', style: TextStyle(color: Qs.text, fontSize: 14, fontWeight: FontWeight.w700)),
          const Spacer(),
          QsButton('Save as a take', icon: Icons.save_alt, height: 30, outlined: true, onPressed: _saveTake),
          const SizedBox(width: 6),
          QsButton('Put on the kit…', icon: Icons.grid_view, height: 30, color: Qs.magenta, onPressed: _b.busy.value ? null : _makeKit),
        ]),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (var i = 0; i < _b.slices.length; i++)
            QsAppear(
              index: min(i, 16),
              child: _SlicePad(
                index: i,
                color: _kindColor(i),
                kind: _b.kindOf(i),
                seconds: (_b.slices[i].$2 - _b.slices[i].$1) / BeatBreaker.rate,
                onTap: () {
                  _b.audition(i);
                  final sel = _b.selectedStep.value;
                  if (sel >= 0) _b.assign(sel, i);
                },
              ),
            ),
        ]),
      ]);
}

class _StepTile extends StatelessWidget {
  const _StepTile({required this.step, required this.index, required this.color, required this.selected, required this.playing});

  final BreakStep step;
  final int index;
  final Color color;
  final bool selected;
  final bool playing;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
        duration: QsMotion.d(140),
        width: 54,
        height: 54,
        decoration: BoxDecoration(
          color: step.muted ? Qs.panel : color.withValues(alpha: playing ? 0.55 : 0.22),
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: selected ? Qs.text : (playing ? color : color.withValues(alpha: 0.4)), width: selected || playing ? 2 : 1),
        ),
        padding: const EdgeInsets.all(5),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${index + 1}', style: TextStyle(color: Qs.faint, fontSize: 9)),
          const Spacer(),
          Row(children: [
            Text('${step.slice + 1}', style: TextStyle(color: step.muted ? Qs.faint : Qs.text, fontSize: 14, fontWeight: FontWeight.w800)),
            const Spacer(),
            if (step.reversed) Icon(Icons.swap_horiz, size: 11, color: Qs.text),
            if (step.stutter > 1) Text('×${step.stutter}', style: TextStyle(color: Qs.text, fontSize: 9.5)),
            if (step.muted) Icon(Icons.volume_off, size: 11, color: Qs.faint),
          ]),
        ]),
      );
}

class _SlicePad extends StatefulWidget {
  const _SlicePad({required this.index, required this.color, required this.kind, required this.seconds, required this.onTap});

  final int index;
  final Color color;
  final String kind;
  final double seconds;
  final VoidCallback onTap;

  @override
  State<_SlicePad> createState() => _SlicePadState();
}

class _SlicePadState extends State<_SlicePad> with SingleTickerProviderStateMixin {
  late final AnimationController _g = AnimationController(vsync: this, duration: const Duration(milliseconds: 300));

  @override
  void dispose() {
    _g.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTapDown: (_) {
          _g.value = 1;
          _g.reverse();
          widget.onTap();
        },
        child: AnimatedBuilder(
          animation: _g,
          builder: (context, _) => Container(
            width: 84,
            height: 70,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Color.lerp(Qs.raised, widget.color, 0.15 + 0.5 * _g.value),
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: widget.color.withValues(alpha: 0.5 + 0.5 * _g.value)),
              boxShadow: [BoxShadow(color: widget.color.withValues(alpha: 0.4 * _g.value), blurRadius: 14 * _g.value)],
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${widget.index + 1}', style: TextStyle(color: Qs.text, fontSize: 15, fontWeight: FontWeight.w800)),
              const Spacer(),
              Text('${widget.kind} · ${widget.seconds.toStringAsFixed(2)} s', style: TextStyle(color: Qs.muted, fontSize: 9.5)),
            ]),
          ),
        ),
      );
}

class _SlicesPainter extends CustomPainter {
  _SlicesPainter({required this.version, required this.peaks, required this.slices, required this.length, required this.colors, required this.playing});

  final int version;
  final List<double> peaks;
  final List<(int, int)> slices;
  final int length;
  final List<Color> colors;
  final int playing;

  @override
  void paint(Canvas canvas, Size size) {
    if (length == 0) return;
    final mid = size.height / 2;
    // Slice backgrounds.
    for (var i = 0; i < slices.length; i++) {
      final x0 = slices[i].$1 / length * size.width, x1 = slices[i].$2 / length * size.width;
      canvas.drawRect(Rect.fromLTRB(x0, 0, x1, size.height), Paint()..color = colors[i].withValues(alpha: i == playing ? 0.35 : (i.isEven ? 0.10 : 0.05)));
    }
    // Waveform.
    final wave = Paint()..color = Qs.text.withValues(alpha: 0.75);
    final n = peaks.length;
    for (var i = 0; i < n; i++) {
      final x = i / n * size.width;
      final h = peaks[i] * (size.height / 2 - 4);
      canvas.drawRect(Rect.fromLTRB(x, mid - h, x + max(1.0, size.width / n - 0.5), mid + h), wave);
    }
    // Cuts.
    for (var i = 0; i < slices.length; i++) {
      final x = slices[i].$1 / length * size.width;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), Paint()
        ..color = colors[i]
        ..strokeWidth = 1.5);
      final tp = TextPainter(text: TextSpan(text: '${i + 1}', style: TextStyle(color: colors[i], fontSize: 9, fontWeight: FontWeight.w700)), textDirection: TextDirection.ltr)..layout();
      tp.paint(canvas, Offset(x + 3, 2));
    }
  }

  @override
  bool shouldRepaint(covariant _SlicesPainter old) => old.version != version || old.peaks != peaks || old.slices != slices || old.playing != playing || old.length != length || old.colors.length != colors.length;
}
