import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:get/get.dart';

import '../../controllers/player.dart';
import '../../services/crash_log.dart';
import 'instrument.dart';
import 'macros.dart';
import 'synth_patch.dart';
import 'wavetable.dart';

/// The live synth engine (native/qssynth) through dart:ffi: Mac and Windows (Linux if built).
class QsSynthLib {
  QsSynthLib._(DynamicLibrary l)
      : _start = l.lookupFunction<Int32 Function(Double, Int32), int Function(double, int)>('qs_synth_start'),
        _create = l.lookupFunction<Int32 Function(Double), int Function(double)>('qs_synth_create'),
        _destroy = l.lookupFunction<Void Function(Int32), void Function(int)>('qs_synth_destroy'),
        _param = l.lookupFunction<Void Function(Int32, Int32, Float), void Function(int, int, double)>('qs_synth_param'),
        _mod = l.lookupFunction<Void Function(Int32, Int32, Int32, Int32, Float), void Function(int, int, int, int, double)>('qs_synth_mod'),
        _mseg = l.lookupFunction<Void Function(Int32, Pointer<Float>, Int32), void Function(int, Pointer<Float>, int)>('qs_synth_mseg'),
        _tuning = l.lookupFunction<Void Function(Int32, Pointer<Float>), void Function(int, Pointer<Float>)>('qs_synth_tuning'),
        _midi = l.lookupFunction<Void Function(Int32, Int32, Int32, Int32), void Function(int, int, int, int)>('qs_synth_midi'),
        _allOff = l.lookupFunction<Void Function(Int32), void Function(int)>('qs_synth_all_notes_off'),
        _error = l.lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>('qs_synth_error'),
        _renderAudio = l.lookupFunction<Void Function(Int32, Pointer<Float>, Int32), void Function(int, Pointer<Float>, int)>('qs_synth_render'),
        _steps = _optional(() => l.lookupFunction<Void Function(Int32, Int32, Pointer<Float>, Int32), void Function(int, int, Pointer<Float>, int)>('qs_synth_lfo_steps')),
        _wavetable = _optional(() => l.lookupFunction<Void Function(Int32, Int32, Pointer<Float>, Int32), void Function(int, int, Pointer<Float>, int)>('qs_synth_wavetable'));

  /// A function only newer builds of the library have (null in an older one: rebuild native/qssynth).
  static T? _optional<T>(T Function() find) {
    try {
      return find();
    } catch (_) {
      return null;
    }
  }

  final int Function(double, int) _start;
  final int Function(double) _create;
  final void Function(int) _destroy;
  final void Function(int, int, double) _param;
  final void Function(int, int, int, int, double) _mod;
  final void Function(int, Pointer<Float>, int) _mseg;
  final void Function(int, Pointer<Float>) _tuning;
  final void Function(int, int, int, int) _midi;
  final void Function(int) _allOff;
  final Pointer<Utf8> Function() _error;
  final void Function(int, Pointer<Float>, int) _renderAudio;
  final void Function(int, int, Pointer<Float>, int)? _steps, _wavetable;

  /// Whether this build of the library plays the player's own wavetables.
  bool get playsWavetables => _wavetable != null;

  static QsSynthLib? _lib;
  static bool _tried = false;
  static bool _started = false;

  /// The library next to the app (Windows), in the app bundle, or where native/qssynth/build_mac.sh
  /// put it (Mac); null when it is not there.
  static QsSynthLib? get instance {
    if (_tried) return _lib;
    _tried = true;
    for (final c in paths()) {
      try {
        return _lib = QsSynthLib._(DynamicLibrary.open(c));
      } catch (_) {}
    }
    return null;
  }

