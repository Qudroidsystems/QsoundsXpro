import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb, listEquals;
import 'package:flutter_soloud/flutter_soloud.dart';

import '../../services/crash_log.dart';
import '../wav.dart';
import 'instrument.dart';
import 'keys_fx.dart';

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

  /// Can change while playing (a synth patch's release).
  double release;

  AudioSource? source;

  bool covers(int note, int vel) => note >= loKey && note <= hiKey && vel >= loVel && vel <= hiVel;
}

class _Voice {
  _Voice(this.handle, this.note, this.zone, this.speed, this.volume);

  final SoundHandle handle;
  final int note;
  final SampleZone zone;
  final double speed;
  final double volume;
  bool released = false;
  final List<Timer> timers = [];

  void cancelTimers() {
    for (final t in timers) {
      t.cancel();
    }
    timers.clear();
  }
}

/// The SoLoud filters of a layer's effects, in the order the sound goes through them.
enum _Stage {
  /// A clean gain stage (a compressor at ratio 1): lets a released note fade out *before* the
  /// delay and reverb, so their tails ring on instead of being cut off with the voice.
  gate,
  filter,
  drive,
  crush,
  eq,
  chorus,
  delay,
  reverb;

  /// Switches this stage's filter on [src] on or off.
  void set(AudioSource src, bool on) {
    final f = src.filters;
    // (FilterBase, their common type, is not exported by flutter_soloud.)
    final dynamic target = switch (this) {
      gate => f.compressorFilter,
      filter => f.biquadFilter,
      drive => f.waveShaperFilter,
      crush => f.lofiFilter,
      eq => f.equalizerFilter,
      chorus => f.flangerFilter,
      delay => f.echoFilter,
      reverb => f.freeverbFilter,
    };
    on ? target.activate() : target.deactivate();
  }
}

/// A sampled instrument played with the SoLoud engine: built-in sounds and SoundFont presets.
///
/// Notes are pitched from the nearest recorded note, sustain while held (looping where the sound
/// has a loop), and fade out over the zone's release when let go — or when the sustain pedal comes
/// up. At most [maxVoices] notes sound at once; the oldest is let go first.
///
/// Effects ([setEffects]) run on every note: SoLoud filters on the instrument's sounds, set up for
/// each voice when it starts (so the filter envelope, key tracking and LFO are per note, as on a
/// synth). With delay or reverb on, the sounds are loaded as stereo (the reverb needs two
/// channels) with silence after one-shot recordings, so the tails can ring out.
class SamplerInstrument extends KeysInstrument {
  SamplerInstrument({required this.name, required this.source, required this.zones});

  @override
  final String name;
  @override
  final String source;
  final List<SampleZone> zones;

  static const maxVoices = 48;

  /// Fewer at once while delay or reverb is on: every voice runs its own.
  static const maxVoicesWithTails = 28;

  final SoLoud _sl = SoLoud.instance;
  final List<_Voice> _voices = [];
  final Set<int> _held = {}; // keys physically down
  bool _sustain = false;
  double _volume = 0.8;
  double _bend = 1;
  bool _loaded = false;

  KeysFx _fx = KeysFx();

  /// Sounds loaded stereo, one-shots padded with [KeysFx.maxTail] of silence.
  bool _spacious = false;

  /// Filters active on the sounds now, in order.
  List<_Stage> _chain = const [];

  /// Frames of each loaded sound (with padding).
  final Map<SampleZone, int> _frames = {};

  Future<SamplerInstrument> load() async {
    if (_loaded) return this;
    var i = 0;
    final shared = <Float32List, AudioSource>{}; // zones playing the same recording share it
    final pad = _spacious ? (KeysFx.maxTail * zones.first.rate).round() : 0;
    for (final z in zones) {
      final oneShot = z.loopStart == null;
      _frames[z] = z.audio.length + (oneShot ? pad : 0);
      final had = shared[z.audio];
      if (had != null) {
        z.source = had;
        continue;
      }
      try {
        var audio = z.audio;
        if (oneShot && pad > 0) {
          audio = Float32List(z.audio.length + pad)..setRange(0, z.audio.length, z.audio);
        }
        z.source = shared[z.audio] = await _sl.loadMem(
            'keys_${name.hashCode}_${i++}_${DateTime.now().microsecondsSinceEpoch}.wav', Wav.encode(audio, z.rate, channels: _spacious ? 2 : 1));
      } catch (e) {
        CrashLog.note('Keys zone not loaded: $e');
      }
    }
    _loaded = true;
    _chain = const [];
    _applyChain();
    return this;
  }

