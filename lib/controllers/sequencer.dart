import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:async';
import 'dart:typed_data';

import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import 'package:path_provider/path_provider.dart';

import '../audio/audio_engine.dart';
import '../audio/drum_voice.dart';
import '../audio/pattern.dart';
import '../audio/renderer.dart';
import '../audio/wav.dart';
import '../data/local_db.dart';
import '../services/file_chooser.dart';
import '../services/midi_input.dart';
import '../services/sync_service.dart';
import 'player.dart';

/// What the bars in the step grid show and edit.
enum SeqMode {
  velocity('Velocity'),
  repeat('Repeat'),
  chance('Chance'),
  pitch('Pitch');

  const SeqMode(this.label);
  final String label;
}

/// The step sequencer: the open pattern, the 12-slot pattern bank, edit modes, speed, slop,
/// randomizing, undo/redo, saving and export.
class Sequencer extends GetxService {
  static Sequencer get to => Get.find();

  static const bankSize = 12;
  static const speeds = [0.5, 1.0, 2.0];

  final _box = GetStorage();

  final Rx<DrumPattern> pattern = DrumPattern(name: 'My first groove').obs;

  /// Bumped on every edit so the grid redraws (the pattern is changed in place).
  final RxInt version = 0.obs;
  final RxBool dirty = false.obs;
  final RxBool click = false.obs;
  final Rx<SeqMode> mode = SeqMode.velocity.obs;

  /// The track shown in the tabs and the step bar at the bottom.
  final Rx<DrumVoice> selected = DrumVoice.kick.obs;

  /// Slop: 0–1 of human timing and velocity variation.
  final RxDouble slop = 0.0.obs;

  /// Playback speed against the pattern's tempo: ½, ×1, ×2.
  final RxDouble speed = 1.0.obs;

  /// Pattern bank: 12 slots, each a pattern (JSON) or empty. The current slot is the open pattern.
  final RxInt slot = 0.obs;
  final RxList<Map<String, dynamic>?> bank = RxList<Map<String, dynamic>?>.filled(bankSize, null);

  /// Rows switched off (M) and soloed (S), for listening (not saved).
  final RxSet<DrumVoice> muted = <DrumVoice>{}.obs;
  final RxSet<DrumVoice> soloed = <DrumVoice>{}.obs;

  final List<Map<String, dynamic>> _undo = [];
  final List<Map<String, dynamic>> _redo = [];

  Player get _player => Player.to;
  bool get playingThis => _player.kind.value == PlayKind.pattern && _player.isPlaying && _player.playingItem.value == pattern.value.id;

  Future<Sequencer> start() async {
    final saved = _box.read<List>('seq_bank');
    if (saved != null) {
      for (var i = 0; i < min(bankSize, saved.length); i++) {
        final j = saved[i];
        bank[i] = j is Map ? Map<String, dynamic>.from(j) : null;
      }
    }
    slot.value = (_box.read<int>('seq_slot') ?? 0).clamp(0, bankSize - 1);
    final cur = bank[slot.value];
    if (cur != null) {
      try {
        pattern.value = DrumPattern.fromJson(cur);
      } catch (_) {}
    } else {
      pattern.value = _starter();
    }
    _ensureSelected();
    return this;
  }

  DrumPattern _starter() => DrumPattern(name: 'Pattern 1', bpm: 100, tracks: {
        DrumVoice.kick: {0: Velocity.accent, 8: Velocity.normal},
        DrumVoice.snare: {4: Velocity.accent, 12: Velocity.accent},
        DrumVoice.hatClosed: {for (var s = 0; s < 16; s += 2) s: s % 4 == 0 ? Velocity.normal : 70},
      });

  // ------------------------------------------------------------------ open / bank

  void open(DrumPattern p) {
    pattern.value = p;
    _undo.clear();
    _redo.clear();
    dirty.value = false;
    _ensureSelected();
    _changed(edit: false);
    _storeSlot();
  }

