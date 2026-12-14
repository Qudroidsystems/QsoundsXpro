import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:get/get.dart';
import 'package:path_provider/path_provider.dart';

import '../data/local_db.dart';
import '../services/crash_log.dart';
import '../services/library_service.dart';
import 'audio_edit.dart';
import 'drum_voice.dart';
import 'recorder.dart';
import 'wav.dart';

/// One step of the new arrangement: which slice plays in this slot, and how.
class BreakStep {
  BreakStep(this.slice, {this.reversed = false, this.stutter = 1, this.muted = false});

  /// Index into [BeatBreaker.slices].
  int slice;
  bool reversed;

  /// 1 = plays once; 2, 3, 4 = the start of the slice repeated that many times in the slot.
  int stutter;
  bool muted;

  BreakStep copy() => BreakStep(slice, reversed: reversed, stutter: stutter, muted: muted);
}

/// Beat Breaker: cut audio into slices, rearrange them, and play them as a kit.
///
/// Slices come from the hits (onsets) or an even grid. The arrangement keeps the timing of the
/// original — each slot is as long as the slice that was there — so a rearranged break still
/// grooves. Slices can be reversed, stuttered or muted, played from pads, saved as a new take, or
/// put on the kit's pieces to play from the sequencer and an e-drum kit.
class BeatBreaker extends GetxService {
  static BeatBreaker get to => Get.find();

  static const rate = RecorderService.rate;
  final SoLoud _sl = SoLoud.instance;

  Float32List source = Float32List(0);
  final RxString sourceName = ''.obs;
  final RxnDouble bpm = RxnDouble();

  /// [start, end) sample ranges.
  final List<(int, int)> slices = [];
  final List<BreakStep> steps = [];

  /// 'hits' or 'grid'.
  final RxString mode = 'hits'.obs;
  final RxInt gridCount = 16.obs;
  final RxDouble sensitivity = 0.5.obs;

  final RxInt version = 0.obs;
  final RxInt selectedStep = (-1).obs;
  final RxBool playing = false.obs;
  final RxBool busy = false.obs;

  /// The step being heard while the arrangement plays.
  final RxInt playStep = (-1).obs;

  AudioSource? _loopSrc;
  SoundHandle? _loopHandle;
  final Map<int, AudioSource> _sliceSrc = {};
  Timer? _ticker;
  List<int> _slotStarts = const [];

  final List<List<BreakStep>> _undo = [];

  Future<BeatBreaker> start() async => this;

  bool get hasSource => source.isNotEmpty;

  // ------------------------------------------------------------------ sources

  Future<void> load(Float32List audio, String name, {double? bpm}) async {
    await stop();
    source = audio;
    sourceName.value = name;
    this.bpm.value = bpm;
    await reslice();
  }

  /// A song's stem (the drums, usually), the A–B loop of it if one is set.
  Future<void> loadFile(String path, String name, {double? start, double? end, double? bpm}) async {
    busy.value = true;
    try {
      final player = SoLoud.instance;
      final src = await player.loadFile(path, mode: LoadMode.disk);
      final len = player.getLength(src);
      await player.disposeSource(src);
      final total = (len.inMicroseconds * rate / 1e6).round();
      final raw = await player.readSamplesFromFile(path, total);
      var audio = Float32List.fromList(raw);
      if (start != null && end != null && end > start) {
        final a = (start * audio.length).floor(), b = (end * audio.length).ceil();
        audio = AudioEdit.slice(audio, a, b);
      }
      await load(audio, name, bpm: bpm);
    } finally {
      busy.value = false;
    }
  }

  // ------------------------------------------------------------------ slicing

  Future<void> reslice() async {
    await _disposeSlices();
    slices.clear();
    steps.clear();
    _undo.clear();
    if (source.isEmpty) {
      version.value++;
      return;
    }
    List<int> cuts;
    if (mode.value == 'grid') {
      final n = gridCount.value;
      cuts = [for (var i = 0; i < n; i++) (source.length * i / n).round()];
    } else {
      cuts = AudioEdit.onsets(source, rate, sensitivity: sensitivity.value);
      // Keep the cut just before the attack, and include the very start.
      cuts = [for (final c in cuts) max(0, c - (rate * 0.003).round())];
      if (cuts.isEmpty || cuts.first > rate * 0.02) cuts.insert(0, 0);
      if (cuts.length > 64) {
        // Too many for a useful grid: keep the strongest-spaced 64.
        final step = cuts.length / 64;
        cuts = [for (var i = 0; i < 64; i++) cuts[(i * step).floor()]];
      }
    }
    for (var i = 0; i < cuts.length; i++) {
      final a = cuts[i];
      final b = i + 1 < cuts.length ? cuts[i + 1] : source.length;
      if (b - a > 32) slices.add((a, b));
    }
    for (var i = 0; i < slices.length; i++) {
      steps.add(BreakStep(i));
    }
    selectedStep.value = -1;
    version.value++;
    if (playing.value) await play();
  }

