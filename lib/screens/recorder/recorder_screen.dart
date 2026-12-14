import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../audio/audio_edit.dart';
import '../../audio/beat_breaker.dart';
import '../../audio/drum_voice.dart';
import '../../audio/metronome.dart';
import '../../audio/pattern.dart';
import '../../audio/recorder.dart';
import '../../controllers/nav.dart';
import '../../controllers/player.dart';
import '../../controllers/sequencer.dart';
import '../../core/storage.dart';
import '../../services/ai_service.dart';
import '../../services/cloud_api.dart';
import '../../services/file_chooser.dart';
import '../../ui/dock.dart';
import '../../ui/tokens.dart';
import '../../ui/waveform.dart';
import '../../ui/widgets.dart';
import '../../ui/toast.dart';
import '../../widgets/toast.dart';

/// The recorder: record from the microphone (with a click if wanted), then edit like a tape
/// editor — select, cut, copy, paste, fade, normalize, gate, reverse, change speed, undo — and
/// check the timing, find the tempo, turn a drum take into a pattern, or ask the AI coach.
class RecorderScreen extends StatefulWidget {
  const RecorderScreen({super.key});

  @override
  State<RecorderScreen> createState() => _RecorderScreenState();
}

class _RecorderScreenState extends State<RecorderScreen> {
  RecorderService get _r => RecorderService.to;

  bool _withClick = false;
  double _bpm = Store.lastBpm.toDouble();
  int _perBeat = 4;
  double _zoom = 1;
  double _center = 0.5;
  TimingReport? _report;
  String? _advice;
  bool _asking = false;

  // Flex Time
  double _flexStrength = 1;
  double _targetBpm = Store.lastBpm.toDouble();
  bool _flexSlices = true;

  (double, double) get _view {
    final span = 1 / _zoom;
    final s = (_center - span / 2).clamp(0.0, 1 - span);
    return (s, s + span);
  }

  Future<void> _record() async {
    try {
      if (_r.recording.value) {
        await _r.stopRecording();
        if (_withClick) await Player.to.stop();
        setState(() {
          _report = null;
          _advice = null;
          _zoom = 1;
        });
        return;
      }
      if (_withClick) {
        await Player.to.playMetronome(MetronomeSettings(bpm: _bpm, meter: Meter.presets.first), countInBars: 0);
      }
      await _r.startRecording();
    } catch (e) {
      if (mounted) Toaster.show(context, '$e');
    }
  }

  // ---------------------------------------------------------------------------------- smart tools

  void _detectTempo() {
    final s = _r.samples;
    if (s.isEmpty) return;
    final on = AudioEdit.onsets(s, RecorderService.rate);
    final bpm = AudioEdit.estimateBpm(on, RecorderService.rate);
    if (bpm == null) {
      Toaster.show(context, 'Not enough clear hits to find the tempo.');
      return;
    }
    setState(() => _bpm = bpm.roundToDouble());
    _r.take.value?.bpm = _bpm;
    Toaster.show(context, 'Tempo: about ${bpm.round()} BPM (${on.length} hits)');
  }

  void _checkTiming() {
    final s = _r.samples;
    if (s.isEmpty) return;
    final a = _r.hasSelection ? _r.selStart.value : 0;
    final b = _r.hasSelection ? _r.selEnd.value : s.length;
    final part = AudioEdit.slice(s, a, b);
    final on = AudioEdit.onsets(part, RecorderService.rate);
    // Without a click, line the grid up with the first hit.
    final start = _withClick ? 0 : (on.isEmpty ? 0 : on.first);
    final rep = AudioEdit.timing(on, RecorderService.rate, _bpm, perBeat: _perBeat, startSample: start);
    setState(() {
      _report = TimingReport(bpm: rep.bpm, perBeat: rep.perBeat, onsets: [for (final o in rep.onsets) o + a], offsetsMs: rep.offsetsMs);
      _advice = null;
    });
  }