  void newPattern() => open(DrumPattern(name: 'Pattern ${slot.value + 1}', bpm: pattern.value.bpm));

  /// Switches bank slot; the open pattern is kept in its slot.
  void selectSlot(int i) {
    if (i == slot.value) return;
    _storeSlot();
    slot.value = i;
    _box.write('seq_slot', i);
    final j = bank[i];
    final p = j != null
        ? DrumPattern.fromJson(j)
        : DrumPattern(
            name: 'Pattern ${i + 1}',
            bpm: pattern.value.bpm,
            beatsPerBar: pattern.value.beatsPerBar,
            beatUnit: pattern.value.beatUnit,
            stepsPerBeat: pattern.value.stepsPerBeat,
            bars: pattern.value.bars,
            tracks: {for (final v in pattern.value.tracks.keys) v: <int, int>{}},
          );
    pattern.value = p;
    _undo.clear();
    _redo.clear();
    _ensureSelected();
    _changed(edit: false);
    _storeSlot();
  }

  /// Writes the bank to storage (after putting a pattern in another slot).
  void saveBank() {
    _box.write('seq_bank', bank.toList());
    version.value++;
  }

  void _storeSlot() {
    bank[slot.value] = pattern.value.toJson();
    _box.write('seq_bank', bank.toList());
  }

  void _ensureSelected() {
    final rows = rowsOf(pattern.value);
    if (rows.isNotEmpty && !rows.contains(selected.value)) selected.value = rows.first;
  }

  /// The rows of a pattern in kit order.
  static List<DrumVoice> rowsOf(DrumPattern p) => [for (final v in DrumVoice.values) if (p.tracks.containsKey(v)) v];

  // ------------------------------------------------------------------ edits

  void _remember() {
    _undo.add(pattern.value.toJson());
    if (_undo.length > 100) _undo.removeAt(0);
    _redo.clear();
  }

  void _changed({bool edit = true}) {
    if (edit) {
      dirty.value = true;
      _storeSlot();
    }
    version.value++;
    if (playingThis) _player.patternChanged(pattern: listenable(), click: click.value, humanize: slop.value);
  }

  /// A tap on a cell. Velocity mode: on/off. Other modes: cycles preset values on existing hits.
  void tap(DrumVoice v, int step) {
    final p = pattern.value;
    final hit = p.hit(v, step);
    _remember();
    switch (mode.value) {
      case SeqMode.velocity:
        p.setHit(v, step, hit == null ? Velocity.normal : null);
      case SeqMode.repeat:
        if (hit == null) return;
        final r = p.repeatAt(v, step);
        p.setParam(p.repeat, v, step, r >= 4 ? null : r + 1);
      case SeqMode.chance:
        if (hit == null) return;
        const cycle = [100, 75, 50, 25];
        final c = p.chanceAt(v, step);
        final next = cycle[(cycle.indexOf(cycle.firstWhere((x) => x <= c, orElse: () => 100)) + 1) % cycle.length];
        p.setParam(p.chance, v, step, next == 100 ? null : next);
      case SeqMode.pitch:
        if (hit == null) return;
        const cycle = [0, 5, 7, 12, -5, -12];
        final c = p.pitchAt(v, step);
        final i = cycle.indexOf(c);
        final next = cycle[(i < 0 ? 0 : i + 1) % cycle.length];
        p.setParam(p.pitch, v, step, next == 0 ? null : next);
    }
    selected.value = v;
    _changed();
  }

