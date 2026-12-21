import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:path_provider/path_provider.dart';

import '../../services/crash_log.dart';
import '../wav_reader.dart';

/// A wavetable for the live synth: single cycles ("frames") of [size] samples that the
/// oscillator's position moves through.
class Wavetable {
  Wavetable._(this.samples) : frames = samples.length ~/ size;

  /// Samples per frame and the most frames kept: QS_WT_SIZE and QS_WT_FRAMES in native/qssynth.
  static const size = 2048, maxFrames = 64;

  final Float32List samples;
  final int frames;

  /// The sound at [position] (0…1), blended between frames as the engine does, for drawing.
  double at(double position, int i) {
    final p = position.clamp(0.0, 1.0) * (frames - 1);
    final a = min(p.floor(), frames - 1), b = min(a + 1, frames - 1);
    final f = p - a;
    return samples[a * size + i] * (1 - f) + samples[b * size + i] * f;
  }

  /// Reads a wavetable file: Surge's .wt, or a WAV whose frame length is marked in the file (as
  /// Serum and Surge do) or can be told from its length. Throws a message for the player when it isn't one.
  static Wavetable parse(Uint8List b) {
    if (b.length >= 12 && String.fromCharCodes(b, 0, 4) == 'vawt') return _surge(b);
    final info = WavReader.info(b);
    if (info == null) throw 'This is not a wavetable: choose a WAV or Surge .wt file.';
    final x = WavReader.mono(b)!;
    if (x.isEmpty) throw 'This file has no sound in it.';
    return _cut(x, _marked(b) ?? _guess(x.length));
  }

  static Wavetable _surge(Uint8List b) {
    final d = ByteData.sublistView(b);
    final len = d.getUint32(4, Endian.little), count = d.getUint16(8, Endian.little), flags = d.getUint16(10, Endian.little);
    final int16 = flags & 4 != 0;
    if (len < 2 || len > 1 << 16 || count < 1 || 12 + len * count * (int16 ? 2 : 4) > b.length) throw 'This .wt file is damaged.';
    final x = Float32List(len * count);
    for (var i = 0; i < x.length; i++) {
      x[i] = int16 ? d.getInt16(12 + i * 2, Endian.little) / 32768 : d.getFloat32(12 + i * 4, Endian.little);
    }
    return _cut(x, len);
  }

  /// The frame length written in the file: Serum's "clm " chunk ("<!>2048 …") or Surge's "srge".
  static int? _marked(Uint8List b) {
    final d = ByteData.sublistView(b);
    var at = 12;
    while (at + 8 <= b.length) {
      final id = String.fromCharCodes(b, at, at + 4), n = d.getUint32(at + 4, Endian.little), body = at + 8;
      final end = min(body + n, b.length);
      int? len;
      if (id == 'clm ') {
        len = int.tryParse(RegExp(r'^<!>(\d+)').firstMatch(String.fromCharCodes(b, body, end))?.group(1) ?? '');
      } else if (id == 'srge' && end - body >= 8) {
        len = d.getUint32(body + 4, Endian.little);
      }
      if (len != null && len >= 2 && len <= 1 << 16) return len;
      at = body + n + (n.isOdd ? 1 : 0);
    }
    return null;
  }

  static int _guess(int n) {
    if (n <= 1 << 19) {
      if (n % size == 0) return size;
      if (n <= 4096) return n; // one cycle of any length
      for (final len in const [1024, 512, 256]) {
        if (n % len == 0) return len;
      }
    }
    throw 'This looks like a recording, not a wavetable. Wavetables are made of single cycles, usually 2048 samples each.';
  }

  static Wavetable _cut(Float32List x, int len) {
    final count = x.length ~/ len;
    if (count < 1) throw 'This wavetable is shorter than one cycle.';
    final keep = min(count, maxFrames);
    final out = Float32List(keep * size);
    var peak = 0.0;
    for (var k = 0; k < keep; k++) {
      // Longer tables: frames picked evenly, the first and last kept.
      final from = (keep == 1 ? 0 : (k * (count - 1) / (keep - 1)).round()) * len;
      for (var i = 0; i < size; i++) {
        final v = len == size ? x[from + i] : _read(x, from, len, i * len / size);
        out[k * size + i] = v.isFinite ? v : 0;
        peak = max(peak, out[k * size + i].abs());
      }
    }
    if (peak < 1e-5) throw 'This wavetable is silent.';
    for (var i = 0; i < out.length; i++) {
      out[i] /= peak;
    }
    return Wavetable._(out);
  }

