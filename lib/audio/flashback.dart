import 'dart:async';
import 'dart:typed_data';

import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import 'package:record/record.dart';

import '../controllers/player.dart';
import '../controllers/sequencer.dart';
import '../services/crash_log.dart';
import 'audio_edit.dart';
import 'drum_pads.dart';
import 'recorder.dart';

/// What Flashback saved.
class FlashbackResult {
  const FlashbackResult({this.audio, this.played, this.patternSlot});

  /// The microphone take, if Flashback was listening.
  final Take? audio;

  /// The take rendered from what was played on the kit/pads.
  final Take? played;

  /// The bank slot the played hits were put in as a pattern.
  final int? patternSlot;

  bool get isEmpty => audio == null && played == null;
}

/// Flashback Capture: "that fill was perfect — keep it", after the fact.
///
/// * Everything played on an electronic kit, pads or the on-screen pads is always kept (it costs
///   nothing): the last performance becomes a take and a pattern.
/// * With "Listen with the microphone" on, the last [seconds] of the microphone are kept in memory
///   too (never written anywhere until you press Flashback), and become a take.
class Flashback extends GetxService {
  static Flashback get to => Get.find();

  static const rate = RecorderService.rate;

  final _box = GetStorage();
  final AudioRecorder _mic = AudioRecorder();
  StreamSubscription<Uint8List>? _stream;
  Worker? _recWatch;

  /// Listening with the microphone (the user's choice).
  final RxBool listening = false.obs;

  /// The microphone is actually being kept right now (off while the recorder records).
  final RxBool active = false.obs;

  /// How much is kept, in seconds.
  final RxInt seconds = 60.obs;

  /// Bumped after each capture (the UI flashes).
  final RxInt captures = 0.obs;

  // Ring buffer of 16-bit samples.
  Int16List _ring = Int16List(0);
  int _write = 0;
  int _filled = 0;

  Future<Flashback> start() async {
    seconds.value = _box.read<int>('flashback_seconds') ?? 60;
    _alloc();
    _recWatch = ever<bool>(RecorderService.to.recording, (rec) => rec ? _pause() : _resume());
    if (_box.read<bool>('flashback_mic') ?? false) {
      // Only if the microphone was already allowed: never ask at start-up.
      try {
        await setListening(true);
      } catch (_) {}
    }
    return this;
  }

  void _alloc() {
    _ring = Int16List(seconds.value * rate);
    _write = 0;
    _filled = 0;
  }

  Future<void> setSeconds(int s) async {
    seconds.value = s.clamp(15, 300);
    await _box.write('flashback_seconds', seconds.value);
    _alloc();
  }

  Future<void> setListening(bool on) async {
    if (on && !await _mic.hasPermission()) {
      throw 'Microphone access is needed for Flashback. Allow it in the system settings.';
    }
    listening.value = on;
    await _box.write('flashback_mic', on);
    on ? await _resume() : await _pause();
  }

  Future<void> _resume() async {
    if (!listening.value || active.value || RecorderService.to.recording.value) return;
    try {
      final s = await _mic.startStream(const RecordConfig(encoder: AudioEncoder.pcm16bits, sampleRate: rate, numChannels: 1));
      _stream = s.listen(_onBytes);
      active.value = true;
    } catch (e, st) {
      CrashLog.error(e, st, where: 'flashback mic');
      active.value = false;
    }
  }

  Future<void> _pause() async {
    await _stream?.cancel();
    _stream = null;
    if (active.value) {
      try {
        await _mic.stop();
      } catch (_) {}
    }
    active.value = false;
  }

  void _onBytes(Uint8List b) {
    final bd = ByteData.sublistView(b);
    final n = b.length ~/ 2;
    final cap = _ring.length;
    if (cap == 0) return;
    for (var i = 0; i < n; i++) {
      _ring[_write] = bd.getInt16(i * 2, Endian.little);
      _write = (_write + 1) % cap;
    }
    _filled = (_filled + n).clamp(0, cap);
  }

  /// The kept microphone audio, oldest first, with silence trimmed off both ends.
  Float32List _micAudio() {
    final cap = _ring.length;
    if (_filled == 0 || cap == 0) return Float32List(0);
    final out = Float32List(_filled);
    final start = (_write - _filled + cap) % cap;
    for (var i = 0; i < _filled; i++) {
      out[i] = _ring[(start + i) % cap] / 32768;
    }
    final (a, b) = AudioEdit.soundBounds(out, rate, thresholdDb: -42);
    if (b - a < rate ~/ 4) return Float32List(0); // nothing but quiet
    final from = (a - rate ~/ 10).clamp(0, out.length), to = (b + rate ~/ 2).clamp(0, out.length);
    return Float32List.fromList(out.sublist(from, to));
  }

  /// Saves what was just played: the microphone (if listening) and the kit/pads performance.
  Future<FlashbackResult> capture() async {
    final now = DateTime.now();
    final stamp = '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    Take? audioTake, playedTake;
    int? slot;

    final hits = DrumPads.to.lastPerformance();
    if (hits.length >= 2) {
      final kit = Player.to.kit.value;
      final audio = DrumPads.render(hits, kit);
      playedTake = await RecorderService.to.addTake(audio, 'Flashback played $stamp', open: false);
      // And as a pattern, in the first empty bank slot (or the last one).
      final seq = Sequencer.to;
      final p = DrumPads.toPattern(hits, name: 'Flashback $stamp');
      final empty = [for (var i = 0; i < Sequencer.bankSize; i++) if (seq.bank[i] == null && i != seq.slot.value) i];
      slot = empty.isNotEmpty ? empty.first : Sequencer.bankSize - 1;
      seq.bank[slot] = p.toJson();
      seq.saveBank();
    }

    final mic = active.value ? _micAudio() : Float32List(0);
    if (mic.isNotEmpty) {
      audioTake = await RecorderService.to.addTake(mic, 'Flashback $stamp', open: true);
      _filled = 0; // the same moment is not captured twice
    } else if (playedTake != null) {
      await RecorderService.to.open(playedTake);
    }
    captures.value++;
    return FlashbackResult(audio: audioTake, played: playedTake, patternSlot: slot);
  }

  @override
  void onClose() {
    _recWatch?.dispose();
    _stream?.cancel();
    _mic.dispose();
    super.onClose();
  }
}