  /// Dragging a bar: [fraction] 0 (bottom) – 1 (top) of the cell. Velocity mode creates the hit.
  void setByFraction(DrumVoice v, int step, double fraction, {bool startOfDrag = false}) {
    final p = pattern.value;
    if (startOfDrag) _remember();
    final f = fraction.clamp(0.0, 1.0);
    switch (mode.value) {
      case SeqMode.velocity:
        p.setHit(v, step, f < 0.04 ? null : max(1, (f * 127).round()));
      case SeqMode.repeat:
        if (p.hit(v, step) == null) return;
        final r = 1 + (f * 3.999).floor();
        p.setParam(p.repeat, v, step, r <= 1 ? null : r);
      case SeqMode.chance:
        if (p.hit(v, step) == null) return;
        final c = max(1, (f * 100).round());
        p.setParam(p.chance, v, step, c >= 100 ? null : c);
      case SeqMode.pitch:
        if (p.hit(v, step) == null) return;
        final semis = ((f - 0.5) * 24).round().clamp(-12, 12);
        p.setParam(p.pitch, v, step, semis == 0 ? null : semis);
    }
    selected.value = v;
    _changed();
  }

  /// How full a cell's bar is (0–1) in the current mode, or null when the step is off.
  double? barOf(DrumVoice v, int step) {
    final p = pattern.value;
    final vel = p.hit(v, step);
    if (vel == null) return null;
    return switch (mode.value) {
      SeqMode.velocity => vel / 127,
      SeqMode.repeat => p.repeatAt(v, step) / 4,
      SeqMode.chance => p.chanceAt(v, step) / 100,
      SeqMode.pitch => 0.5 + p.pitchAt(v, step) / 24,
    };
  }

  void selectTrack(DrumVoice v) {
    selected.value = v;
    version.value++;
  }

  void addRow(DrumVoice v) {
    _remember();
    pattern.value.tracks.putIfAbsent(v, () => <int, int>{});
    selected.value = v;
    _changed();
  }

  void removeRow(DrumVoice v) {
    _remember();
    pattern.value.removeRow(v);
    muted.remove(v);
    soloed.remove(v);
    _ensureSelected();
    _changed();
  }

  void toggleMute(DrumVoice v) {
    if (!muted.remove(v)) muted.add(v);
    _changed(edit: false);
  }

  void toggleSolo(DrumVoice v) {
    if (!soloed.remove(v)) soloed.add(v);
    _changed(edit: false);
  }

  void setRowVolume(DrumVoice v, double level) {
    pattern.value.setVolume(v, level);
    _changed();
  }

  void clearRow(DrumVoice v) {
    _remember();
    for (final m in [pattern.value.tracks, pattern.value.chance, pattern.value.repeat, pattern.value.pitch]) {
      m[v]?.clear();
    }
    _changed();
  }

  void rename(String name) {
    if (name.trim().isEmpty) return;
    pattern.value.name = name.trim();
    _changed();
  }

  Future<void> setBpm(double bpm) async {
    pattern.value.bpm = bpm.clamp(30, 300).roundToDouble();
    dirty.value = true;
    _storeSlot();
    version.value++;
    if (playingThis) await _player.setBpm(pattern.value.bpm * speed.value);
  }

  void setMeter(Meter m) {
    _remember();
    pattern.value.reshape(beatsPerBar: m.beatsPerBar, beatUnit: m.beatUnit, stepsPerBeat: m.stepsPerBeat);
    _changed();
  }

  void setBars(int bars) {
    _remember();
    final p = pattern.value;
    final old = p.bars;
    p.reshape(bars: bars);
    // Growing: the new bars start as copies of the first, which is what drummers usually want.
    for (var b = old; b < bars; b++) {
      p.copyBar(0, b);
    }
    _changed();
  }

  void setSwing(double s) {
    pattern.value.swing = s;
    _changed();
  }

  Future<void> setSpeed(double s) async {
    speed.value = s;
    version.value++;
    if (playingThis) await _player.setBpm(pattern.value.bpm * s);
  }

  void setSlop(double s) {
    slop.value = s;
    if (playingThis) _player.patternChanged(pattern: listenable(), humanize: s);
  }

  void clearAll() {
    _remember();
    pattern.value.clear();
    _changed();
  }

  void copyBar(int from, int to) {
    _remember();
    pattern.value.copyBar(from, to);
    _changed();
  }

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  void undo() {
    if (_undo.isEmpty) return;
    _redo.add(pattern.value.toJson());
    pattern.value = DrumPattern.fromJson(_undo.removeLast());
    _changed();
  }