  /// Hits → a sequencer pattern: kick, snare or hi-hat by where their energy sits, on 16ths.
  void _toPattern() {
    final s = _r.samples;
    if (s.isEmpty) return;
    final a = _r.hasSelection ? _r.selStart.value : 0;
    final b = _r.hasSelection ? _r.selEnd.value : s.length;
    final part = AudioEdit.slice(s, a, b);
    const rate = RecorderService.rate;
    final on = AudioEdit.onsets(part, rate);
    if (on.isEmpty) {
      Toaster.show(context, 'No hits found.');
      return;
    }
    final stepLen = 60 / _bpm / 4 * rate;
    final first = on.first;
    final totalSteps = ((part.length - first) / stepLen).ceil();
    final bars = min(4, max(1, (totalSteps / 16).ceil()));
    final p = DrumPattern(name: 'From ${_r.take.value?.name ?? 'recording'}', bpm: _bpm, bars: bars, tracks: {DrumVoice.hatClosed: {}, DrumVoice.snare: {}, DrumVoice.kick: {}});
    for (final o in on) {
      final step = ((o - first) / stepLen).round();
      if (step >= p.totalSteps) break;
      final kind = AudioEdit.hitKind(part, o, rate);
      final v = switch (kind) { 'kick' => DrumVoice.kick, 'hihat' => DrumVoice.hatClosed, _ => DrumVoice.snare };
      final loud = AudioEdit.peak(part, o, min(part.length, o + rate ~/ 50));
      p.setHit(v, step, (40 + loud * 87).round().clamp(20, 127));
    }
    Sequencer.to.open(p);
    Nav.go(Nav.sequencer);
    Toaster.show(context, 'Opened in the sequencer (${on.length} hits). Check and tidy it up.');
  }

  Future<void> _askCoach() async {
    final rep = _report;
    if (rep == null) return;
    setState(() => _asking = true);
    try {
      final a = await AiService.coach(rep.toJson());
      setState(() => _advice = a);
    } on CloudError catch (e) {
      if (mounted) Toaster.show(context, e.message);
    } finally {
      if (mounted) setState(() => _asking = false);
    }
  }

  Future<void> _export() async {
    final t = _r.take.value;
    if (t == null) return;
    try {
      final path = await FileChooser.save(name: '${t.name}.wav', bytes: _r.exportBytes(selectionOnly: _r.hasSelection), prompt: 'Export WAV', mime: 'audio/wav');
      if (path != null && mounted) Toaster.show(context, 'Exported: $path');
    } catch (e) {
      if (mounted) Toaster.show(context, 'Could not export: $e');
    }
  }

  Future<void> _import() async {
    final paths = await FileChooser.pickPaths(extensions: const ['wav'], prompt: 'Choose a WAV file to edit', multiple: false);
    if (paths.isEmpty) return;
    try {
      await _r.importWav(paths.first);
    } catch (e) {
      if (mounted) Toaster.show(context, 'Could not open: $e');
    }
  }

