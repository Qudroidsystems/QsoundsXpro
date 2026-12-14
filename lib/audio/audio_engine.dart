import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:get/get.dart';

import '../services/crash_log.dart';
import 'renderer.dart';
import 'wav.dart';

/// Plays rendered loops on the device's audio output (SoLoud, a native C++ engine, through FFI).
///
/// How timing stays tight: the pattern is rendered to samples first (every hit on its exact
/// sample), then the native engine loops that buffer. Dart timers never trigger sounds, so the
/// groove cannot drift or jitter, even when the UI is busy. The UI only reads the position to
/// draw the playhead.
///
/// Changing the pattern or tempo while playing renders a new buffer and swaps it in at the same
/// point of the bar, with a very short cross-fade.
class AudioEngine extends GetxService {
  static AudioEngine get to => Get.find();

  final SoLoud _sl = SoLoud.instance;

  AudioSource? _source;
  SoundHandle? _handle;
  RenderedLoop? _loop;

  /// The step the playhead is on (null when stopped or during the count-in).
  final RxnInt step = RxnInt();

  /// Count-in beat being played (1, 2, 3…), or null.
  final RxnInt countInBeat = RxnInt();

  /// Loops completed since play started (for the tempo trainer and loop counter).
  final RxInt loopsDone = 0.obs;

  final RxBool playing = false.obs;

  /// Master output level 0–1 (everything the app plays).
  final RxDouble masterVolume = 0.9.obs;
  final RxBool ready = false.obs;
  final RxString error = ''.obs;

  /// Called after each completed loop (with the count so far).
  void Function(int loops)? onLoop;

  Timer? _ticker;
  int _lastLoopIndex = 0;
  int _swapId = 0;

  Future<AudioEngine> start() async {
    try {
      if (!_sl.isInitialized) await _sl.init();
      _sl.setGlobalVolume(masterVolume.value);
      ready.value = true;
    } catch (e, s) {
      error.value = 'The audio output could not be opened.';
      CrashLog.error(e, s, where: 'audio init');
    }
    return this;
  }

  RenderedLoop? get current => _loop;

  /// Plays [loop] from the top (count-in first), repeating the loop part until [stop].
  Future<void> play(RenderedLoop loop, {double volume = 1}) async {
    if (!ready.value) return;
    await stop();
    final src = await _load(loop);
    _source = src;
    _loop = loop;
    _handle = await _sl.play(src, volume: volume, looping: true, loopingStartAt: loop.loopStart);
    loopsDone.value = 0;
    _lastLoopIndex = 0;
    _lastPos = Duration.zero;
    playing.value = true;
    _startTicker();
  }

  /// Swaps in a new render of the same groove (edited pattern, new tempo) without stopping.
  /// The new loop picks up at the same point of the bar.
  Future<void> swap(RenderedLoop loop, {double volume = 1}) async {
    if (!playing.value || _handle == null || _loop == null) return play(loop, volume: volume);
    final id = ++_swapId;
    final old = _loop!;
    final oldHandle = _handle!;
    final oldSource = _source;

    // Where we are, as a share of the loop (the count-in is over once swapping is possible).
    final pos = _sl.getPosition(oldHandle);
    final s = pos.inMicroseconds * old.sampleRate / 1e6;
    final inCountIn = s < old.countInSamples;
    final phase = inCountIn ? 0.0 : ((s - old.countInSamples) % old.loopSamples) / old.loopSamples;

    final src = await _load(loop);
    if (id != _swapId) {
      await _sl.disposeSource(src); // a newer swap came in while this one was loading
      return;
    }
    final startAt = inCountIn ? pos : loop.loopStart + Duration(microseconds: (loop.loopLength.inMicroseconds * phase).round());
    final h = await _sl.play(src, volume: 0, looping: true, loopingStartAt: loop.loopStart, paused: true);
    _sl.seek(h, startAt);
    _sl.setPause(h, false);
    _sl.fadeVolume(h, volume, const Duration(milliseconds: 12));
    _sl.fadeVolume(oldHandle, 0, const Duration(milliseconds: 12));
    _sl.scheduleStop(oldHandle, const Duration(milliseconds: 20));

    _handle = h;
    _source = src;
    _loop = loop;
    _lastLoopIndex = _loopIndex(startAt);
    _lastPos = startAt;
    if (oldSource != null) {
      Future.delayed(const Duration(milliseconds: 200), () => _sl.disposeSource(oldSource));
    }
  }