  void redo() {
    if (_redo.isEmpty) return;
    _undo.add(pattern.value.toJson());
    pattern.value = DrumPattern.fromJson(_redo.removeLast());
    _changed();
  }

  // ------------------------------------------------------------------ randomize

  final _rand = Random();

  /// A new random part for one row, shaped by what the kit piece usually plays.
  void randomizeRow(DrumVoice v, {bool remember = true}) {
    if (remember) _remember();
    final p = pattern.value;
    final spb = p.stepsPerBeat;
    final row = p.tracks.putIfAbsent(v, () => <int, int>{})..clear();
    for (final m in [p.chance, p.repeat, p.pitch]) {
      m[v]?.clear();
    }
    for (var s = 0; s < p.totalSteps; s++) {
      final inBeat = s % spb;
      final beat = (s % p.stepsPerBar) ~/ spb;
      final onBeat = inBeat == 0;
      final backbeat = onBeat && beat.isOdd;
      // Likelihood by role: kicks near the downbeats, snares on 2 and 4, hats keep time, the rest sparse.
      final chance = switch (v) {
        DrumVoice.kick => onBeat ? (beat == 0 ? 0.95 : 0.45) : 0.18,
        DrumVoice.snare || DrumVoice.clap || DrumVoice.sideStick => backbeat ? 0.92 : (onBeat ? 0.05 : 0.12),
        DrumVoice.hatClosed || DrumVoice.shaker || DrumVoice.ride => spb.isEven ? (inBeat.isEven ? 0.9 : 0.45) : 0.75,
        DrumVoice.hatOpen => !onBeat && inBeat == spb ~/ 2 ? 0.35 : 0.0,
        DrumVoice.crash => s == 0 ? 0.6 : 0.0,
        _ => onBeat ? 0.3 : 0.15,
      };
      if (_rand.nextDouble() >= chance) continue;
      final accent = onBeat && (v == DrumVoice.snare || v == DrumVoice.kick) ? Velocity.accent : null;
      final ghost = !onBeat && (v == DrumVoice.snare) ? Velocity.ghost : null;
      row[s] = accent ?? ghost ?? (60 + _rand.nextInt(60));
    }
    if (remember) _changed();
  }

  void randomizeAll() {
    _remember();
    for (final v in rowsOf(pattern.value)) {
      randomizeRow(v, remember: false);
    }
    _changed();
  }

  // ------------------------------------------------------------------ playback and saving

  Future<void> togglePlay() async {
    if (playingThis) {
      await _player.stop();
    } else {
      await _player.playPattern(listenable(), click: click.value, humanize: slop.value, itemId: pattern.value.id, itemName: pattern.value.name);
    }
  }

  /// The pattern as heard: speed applied, muted rows left out (or only soloed rows).
  DrumPattern listenable() {
    final p = pattern.value;
    final c = p.copy(id: p.id)..bpm = p.bpm * speed.value;
    for (final v in rowsOf(p)) {
      final out = soloed.isNotEmpty ? !soloed.contains(v) : muted.contains(v);
      if (out) c.removeRow(v);
    }
    return c;
  }

  Future<void> toggleClick() async {
    click.value = !click.value;
    if (playingThis) await _player.patternChanged(pattern: listenable(), click: click.value);
  }

  Future<void> save() async {
    await LocalDb.instance.savePattern(pattern.value);
    dirty.value = false;
    _storeSlot();
    SyncService.to.syncSoon();
  }

  Future<void> saveAsCopy(String name) async {
    final c = pattern.value.copy(name: name);
    await LocalDb.instance.savePattern(c);
    open(c);
    SyncService.to.syncSoon();
  }

  Future<void> delete(String id) async {
    await LocalDb.instance.deletePattern(id);
    if (pattern.value.id == id) newPattern();
    SyncService.to.syncSoon();
  }