  Future<double?> _askNumber(String title, String hint, double initial) async {
    final t = TextEditingController(text: '$initial');
    final v = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: TextField(controller: t, autofocus: true, keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true), decoration: InputDecoration(helperText: hint)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, t.text), child: const Text('Apply')),
        ],
      ),
    );
    return double.tryParse(v ?? '');
  }

  Future<void> _effect(String e) async {
    switch (e) {
      case 'normalize':
        _r.normalize();
      case 'amplify':
        final db = await _askNumber('Amplify', 'Gain in dB (negative to make quieter)', 3);
        if (db != null) _r.amplify(db.clamp(-40, 40).toDouble());
      case 'fadein':
        _r.fadeIn();
      case 'fadeout':
        _r.fadeOut();
      case 'reverse':
        _r.reverse();
      case 'gate':
        final thr = await _askNumber('Noise gate', 'Threshold in dB: quieter parts are turned down', -45);
        if (thr != null) _r.noiseGate(thr.clamp(-90, 0).toDouble());
      case 'speed':
        final pc = await _askNumber('Change speed', 'Percent (50–200); pitch changes with it', 100);
        if (pc != null) _r.changeSpeed((pc / 100).clamp(0.5, 2.0).toDouble());
      case 'silence':
        _r.silenceSelection();
      case 'insert':
        final sec = await _askNumber('Insert silence', 'Seconds', 1);
        if (sec != null) _r.insertSilence(sec.clamp(0.01, 60).toDouble());
      case 'trimsilence':
        _r.trimSilence();
    }
  }

  // ---------------------------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width > 900;
    return Container(
      color: Qs.bg,
      child: Obx(() {
        _r.version.value;
        _r.takes.length;
        return Column(children: [
          _toolbar(wide),
          Divider(height: 1, color: Qs.line),
          Expanded(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (wide) QsDock(id: 'rec.takes', child: SizedBox(width: 250, child: _takes())),
              Expanded(child: _editor(wide)),
              if (wide) QsDock(id: 'rec.smart', end: true, child: SizedBox(width: 320, child: _smart())),
            ]),
          ),
          QsDock(id: 'rec.status', axis: Axis.vertical, end: true, child: _status()),
        ]);
      }),
    );
  }

  Widget _toolbar(bool wide) {
    final r = _r;
    final has = r.take.value != null;
    return Container(
      color: Qs.panel,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        // Transport
        Obx(() {
          final rec = r.recording.value;
          return _RecordButton(recording: rec, onTap: _record);
        }),
        Obx(() => QsIconButton(r.paused.value ? Icons.play_arrow : Icons.pause, tooltip: 'Pause recording', onPressed: r.recording.value ? r.pauseRecording : null)),
        Obx(() => QsIconButton(r.playing.value ? Icons.stop : Icons.play_arrow, tooltip: 'Play (selection or from the cursor)', active: r.playing.value, color: Qs.green, onPressed: has && !r.recording.value ? r.togglePlay : null)),
        Obx(() => QsIconButton(Icons.repeat, tooltip: 'Loop the selection', active: r.loop.value, onPressed: () => r.loop.value = !r.loop.value)),
        _sep(),
        // Edit
        QsIconButton(Icons.undo, tooltip: 'Undo', onPressed: r.canUndo ? r.undo : null),
        QsIconButton(Icons.redo, tooltip: 'Redo', onPressed: r.canRedo ? r.redo : null),
        QsIconButton(Icons.content_cut, tooltip: 'Cut', onPressed: r.hasSelection ? r.cut : null),
        QsIconButton(Icons.content_copy, tooltip: 'Copy', onPressed: r.hasSelection ? r.copy : null),
        QsIconButton(Icons.content_paste, tooltip: 'Paste', onPressed: r.clipboard != null && has ? r.paste : null),
        QsIconButton(Icons.backspace_outlined, tooltip: 'Delete selection', onPressed: r.hasSelection ? r.deleteSelection : null),
        QsIconButton(Icons.crop, tooltip: 'Trim to selection', onPressed: r.hasSelection ? r.trimToSelection : null),
        QsIconButton(Icons.select_all, tooltip: 'Select all', onPressed: has ? r.selectAll : null),
        _sep(),
        PopupMenuButton<String>(
          enabled: has,
          tooltip: 'Effects',
          onSelected: _effect,
          itemBuilder: (c) => const [
            PopupMenuItem(value: 'normalize', child: Text('Normalize')),
            PopupMenuItem(value: 'amplify', child: Text('Amplify…')),
            PopupMenuItem(value: 'fadein', child: Text('Fade in')),
            PopupMenuItem(value: 'fadeout', child: Text('Fade out')),
            PopupMenuItem(value: 'gate', child: Text('Noise gate…')),
            PopupMenuItem(value: 'speed', child: Text('Change speed…')),
            PopupMenuItem(value: 'reverse', child: Text('Reverse')),
            PopupMenuDivider(),
            PopupMenuItem(value: 'silence', child: Text('Silence selection')),
            PopupMenuItem(value: 'insert', child: Text('Insert silence…')),
            PopupMenuItem(value: 'trimsilence', child: Text('Trim silence at the ends')),
          ],
          child: AbsorbPointer(child: QsButton('Effects', icon: Icons.auto_fix_high, outlined: true, height: 36, onPressed: has ? () {} : null)),
        ),
        QsIconButton(Icons.zoom_out, tooltip: 'Zoom out', onPressed: () => setState(() => _zoom = max(1, _zoom / 1.6))),
        QsIconButton(Icons.zoom_in, tooltip: 'Zoom in', onPressed: () => setState(() {
              _zoom = min(200, _zoom * 1.6);
              if (_r.length > 0) _center = (_r.hasSelection ? (_r.selStart.value + _r.selEnd.value) / 2 : _r.cursor.value) / _r.length;
            })),
        _sep(),
        QsButton('Save', icon: Icons.save_outlined, height: 36, onPressed: has && r.dirty.value ? () async {
          await r.save();
          if (mounted) Toaster.show(context, 'Saved');
        } : null),
        QsButton('Export', icon: Icons.ios_share, outlined: true, height: 36, onPressed: has ? _export : null),
      ]),
    );
  }

  Widget _sep() => Container(width: 1, height: 28, color: Qs.line, margin: const EdgeInsets.symmetric(horizontal: 4));

  Widget _takes() => Container(
        color: Qs.panel,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
            child: Row(children: [
              QsCaps('Takes'),
              const Spacer(),
              QsIconButton(Icons.file_open_outlined, size: 30, iconSize: 16, tooltip: 'Open a WAV file', onPressed: _import),
            ]),
          ),
          Expanded(
            child: _r.takes.isEmpty
                ? Center(child: Text('Press record to make a take.', style: Qs.small))
                : ListView(padding: const EdgeInsets.symmetric(horizontal: 8), children: [
                    for (var i = 0; i < _r.takes.length; i++)
                      QsAppear(
                        index: i,
                        child: _TakeTile(take: _r.takes[i], current: _r.take.value?.id == _r.takes[i].id, onOpen: () => _r.open(_r.takes[i])),
                      ),
                  ]),
          ),
        ]),
      );

  Widget _editor(bool wide) {
    final r = _r;
    return Obx(() {
      if (r.recording.value) return _live();
      if (r.take.value == null) {
        return Center(
          child: QsAppear(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.mic_none, size: 60, color: Qs.faint),
              const SizedBox(height: 12),
              Text('Record yourself', style: Qs.title),
              const SizedBox(height: 6),
              Text('Play along with a groove, a song or the click, then check your timing.', style: Qs.small),
              const SizedBox(height: 18),
              QsButton('Start recording', icon: Icons.fiber_manual_record, color: Qs.red, onPressed: _record),
            ]),
          ),
        );
      }
      final (vs, ve) = _view;
      final total = r.length;
      return Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Text(r.take.value!.name, style: Qs.title),
            const SizedBox(width: 10),
            if (r.dirty.value) Container(width: 8, height: 8, decoration: BoxDecoration(color: Qs.orange, shape: BoxShape.circle)),
            const Spacer(),
            Text(formatTime(r.duration), style: Qs.mono),
          ]),
          const SizedBox(height: 8),
          TimeRuler(
            duration: r.duration,
            viewStart: vs,
            viewEnd: ve,
            progress: r.playing.value && total > 0 ? r.playhead.value / total : (total > 0 ? r.cursor.value / total : null),
            onSeek: (p) => r.cursor.value = (p * total).round(),
          ),
          Expanded(
            child: _EditorWave(
              samples: r.samples,
              version: r.version.value,
              viewStart: vs,
              viewEnd: ve,
              selA: r.selStart.value,
              selB: r.selEnd.value,
              playhead: r.playing.value ? r.playhead.value : r.cursor.value,
              markers: _report?.onsets ?? const [],
              markerOffsets: _report?.offsetsMs ?? const [],
              onSelect: r.select,
              onCursor: (i) {
                r.cursor.value = i;
                r.clearSelection();
              },
            ),
          ),
          const SizedBox(height: 6),
          Slider(
            value: _center,
            onChanged: _zoom <= 1 ? null : (v) => setState(() => _center = v),
          ),
        ]),
      );
    });
  }

  Widget _live() {
    final r = _r;
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(children: [
        Row(children: [
          _Blink(color: Qs.red),
          const SizedBox(width: 10),
          Text(r.paused.value ? 'Paused' : 'Recording', style: TextStyle(color: Qs.red, fontWeight: FontWeight.w700, fontSize: 16)),
          const Spacer(),
          Text(formatTime(r.recorded.value, millis: false), style: TextStyle(color: Qs.text, fontSize: 28, fontWeight: FontWeight.w300, fontFeatures: const [FontFeature.tabularFigures()])),
        ]),
        const SizedBox(height: 16),
        Expanded(
          child: LayoutBuilder(builder: (context, box) {
            final n = (box.maxWidth / 4).floor();
            final peaks = r.livePeaks.length > n ? r.livePeaks.sublist(r.livePeaks.length - n) : r.livePeaks.toList();
            return WaveformView(peaks: peaks, color: Qs.red, height: box.maxHeight, background: Qs.panel);
          }),
        ),
        const SizedBox(height: 12),
        _Meter(level: r.level.value),
      ]),
    );
  }

  Future<void> _quantize() async {
    try {
      await _r.quantizeAudio(bpm: _bpm, perBeat: _perBeat, strength: _flexStrength);
      setState(() {
        _report = null;
        _advice = null;
      });
      QsToast.show('Hits pulled to the ${_bpm.round()} BPM grid. Undo takes it back.');
    } catch (e) {
      QsToast.error(e);
    }
  }

  Future<void> _changeTempo() async {
    try {
      await _r.changeTempo(_bpm, _targetBpm, slices: _flexSlices);
      setState(() {
        _bpm = _targetBpm;
        _report = null;
        _advice = null;
      });
    } catch (e) {
      QsToast.error(e);
    }
  }

  Future<void> _toBreaker() async {
    final t = _r.take.value;
    if (t == null) return;
    final audio = _r.hasSelection ? Float32List.fromList(_r.samples.sublist(_r.selStart.value, _r.selEnd.value)) : _r.samples;
    await BeatBreaker.to.load(audio, t.name, bpm: _bpm);
    Nav.go(Nav.breaker);
  }

  Widget _smart() {
    final has = _r.take.value != null;
    final rep = _report;
    return Container(
      color: Qs.panel,
      child: ListView(padding: const EdgeInsets.all(16), children: [
        Row(children: [Icon(Icons.auto_awesome, size: 18, color: Qs.purple), const SizedBox(width: 8), QsCaps('Smart tools', color: Qs.text)]),
        const SizedBox(height: 12),
        Row(children: [
          Text('Tempo', style: Qs.small),
          const Spacer(),
          QsIconButton(Icons.remove, size: 28, iconSize: 15, onPressed: () => setState(() => _bpm = max(40, _bpm - 1))),
          SizedBox(width: 64, child: Text('${_bpm.round()} BPM', textAlign: TextAlign.center, style: Qs.body)),
          QsIconButton(Icons.add, size: 28, iconSize: 15, onPressed: () => setState(() => _bpm = min(240, _bpm + 1))),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Text('Grid', style: Qs.small),
          const Spacer(),
          QsDropdown<int>(value: _perBeat, items: const {1: 'Beats', 2: '8ths', 3: 'Triplets', 4: '16ths'}, onChanged: (v) => setState(() => _perBeat = v)),
        ]),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _withClick,
          onChanged: (v) => setState(() => _withClick = v),
          title: Text('Click while recording', style: Qs.body),
          subtitle: Text('The timing grid starts with the recording', style: Qs.small),
        ),
        const SizedBox(height: 6),
        QsButton('Find the tempo', icon: Icons.speed, outlined: true, expand: true, onPressed: has ? _detectTempo : null),
        const SizedBox(height: 8),
        QsButton('Check my timing', icon: Icons.timer_outlined, expand: true, onPressed: has ? _checkTiming : null),
        const SizedBox(height: 8),
        QsButton('Turn into a drum pattern (beta)', icon: Icons.grid_on, outlined: true, expand: true, onPressed: has ? _toPattern : null),
        const SizedBox(height: 20),
        Row(children: [Icon(Icons.straighten, size: 17, color: Qs.cyan), const SizedBox(width: 8), QsCaps('Flex Time', color: Qs.text)]),
        const SizedBox(height: 6),
        Text('Line the hits up with the grid above, or change the tempo without changing the pitch. Works on the selection, or the whole take.', style: Qs.small),
        const SizedBox(height: 8),
        Row(children: [
          Text('Strength', style: Qs.small),
          Expanded(child: QsSlider(value: _flexStrength, onChanged: (v) => setState(() => _flexStrength = v))),
          SizedBox(width: 40, child: Text('${(_flexStrength * 100).round()}%', textAlign: TextAlign.right, style: Qs.small)),
        ]),
        const SizedBox(height: 6),
        Obx(() => QsButton(_r.flexing.value ? 'Working…' : 'Quantize to the grid', icon: Icons.align_horizontal_left, expand: true, onPressed: has && !_r.flexing.value ? _quantize : null)),
        const SizedBox(height: 12),
        Row(children: [
          Text('New tempo', style: Qs.small),
          const Spacer(),
          QsIconButton(Icons.remove, size: 28, iconSize: 15, onPressed: () => setState(() => _targetBpm = max(40, _targetBpm - 1))),
          SizedBox(width: 64, child: Text('${_targetBpm.round()} BPM', textAlign: TextAlign.center, style: Qs.body)),
          QsIconButton(Icons.add, size: 28, iconSize: 15, onPressed: () => setState(() => _targetBpm = min(240, _targetBpm + 1))),
        ]),
        const SizedBox(height: 6),
        Row(children: [
          QsPill('Drums: move the hits', dense: true, selected: _flexSlices, onTap: () => setState(() => _flexSlices = true)),
          const SizedBox(width: 6),
          QsPill('Smooth', dense: true, selected: !_flexSlices, onTap: () => setState(() => _flexSlices = false)),
        ]),
        const SizedBox(height: 8),
        Obx(() => QsButton(
              _r.flexing.value ? 'Working…' : 'Change tempo ${_bpm.round()} → ${_targetBpm.round()}',
              icon: Icons.speed,
              outlined: true,
              expand: true,
              onPressed: has && !_r.flexing.value && _targetBpm.round() != _bpm.round() ? _changeTempo : null,
            )),
        const SizedBox(height: 8),
        QsButton('Break it up in Beat Breaker', icon: Icons.content_cut, outlined: true, expand: true, onPressed: has ? _toBreaker : null),
        AnimatedSize(
          duration: QsMotion.d(300),
          curve: QsMotion.curve,
          child: rep == null
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(top: 18),
                  child: QsAppear(child: _reportCard(rep)),
                ),
        ),
      ]),
    );
  }

  Widget _reportCard(TimingReport rep) {
    final score = rep.score;
    final color = score >= 80 ? Qs.green : (score >= 55 ? Qs.orange : Qs.red);
    return QsBox(
      color: Qs.raised,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: score / 100),
            duration: QsMotion.d(900),
            curve: QsMotion.curve,
            builder: (context, v, _) => SizedBox(
              width: 64,
              height: 64,
              child: Stack(alignment: Alignment.center, children: [
                CircularProgressIndicator(value: v, strokeWidth: 6, color: color, backgroundColor: Qs.field),
                Text('${(v * 100).round()}', style: TextStyle(color: Qs.text, fontSize: 18, fontWeight: FontWeight.w800)),
              ]),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(child: Text(rep.summary, style: Qs.body)),
        ]),
        const SizedBox(height: 12),
        SizedBox(height: 60, child: CustomPaint(size: const Size(double.infinity, 60), painter: _HistogramPainter(rep.offsetsMs))),
        Row(children: [Text('early', style: Qs.small), const Spacer(), Text('on time', style: Qs.small), const Spacer(), Text('late', style: Qs.small)]),
        const SizedBox(height: 14),
        QsButton(_asking ? 'Asking the coach…' : 'Ask the AI coach', icon: Icons.psychology_alt_outlined, expand: true, color: Qs.purpleDeep, onPressed: _asking ? null : _askCoach),
        AnimatedSize(
          duration: QsMotion.d(300),
          child: _advice == null
              ? const SizedBox(width: double.infinity)
              : Padding(padding: const EdgeInsets.only(top: 12), child: QsAppear(child: SelectableText(_advice!, style: Qs.body))),
        ),
      ]),
    );
  }

  Widget _status() {
    final r = _r;
    String t(int s) => formatTime(Duration(microseconds: (s * 1e6 / RecorderService.rate).round()));
    return Container(
      height: 44,
      color: Qs.panel,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(children: [
        Text('Selection  ', style: Qs.small),
        Text(r.hasSelection ? '${t(r.selStart.value)} – ${t(r.selEnd.value)}  (${t(r.selEnd.value - r.selStart.value)})' : 'none', style: Qs.mono),
        const SizedBox(width: 20),
        Text('Cursor  ', style: Qs.small),
        Text(t(r.cursor.value), style: Qs.mono),
        const Spacer(),
        Text('44.1 kHz · mono · 16-bit WAV', style: Qs.small),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------------- pieces

class _RecordButton extends StatefulWidget {
  const _RecordButton({required this.recording, required this.onTap});

  final bool recording;
  final VoidCallback onTap;

  @override
  State<_RecordButton> createState() => _RecordButtonState();
}

class _RecordButtonState extends State<_RecordButton> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat(reverse: true);

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => QsPressable(
        onTap: widget.onTap,
        child: AnimatedBuilder(
          animation: _pulse,
          builder: (context, _) => Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: widget.recording ? Qs.red : Qs.raised,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Qs.red),
              boxShadow: widget.recording ? [BoxShadow(color: Qs.red.withValues(alpha: 0.25 + 0.35 * _pulse.value), blurRadius: 18, spreadRadius: 1)] : null,
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(widget.recording ? Icons.stop : Icons.fiber_manual_record, color: widget.recording ? Colors.white : Qs.red, size: 18),
              const SizedBox(width: 6),
              Text(widget.recording ? 'Stop' : 'Record', style: TextStyle(color: widget.recording ? Colors.white : Qs.text, fontWeight: FontWeight.w700)),
            ]),
          ),
        ),
      );
}