  Iterable<AudioSource> get _sources => zones.map((z) => z.source).whereType<AudioSource>().toSet();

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
    final cap = _fx.hasTail ? maxVoicesWithTails : maxVoices;
    while (_voices.length >= cap) {
      final oldest = _voices.removeAt(0);
      _fade(oldest, 0.02, forget: false);
    }
    final speed = pow(2, (note - z.root + z.tuneCents / 100) / 12).toDouble();
    final vol = _volume * z.gain * pow(velocity / 127, 1.5).toDouble();
    unawaited(() async {
      try {
        final h = await _sl.play(src, volume: z.attack > 0.01 ? 0 : vol, looping: z.loopStart != null, loopingStartAt: Duration(microseconds: ((z.loopStart ?? 0) * 1e6 / z.rate).round()), paused: true);
        _sl.setRelativePlaySpeed(h, speed * _bend);
        final voice = _Voice(h, note, z, speed, vol);
        _setUp(voice, start: true);
        _sl.setPause(h, false);
        if (z.attack > 0.01) _sl.fadeVolume(h, vol, Duration(milliseconds: (z.attack * 1000).round()));
        _voices.add(voice);
        _startLfo(voice);
        // Released before it even started (a very short tap): let it go now.
        if (!_held.contains(note) && !_sustain) _release(voice);
        if (z.loopStart == null) {
          // A one-shot ends by itself; forget it then.
          final len = Duration(microseconds: ((_frames[z] ?? z.audio.length) * 1e6 / z.rate / speed).round());
          voice.timers.add(Timer(len, () => _voices.remove(voice)));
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
      _release(v);
    }
  }

  /// Lets a note go: over its release, then (with delay or reverb) its tail.
  void _release(_Voice v) {
    if (!_fx.hasTail || !_chain.contains(_Stage.gate)) {
      _fade(v, v.zone.release);
      return;
    }
    v.released = true;
    final rel = max(0.01, v.zone.release);
    // Fade what goes into the delay and reverb; the voice keeps playing their tails.
    _param(() => v.zone.source!.filters.compressorFilter.makeupGain(soundHandle: v.handle).fadeFilterParameter(to: -40, time: _dur(rel)));
    final total = rel + _fx.tailSeconds;
    v.timers.add(Timer(_dur(max(0.0, total - 0.3)), () => _fade(v, 0.3)));
  }

  void _fade(_Voice v, double seconds, {bool forget = true}) {
    v.released = true;
    v.cancelTimers();
    final d = Duration(milliseconds: max(10, (seconds * 1000).round()));
    try {
      if (_sl.getIsValidVoiceHandle(v.handle)) {
        _sl.fadeVolume(v.handle, 0, d);
        _sl.scheduleStop(v.handle, d + const Duration(milliseconds: 20));
      }
    } catch (_) {}
    if (forget) Timer(d + const Duration(milliseconds: 40), () => _voices.remove(v));
  }

  @override
  void controller(int number, int value) {
    if (number == 64) {
      final down = value >= 64;
      if (_sustain && !down) {
        _sustain = false;
        for (final v in _voices.where((v) => !v.released && !_held.contains(v.note)).toList()) {
          _release(v);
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

  // ------------------------------------------------------------------ effects

  @override
  bool get supportsEffects => !kIsWeb; // SoLoud has no per-sound filters on the web

  Future<void> _effectsQueue = Future.value();

  /// Changes are applied one after the other (a reload must finish before the next change).
  @override
  Future<void> setEffects(KeysFx fx) => _effectsQueue = _effectsQueue.then((_) => _setEffects(fx)).catchError((Object e) => CrashLog.note('Keys effects: $e'));

  Future<void> _setEffects(KeysFx fx) async {
    if (kIsWeb) return;
    _fx = fx.copy();
    if (_fx.hasTail != _spacious && _loaded) {
      // Reload the sounds stereo (and padded), or back to mono.
      allNotesOff();
      await Future<void>.delayed(const Duration(milliseconds: 120));
      await _disposeSources();
      _spacious = _fx.hasTail;
      _loaded = false;
      await load();
      return;
    }
    _spacious = _loaded ? _spacious : _fx.hasTail;
    if (!_loaded) return; // load() applies them
    if (_applyChain()) return;
    // Same filters, new settings: retune what is sounding now.
    for (final v in List.of(_voices)) {
      if (v.released) continue;
      _setUp(v, start: false);
      _startLfo(v);
    }
  }

  List<_Stage> _wanted() => [
        if (_fx.hasTail) _Stage.gate,
        if (_fx.filterOn || (_fx.lfoOn && _fx.lfoTarget == LfoTarget.cutoff)) _Stage.filter,
        if (_fx.driveOn) _Stage.drive,
        if (_fx.crushOn) _Stage.crush,
        if (_fx.eqOn) _Stage.eq,
        if (_fx.chorusOn) _Stage.chorus,
        if (_fx.delayOn) _Stage.delay,
        if (_fx.reverbOn && _spacious) _Stage.reverb,
      ];

  /// Puts the right filters on the sounds. True when they changed (the voices sounding then were
  /// let go: their filters no longer match the sounds').
  bool _applyChain() {
    final want = _wanted();
    if (listEquals(want, _chain)) return false;
    if (_voices.isNotEmpty) allNotesOff();
    for (final src in _sources) {
      for (final s in _chain.reversed) {
        try {
          s.set(src, false);
        } catch (_) {}
      }
      for (final s in want) {
        try {
          s.set(src, true);
        } catch (e) {
          CrashLog.note('Keys effect ${s.name} not added: $e');
        }
      }
    }
    _chain = want;
    return true;
  }

  static Duration _dur(double seconds) => Duration(microseconds: (seconds * 1e6).round());

  static void _param(void Function() set) {
    try {
      set();
    } catch (_) {}
  }

  /// Sets every effect of [v]'s voice (while paused, before its first sound, when [start]).
  void _setUp(_Voice v, {required bool start}) {
    final f = _fx;
    final src = v.zone.source;
    if (src == null || _chain.isEmpty) return;
    final h = v.handle;
    final fs = src.filters;
    for (final stage in _chain) {
      switch (stage) {
        case _Stage.gate:
          final c = fs.compressorFilter;
          _param(() => c.threshold(soundHandle: h).value = 0);
          _param(() => c.ratio(soundHandle: h).value = 1);
          _param(() => c.kneeWidth(soundHandle: h).value = 0);
          _param(() => c.attackTime(soundHandle: h).value = 1);
          _param(() => c.releaseTime(soundHandle: h).value = 1);
          if (start) _param(() => c.makeupGain(soundHandle: h).value = 0);
        case _Stage.filter:
          final b = fs.biquadFilter;
          final base = f.cutoffFor(v.note);
          _param(() => b.type(soundHandle: h).value = f.filterOn ? f.filterType.toDouble() : 0);
          _param(() => b.resonance(soundHandle: h).value = f.filterOn ? f.resonance.clamp(0.5, 12) : 0.7);
          if (start && f.filterOn && f.envAmount.abs() > 0.01) {
            final from = (base * pow(2, f.envAmount * 4)).clamp(20.0, 16000.0).toDouble();
            _param(() => b.frequency(soundHandle: h).value = from);
            _param(() => b.frequency(soundHandle: h).fadeFilterParameter(to: base, time: _dur(f.envDecay)));
          } else {
            // The LFO alone (filter section off) sweeps a gentle low-pass from the top.
            _param(() => b.frequency(soundHandle: h).value = f.filterOn ? base : 6000);
          }
        case _Stage.drive:
          _param(() => fs.waveShaperFilter.amount(soundHandle: h).value = f.drive.clamp(0.0, 0.95));
        case _Stage.crush:
          _param(() => fs.lofiFilter.samplerate(soundHandle: h).value = f.crushRate.clamp(500.0, 22000.0));
          _param(() => fs.lofiFilter.bitdepth(soundHandle: h).value = f.crushBits.clamp(2.0, 16.0));
        case _Stage.eq:
          final e = fs.equalizerFilter;
          // Eight bands, lowest (< ~350 Hz) to highest; see SoLoud's EqFilter.
          final g = [f.eqLow, (f.eqLow + f.eqMid) / 2, f.eqMid, (f.eqMid + f.eqHigh) / 2, f.eqHigh, f.eqHigh, f.eqHigh, f.eqHigh];
          final bands = [e.band1, e.band2, e.band3, e.band4, e.band5, e.band6, e.band7, e.band8];
          for (var i = 0; i < 8; i++) {
            _param(() => bands[i](soundHandle: h).value = g[i].clamp(0.0, 4.0));
          }
        case _Stage.chorus:
          _param(() => fs.flangerFilter.wet(soundHandle: h).value = (f.chorusMix * 0.5).clamp(0.0, 1.0));
          _param(() => fs.flangerFilter.delay(soundHandle: h).value = 0.012);
          _param(() => fs.flangerFilter.freq(soundHandle: h).value = f.chorusRate.clamp(0.05, 5.0));
        case _Stage.delay:
          final d = fs.echoFilter;
          _param(() => d.wet(soundHandle: h).value = f.delayMix.clamp(0.0, 1.0));
          // The echo's buffer is sized on the voice's first sound: the time only changes for new notes.
          if (start) _param(() => d.delay(soundHandle: h).value = f.delayTime.clamp(0.05, 1.5));
          _param(() => d.decay(soundHandle: h).value = f.delayFeedback.clamp(0.001, 0.9));
          _param(() => d.filter(soundHandle: h).value = 0.3);
        case _Stage.reverb:
          final r = fs.freeverbFilter;
          _param(() => r.wet(soundHandle: h).value = (f.reverbMix * 0.5).clamp(0.0, 1.0));
          _param(() => r.roomSize(soundHandle: h).value = (0.5 + f.reverbSize * 0.48).clamp(0.0, 1.0));
          _param(() => r.damp(soundHandle: h).value = f.reverbDamp.clamp(0.0, 1.0));
          _param(() => r.width(soundHandle: h).value = 1);
          _param(() => r.freeze(soundHandle: h).value = 0);
      }
    }
  }

  /// The LFO of [v]'s voice: after the filter envelope (cutoff) or the attack (volume).
  void _startLfo(_Voice v) {
    final f = _fx;
    final h = v.handle;
    if (!f.lfoOn || f.lfoDepth <= 0) {
      // Switched off while sounding: back to steady.
      _param(() {
        if (_sl.getIsValidVoiceHandle(h)) _sl.setPan(h, 0);
      });
      return;
    }
    final period = _dur(1 / f.lfoRate.clamp(0.05, 12.0));
    switch (f.lfoTarget) {
      case LfoTarget.cutoff:
        if (!_chain.contains(_Stage.filter)) return;
        final base = f.filterOn ? f.cutoffFor(v.note) : 2500.0;
        final span = pow(2, f.lfoDepth * 2.5).toDouble();
        final lo = (base / span).clamp(20.0, 16000.0).toDouble(), hi = (base * span).clamp(20.0, 16000.0).toDouble();
        void go() => _param(() => v.zone.source!.filters.biquadFilter.frequency(soundHandle: h).oscillateFilterParameter(from: lo, to: hi, time: period));
        final wait = f.filterOn && f.envAmount.abs() > 0.01 ? f.envDecay : 0.0;
        wait > 0 ? v.timers.add(Timer(_dur(wait), go)) : go();
      case LfoTarget.volume:
        void go() => _param(() {
              if (!v.released && _sl.getIsValidVoiceHandle(h)) _sl.oscillateVolume(h, v.volume * (1 - f.lfoDepth.clamp(0.0, 1.0)), v.volume, period);
            });
        v.zone.attack > 0.01 ? v.timers.add(Timer(_dur(v.zone.attack), go)) : go();
      case LfoTarget.pan:
        _param(() => _sl.oscillatePan(h, -f.lfoDepth, f.lfoDepth, period));
    }
  }

  Future<void> _disposeSources() async {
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
    _chain = const [];
  }

  @override
  Future<void> dispose() async {
    allNotesOff();
    await Future<void>.delayed(const Duration(milliseconds: 120));
    await _disposeSources();
  }
}
