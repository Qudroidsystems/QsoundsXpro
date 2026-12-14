import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:get/get.dart';

import '../controllers/player.dart';
import '../controllers/sequencer.dart';
import '../services/crash_log.dart';
import '../services/midi_input.dart';
import 'drum_voice.dart';
import 'pattern.dart';
import 'synth_kit.dart';
import 'wav.dart';

/// A hit kept for recording and Flashback: when (seconds from [DrumPads.epoch]), what, how hard.
class PerfHit {
  const PerfHit(this.t, this.voice, this.velocity);

  final double t;
  final DrumVoice voice;
  final int velocity;
}

/// Plays the kit live: every hit from an e-drum kit, pads, the on-screen pads or the computer
/// keyboard sounds at once, with the same kit the sequencer uses (your samples included).
///
/// It also keeps the last few minutes of hits, so a performance can be saved after the fact
/// (Flashback), recorded as a take, or turned into a pattern.
class DrumPads extends GetxService {
  static DrumPads get to => Get.find();

  final SoLoud _sl = SoLoud.instance;
  final Map<DrumVoice, AudioSource> _sources = {};
  StreamSubscription<DrumHit>? _sub;
  Worker? _kitWatch;

  /// Hits of the last [keepSeconds], oldest first.
  final List<PerfHit> history = [];
  static const keepSeconds = 300;

  /// Time zero for [PerfHit.t].
  final DateTime epoch = DateTime.now();

  /// Level per kit piece for the pad lights (bumped on each hit).
  final RxMap<DrumVoice, int> flash = <DrumVoice, int>{}.obs;

  /// Hits since the app opened (an activity counter for the UI).
  final RxInt count = 0.obs;

  /// Called for every hit (the sequencer records with it).
  final List<void Function(DrumHit hit)> listeners = [];

  Future<DrumPads> start() async {
    await _loadKit(Player.to.kit.value);
    _kitWatch = ever<DrumKit>(Player.to.kit, _loadKit);
    _sub = MidiInput.to.hits.listen(_onHit);
    listeners.add(Sequencer.to.liveHit); // records into the pattern when armed
    return this;
  }

  Future<void> _loadKit(DrumKit kit) async {
    final old = Map<DrumVoice, AudioSource>.of(_sources);
    _sources.clear();
    for (final v in DrumVoice.kitVoices) {
      final s = kit.sample(v);
      if (s == null || s.isEmpty) continue;
      try {
        final g = kit.gain(v);
        final mono = g == 1.0 ? s : Float32List.fromList([for (final x in s) x * g]);
        _sources[v] = await _sl.loadMem('pad_${v.code}_${DateTime.now().microsecondsSinceEpoch}.wav', Wav.encode(mono, kit.sampleRate));
      } catch (e) {
        CrashLog.note('Pad ${v.code} not loaded: $e');
      }
    }
    for (final src in old.values) {
      try {
        await _sl.disposeSource(src);
      } catch (_) {}
    }
  }

  void _onHit(DrumHit h) {
    final src = _sources[h.voice];
    if (src != null) {
      // Velocity curve: soft hits really are soft, like an acoustic kit.
      final vol = pow(h.velocity / 127, 1.6).toDouble();
      unawaited(_sl.play(src, volume: vol));
      // A hi-hat closing chokes the open hi-hat.
      if (h.voice == DrumVoice.hatClosed || h.voice == DrumVoice.hatPedal) {
        final open = _sources[DrumVoice.hatOpen];
        if (open != null) {
          for (final hd in open.handles.toList()) {
            _sl.fadeVolume(hd, 0, const Duration(milliseconds: 30));
            _sl.scheduleStop(hd, const Duration(milliseconds: 40));
          }
        }
      }
    }
    final t = h.at.difference(epoch).inMicroseconds / 1e6;
    history.add(PerfHit(t, h.voice, h.velocity));
    while (history.isNotEmpty && history.first.t < t - keepSeconds) {
      history.removeAt(0);
    }
    flash[h.voice] = (flash[h.voice] ?? 0) + 1;
    count.value++;
    for (final l in List.of(listeners)) {
      try {
        l(h);
      } catch (e, s) {
        CrashLog.error(e, s, where: 'pad listener');
      }
    }
  }