  /// Where the library is looked for: next to the app (Windows), in the app bundle, or where
  /// native/qssynth/build_mac.sh put it (Mac). Also used by stem separation's decoder on Windows.
  static List<String> paths() {
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final home = Platform.environment['HOME'] ?? '';
    return Platform.isWindows
        ? ['$exeDir\\qssynth.dll', 'qssynth.dll']
        : Platform.isMacOS
            ? ['$exeDir/../Frameworks/libqssynth.dylib', '$home/Library/Application Support/QsoundsXpro/libqssynth.dylib', 'libqssynth.dylib']
            : Platform.isLinux
                ? ['$exeDir/lib/libqssynth.so', 'libqssynth.so']
                : const <String>[];
  }

  static bool get available => instance != null;

  String error() => _error().toDartString();

  /// A new synth on the sound card.
  int create() {
    if (!_started) {
      _started = _start(48000, 256) == 1;
      if (!_started) throw 'The live synth could not open the sound card: ${error()}';
    }
    final id = _create(48000);
    if (id <= 0) throw 'The live synth did not start: ${error()}';
    return id;
  }
}

// Parameter ids: native/qssynth/src/qssynth.h.
const _volume = 0, _poly = 1, _mono = 2, _glide = 3, _bendRange = 4, _mpe = 5, _mpeRange = 6;
const _osc = 10, _oscStride = 10;
const _sub = 30, _noise = 31;
const _filterOn = 40, _filterType = 41, _cutoff = 42, _resonance = 43, _keyTrack = 44, _filterEnv = 45, _drive = 46;
const _ampA = 50, _modA = 54;
const _lfo = 60;
const _delayTime = 70, _delayFb = 71, _delayMix = 72, _revSize = 73, _revDamp = 74, _revMix = 75;
const _msegLength = 76, _msegLoop = 77;
const _osc3 = 80;
const _lfo3 = 110, _tempo = 126, _macro = 130, _lfoDelay = 140, _lfoFade = 146;
const _fx = 160, _fxStride = 8;
const _ring12 = 90, _ring23 = 91, _sync2 = 92, _sync3 = 93, _fmRoute = 94, _fmDepth = 95;
const _f2On = 100, _f2Type = 101, _f2Cutoff = 102, _f2Res = 103, _f2KeyTrack = 104, _f2Env = 105;
const _filterRoute = 106, _shaperType = 107, _shaperDrive = 108;

/// A synth patch played live by the native engine: every note filtered and modulated as it
/// plays, with MPE (per-note bend, pressure and slide) and microtuning.
class LiveSynthInstrument extends KeysInstrument {
  LiveSynthInstrument._(this._lib, int id, this.name) : _a = _Engine(id) {
    _e = _a;
  }

  static LiveSynthInstrument create(SynthPatch p) {
    final lib = QsSynthLib.instance;
    if (lib == null) throw 'The live synth engine is not installed (see native/qssynth).';
    final i = LiveSynthInstrument._(lib, lib.create(), p.name);
    i.apply(p);
    // Macros are shared by every synth layer and can be turned from a keyboard (MIDI learn).
    i._macros = ever<List<double>>(MacroBank.to.values, (_) => i._sendMacros());
    // Patches that follow the app's tempo move with it.
    if (Get.isRegistered<Player>()) i._appTempo = ever<double>(Player.to.bpm, (_) => i._sendTempo());
    return i;
  }

  /// [p] playing [notes] for [held] seconds and ringing on for [tail], as interleaved stereo at
  /// 48 kHz, without the sound card. For checks: only before anything has played live.
  static Float32List offline(SynthPatch p, List<int> notes, {double held = 1, double tail = 0, int velocity = 100}) {
    final lib = QsSynthLib.instance!;
    if (QsSynthLib._started) throw StateError('The sound card is open');
    final i = LiveSynthInstrument._(lib, lib._create(48000), p.name)
      .._offline = true
      .._layerVolume = 1
      ..apply(p);
    final on = (held * 48000).round(), n = on + (tail * 48000).round();
    final out = Float32List(n * 2);
    final buf = malloc<Float>(512);
    for (final note in notes) {
      i.noteOn(note, velocity);
    }
    for (var at = 0; at < n;) {
      if (at == on) notes.forEach(i.noteOff);
      final len = [256, n - at, if (at < on) on - at].reduce((a, b) => a < b ? a : b);
      for (final e in i._engines) {
        lib._renderAudio(e.id, buf, len);
        for (var k = 0; k < len * 2; k++) {
          out[at * 2 + k] += buf[k];
        }
      }
      at += len;
    }
    malloc.free(buf);
    for (final e in i._engines) {
      lib._destroy(e.id);
    }
    i._gone = true;
    return out;
  }

