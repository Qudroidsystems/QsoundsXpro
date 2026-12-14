import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';

import '../../services/crash_log.dart';
import 'instrument.dart';

/// An instrument plug-in found on this computer or device.
class PluginInfo {
  const PluginInfo({required this.format, required this.id, required this.name, required this.vendor, this.kind = 'instrument', this.path = ''});

  /// 'au' (Audio Unit: Mac, iPad, iPhone) or 'vst3' (Windows, Mac).
  final String format;
  final String id;
  final String name;
  final String vendor;
  final String kind;
  final String path;

  String get key => '$format:$path:$id';

  Map<String, dynamic> toJson() => {'format': format, 'id': id, 'name': name, 'vendor': vendor, 'kind': kind, 'path': path};

  factory PluginInfo.fromJson(Map j) => PluginInfo(
        format: '${j['format']}',
        id: '${j['id']}',
        name: '${j['name']}',
        vendor: '${j['vendor'] ?? ''}',
        kind: '${j['kind'] ?? 'instrument'}',
        path: '${j['path'] ?? ''}',
      );
}

/// Hosts instrument plug-ins for the keys:
/// * Audio Units (AUv3 and AUv2) on Mac, iPad and iPhone, through the app's native side
///   (AVAudioEngine; see macos/Runner/MainFlutterWindow.swift and ios/Runner/AppDelegate.swift);
/// * VST3 on Windows and Mac, through the qsvst3 library (native/qsvst3) with dart:ffi.
class PluginHost extends GetxService {
  static PluginHost get to => Get.find();

  static const _channel = MethodChannel('qsounds/plugins');
  final _box = GetStorage();

  final RxList<PluginInfo> plugins = <PluginInfo>[].obs;
  final RxBool scanning = false.obs;
  final RxString note = ''.obs;

  Vst3Lib? _vst3;
  bool _vst3Started = false;

  bool get auAvailable => Platform.isMacOS || Platform.isIOS;
  bool get vst3Available => _vst3 != null;
  bool get anyAvailable => auAvailable || vst3Available;

  /// Where the VST3 library was looked for, when it was not found (shown in Settings).
  String vst3Missing = '';

  Future<PluginHost> start() async {
    final saved = _box.read<List>('plugins') ?? const [];
    plugins.assignAll([for (final j in saved) if (j is Map) PluginInfo.fromJson(j)]);
    if (Platform.isWindows || Platform.isMacOS) {
      final (lib, tried) = Vst3Lib.tryOpen();
      _vst3 = lib;
      vst3Missing = lib == null ? tried : '';
    }
    return this;
  }

  /// Looks for plug-ins (can take a while the first time: each one is opened to read its name).
  Future<void> scan() async {
    if (scanning.value) return;
    scanning.value = true;
    note.value = '';
    final found = <PluginInfo>[];
    try {
      if (auAvailable) {
        try {
          final list = await _channel.invokeListMethod<Map>('list') ?? const [];
          found.addAll(list.map(PluginInfo.fromJson));
        } catch (e) {
          note.value = 'Audio Units could not be listed: $e';
        }
      }
      final lib = _vst3;
      if (lib != null) {
        final path = lib.path;
        // Opening every plug-in can block for seconds: do it on another isolate.
        final json = await Isolate.run(() => Vst3Lib.open(path).scan());
        final list = jsonDecode(json) as List;
        found.addAll([for (final j in list) if (j is Map) PluginInfo.fromJson({...j, 'format': 'vst3'})]);
      }
      found.sort((a, b) => a.vendor.toLowerCase() != b.vendor.toLowerCase() ? a.vendor.toLowerCase().compareTo(b.vendor.toLowerCase()) : a.name.compareTo(b.name));
      plugins.assignAll(found);
      await _box.write('plugins', [for (final p in found) p.toJson()]);
      if (found.isEmpty && note.value.isEmpty) note.value = 'No instrument plug-ins were found.';
    } catch (e, s) {
      CrashLog.error(e, s, where: 'plugin scan');
      note.value = 'Looking for plug-ins failed: $e';
    } finally {
      scanning.value = false;
    }
  }

  Future<KeysInstrument> load(PluginInfo p) async {
    if (p.format == 'au') {
      final r = await _channel.invokeMapMethod<String, dynamic>('load', {'id': p.id});
      if (r == null || r['handle'] == null) throw 'The Audio Unit "${p.name}" did not start.';
      return AuInstrument(r['handle'] as int, '${p.vendor.isEmpty ? '' : '${p.vendor} · '}${p.name}', hasEditor: r['hasEditor'] == true);
    }
    final lib = _vst3;
    if (lib == null) throw 'VST3 plug-ins need the qsvst3 library (see the README).';
    if (!_vst3Started) {
      if (!lib.start(48000, 256)) throw lib.error();
      _vst3Started = true;
    }
    final id = lib.load(p.path, p.id);
    if (id == 0) throw lib.error();
    return Vst3Instrument(lib, id, '${p.vendor.isEmpty ? '' : '${p.vendor} · '}${p.name}');
  }
}

// ================================================================== Audio Units

class AuInstrument extends KeysInstrument {
  AuInstrument(this.handle, this.name, {required bool hasEditor}) : _hasEditor = hasEditor;

  static const _channel = MethodChannel('qsounds/plugins');

  final int handle;
  @override
  final String name;
  final bool _hasEditor;

  @override
  String get source => 'au';

  void _midi(int s, int a, int b) => _channel.invokeMethod('midi', {'handle': handle, 'status': s, 'd1': a, 'd2': b});