  /// Plays a kit piece from the on-screen pads or the keyboard.
  void hit(DrumVoice v, [int velocity = 100]) => MidiInput.to.play(v, velocity);

  double get now => DateTime.now().difference(epoch).inMicroseconds / 1e6;

  /// The last performance: hits after the last silence of [gap] seconds, within [maxSeconds].
  List<PerfHit> lastPerformance({double gap = 4, double maxSeconds = 120}) {
    if (history.isEmpty) return const [];
    final end = now;
    var i = history.length - 1;
    if (end - history[i].t > 60) return const []; // nothing played in the last minute
    while (i > 0 && history[i].t - history[i - 1].t < gap && end - history[i - 1].t <= maxSeconds) {
      i--;
    }
    return history.sublist(i);
  }

  /// Hits between two times.
  List<PerfHit> between(double from, double to) => [for (final h in history) if (h.t >= from && h.t <= to) h];

  /// Renders hits to audio with the current kit (mono, the kit's rate), starting [lead] seconds
  /// before the first hit.
  static Float32List render(List<PerfHit> hits, DrumKit kit, {double lead = 0.05, double tail = 1.5}) {
    if (hits.isEmpty) return Float32List(0);
    final rate = kit.sampleRate;
    final t0 = hits.first.t - lead;
    final len = ((hits.last.t - t0 + tail) * rate).ceil();
    final out = Float32List(len);
    for (final h in hits) {
      final s = kit.sample(h.voice);
      if (s == null) continue;
      final g = pow(h.velocity / 127, 1.6).toDouble() * kit.gain(h.voice);
      final at = ((h.t - t0) * rate).round();
      for (var i = 0; i < s.length && at + i < len; i++) {
        out[at + i] += s[i] * g;
      }
    }
    // Soft limit, so stacked hits never clip harshly.
    for (var i = 0; i < len; i++) {
      final x = out[i];
      out[i] = x.abs() < 0.8 ? x : (x.sign * (0.8 + 0.2 * (1 - exp(-(x.abs() - 0.8) * 5))));
    }
    return out;
  }

  /// Hits as a pattern: tempo from the hits (or [bpm]), quantized to 16ths, as many bars as needed
  /// (up to 8).
  static DrumPattern toPattern(List<PerfHit> hits, {double? bpm, int stepsPerBeat = 4, String name = 'Played pattern'}) {
    final tempo = bpm ?? _guessBpm(hits) ?? 100;
    final stepSec = 60 / tempo / stepsPerBeat;
    final t0 = hits.isEmpty ? 0.0 : hits.first.t;
    final lastStep = hits.isEmpty ? 0 : ((hits.last.t - t0) / stepSec).round();
    final stepsPerBar = 4 * stepsPerBeat;
    final bars = ((lastStep + 1) / stepsPerBar).ceil().clamp(1, 8);
    final p = DrumPattern(name: name, bpm: tempo.roundToDouble(), stepsPerBeat: stepsPerBeat, bars: bars, tracks: {});
    for (final h in hits) {
      final step = ((h.t - t0) / stepSec).round();
      if (step >= p.totalSteps) continue;
      final had = p.hit(h.voice, step) ?? 0;
      p.setHit(h.voice, step, max(had, h.velocity));
    }
    return p;
  }

  /// Tempo from the gaps between kick and snare hits (the backbeat), if it looks steady.
  static double? _guessBpm(List<PerfHit> hits) {
    final times = [for (final h in hits) if (h.voice == DrumVoice.kick || h.voice == DrumVoice.snare || h.voice == DrumVoice.hatClosed) h.t];
    if (times.length < 4) return null;
    final gaps = <double>[];
    for (var i = 1; i < times.length; i++) {
      final g = times[i] - times[i - 1];
      if (g > 0.1 && g < 1.5) gaps.add(g);
    }
    if (gaps.length < 3) return null;
    gaps.sort();
    var beat = gaps[gaps.length ~/ 2];
    // Fold into 70–160 BPM.
    var b = 60 / beat;
    while (b < 70) {
      b *= 2;
    }
    while (b > 160) {
      b /= 2;
    }
    beat = b;
    return beat;
  }

  @override
  void onClose() {
    _sub?.cancel();
    _kitWatch?.dispose();
    super.onClose();
  }
}