class _Blink extends StatefulWidget {
  const _Blink({required this.color});

  final Color color;

  @override
  State<_Blink> createState() => _BlinkState();
}

class _BlinkState extends State<_Blink> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 700))..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: Tween(begin: 0.25, end: 1.0).animate(_c),
        child: Container(width: 12, height: 12, decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle)),
      );
}

class _Meter extends StatelessWidget {
  const _Meter({required this.level});

  final double level;

  @override
  Widget build(BuildContext context) => Row(children: [
        Text('Input', style: Qs.small),
        const SizedBox(width: 10),
        Expanded(
          child: Container(
            height: 10,
            decoration: BoxDecoration(color: Qs.field, borderRadius: BorderRadius.circular(5)),
            alignment: Alignment.centerLeft,
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: level),
              duration: QsMotion.d(60),
              builder: (context, v, _) => FractionallySizedBox(
                widthFactor: v,
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(5),
                    gradient: LinearGradient(colors: [Qs.green, Qs.green, Qs.yellow, Qs.red], stops: const [0, 0.65, 0.85, 1]),
                  ),
                ),
              ),
            ),
          ),
        ),
      ]);
}

class _TakeTile extends StatelessWidget {
  const _TakeTile({required this.take, required this.current, required this.onOpen});

  final Take take;
  final bool current;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final r = RecorderService.to;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: current ? Qs.purpleWash : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            child: Row(children: [
              Icon(Icons.graphic_eq, size: 18, color: current ? Qs.purple : Qs.muted),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(take.name, overflow: TextOverflow.ellipsis, style: Qs.body),
                  Text('${formatTime(Duration(milliseconds: take.durationMs), millis: false)}${take.bpm != null ? ' · ${take.bpm!.round()} BPM' : ''}', style: Qs.small),
                ]),
              ),
              PopupMenuButton<String>(
                icon: Icon(Icons.more_vert, size: 18, color: Qs.muted),
                onSelected: (v) async {
                  if (v == 'delete') {
                    await r.deleteTake(take);
                  } else if (v == 'rename') {
                    final t = TextEditingController(text: take.name);
                    final name = await showDialog<String>(
                      context: context,
                      builder: (c) => AlertDialog(
                        title: const Text('Rename take'),
                        content: TextField(controller: t, autofocus: true, onSubmitted: (v) => Navigator.pop(c, v)),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
                          FilledButton(onPressed: () => Navigator.pop(c, t.text), child: const Text('Save')),
                        ],
                      ),
                    );
                    if (name != null) r.rename(take, name);
                  }
                },
                itemBuilder: (c) => const [
                  PopupMenuItem(value: 'rename', child: Text('Rename')),
                  PopupMenuItem(value: 'delete', child: Text('Delete')),
                ],
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// The edit view: a detailed waveform; drag to select, tap to place the cursor.
/// Timing markers (from "Check my timing") are drawn on top: green on time, orange early, red late.
class _EditorWave extends StatefulWidget {
  const _EditorWave({
    required this.samples,
    required this.version,
    required this.viewStart,
    required this.viewEnd,
    required this.selA,
    required this.selB,
    required this.playhead,
    required this.markers,
    required this.markerOffsets,
    required this.onSelect,
    required this.onCursor,
  });

