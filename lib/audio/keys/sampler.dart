import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_soloud/flutter_soloud.dart';

import '../../services/crash_log.dart';
import '../wav.dart';
import 'instrument.dart';

/// One recorded note of a sampled instrument and the keys and velocities it covers.
class SampleZone {
  SampleZone({
    required this.audio,
    required this.rate,
    required this.root,
    this.loKey = 0,
    this.hiKey = 127,
    this.loVel = 0,
    this.hiVel = 127,
    this.tuneCents = 0,
    this.loopStart,
    this.gain = 1,
    this.attack = 0.002,
    this.release = 0.3,
  });

  /// Mono samples. When [loopStart] is set the sound loops from there to the end while held.
  final Float32List audio;
  final int rate;
  final int root;
  final int loKey, hiKey, loVel, hiVel;
  final double tuneCents;
  final int? loopStart;
  final double gain;
  final double attack;
  final double release;

  AudioSource? source;

  bool covers(int note, int vel) => note >= loKey && note <= hiKey && vel >= loVel && vel <= hiVel;
}

class _Voice {
  _Voice(this.handle, this.note, this.zone, this.speed);

  final SoundHandle handle;
  final int note;
  final SampleZone zone;
  final double speed;
  bool released = false;
}

/// A sampled instrument played with the SoLoud engine: built-in sounds and SoundFont presets.
///
/// Notes are pitched from the nearest recorded note, sustain while held (looping where the sound
/// has a loop), and fade out over the zone's release when let go — or when the sustain pedal comes
/// up. At most [maxVoices] notes sound at once; the oldest is let go first.
class SamplerInstrument extends KeysInstrument {
  SamplerInstrument({required this.name, required this.source, required this.zones});

  @override
  final String name;
  @override
  final String source;
  final List<SampleZone> zones;

  static const maxVoices = 48;

  final SoLoud _sl = SoLoud.instance;
  final List<_Voice> _voices = [];
  final Set<int> _held = {}; // keys physically down
  bool _sustain = false;
  double _volume = 0.8;
  double _bend = 1;
  bool _loaded = false;

  Future<SamplerInstrument> load() async {
    if (_loaded) return this;
    var i = 0;
    final shared = <Float32List, AudioSource>{}; // zones playing the same recording share it
    for (final z in zones) {
      final had = shared[z.audio];
      if (had != null) {
        z.source = had;
        continue;
      }
      try {
        z.source = shared[z.audio] = await _sl.loadMem('keys_${name.hashCode}_${i++}_${DateTime.now().microsecondsSinceEpoch}.wav', Wav.encode(z.audio, z.rate, channels: 1));
      } catch (e) {
        CrashLog.note('Keys zone not loaded: $e');
      }
    }
    _loaded = true;
    return this;
  }

  SampleZone? _zoneFor(int note, int vel) {
    SampleZone? best;
    var bestDist = 1 << 30;
    for (final z in zones) {
      if (z.source == null) continue;
      if (z.covers(note, vel)) return z;
      // Nothing covers it: the nearest one, so every key still sounds.
      final d = (z.root - note).abs() * 4 + (vel < z.loVel ? z.loVel - vel : (vel > z.hiVel ? vel - z.hiVel : 0));
      if (d < bestDist) {
        bestDist = d;
        best = z;
      }
    }
    return best;
  }

  @override
  void noteOn(int note, int velocity) {
    final z = _zoneFor(note, velocity);
    final src = z?.source;
    if (z == null || src == null) return;
    // The same key again: let the old one go quickly (like a re-struck string).
    for (final v in _voices.where((v) => v.note == note && !v.released).toList()) {
      _fade(v, 0.03);
    }
    if (_voices.length >= maxVoices) _fade(_voices.first, 0.02);
    final speed = pow(2, (note - z.root + z.tuneCents / 100) / 12).toDouble();
    final vol = _volume * z.gain * pow(velocity / 127, 1.5).toDouble();
    unawaited(() async {
      try {
        final h = await _sl.play(src, volume: z.attack > 0.01 ? 0 : vol, looping: z.loopStart != null, loopingStartAt: Duration(microseconds: ((z.loopStart ?? 0) * 1e6 / z.rate).round()), paused: true);
        _sl.setRelativePlaySpeed(h, speed * _bend);
        _sl.setPause(h, false);
        if (z.attack > 0.01) _sl.fadeVolume(h, vol, Duration(milliseconds: (z.attack * 1000).round()));
        final voice = _Voice(h, note, z, speed);
        _voices.add(voice);
        // Released before it even started (a very short tap): let it go now.
        if (!_held.contains(note) && !_sustain) _fade(voice, z.release);
        if (z.loopStart == null) {
          // A one-shot ends by itself; forget it then.
          final len = Duration(microseconds: (z.audio.length * 1e6 / z.rate / speed).round());
          Timer(len, () => _voices.remove(voice));
        }
      } catch (e) {
        CrashLog.note('Keys note not played: $e');
      }
    }());
    _held.add(note);
  }

  @override
  void noteOff(int note) {
    _held.remove(note);
    if (_sustain) return;
    for (final v in _voices.where((v) => v.note == note && !v.released).toList()) {
      _fade(v, v.zone.release);
    }
  }

  void _fade(_Voice v, double seconds) {
    v.released = true;
    final d = Duration(milliseconds: max(10, (seconds * 1000).round()));
    try {
      if (_sl.getIsValidVoiceHandle(v.handle)) {
        _sl.fadeVolume(v.handle, 0, d);
        _sl.scheduleStop(v.handle, d + const Duration(milliseconds: 20));
      }
    } catch (_) {}
    Timer(d + const Duration(milliseconds: 40), () => _voices.remove(v));
  }

  @override
  void controller(int number, int value) {
    if (number == 64) {
      final down = value >= 64;
      if (_sustain && !down) {
        _sustain = false;
        for (final v in _voices.where((v) => !v.released && !_held.contains(v.note)).toList()) {
          _fade(v, v.zone.release);
        }
      }
      _sustain = down;
    } else if (number == 123 || number == 120) {
      allNotesOff();
    }
  }

  @override
  void pitchBend(int value) {
    // ±2 semitones, the usual range.
    _bend = pow(2, (value - 8192) / 8192 * 2 / 12).toDouble();
    for (final v in _voices) {
      try {
        if (_sl.getIsValidVoiceHandle(v.handle)) _sl.setRelativePlaySpeed(v.handle, v.speed * _bend);
      } catch (_) {}
    }
  }

  @override
  void allNotesOff() {
    _sustain = false;
    _held.clear();
    for (final v in List.of(_voices)) {
      _fade(v, 0.05);
    }
  }

  @override
  set volume(double v) => _volume = v.clamp(0.0, 1.5);

  @override
  Future<void> dispose() async {
    allNotesOff();
    await Future<void>.delayed(const Duration(milliseconds: 120));
    final done = <AudioSource>{};
    for (final z in zones) {
      final s = z.source;
      z.source = null;
      if (s != null && done.add(s)) {
        try {
          await _sl.disposeSource(s);
        } catch (_) {}
      }
    }
  }
}