import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../keys/live_synth.dart';

/// A song decoded to stereo at [rate], one list per channel.
class StereoAudio {
  StereoAudio(this.left, this.right, this.rate);

  final Float32List left;
  final Float32List right;
  final int rate;

  int get frames => left.length;
}

/// Decodes audio files with miniaudio (MP3, WAV, FLAC): the copy flutter_soloud already carries on
/// macOS and Linux, or, where that isn't exported (Windows), the one in our qssynth library
/// (native/qssynth/src/qsdecode.cpp).
class AudioDecode {
  AudioDecode._(this._lib, {this.viaQs = false});

  final DynamicLibrary _lib;

  /// Decoding through qssynth's qs_decode_file instead of miniaudio's own calls.
  final bool viaQs;

  static AudioDecode? _instance;

  /// The decoder, or null on a system where it can't be found.
  static AudioDecode? get instance {
    if (_instance != null) return _instance;
    for (final open in _candidates()) {
      try {
        final lib = open();
        lib.lookup('ma_decoder_init_file');
        return _instance = AudioDecode._(lib);
      } catch (_) {}
    }
    for (final path in QsSynthLib.paths()) {
      try {
        final lib = DynamicLibrary.open(path);
        lib.lookup('qs_decode_file');
        return _instance = AudioDecode._(lib, viaQs: true);
      } catch (_) {}
    }
    return null;
  }

  static List<DynamicLibrary Function()> _candidates() => [
        DynamicLibrary.process, // the app: flutter_soloud is already loaded
        if (Platform.isMacOS) ...[
          () => DynamicLibrary.open('flutter_soloud.framework/flutter_soloud'),
          () => DynamicLibrary.open('${File(Platform.resolvedExecutable).parent.parent.path}/Frameworks/flutter_soloud.framework/flutter_soloud'),
        ],
        if (Platform.isLinux) () => DynamicLibrary.open('libflutter_soloud_plugin.so'),
      ];

  late final _init = _lib.lookupFunction<Int32 Function(Pointer<Utf8>, Pointer<Void>, Pointer<Void>), int Function(Pointer<Utf8>, Pointer<Void>, Pointer<Void>)>('ma_decoder_init_file');
  late final _uninit = _lib.lookupFunction<Int32 Function(Pointer<Void>), int Function(Pointer<Void>)>('ma_decoder_uninit');
  late final _read = _lib.lookupFunction<Int32 Function(Pointer<Void>, Pointer<Void>, Uint64, Pointer<Uint64>), int Function(Pointer<Void>, Pointer<Void>, int, Pointer<Uint64>)>(
      'ma_decoder_read_pcm_frames');
  late final _format = _lib.lookupFunction<Int32 Function(Pointer<Void>, Pointer<Int32>, Pointer<Uint32>, Pointer<Uint32>, Pointer<Uint8>, Size),
      int Function(Pointer<Void>, Pointer<Int32>, Pointer<Uint32>, Pointer<Uint32>, Pointer<Uint8>, int)>('ma_decoder_get_data_format');

  // ma_format
  static const _u8 = 1, _s16 = 2, _s24 = 3, _s32 = 4, _f32 = 5;

  /// Decodes [path] to stereo at [rate] (mono is doubled, more channels keep the first two).
  StereoAudio decode(String path, {int rate = 44100}) {
    if (viaQs) return _decodeQs(path, rate);
    // ma_decoder is a few KB; this is plenty, and it is opaque to us.
    final dec = calloc<Uint8>(1 << 18).cast<Void>();
    final p = path.toNativeUtf8();
    final fmt = calloc<Int32>();
    final ch = calloc<Uint32>();
    final sr = calloc<Uint32>();
    final got = calloc<Uint64>();
    const block = 32768;
    Pointer<Uint8>? buf;
    try {
      final r = _init(p, nullptr, dec);
      if (r != 0) throw FormatException('This file could not be opened as audio (error $r).');
      try {
        if (_format(dec, fmt, ch, sr, nullptr, 0) != 0) throw const FormatException('Could not read the audio format.');
        final format = fmt.value, channels = max(1, ch.value), srcRate = sr.value;
        final bytes = switch (format) { _u8 => 1, _s16 => 2, _s24 => 3, _s32 || _f32 => 4, _ => 0 };
        if (bytes == 0 || srcRate <= 0) throw const FormatException('Unsupported audio format.');
        buf = calloc<Uint8>(block * channels * bytes);
        final l = _Growable(), rr = _Growable();
        while (true) {
          _read(dec, buf.cast(), block, got);
          final n = got.value;
          if (n == 0) break;
          final raw = buf.asTypedList(n * channels * bytes);
          final bd = ByteData.sublistView(raw);
          for (var f = 0; f < n; f++) {
            final a = _sample(bd, format, (f * channels) * bytes);
            final b = channels > 1 ? _sample(bd, format, (f * channels + 1) * bytes) : a;
            l.add(a);
            rr.add(b);
          }
          if (n < block) break;
        }
        var left = l.take(), right = rr.take();
        if (srcRate != rate) {
          left = resample(left, srcRate, rate);
          right = resample(right, srcRate, rate);
        }
        return StereoAudio(left, right, rate);
      } finally {
        _uninit(dec);
      }
    } finally {
      calloc.free(dec);
      calloc.free(p);
      calloc.free(fmt);
      calloc.free(ch);
      calloc.free(sr);
      calloc.free(got);
      if (buf != null) calloc.free(buf);
    }
  }