  void setMode(String m) {
    mode.value = m;
    unawaited(reslice());
  }

  void setGridCount(int n) {
    gridCount.value = n;
    if (mode.value == 'grid') unawaited(reslice());
  }

  /// Kind of each slice (kick, snare, hihat), from where its energy sits.
  String kindOf(int slice) => AudioEdit.hitKind(source, slices[slice].$1, rate);

  // ------------------------------------------------------------------ arranging

  void _remember() {
    _undo.add([for (final s in steps) s.copy()]);
    if (_undo.length > 50) _undo.removeAt(0);
  }

  bool get canUndo => _undo.isNotEmpty;

  void undo() {
    if (_undo.isEmpty) return;
    steps
      ..clear()
      ..addAll(_undo.removeLast());
    _changed();
  }

  void _changed() {
    version.value++;
    if (playing.value) unawaited(play());
  }

  /// Puts [slice] in the selected slot (tapping a pad while a slot is selected).
  void assign(int step, int slice) {
    if (step < 0 || step >= steps.length) return;
    _remember();
    steps[step].slice = slice;
    steps[step].muted = false;
    _changed();
  }

  void move(int from, int to) {
    if (from == to || from < 0 || to < 0 || from >= steps.length || to >= steps.length) return;
    _remember();
    final a = steps[from].copy(), b = steps[to].copy();
    steps[from] = b;
    steps[to] = a;
    selectedStep.value = to;
    _changed();
  }

  void toggleReverse(int step) {
    _remember();
    steps[step].reversed = !steps[step].reversed;
    _changed();
  }

  void cycleStutter(int step) {
    _remember();
    final s = steps[step];
    s.stutter = s.stutter >= 4 ? 1 : s.stutter + 1;
    _changed();
  }

  void toggleMute(int step) {
    _remember();
    steps[step].muted = !steps[step].muted;
    _changed();
  }

  /// Mixes the order up. [amount] 0–1: how many slots get a different slice.
  void shuffle({double amount = 0.5, int? seed}) {
    if (slices.length < 2) return;
    _remember();
    final r = Random(seed);
    for (var i = 0; i < steps.length; i++) {
      // The downbeat stays, so it still sounds like the same groove.
      if (i == 0) continue;
      if (r.nextDouble() < amount) steps[i].slice = r.nextInt(slices.length);
    }
    _changed();
  }

  void reverseOrder() {
    _remember();
    final order = [for (final s in steps) s.slice].reversed.toList();
    for (var i = 0; i < steps.length; i++) {
      steps[i].slice = order[i];
    }
    _changed();
  }

  void resetOrder() {
    _remember();
    for (var i = 0; i < steps.length; i++) {
      steps[i] = BreakStep(i);
    }
    _changed();
  }

  // ------------------------------------------------------------------ rendering and playing

  /// The arrangement as audio, slot by slot, with tiny fades at every cut.
  Float32List render() {
    if (slices.isEmpty) return Float32List(0);
    final out = Float32List(source.length);
    final fade = (rate * 0.003).round();
    final starts = <int>[];
    var pos = 0;
    for (var i = 0; i < steps.length && i < slices.length; i++) {
      final slotLen = slices[i].$2 - slices[i].$1; // the slot keeps the original timing
      starts.add(pos);
      final st = steps[i];
      if (!st.muted) {
        final (a, b) = slices[st.slice];
        final len = b - a;
        final piece = st.stutter <= 1 ? slotLen : (slotLen / st.stutter).ceil();
        for (var rep = 0; rep < st.stutter; rep++) {
          final base = pos + rep * piece;
          final n = min(min(piece, len), slotLen - rep * piece);
          for (var k = 0; k < n && base + k < out.length; k++) {
            final idx = st.reversed ? b - 1 - k : a + k;
            var x = source[idx];
            if (k < fade) x *= k / fade;
            if (k > n - fade) x *= max(0, n - k) / fade;
            out[base + k] = x;
          }
        }
      }
      pos += slotLen;
    }
    _slotStarts = starts;
    return out;
  }