  final QsSynthLib _lib;

  /// Scene A, and scene B while the patch uses it; [_e] is the one being set up.
  final _Engine _a;
  _Engine? _b;
  late _Engine _e;
  int _mode = 0, _split = 60;
  bool _gone = false, _offline = false;

  @override
  final String name;

  @override
  String get source => 'synth';

  double _layerVolume = 0.8;
  Worker? _macros, _appTempo;

  List<_Engine> get _engines => [_a, if (_b != null) _b!];

  void _sendMacros() {
    final m = MacroBank.to.values;
    for (final e in _engines) {
      for (var k = 0; k < MacroBank.count; k++) {
        if (!_gone) _lib._param(e.id, _macro + k, m[k]);
      }
    }
  }

  /// The tempo a scene's synced LFOs run at: its own, or the app's when it follows that.
  static double _tempoOf(LiveSettings l) => l.followTempo && Get.isRegistered<Player>() ? Player.to.bpm.value : l.tempo;

  void _sendTempo() {
    for (final e in _engines) {
      final l = e.live;
      if (!_gone && l != null && l.followTempo) _lib._param(e.id, _tempo, _tempoOf(l));
    }
  }

  void _p(int id, double v) {
    if (!_gone) _lib._param(_e.id, id, v);
  }

  /// Sends the whole patch (cheap: a few dozen numbers per scene). Called again on every edit.
  void apply(SynthPatch p) {
    if (_gone) return;
    _mode = p.sceneMode;
    _split = p.splitNote;
    _e = _a;
    _applyOne(p);
    if (p.hasSceneB) {
      _e = _b ??= _Engine(_offline ? _lib._create(48000) : _lib.create());
      _applyOne(p.sceneB!);
    } else if (_b != null) {
      final gone = _b!;
      _b = null;
      _lib._allOff(gone.id);
      Future<void>.delayed(const Duration(milliseconds: 400), () => _lib._destroy(gone.id));
    }
    _e = _a;
    _sendMacros();
  }