  Future<void> stop() async {
    _ticker?.cancel();
    _ticker = null;
    final h = _handle, src = _source;
    _handle = null;
    _source = null;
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
    playing.value = false;
    step.value = null;
    countInBeat.value = null;
  }

  /// Where the playhead is, in steps with the fraction (2.5 = halfway through the third step),
  /// or null when stopped or still in the count-in. Read live from the native engine.
  double? stepPosition() {
    final h = _handle, l = _loop;
    if (h == null || l == null || !_sl.getIsValidVoiceHandle(h)) return null;
    final s = _sl.getPosition(h).inMicroseconds * l.sampleRate / 1e6 - l.countInSamples;
    if (s < 0) return null;
    return (s % l.loopSamples) / l.samplesPerStep;
  }

  /// How long until the playhead reaches the next multiple of [steps] (the next bar, for
  /// Live Loops launching on the bar). Null when nothing is playing.
  Duration? timeToNext(int steps) {
    final l = _loop;
    final at = stepPosition();
    if (l == null || at == null || steps <= 0) return null;
    final total = l.totalSteps;
    var next = ((at / steps).floor() + 1) * steps;
    if (next > total) next = total;
    final stepUs = l.samplesPerStep * 1e6 / l.sampleRate;
    return Duration(microseconds: ((next - at) * stepUs).round());
  }

  void setMasterVolume(double v) {
    masterVolume.value = v.clamp(0.0, 1.0);
    if (ready.value) _sl.setGlobalVolume(masterVolume.value);
  }

  void setVolume(double v) {
    final h = _handle;
    if (h != null) _sl.setVolume(h, v.clamp(0.0, 1.0));
  }

  Future<AudioSource> _load(RenderedLoop loop) {
    final wav = Wav.encode(loop.samples, loop.sampleRate);
    // A unique name each time: SoLoud caches sources by path.
    return _sl.loadMem('qsounds_${DateTime.now().microsecondsSinceEpoch}.wav', wav);
  }

  int _loopIndex(Duration pos) {
    final l = _loop;
    if (l == null) return 0;
    final s = pos.inMicroseconds * l.sampleRate / 1e6;
    if (s < l.countInSamples) return 0;
    return ((s - l.countInSamples) / l.loopSamples).floor();
  }

  /// ~60 times a second: playhead and loop counting. Only reads the position; never makes sound.
  void _startTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(milliseconds: 16), (_) {
      final h = _handle, l = _loop;
      if (h == null || l == null) return;
      if (!_sl.getIsValidVoiceHandle(h)) return;
      final pos = _sl.getPosition(h);
      step.value = l.stepAt(pos);
      countInBeat.value = l.countInBeatAt(pos);
      // A looping voice's position goes back to the loop start on each repeat: count the wraps.
      final s = pos.inMicroseconds * l.sampleRate / 1e6;
      final inLoop = s - l.countInSamples;
      final idx = inLoop < 0 ? 0 : (inLoop / l.loopSamples).floor();
      // SoLoud may report the position inside the buffer (it jumps back on each repeat) or keep
      // counting up: either way one repeat is counted once.
      if (idx > _lastLoopIndex || _wrappedBack(pos)) {
        _lastLoopIndex = idx;
        loopsDone.value++;
        try {
          onLoop?.call(loopsDone.value);
        } catch (e, st) {
          if (kDebugMode) rethrow;
          CrashLog.error(e, st, where: 'onLoop');
        }
      }
      _lastPos = pos;
    });
  }

  Duration _lastPos = Duration.zero;

  /// A repeat shows up as the position jumping back to the loop start.
  bool _wrappedBack(Duration pos) => pos < _lastPos - const Duration(milliseconds: 50);

  @override
  void onClose() {
    stop();
    super.onClose();
  }
}
