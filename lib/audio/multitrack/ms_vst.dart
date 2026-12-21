import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../keys/plugin_host.dart';
import '../pattern.dart';
import 'ms_model.dart';

/// A track ready to play: mono, or stereo when a plug-in made it so.
class MsSound {
  const MsSound(this.left, [this.right]);

  final Float32List left;
  final Float32List? right;

  int get length => left.length;
}

/// What the Record Studio needs from a host of effect plug-ins; see [MsVst3].
abstract class MsFxHost {
  /// Loads an effect; returns its handle, or throws a message for the user.
  int load(String path, String classId);
  void unload(int handle);

  /// Gets ready for a render; returns how many samples the effect rings on (huge: for ever).
  int begin(int handle, double tempo, int beats);

  /// The sound through the effect, or null when it failed.
  Future<(Float32List, Float32List)?> process(int handle, Float32List left, Float32List right);

  /// Grows with each change made in the effect's window.
  int changes(int handle);

  /// The effect's settings, or null when they can't be read right now.
  Uint8List? state(int handle);
  bool setState(int handle, Uint8List bytes);

  /// Opens the effect's own window, or throws a message for the user.
  void openEditor(int handle, String title);
}

/// VST3 effects through the qsvst3 library (native/qsvst3), the one the Keys use for instruments.
class MsVst3 implements MsFxHost {
  MsVst3._(this.path, DynamicLibrary l)
      : _load = l.lookupFunction<Int32 Function(Pointer<Utf8>, Pointer<Utf8>, Double, Int32), int Function(Pointer<Utf8>, Pointer<Utf8>, double, int)>('qs_vst3_fx_load'),
        _unload = l.lookupFunction<Void Function(Int32), void Function(int)>('qs_vst3_unload'),
        _begin = l.lookupFunction<Int64 Function(Int32, Double, Int32), int Function(int, double, int)>('qs_vst3_fx_begin'),
        _changes = l.lookupFunction<Int32 Function(Int32), int Function(int)>('qs_vst3_fx_changes'),
        _state = l.lookupFunction<Int64 Function(Int32, Pointer<Pointer<Uint8>>), int Function(int, Pointer<Pointer<Uint8>>)>('qs_vst3_fx_state'),
        _setState = l.lookupFunction<Int32 Function(Int32, Pointer<Uint8>, Int64), int Function(int, Pointer<Uint8>, int)>('qs_vst3_fx_set_state'),
        _openEditor = l.lookupFunction<Int32 Function(Int32, Pointer<Utf8>), int Function(int, Pointer<Utf8>)>('qs_vst3_open_editor'),
        _error = l.lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>('qs_vst3_error');

  final String path;
  final int Function(Pointer<Utf8>, Pointer<Utf8>, double, int) _load;
  final void Function(int) _unload;
  final int Function(int, double, int) _begin;
  final int Function(int) _changes;
  final int Function(int, Pointer<Pointer<Uint8>>) _state;
  final int Function(int, Pointer<Uint8>, int) _setState;
  final int Function(int, Pointer<Utf8>) _openEditor;
  final Pointer<Utf8> Function() _error;

  static MsVst3? _instance;
  static bool _looked = false;

  /// The host, or null where the library isn't installed or is from before it had effects.
  static MsVst3? get instance {
    if (_looked) return _instance;
    _looked = true;
    if (Platform.environment.containsKey('FLUTTER_TEST')) return null;
    if (!Platform.isMacOS && !Platform.isWindows) return null;
    final (lib, _) = Vst3Lib.tryOpen();
    return _instance = lib == null ? null : open(lib.path);
  }

  static MsVst3? open(String path) {
    try {
      return MsVst3._(path, DynamicLibrary.open(path));
    } catch (_) {
      return null;
    }
  }

  @override
  int load(String path, String classId) => using((a) {
        final h = _load(path.toNativeUtf8(allocator: a), classId.toNativeUtf8(allocator: a), MsProject.rate.toDouble(), 512);
        if (h == 0) throw _error().toDartString();
        return h;
      });

  @override
  void unload(int handle) => _unload(handle);

  @override
  int begin(int handle, double tempo, int beats) => _begin(handle, tempo, beats);

  @override
  Future<(Float32List, Float32List)?> process(int handle, Float32List left, Float32List right) {
    final lib = path;
    return Isolate.run(() => _processIn(lib, handle, left, right));
  }

  static (Float32List, Float32List)? _processIn(String path, int handle, Float32List left, Float32List right) {
    final f = DynamicLibrary.open(path).lookupFunction<Int32 Function(Int32, Pointer<Float>, Pointer<Float>, Int64), int Function(int, Pointer<Float>, Pointer<Float>, int)>('qs_vst3_fx_process');
    final n = left.length;
    return using((a) {
      final l = a<Float>(max(1, n)), r = a<Float>(max(1, n));
      l.asTypedList(n).setAll(0, left);
      r.asTypedList(n).setAll(0, right);
      if (f(handle, l, r, n) == 0) return null;
      return (Float32List.fromList(l.asTypedList(n)), Float32List.fromList(r.asTypedList(n)));
    });
  }

  @override
  int changes(int handle) => _changes(handle);

  @override
  Uint8List? state(int handle) => using((a) {
        final at = a<Pointer<Uint8>>();
        final n = _state(handle, at);
        return n < 0 ? null : Uint8List.fromList(at.value.asTypedList(n));
      });