  late final _qsDecode = _lib.lookupFunction<Pointer<Float> Function(Pointer<Utf8>, Int32, Pointer<Uint64>), Pointer<Float> Function(Pointer<Utf8>, int, Pointer<Uint64>)>('qs_decode_file');
  late final _qsFree = _lib.lookupFunction<Void Function(Pointer<Float>), void Function(Pointer<Float>)>('qs_decode_free');
  late final _qsError = _lib.lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>('qs_decode_error');

  /// qssynth decodes and resamples to [rate] itself: interleaved stereo float.
  StereoAudio _decodeQs(String path, int rate) {
    final p = path.toNativeUtf8();
    final frames = calloc<Uint64>();
    try {
      final data = _qsDecode(p, rate, frames);
      if (data == nullptr) throw FormatException(_qsError().toDartString());
      try {
        final n = frames.value;
        final all = data.asTypedList(n * 2);
        final left = Float32List(n), right = Float32List(n);
        for (var i = 0; i < n; i++) {
          left[i] = all[2 * i];
          right[i] = all[2 * i + 1];
        }
        return StereoAudio(left, right, rate);
      } finally {
        _qsFree(data);
      }
    } finally {
      calloc.free(p);
      calloc.free(frames);
    }
  }

  static double _sample(ByteData d, int format, int at) => switch (format) {
        _f32 => d.getFloat32(at, Endian.little),
        _s16 => d.getInt16(at, Endian.little) / 32768.0,
        _s32 => d.getInt32(at, Endian.little) / 2147483648.0,
        _s24 => (((d.getUint8(at + 2) << 24) | (d.getUint8(at + 1) << 16) | (d.getUint8(at) << 8)).toSigned(32)) / 2147483648.0,
        _ => (d.getUint8(at) - 128) / 128.0,
      };

  /// Changes the sample rate with a windowed-sinc (Lanczos) filter, low-passed when going down.
  static Float32List resample(Float32List x, int from, int to) {
    if (from == to || x.isEmpty) return x;
    const a = 8; // lobes each side
    final ratio = to / from;
    final cutoff = min(1.0, ratio); // below the lower Nyquist
    final n = (x.length * ratio).floor();
    final out = Float32List(n);
    final span = (a / cutoff).ceil();
    for (var i = 0; i < n; i++) {
      final t = i / ratio;
      final c = t.floor();
      var sum = 0.0, wsum = 0.0;
      for (var k = c - span + 1; k <= c + span; k++) {
        if (k < 0 || k >= x.length) continue;
        final d = (t - k) * cutoff;
        final w = _lanczos(d, a);
        sum += x[k] * w;
        wsum += w;
      }
      out[i] = wsum == 0 ? 0 : sum / wsum;
    }
    return out;
  }

  static double _lanczos(double d, int a) {
    if (d == 0) return 1;
    if (d.abs() >= a) return 0;
    final pd = pi * d;
    return a * sin(pd) * sin(pd / a) / (pd * pd);
  }
}

/// A Float32List that grows in blocks.
class _Growable {
  final _blocks = <Float32List>[];
  Float32List _cur = Float32List(1 << 20);
  int _n = 0;

  void add(double v) {
    if (_n == _cur.length) {
      _blocks.add(_cur);
      _cur = Float32List(1 << 20);
      _n = 0;
    }
    _cur[_n++] = v;
  }

  Float32List take() {
    final total = _blocks.length * (1 << 20) + _n;
    final out = Float32List(total);
    var at = 0;
    for (final b in _blocks) {
      out.setRange(at, at + b.length, b);
      at += b.length;
    }
    out.setRange(at, at + _n, _cur);
    return out;
  }
}
