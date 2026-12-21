import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../keys/keys_fx.dart';
import 'ms_model.dart';

/// An input of the computer. [channels] is 0 when not known.
typedef MsInput = ({String id, String name, int channels, bool isDefault});

/// What the Record Studio needs from a recording engine; see [MsNative].
abstract class MsEngine {
  Future<List<MsInput>> inputs();

  /// Opens an input ('' = the system's) and the output; returns the input's channels. Throws a
  /// message for the user when it can't.
  Future<int> open(String inputId);
  Future<void> close();

  bool get isOpen;
  bool get ready;
  bool get lost;

  void slot(int slot, {required int channel, required bool monitor, double left = 0, double right = 0});
  void slotFx(int slot, KeysFx? fx);
  double level(int slot);

  void songClear();
  int songTrack(Float32List samples, double left, double right);
  void songGain(int track, double left, double right);
  void songClick(Float32List samples, int countIn);

  bool file(int slot, String path);
  bool record(bool on);
  void roll(int from);
  void halt();

  /// Samples since the roll (count-in included), −1 when not rolling.
  int get position;

  /// The sample of the recorded files that goes with the song's first one after the count-in.
  int get lead;
  int get written;
  int get dropped;
  String get error;
}

/// The native recording engine (native/qsrec) through dart:ffi: Mac and Windows (Linux if built).
/// Without it the Record Studio records one input with the `record` package.
class MsNative implements MsEngine {
  MsNative._(this.path, DynamicLibrary l)
      : _close = l.lookupFunction<Void Function(), void Function()>('qs_rec_close'),
        _isOpen = l.lookupFunction<Int32 Function(), int Function()>('qs_rec_is_open'),
        _ready = l.lookupFunction<Int32 Function(), int Function()>('qs_rec_ready'),
        _lost = l.lookupFunction<Int32 Function(), int Function()>('qs_rec_lost'),
        _error = l.lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>('qs_rec_error'),
        _slot = l.lookupFunction<Void Function(Int32, Int32, Int32, Float, Float), void Function(int, int, int, double, double)>('qs_rec_slot'),
        _slotFx = l.lookupFunction<Void Function(Int32, Pointer<Float>), void Function(int, Pointer<Float>)>('qs_rec_slot_fx'),
        _level = l.lookupFunction<Float Function(Int32), double Function(int)>('qs_rec_level'),
        _songClear = l.lookupFunction<Void Function(), void Function()>('qs_rec_song_clear'),
        _songTrack = l.lookupFunction<Int32 Function(Pointer<Float>, Int64, Float, Float), int Function(Pointer<Float>, int, double, double)>('qs_rec_song_track'),
        _songGain = l.lookupFunction<Void Function(Int32, Float, Float), void Function(int, double, double)>('qs_rec_song_gain'),
        _songClick = l.lookupFunction<Void Function(Pointer<Float>, Int64, Int64), void Function(Pointer<Float>, int, int)>('qs_rec_song_click'),
        _file = l.lookupFunction<Int32 Function(Int32, Pointer<Utf8>), int Function(int, Pointer<Utf8>)>('qs_rec_file'),
        _record = l.lookupFunction<Int32 Function(Int32), int Function(int)>('qs_rec_record'),
        _roll = l.lookupFunction<Void Function(Int64), void Function(int)>('qs_rec_roll'),
        _halt = l.lookupFunction<Void Function(), void Function()>('qs_rec_halt'),
        _position = l.lookupFunction<Int64 Function(), int Function()>('qs_rec_position'),
        _lead = l.lookupFunction<Int64 Function(), int Function()>('qs_rec_lead'),
        _written = l.lookupFunction<Int64 Function(), int Function()>('qs_rec_written'),
        _dropped = l.lookupFunction<Int64 Function(), int Function()>('qs_rec_dropped'),
        _fx = l.lookupFunction<Void Function(Pointer<Float>, Pointer<Float>, Int64, Double), void Function(Pointer<Float>, Pointer<Float>, int, double)>('qs_rec_fx');

  static const _version = 1;

  final String path;
  final void Function() _close;
  final int Function() _isOpen, _ready, _lost;
  final Pointer<Utf8> Function() _error;
  final void Function(int, int, int, double, double) _slot;
  final void Function(int, Pointer<Float>) _slotFx;
  final double Function(int) _level;
  final void Function() _songClear;
  final int Function(Pointer<Float>, int, double, double) _songTrack;
  final void Function(int, double, double) _songGain;
  final void Function(Pointer<Float>, int, int) _songClick;
  final int Function(int, Pointer<Utf8>) _file;
  final int Function(int) _record;
  final void Function(int) _roll;
  final void Function() _halt;
  final int Function() _position, _lead, _written, _dropped;
  final void Function(Pointer<Float>, Pointer<Float>, int, double) _fx;

  static MsNative? _instance;
  static bool _looked = false;

  /// The engine, or null where it isn't installed (and in widget tests, which must not open devices).
  static MsNative? get instance {
    if (_looked) return _instance;
    _looked = true;
    if (Platform.environment.containsKey('FLUTTER_TEST')) return null;
    for (final c in paths()) {
      _instance = load(c);
      if (_instance != null) break;
    }
    return _instance;
  }

  static MsNative? load(String path) {
    try {
      final l = DynamicLibrary.open(path);
      if (l.lookupFunction<Int32 Function(), int Function()>('qs_rec_version')() != _version) return null;
      return MsNative._(path, l);
    } catch (_) {
      return null;
    }
  }