  @override
  void noteOn(int note, int velocity) => _midi(0x90, note, velocity);
  @override
  void noteOff(int note) => _midi(0x80, note, 0);
  @override
  void controller(int number, int value) => _midi(0xB0, number, value);
  @override
  void pitchBend(int value) => _midi(0xE0, value & 0x7F, (value >> 7) & 0x7F);
  @override
  void allNotesOff() => _channel.invokeMethod('allOff', {'handle': handle});
  @override
  set volume(double v) => _channel.invokeMethod('volume', {'handle': handle, 'value': v});
  @override
  bool get hasEditor => _hasEditor;
  @override
  Future<bool> openEditor() async => await _channel.invokeMethod<bool>('editor', {'handle': handle}) ?? false;
  @override
  Future<List<String>> presets() async => (await _channel.invokeListMethod<String>('presets', {'handle': handle})) ?? const [];
  @override
  Future<void> choosePreset(int index) => _channel.invokeMethod('preset', {'handle': handle, 'index': index});
  @override
  Future<void> dispose() => _channel.invokeMethod('unload', {'handle': handle});
}

// ================================================================== VST3

class Vst3Instrument extends KeysInstrument {
  Vst3Instrument(this.lib, this.id, this.name);

  final Vst3Lib lib;
  final int id;
  @override
  final String name;

  @override
  String get source => 'vst3';

  @override
  void noteOn(int note, int velocity) => lib.midi(id, 0x90, note, velocity);
  @override
  void noteOff(int note) => lib.midi(id, 0x80, note, 0);
  @override
  void controller(int number, int value) => lib.midi(id, 0xB0, number, value);
  @override
  void pitchBend(int value) => lib.midi(id, 0xE0, value & 0x7F, (value >> 7) & 0x7F);
  @override
  void allNotesOff() => lib.allNotesOff(id);
  @override
  set volume(double v) => lib.volume(id, v);
  @override
  bool get hasEditor => true;
  @override
  Future<bool> openEditor() async {
    final ok = lib.openEditor(id, name);
    if (!ok) throw lib.error();
    return ok;
  }

  @override
  Future<void> dispose() async => lib.unload(id);
}

/// The qsvst3 library (native/qsvst3), through dart:ffi.
class Vst3Lib {
  Vst3Lib._(this.path, DynamicLibrary l)
      : _scan = l.lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>('qs_vst3_scan'),
        _start = l.lookupFunction<Int32 Function(Double, Int32), int Function(double, int)>('qs_vst3_start'),
        _load = l.lookupFunction<Int32 Function(Pointer<Utf8>, Pointer<Utf8>), int Function(Pointer<Utf8>, Pointer<Utf8>)>('qs_vst3_load'),
        _unload = l.lookupFunction<Void Function(Int32), void Function(int)>('qs_vst3_unload'),
        _midi = l.lookupFunction<Void Function(Int32, Int32, Int32, Int32), void Function(int, int, int, int)>('qs_vst3_midi'),
        _allOff = l.lookupFunction<Void Function(Int32), void Function(int)>('qs_vst3_all_notes_off'),
        _volume = l.lookupFunction<Void Function(Int32, Float), void Function(int, double)>('qs_vst3_volume'),
        _master = l.lookupFunction<Void Function(Float), void Function(double)>('qs_vst3_master'),
        _level = l.lookupFunction<Float Function(), double Function()>('qs_vst3_level'),
        _openEditor = l.lookupFunction<Int32 Function(Int32, Pointer<Utf8>), int Function(int, Pointer<Utf8>)>('qs_vst3_open_editor'),
        _error = l.lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>('qs_vst3_error');

  final String path;
  final Pointer<Utf8> Function() _scan;
  final int Function(double, int) _start;
  final int Function(Pointer<Utf8>, Pointer<Utf8>) _load;
  final void Function(int) _unload;
  final void Function(int, int, int, int) _midi;
  final void Function(int) _allOff;
  final void Function(int, double) _volume;
  final void Function(double) _master;
  final double Function() _level;
  final int Function(int, Pointer<Utf8>) _openEditor;
  final Pointer<Utf8> Function() _error;

  static Vst3Lib open(String path) => Vst3Lib._(path, DynamicLibrary.open(path));

  /// The library next to the app (Windows), in the app bundle, or where native/qsvst3/build_mac.sh
  /// put it (Mac). Returns the paths tried when it is not found.
  static (Vst3Lib?, String) tryOpen() {
    final candidates = <String>[];
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    if (Platform.isWindows) {
      candidates.addAll(['$exeDir\\qsvst3.dll', 'qsvst3.dll']);
    } else if (Platform.isMacOS) {
      final home = Platform.environment['HOME'] ?? '';
      candidates.addAll([
        '$exeDir/../Frameworks/libqsvst3.dylib',
        '$home/Library/Application Support/QsoundsXpro/libqsvst3.dylib',
        'libqsvst3.dylib',
      ]);
    }
    for (final c in candidates) {
      try {
        return (open(c), '');
      } catch (_) {}
    }
    return (null, candidates.join('\n'));
  }

  String scan() => _scan().toDartString();

  bool start(double rate, int block) => _start(rate, block) == 1;

  int load(String pluginPath, String id) {
    final p = pluginPath.toNativeUtf8(), i = id.toNativeUtf8();
    try {
      return _load(p, i);
    } finally {
      malloc.free(p);
      malloc.free(i);
    }
  }

  void unload(int id) => _unload(id);
  void midi(int id, int s, int a, int b) => _midi(id, s, a, b);
  void allNotesOff(int id) => _allOff(id);
  void volume(int id, double v) => _volume(id, v);
  void master(double v) => _master(v);
  double level() => _level();

  bool openEditor(int id, String title) {
    final t = title.toNativeUtf8();
    try {
      return _openEditor(id, t) == 1;
    } finally {
      malloc.free(t);
    }
  }

  String error() => _error().toDartString();
}