  final Float32List samples;
  final int version;
  final double viewStart;
  final double viewEnd;
  final int selA;
  final int selB;
  final int playhead;
  final List<int> markers;
  final List<double> markerOffsets;
  final void Function(int a, int b) onSelect;
  final ValueChanged<int> onCursor;

  @override
  State<_EditorWave> createState() => _EditorWaveState();
}

class _EditorWaveState extends State<_EditorWave> {
  static const block = 256;
  Float32List _mip = Float32List(0);
  int _mipVersion = -1;
  int? _dragFrom;

  void _ensureMip() {
    if (_mipVersion == widget.version && _mip.length == (widget.samples.length / block).ceil()) return;
    final s = widget.samples;
    final n = (s.length / block).ceil();
    final m = Float32List(n);
    for (var b = 0; b < n; b++) {
      var mx = 0.0;
      final end = min(s.length, (b + 1) * block);
      for (var i = b * block; i < end; i++) {
        final v = s[i].abs();
        if (v > mx) mx = v;
      }
      m[b] = mx;
    }
    _mip = m;
    _mipVersion = widget.version;
  }

  @override
  Widget build(BuildContext context) {
    _ensureMip();
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth;
      final total = widget.samples.length;
      int toSample(double dx) => ((widget.viewStart + (dx / w).clamp(0.0, 1.0) * (widget.viewEnd - widget.viewStart)) * total).round();
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (d) => widget.onCursor(toSample(d.localPosition.dx)),
        onHorizontalDragStart: (d) => _dragFrom = toSample(d.localPosition.dx),
        onHorizontalDragUpdate: (d) => widget.onSelect(_dragFrom ?? 0, toSample(d.localPosition.dx)),
        child: CustomPaint(
          size: Size(w, box.maxHeight),
          painter: _EditorPainter(
            mip: _mip,
            total: total,
            vs: widget.viewStart,
            ve: widget.viewEnd,
            selA: widget.selA,
            selB: widget.selB,
            playhead: widget.playhead,
            markers: widget.markers,
            offsets: widget.markerOffsets,
            version: widget.version,
          ),
        ),
      );
    });
  }
}