  /// The cycle at [from] read between samples (cubic, going round at its ends).
  static double _read(Float32List x, int from, int len, double p) {
    final i = p.floor();
    final f = p - i;
    double s(int k) => x[from + (i + k) % len];
    final a = s(len - 1), b = s(0), c = s(1), d = s(2);
    return b + 0.5 * f * (c - a + f * (2 * a - 5 * b + 4 * c - d + f * (3 * (b - c) + d - a)));
  }
}

/// The player's wavetable files, kept in the app's own folder; patches name them by file name.
class WavetableLibrary {
  WavetableLibrary._();

  static final WavetableLibrary to = WavetableLibrary._();

  /// File names, sorted.
  final RxList<String> files = <String>[].obs;

  final _cache = <String, Future<Wavetable?>>{};
  Directory? _dir;

  Future<Directory> _folder() async {
    if (_dir != null) return _dir!;
    final d = Directory('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}wavetables');
    await d.create(recursive: true);
    return _dir = d;
  }

  static String _name(String path) => path.split(RegExp(r'[\\/]')).last;
  static bool _isTable(String name) => RegExp(r'\.(wav|wt)$', caseSensitive: false).hasMatch(name);

  /// The name without its extension.
  static String title(String file) => file.replaceAll(RegExp(r'\.(wav|wt)$', caseSensitive: false), '');

  Future<void> refresh() async {
    try {
      final list = [await for (final f in (await _folder()).list()) if (f is File && _isTable(f.path)) _name(f.path)];
      files.assignAll(list..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase())));
    } catch (e, s) {
      CrashLog.error(e, s, where: 'wavetables');
    }
  }

  /// Copies a file into the library and returns its name there. Throws a message when it isn't a wavetable.
  Future<String> add(String path) async {
    if (await File(path).length() > 64 << 20) throw 'This file is too big to be a wavetable.';
    return addBytes(_name(path), await File(path).readAsBytes());
  }

  /// The same for a file's contents, as [name].
  Future<String> addBytes(String name, Uint8List bytes) async {
    final base = _name(name).replaceAll(RegExp(r'[:*?"<>|\x00-\x1f]'), '_'), dot = base.lastIndexOf('.');
    if (!_isTable(base)) throw 'This is not a wavetable: choose a WAV or Surge .wt file.';
    final table = await Isolate.run(() => Wavetable.parse(bytes));
    final dir = await _folder();
    for (var n = 1;; n++) {
      final name = n == 1 ? base : '${base.substring(0, dot)} $n${base.substring(dot)}';
      final f = File('${dir.path}${Platform.pathSeparator}$name');
      if (await f.exists()) {
        if (!listEquals(await f.readAsBytes(), bytes)) continue; // another table with this name
      } else {
        // Under another name until it is whole, so a full disk never leaves half a table.
        final part = File('${f.path}.part');
        try {
          await part.writeAsBytes(bytes, flush: true);
          await part.rename(f.path);
        } catch (e, s) {
          CrashLog.error(e, s, where: 'wavetable copy');
          if (await part.exists()) await part.delete();
          throw 'The wavetable could not be saved. Check that the disk has free space.';
        }
      }
      _cache[name] = Future.value(table);
      await refresh();
      return name;
    }
  }

  /// The file [file] itself, or null when it is missing.
  Future<Uint8List?> bytes(String file) async {
    final f = File('${(await _folder()).path}${Platform.pathSeparator}${_name(file)}');
    return await f.exists() ? await f.readAsBytes() : null;
  }

  /// The table in [file], or null when it is missing or can't be read.
  Future<Wavetable?> load(String file) => _cache[file] ??= _load(file);

  Future<Wavetable?> _load(String file) async {
    try {
      final f = File('${(await _folder()).path}${Platform.pathSeparator}${_name(file)}');
      if (!await f.exists()) {
        _cache.remove(file); // it may be added later
        return null;
      }
      final bytes = await f.readAsBytes();
      return await Isolate.run(() => Wavetable.parse(bytes));
    } catch (e, s) {
      CrashLog.error(e, s, where: 'wavetable $file');
      return null;
    }
  }
}