  /// Next to the app (Windows, Linux), in the app bundle, or where native/qsrec/build_mac.sh put it.
  static List<String> paths() {
    final dir = File(Platform.resolvedExecutable).parent.path;
    final home = Platform.environment['HOME'] ?? '';
    if (Platform.isWindows) return ['$dir\\qsrec.dll'];
    if (Platform.isMacOS) return ['$dir/../Frameworks/libqsrec.dylib', '$home/Library/Application Support/QsoundsXpro/libqsrec.dylib'];
    if (Platform.isLinux) return ['$dir/lib/libqsrec.so'];
    return const [];
  }

  // Looking for devices, opening and closing can take a second (Bluetooth): they run off the
  // interface's thread, one at a time.
  Future<void> _queue = Future.value();
  Future<T> _aside<T>(T Function() job) {
    final done = _queue.then((_) => Isolate.run(job));
    _queue = done.then((_) {}, onError: (_) {});
    return done;
  }

  @override
  Future<List<MsInput>> inputs() {
    final lib = path;
    return _aside(() => _listInputs(lib));
  }

  static List<MsInput> _listInputs(String path) {
    final l = DynamicLibrary.open(path);
    final count = l.lookupFunction<Int32 Function(), int Function()>('qs_rec_inputs')();
    final get = l.lookupFunction<Int32 Function(Int32, Pointer<Utf8>, Int32, Pointer<Utf8>, Int32, Pointer<Int32>), int Function(int, Pointer<Utf8>, int, Pointer<Utf8>, int, Pointer<Int32>)>('qs_rec_input');
    return using((a) {
      final id = a<Uint8>(512).cast<Utf8>(), name = a<Uint8>(512).cast<Utf8>(), def = a<Int32>();
      final out = <MsInput>[];
      for (var i = 0; i < count; i++) {
        final ch = get(i, id, 512, name, 512, def);
        if (ch >= 0) out.add((id: id.toDartString(), name: name.toDartString(), channels: ch, isDefault: def.value != 0));
      }
      return out;
    });
  }

  @override
  Future<int> open(String inputId) async {
    final lib = path;
    final n = await _aside(() => _openIn(lib, inputId));
    if (n <= 0) throw error;
    return n;
  }

  static int _openIn(String path, String id) {
    final f = DynamicLibrary.open(path).lookupFunction<Int32 Function(Pointer<Utf8>, Double, Int32), int Function(Pointer<Utf8>, double, int)>('qs_rec_open');
    return using((a) => f(id.toNativeUtf8(allocator: a), MsProject.rate.toDouble(), 128));
  }

  /// Runs on this thread: nothing here may touch the engine while it goes away.
  @override
  Future<void> close() {
    final done = _queue.then((_) => _close());
    _queue = done.then((_) {}, onError: (_) {});
    return done;
  }

  @override
  bool get isOpen => _isOpen() != 0;
  @override
  bool get ready => _ready() != 0;
  @override
  bool get lost => _lost() != 0;
  @override
  String get error => _error().toDartString();

  @override
  void slot(int slot, {required int channel, required bool monitor, double left = 0, double right = 0}) => _slot(slot, channel, monitor ? 1 : 0, left, right);

  /// The effects in the order of qsrec.cpp's FxParam.
  static List<double> fxParams(KeysFx f) {
    double b(bool v) => v ? 1 : 0;
    return [
      b(f.eqOn), f.eqLow, f.eqMid, f.eqHigh, //
      b(f.filterOn), f.filterType.toDouble(), f.cutoff, f.resonance,
      b(f.lfoOn), b(f.lfoTarget == LfoTarget.cutoff), f.lfoRate, f.lfoDepth,
      b(f.driveOn), f.drive,
      b(f.crushOn), f.crushRate, f.crushBits,
      b(f.chorusOn), f.chorusRate, f.chorusMix,
      b(f.delayOn), f.delayTime, f.delayFeedback, f.delayMix,
      b(f.reverbOn), f.reverbSize, f.reverbDamp, f.reverbMix,
    ];
  }

  static T _floats<T>(List<double> x, T Function(Pointer<Float>) f) {
    final p = malloc<Float>(x.isEmpty ? 1 : x.length);
    try {
      p.asTypedList(x.length).setAll(0, x);
      return f(p);
    } finally {
      malloc.free(p);
    }
  }

  @override
  void slotFx(int slot, KeysFx? fx) => fx == null || fx.isEmpty ? _slotFx(slot, nullptr) : _floats(fxParams(fx), (p) => _slotFx(slot, p));

  @override
  double level(int slot) => _level(slot);

  @override
  void songClear() => _songClear();
  @override
  int songTrack(Float32List samples, double left, double right) => _floats(samples, (p) => _songTrack(p, samples.length, left, right));
  @override
  void songGain(int track, double left, double right) => _songGain(track, left, right);
  @override
  void songClick(Float32List samples, int countIn) => _floats(samples, (p) => _songClick(p, samples.length, countIn));

  @override
  bool file(int slot, String path) => using((a) => _file(slot, path.toNativeUtf8(allocator: a)) != 0);
  @override
  bool record(bool on) => _record(on ? 1 : 0) != 0;
  @override
  void roll(int from) => _roll(from);
  @override
  void halt() => _halt();
  @override
  int get position => _position();
  @override
  int get lead => _lead();
  @override
  int get written => _written();
  @override
  int get dropped => _dropped();

  /// [x] through the engine's effects, to compare with the app's own.
  Float32List applyFx(Float32List x, KeysFx fx) => _floats(fxParams(fx), (f) {
        final p = malloc<Float>(x.length);
        try {
          p.asTypedList(x.length).setAll(0, x);
          _fx(f, p, x.length, MsProject.rate.toDouble());
          return Float32List.fromList(p.asTypedList(x.length));
        } finally {
          malloc.free(p);
        }
      });
}