class _EditorPainter extends CustomPainter {
  _EditorPainter({required this.mip, required this.total, required this.vs, required this.ve, required this.selA, required this.selB, required this.playhead, required this.markers, required this.offsets, required this.version});

  final Float32List mip;
  final int total;
  final double vs, ve;
  final int selA, selB, playhead;
  final List<int> markers;
  final List<double> offsets;
  final int version;

  @override
  void paint(Canvas canvas, Size s) {
    canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & s, const Radius.circular(8)), Paint()..color = Qs.waveBg);
    if (total == 0 || mip.isEmpty) return;
    final a0 = vs * total, a1 = ve * total;
    double xOf(num sample) => (sample - a0) / (a1 - a0) * s.width;
    final mid = s.height / 2;
    canvas.drawLine(Offset(0, mid), Offset(s.width, mid), Paint()..color = Qs.line);

    // Selection
    if (selB - selA > 32) {
      canvas.drawRect(Rect.fromLTRB(xOf(selA), 0, xOf(selB), s.height), Paint()..color = Qs.purple.withValues(alpha: 0.22));
    }

    // Waveform: one column per pixel, from the min/max of the blocks under it.
    final paint = Paint()
      ..color = Qs.green
      ..strokeWidth = 1;
    final perPx = (a1 - a0) / s.width / _EditorWaveState.block;
    for (var x = 0; x < s.width; x++) {
      final b0 = ((a0 / _EditorWaveState.block) + x * perPx).floor();
      final b1 = max(b0 + 1, ((a0 / _EditorWaveState.block) + (x + 1) * perPx).floor());
      var m = 0.0;
      for (var b = b0; b < b1 && b < mip.length; b++) {
        if (b >= 0 && mip[b] > m) m = mip[b];
      }
      final h = max(0.5, m * (s.height / 2 - 4));
      canvas.drawLine(Offset(x.toDouble(), mid - h), Offset(x.toDouble(), mid + h), paint);
    }

    // Timing markers
    for (var i = 0; i < markers.length && i < offsets.length; i++) {
      final x = xOf(markers[i]);
      if (x < 0 || x > s.width) continue;
      final o = offsets[i];
      final c = o.abs() <= 20 ? Qs.green : (o < 0 ? Qs.orange : Qs.red);
      canvas.drawLine(Offset(x, 0), Offset(x, s.height), Paint()
        ..color = c.withValues(alpha: 0.8)
        ..strokeWidth = 1.5);
      canvas.drawCircle(Offset(x, 8), 4, Paint()..color = c);
    }

    // Playhead / cursor
    final px = xOf(playhead);
    if (px >= 0 && px <= s.width) {
      canvas.drawLine(Offset(px, 0), Offset(px, s.height), Paint()
        ..color = Qs.text
        ..strokeWidth = 1.5);
    }
  }

  @override
  bool shouldRepaint(_EditorPainter o) =>
      o.version != version || o.vs != vs || o.ve != ve || o.selA != selA || o.selB != selB || o.playhead != playhead || o.markers != markers || o.mip != mip;
}

/// Early/late spread of the hits.
class _HistogramPainter extends CustomPainter {
  _HistogramPainter(this.offsets);

  final List<double> offsets;

  @override
  void paint(Canvas canvas, Size s) {
    const bins = 21, range = 60.0; // ±60 ms
    final counts = List<int>.filled(bins, 0);
    for (final o in offsets) {
      final b = (((o.clamp(-range, range) + range) / (2 * range)) * (bins - 1)).round();
      counts[b]++;
    }
    final most = counts.fold<int>(1, max);
    final bw = s.width / bins;
    for (var i = 0; i < bins; i++) {
      final ms = -range + i * (2 * range) / (bins - 1);
      final c = ms.abs() <= 20 ? Qs.green : (ms < 0 ? Qs.orange : Qs.red);
      final h = counts[i] / most * (s.height - 4);
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(i * bw + 1, s.height - h, bw - 2, h), const Radius.circular(2)), Paint()..color = c);
    }
    canvas.drawLine(Offset(s.width / 2, 0), Offset(s.width / 2, s.height), Paint()..color = Qs.muted);
  }

  @override
  bool shouldRepaint(_HistogramPainter o) => o.offsets != offsets;
}