  @override
  bool setState(int handle, Uint8List bytes) => using((a) {
        final b = a<Uint8>(max(1, bytes.length));
        b.asTypedList(bytes.length).setAll(0, bytes);
        return _setState(handle, b, bytes.length) != 0;
      });

  @override
  void openEditor(int handle, String title) => using((a) {
        if (_openEditor(handle, title.toNativeUtf8(allocator: a)) == 0) throw _error().toDartString();
      });
}

class _Loaded {
  _Loaded(this.handle, this.fresh) : bytes = fresh;

  final int handle;

  /// The settings it came with.
  final Uint8List? fresh;

  /// The settings it has now, and the file they are in (null: as it came).
  Uint8List? bytes;
  String? state;

  int seen = 0;
  bool turned = false;
}

/// The song's plug-ins while it is open: loads them when first needed, gives them their settings,
/// puts tracks through them, and saves what is changed in their windows.
class MsRack {
  MsRack(this.host, {required this.folder, required this.onChanged, required this.onProblem});

  final MsFxHost host;

  /// Where the open song keeps its files.
  final Future<Directory> Function() folder;

  /// A plug-in (its id in the song) has new settings, saved in this file.
  final void Function(String id, String state) onChanged;
  final void Function(String message) onProblem;

  final Map<String, _Loaded> _loaded = {};
  final Set<String> _failed = {};
  Timer? _watch;

  // One thing at a time: a plug-in must not be touched here while it renders on another thread.
  Future<void> _queue = Future.value();
  Future<T> _inTurn<T>(Future<T> Function() job) {
    final done = _queue.then((_) => job());
    _queue = done.then((_) {}, onError: (_) {});
    return done;
  }

  Future<File> _file(String state) async => File('${(await folder()).path}${Platform.pathSeparator}$state.vstate');

  Future<_Loaded> _ready(MsPlugin pl) async {
    var x = _loaded[pl.id];
    if (x == null) {
      final h = host.load(pl.path, pl.classId);
      x = _loaded[pl.id] = _Loaded(h, host.state(h))..seen = host.changes(h);
      _watch ??= Timer.periodic(const Duration(milliseconds: 400), (_) => _look());
    }
    if (x.state != pl.state) {
      final f = pl.state == null ? null : await _file(pl.state!);
      final bytes = f == null ? x.fresh : (f.existsSync() ? await f.readAsBytes() : null);
      if (bytes == null || !host.setState(x.handle, bytes)) onProblem('The saved settings of ${pl.name} could not be read.');
      x
        ..state = pl.state
        ..bytes = bytes ?? x.bytes
        ..seen = host.changes(x.handle)
        ..turned = false;
    }
    return x;
  }

  /// [dry] through [plugins], one after the other. One that fails is left out, and said once.
  Future<MsSound> render(List<MsPlugin> plugins, Float32List dry, double tempo, int beats) => _inTurn(() async {
        Float32List l = dry, r = dry;
        for (final pl in plugins) {
          try {
            final x = await _ready(pl);
            final tail = host.begin(x.handle, tempo, beats);
            if (tail < 0) throw 'it could not be switched on';
            // Rings on for what it says, 10 s at most; 4 s when it says "for ever".
            final int n = l.length + (tail > 1 << 40 ? MsProject.rate * 4 : min<int>(tail, MsProject.rate * 10));
            final out = await host.process(x.handle, Float32List(n)..setAll(0, l), Float32List(n)..setAll(0, r));
            if (out == null) throw 'it stopped working';
            (l, r) = out;
            _failed.remove(pl.id);
          } catch (e) {
            if (_failed.add(pl.id)) onProblem('${pl.name} is left out of the sound: $e');
          }
        }
        return identical(l, dry) ? MsSound(dry) : MsSound(l, r);
      });

  Future<void> openEditor(MsPlugin pl, String title) => _inTurn(() async => host.openEditor((await _ready(pl)).handle, title));

  /// Unloads the plug-ins that are not in [ids] (removed, or of another song).
  Future<void> keep(Set<String> ids) async {
    if (_loaded.keys.every(ids.contains)) return;
    await _inTurn(() async {
      for (final id in _loaded.keys.where((id) => !ids.contains(id)).toList()) {
        host.unload(_loaded.remove(id)!.handle);
      }
      if (_loaded.isEmpty) {
        _watch?.cancel();
        _watch = null;
      }
    });
  }

  /// Saves settings changed in a plug-in's window, once the knob has come to rest.
  void _look() {
    _loaded.forEach((id, x) {
      final c = host.changes(x.handle);
      if (c != x.seen) {
        x
          ..seen = c
          ..turned = true;
      } else if (x.turned) {
        final bytes = host.state(x.handle);
        if (bytes == null) return; // rendering: next time
        x.turned = false;
        if (_same(bytes, x.bytes)) return;
        unawaited(_keepState(id, x, bytes));
      }
    });
  }

  Future<void> _keepState(String id, _Loaded x, Uint8List bytes) => _inTurn(() async {
        if (_loaded[id] != x) return;
        final state = DrumPattern.newId();
        try {
          await (await _file(state)).writeAsBytes(bytes);
        } catch (e) {
          onProblem('The plug-in\'s settings could not be saved: $e');
          return;
        }
        x
          ..bytes = bytes
          ..state = state;
        onChanged(id, state);
      });

  static bool _same(Uint8List a, Uint8List? b) {
    if (b == null || a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  Future<void> dispose() => keep(const {});
}