  Future<void> play() async {
    final audio = render();
    if (audio.isEmpty) return;
    final old = _loopSrc, oldH = _loopHandle;
    final src = await _sl.loadMem('breaker_${DateTime.now().microsecondsSinceEpoch}.wav', Wav.encode(audio, rate));
    Duration at = Duration.zero;
    if (oldH != null && _sl.getIsValidVoiceHandle(oldH)) at = _sl.getPosition(oldH);
    final h = await _sl.play(src, looping: true, paused: true);
    _sl.seek(h, at);
    _sl.setPause(h, false);
    if (oldH != null) {
      try {
        await _sl.stop(oldH);
      } catch (_) {}
    }
    if (old != null) {
      try {
        await _sl.disposeSource(old);
      } catch (_) {}
    }
    _loopSrc = src;
    _loopHandle = h;
    playing.value = true;
    _ticker ??= Timer.periodic(const Duration(milliseconds: 20), (_) {
      final hh = _loopHandle;
      if (hh == null || !_sl.getIsValidVoiceHandle(hh)) return;
      final s = (_sl.getPosition(hh).inMicroseconds * rate / 1e6).round();
      var i = _slotStarts.length - 1;
      while (i > 0 && _slotStarts[i] > s) {
        i--;
      }
      playStep.value = i;
    });
  }

  Future<void> stop() async {
    _ticker?.cancel();
    _ticker = null;
    playStep.value = -1;
    final h = _loopHandle, src = _loopSrc;
    _loopHandle = null;
    _loopSrc = null;
    playing.value = false;
    if (h != null) {
      try {
        await _sl.stop(h);
      } catch (_) {}
    }
    if (src != null) {
      try {
        await _sl.disposeSource(src);
      } catch (_) {}
    }
  }

  Future<void> togglePlay() => playing.value ? stop() : play();

  Float32List sliceAudio(int i) => AudioEdit.slice(source, slices[i].$1, slices[i].$2);

  /// Plays one slice (a pad).
  Future<void> audition(int i, [double volume = 1]) async {
    if (i < 0 || i >= slices.length) return;
    try {
      var src = _sliceSrc[i];
      if (src == null) {
        src = await _sl.loadMem('slice_${i}_${DateTime.now().microsecondsSinceEpoch}.wav', Wav.encode(sliceAudio(i), rate));
        _sliceSrc[i] = src;
      }
      await _sl.play(src, volume: volume);
    } catch (e) {
      CrashLog.note('Slice not played: $e');
    }
  }

  Future<void> _disposeSlices() async {
    for (final s in _sliceSrc.values) {
      try {
        await _sl.disposeSource(s);
      } catch (_) {}
    }
    _sliceSrc.clear();
  }

  // ------------------------------------------------------------------ keeping the result

  Future<Take> saveAsTake() => RecorderService.to.addTake(render(), '${sourceName.value} · broken', bpm: bpm.value);

  /// Puts slices on kit pieces: [map] kit piece → slice. The slices are saved into the sample
  /// library (pack "Beat Breaker") and the kit is rebuilt, so the sequencer and an e-kit play them.
  Future<int> makeKit(Map<DrumVoice, int> map) async {
    if (map.isEmpty) return 0;
    busy.value = true;
    try {
      final tmp = await getTemporaryDirectory();
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final base = sourceName.value.replaceAll(RegExp(r'[^A-Za-z0-9 _-]'), '').trim();
      final paths = <DrumVoice, String>{};
      for (final e in map.entries) {
        final name = '${base.isEmpty ? 'Break' : base} ${e.key.short} $stamp.wav';
        final f = File('${tmp.path}${Platform.pathSeparator}$name');
        await f.writeAsBytes(Wav.encode(sliceAudio(e.value), rate, channels: 1));
        paths[e.key] = f.path;
      }
      final lib = LibraryService.to;
      await lib.importFiles(paths.values.toList(), pack: 'Beat Breaker');
      final all = await LocalDb.instance.samples(pack: 'Beat Breaker', query: '$stamp');
      var n = 0;
      for (final e in paths.entries) {
        final file = e.value.split(RegExp(r'[\\/]')).last;
        final s = all.where((x) => x.path.endsWith(file)).firstOrNull;
        if (s != null) {
          await lib.assign(e.key, s);
          n++;
        }
      }
      return n;
    } finally {
      busy.value = false;
    }
  }

  /// A kit suggestion: the first kick-, snare- and hi-hat-like slices, then the rest on toms and
  /// cymbals.
  Map<DrumVoice, int> suggestKit() {
    final out = <DrumVoice, int>{};
    final used = <int>{};
    for (final (kind, voice) in const [('kick', DrumVoice.kick), ('snare', DrumVoice.snare), ('hihat', DrumVoice.hatClosed)]) {
      for (var i = 0; i < slices.length; i++) {
        if (!used.contains(i) && kindOf(i) == kind) {
          out[voice] = i;
          used.add(i);
          break;
        }
      }
    }
    final rest = [DrumVoice.tomHigh, DrumVoice.tomMid, DrumVoice.tomFloor, DrumVoice.crash, DrumVoice.ride, DrumVoice.clap];
    var r = 0;
    for (var i = 0; i < slices.length && r < rest.length; i++) {
      if (used.add(i)) out[rest[r++]] = i;
    }
    return out;
  }

  @override
  void onClose() {
    unawaited(stop());
    unawaited(_disposeSlices());
    super.onClose();
  }
}