  /// Sends one scene's sound to the engine [_e].
  void _applyOne(SynthPatch p) {
    final l = p.live;
    _e.live = l;
    _p(_volume, _layerVolume);
    _p(_poly, l.poly.toDouble());
    _p(_mono, l.mono ? 1 : 0);
    _p(_glide, l.glide);
    _p(_bendRange, l.bendRange.toDouble());
    _p(_mpe, l.mpe ? 1 : 0);
    _p(_mpeRange, l.mpeRange.toDouble());
    for (var i = 0; i < 3; i++) {
      final o = p.oscs[i], b = i < 2 ? _osc + i * _oscStride : _osc3;
      _p(b, o.on ? 1 : 0);
      _p(b + 1, o.wave.index.toDouble());
      _p(b + 2, o.octave.toDouble());
      _p(b + 3, o.semi.toDouble());
      _p(b + 4, o.fine);
      _p(b + 5, o.level);
      _p(b + 6, o.shape);
      _p(b + 7, o.ratio);
      _p(b + 8, o.unison.toDouble());
      _p(b + 9, o.spread);
      if (o.wave == SynthWave.wavetable && o.table != _e.tables[i]) {
        _e.tables[i] = o.table;
        _sendTable(_e, i, o.table);
      }
    }
    _p(_sub, p.subLevel);
    _p(_noise, p.noiseLevel);
    _p(_filterOn, l.filterOn ? 1 : 0);
    _p(_filterType, l.filterType.toDouble());
    _p(_cutoff, l.cutoff);
    _p(_resonance, l.resonance);
    _p(_keyTrack, l.keyTrack);
    _p(_filterEnv, l.filterEnv);
    _p(_drive, l.drive);
    _p(_f2On, l.f2On ? 1 : 0);
    _p(_f2Type, l.f2Type.toDouble());
    _p(_f2Cutoff, l.f2Cutoff);
    _p(_f2Res, l.f2Resonance);
    _p(_f2KeyTrack, l.f2KeyTrack);
    _p(_f2Env, l.f2Env);
    _p(_filterRoute, l.filterRoute.toDouble());
    _p(_shaperType, l.shaperType.toDouble());
    _p(_shaperDrive, l.shaperDrive);
    _p(_fmRoute, l.fmRoute.toDouble());
    _p(_fmDepth, l.fmDepth);
    _p(_ring12, l.ring12);
    _p(_ring23, l.ring23);
    _p(_sync2, l.sync2 ? 1 : 0);
    _p(_sync3, l.sync3 ? 1 : 0);
    for (var k = 0; k < 4; k++) {
      final f = l.rack[k], b = _fx + k * _fxStride;
      _p(b, f.type.toDouble());
      _p(b + 1, f.mix);
      _p(b + 2, f.a);
      _p(b + 3, f.b);
      _p(b + 4, f.c);
      _p(b + 5, f.d);
    }
    final amp = [p.attack, p.decay, p.sustain, p.release], mod = [l.modA, l.modD, l.modS, l.modR];
    for (var k = 0; k < 4; k++) {
      _p(_ampA + k, amp[k]);
      _p(_modA + k, mod[k]);
    }
    _p(_tempo, _tempoOf(l));
    for (var k = 0; k < 6; k++) {
      final lfo = l.lfos[k], b = k < 2 ? _lfo + k * 4 : _lfo3 + (k - 2) * 4;
      _p(b, lfo.shape.toDouble());
      _p(b + 1, lfo.rate);
      _p(b + 2, lfo.retrigger ? 1 : 0);
      _p(b + 3, lfo.sync);
      _p(_lfoDelay + k, lfo.delay);
      _p(_lfoFade + k, lfo.fade);
      final key = lfo.steps.join(',');
      if (key != _e.stepsKeys[k] && _lib._steps != null && lfo.steps.isNotEmpty) {
        _e.stepsKeys[k] = key;
        final buf = malloc<Float>(lfo.steps.length);
        for (var i = 0; i < lfo.steps.length; i++) {
          buf[i] = lfo.steps[i];
        }
        _lib._steps(_e.id, k, buf, lfo.steps.length);
        malloc.free(buf);
      }
    }
    for (var k = 0; k < LiveSettings.modSlots; k++) {
      final m = l.mods[k];
      _lib._mod(_e.id, k, m.source, m.destination, m.amount);
    }
    _p(_delayTime, l.delayTime);
    _p(_delayFb, l.delayFeedback);
    _p(_delayMix, l.delayMix);
    _p(_revSize, l.reverbSize);
    _p(_revDamp, l.reverbDamp);
    _p(_revMix, l.reverbMix);
    _p(_msegLength, l.msegLength);
    _p(_msegLoop, l.msegLoop ? 1 : 0);
    final pts = l.mseg.take(32).toList();
    final msegKey = [for (final m in pts) '${m.x},${m.y}'].join(';');
    if (msegKey != _e.msegKey && pts.length >= 2) {
      _e.msegKey = msegKey;
      final buf = malloc<Float>(pts.length * 2);
      for (var k = 0; k < pts.length; k++) {
        buf[k * 2] = pts[k].x;
        buf[k * 2 + 1] = pts[k].y;
      }
      _lib._mseg(_e.id, buf, pts.length);
      malloc.free(buf);
    }
    final key = l.tuning == null ? '' : '${l.tuningName}${l.tuning!.first}${l.tuning!.last}';
    if (key != _e.tuningKey) {
      _e.tuningKey = key;
      final t = l.tuning;
      if (t == null) {
        _lib._tuning(_e.id, nullptr);
      } else {
        final buf = malloc<Float>(128);
        for (var n = 0; n < 128; n++) {
          buf[n] = t[n];
        }
        _lib._tuning(_e.id, buf);
        malloc.free(buf);
      }
    }
  }

