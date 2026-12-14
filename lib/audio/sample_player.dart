import 'dart:async';

import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:get/get.dart';

import '../data/sample.dart';
import '../services/crash_log.dart';

/// Previews samples from the library: one at a time, from the crop start to the crop end.
class SamplePlayer extends GetxService {
  static SamplePlayer get to => Get.find();

  final SoLoud _sl = SoLoud.instance;

  final Rxn<Sample> current = Rxn<Sample>();
  final RxBool playing = false.obs;
  final Rx<Duration> position = Duration.zero.obs;
  final Rx<Duration> length = Duration.zero.obs;

  /// Plays a sample as soon as it is selected.
  final RxBool autoPreview = true.obs;
  final RxBool loop = false.obs;

  AudioSource? _src;
  String? _srcPath;
  SoundHandle? _handle;
  Timer? _ticker;

  Future<SamplePlayer> start() async => this;

  Future<void> play(Sample s) async {
    await stop();
    current.value = s;
    try {
      if (_srcPath != s.path) {
        if (_src != null) await _sl.disposeSource(_src!);
        _src = await _sl.loadFile(s.path);
        _srcPath = s.path;
      }
      length.value = _sl.getLength(_src!);
      final total = length.value;
      final from = Duration(microseconds: (total.inMicroseconds * s.cropStart).round());
      final to = Duration(microseconds: (total.inMicroseconds * s.cropEnd).round());
      final h = await _sl.play(_src!, paused: true, looping: loop.value, loopingStartAt: from);
      _sl.seek(h, from);
      _sl.setPause(h, false);
      _handle = h;
      playing.value = true;
      _ticker = Timer.periodic(const Duration(milliseconds: 15), (_) {
        if (!_sl.getIsValidVoiceHandle(h)) {
          _finish();
          return;
        }
        final pos = _sl.getPosition(h);
        position.value = pos;
        if (s.cropEnd < 0.999 && pos >= to) {
          if (loop.value) {
            _sl.seek(h, from);
          } else {
            stop();
          }
        }
      });
    } catch (e, st) {
      CrashLog.error(e, st, where: 'sample preview');
      playing.value = false;
    }
  }

  void _finish() {
    _ticker?.cancel();
    _handle = null;
    playing.value = false;
    position.value = Duration.zero;
  }

  Future<void> stop() async {
    _ticker?.cancel();
    final h = _handle;
    _handle = null;
    if (h != null) {
      try {
        await _sl.stop(h);
      } catch (_) {}
    }
    playing.value = false;
    position.value = Duration.zero;
  }

  Future<void> toggle() async {
    if (playing.value) {
      await stop();
    } else if (current.value != null) {
      await play(current.value!);
    }
  }

  @override
  void onClose() {
    stop();
    if (_src != null) _sl.disposeSource(_src!);
    super.onClose();
  }
}