  /// Renders the pattern (four times round, as heard) to a WAV file the user saves.
  /// Returns where it was saved, or null if cancelled.
  Future<String?> exportWav() async {
    final loop = PatternRenderer.render(listenable(), _player.kit.value, RenderOptions(humanize: slop.value));
    final four = Float32List(loop.loopSamples * 4);
    for (var i = 0; i < 4; i++) {
      four.setRange(i * loop.loopSamples, (i + 1) * loop.loopSamples, loop.samples);
    }
    final bytes = Wav.encode(four, loop.sampleRate);
    final name = '${pattern.value.name.replaceAll(RegExp(r'[^A-Za-z0-9 _-]'), '').trim()} ${pattern.value.bpm.round()} BPM.wav';
    try {
      return await FileChooser.save(name: name, bytes: bytes, prompt: 'Export WAV', mime: 'audio/wav');
    } catch (_) {
      if (!(Platform.isAndroid || Platform.isIOS)) rethrow;
      // No save window on this device: keep it in the app's documents.
      final dir = await getApplicationDocumentsDirectory();
      final f = File('${dir.path}/$name');
      await f.writeAsBytes(bytes);
      return f.path;
    }
  }

  /// The bank as JSON (for debugging / backups).
  String bankJson() => jsonEncode(bank.toList());

  // ------------------------------------------------------------------ live recording (e-kit, pads)

  /// Hits from an electronic kit, pads or the on-screen pads are written into the pattern while
  /// it plays (overdub), on the nearest step.
  final RxBool midiRec = false.obs;
  bool _recRemembered = false;
  Timer? _recSwap;

  Future<void> toggleMidiRec() async {
    midiRec.value = !midiRec.value;
    _recRemembered = false;
    if (midiRec.value && !playingThis) await togglePlay();
  }

  /// One hit played live. Lands on the nearest step of the pattern.
  void liveHit(DrumHit h) {
    if (!midiRec.value || !playingThis) return;
    final pos = AudioEngine.to.stepPosition();
    if (pos == null) return;
    final p = pattern.value;
    final n = p.totalSteps;
    if (n == 0) return;
    final step = pos.round() % n;
    if (!_recRemembered) {
      _remember(); // one undo for the whole recording pass
      _recRemembered = true;
    }
    final had = p.hit(h.voice, step) ?? 0;
    p.setHit(h.voice, step, max(had, h.velocity));
    dirty.value = true;
    _storeSlot();
    version.value++;
    // Heard from the next pass: swapping now would play the hit twice.
    _recSwap?.cancel();
    final wait = AudioEngine.to.timeToNext(n) ?? Duration.zero;
    _recSwap = Timer(wait > const Duration(milliseconds: 40) ? wait - const Duration(milliseconds: 30) : Duration.zero, () {
      if (playingThis) _player.patternChanged(pattern: listenable(), click: click.value, humanize: slop.value);
    });
  }

  // ------------------------------------------------------------------ drum roll edits

  /// Sets one hit's velocity (null removes it). For the drum roll's velocity lane and drags.
  void setVelocity(DrumVoice v, int step, int? velocity, {bool remember = true}) {
    if (remember) _remember();
    pattern.value.setHit(v, step, velocity);
    _changed();
  }

  /// Moves a hit to another step and/or kit piece (drum roll drag).
  void moveHit(DrumVoice v, int from, DrumVoice toVoice, int to) {
    final p = pattern.value;
    final vel = p.hit(v, from);
    if (vel == null || (v == toVoice && from == to) || to < 0 || to >= p.totalSteps) return;
    _remember();
    p.setHit(v, from, null);
    p.setHit(toVoice, to, vel);
    selected.value = toVoice;
    _changed();
  }

  /// A finer or coarser grid (2 = 8ths, 3 = triplets, 4 = 16ths, 6 = 16th triplets, 8 = 32nds).
  void setStepsPerBeat(int spb) {
    if (spb == pattern.value.stepsPerBeat) return;
    _remember();
    pattern.value.reshape(stepsPerBeat: spb);
    _changed();
  }
}