  /// Gives oscillator [osc] of [e] the player's wavetable [file] (null: the built-in one) once it is read.
  Future<void> _sendTable(_Engine e, int osc, String? file) async {
    final send = _lib._wavetable;
    if (send == null) return;
    final t = file == null ? null : await WavetableLibrary.to.load(file);
    if (_gone || e.tables[osc] != file) return; // closed, or another was chosen meanwhile
    if (t == null) return send(e.id, osc, nullptr, 0);
    final buf = malloc<Float>(t.samples.length);
    buf.asTypedList(t.samples.length).setAll(0, t.samples);
    send(e.id, osc, buf, t.frames);
    malloc.free(buf);
  }

  /// Which scenes a note goes to.
  Iterable<_Engine> _route(int channel, int note) {
    final b = _b;
    if (b == null) return [_a];
    switch (_mode) {
      case 1:
        return [note < _split ? _a : b];
      case 2:
        return [_a, b];
      case 3:
        return [channel == 1 ? b : _a];
      default:
        return [_a];
    }
  }

  void _midi(int id, int status, int a, int b) {
    if (!_gone) _lib._midi(id, status, a, b);
  }

  void _all(int status, int a, int b) {
    for (final e in _engines) {
      _midi(e.id, status, a, b);
    }
  }

  @override
  void noteOn(int note, int velocity) => noteOnCh(0, note, velocity);
  @override
  void noteOff(int note) => noteOffCh(0, note);
  @override
  void noteOnCh(int channel, int note, int velocity) {
    for (final e in _route(channel, note)) {
      _midi(e.id, 0x90 | (channel & 15), note, velocity);
    }
  }

  // A note off goes to both scenes, so a note still ends if the split moved while it was held.
  @override
  void noteOffCh(int channel, int note) => _all(0x80 | (channel & 15), note, 0);
  @override
  void controller(int number, int value) => controllerCh(0, number, value);
  @override
  void controllerCh(int channel, int number, int value) => _all(0xB0 | (channel & 15), number, value);
  @override
  void pitchBend(int value) => pitchBendCh(0, value);
  @override
  void pitchBendCh(int channel, int value) => _all(0xE0 | (channel & 15), value & 127, (value >> 7) & 127);
  @override
  void pressureCh(int channel, int value) => _all(0xD0 | (channel & 15), value, 0);

  @override
  void allNotesOff() {
    if (_gone) return;
    for (final e in _engines) {
      _lib._allOff(e.id);
    }
  }

  @override
  set volume(double v) {
    _layerVolume = v.clamp(0.0, 1.5);
    for (final e in _engines) {
      if (!_gone) _lib._param(e.id, _volume, _layerVolume);
    }
  }

  @override
  Future<void> dispose() async {
    if (_gone) return;
    _macros?.dispose();
    _appTempo?.dispose();
    allNotesOff();
    await Future<void>.delayed(const Duration(milliseconds: 60));
    _gone = true;
    for (final e in _engines) {
      try {
        _lib._destroy(e.id);
      } catch (err) {
        CrashLog.note('Live synth not closed: $err');
      }
    }
  }
}

/// One engine instance (a scene) and what was last sent to it.
class _Engine {
  _Engine(this.id);

  final int id;
  LiveSettings? live;
  String? tuningKey, msegKey;
  final stepsKeys = List<String?>.filled(6, null);
  final tables = List<String?>.filled(3, null);
}
