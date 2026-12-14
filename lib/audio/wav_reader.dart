import 'dart:math';
import 'dart:typed_data';

/// What a WAV file's header says.
class WavInfo {
  const WavInfo({required this.sampleRate, required this.channels, required this.bitDepth, required this.frames, required this.format, required this.dataOffset});

  final int sampleRate;
  final int channels;
  final int bitDepth;
  final int frames;

  /// 1 = integer PCM, 3 = float.
  final int format;
  final int dataOffset;

  int get durationMs => sampleRate == 0 ? 0 : (frames * 1000 / sampleRate).round();
}

/// Reads WAV files: the header (for the library) and the samples (for kits and waveforms).
/// 8/16/24/32-bit integer and 32-bit float, any number of channels.
class WavReader {
  WavReader._();

  static WavInfo? info(Uint8List b) {
    if (b.length < 44) return null;
    final d = ByteData.sublistView(b);
    String tag(int at) => String.fromCharCodes(b.sublist(at, at + 4));
    if (tag(0) != 'RIFF' || tag(8) != 'WAVE') return null;
    var at = 12;
    int? rate, channels, bits, format;
    while (at + 8 <= b.length) {
      final id = tag(at);
      final size = d.getUint32(at + 4, Endian.little);
      final body = at + 8;
      if (id == 'fmt ' && body + 16 <= b.length) {
        format = d.getUint16(body, Endian.little);
        channels = d.getUint16(body + 2, Endian.little);
        rate = d.getUint32(body + 4, Endian.little);
        bits = d.getUint16(body + 14, Endian.little);
        // WAVE_FORMAT_EXTENSIBLE: the real format is in the sub-format GUID.
        if (format == 0xFFFE && body + 26 <= b.length) format = d.getUint16(body + 24, Endian.little);
      } else if (id == 'data' && rate != null && channels != null && bits != null) {
        final dataSize = min(size, b.length - body);
        final frames = channels == 0 || bits == 0 ? 0 : dataSize ~/ (channels * (bits ~/ 8));
        return WavInfo(sampleRate: rate, channels: channels, bitDepth: bits, frames: frames, format: format ?? 1, dataOffset: body);
      }
      at = body + size + (size.isOdd ? 1 : 0);
    }
    return null;
  }

  /// The sound as mono samples (-1…1), channels averaged.
  static Float32List? mono(Uint8List b) {
    final i = info(b);
    if (i == null || i.channels == 0) return null;
    final d = ByteData.sublistView(b);
    final bytes = i.bitDepth ~/ 8;
    final out = Float32List(i.frames);
    var at = i.dataOffset;
    for (var f = 0; f < i.frames; f++) {
      var sum = 0.0;
      for (var c = 0; c < i.channels; c++) {
        double v;
        if (i.format == 3 && bytes == 4) {
          v = d.getFloat32(at, Endian.little);
        } else {
          v = switch (bytes) {
            1 => (d.getUint8(at) - 128) / 128,
            2 => d.getInt16(at, Endian.little) / 32768,
            3 => (((d.getUint8(at + 2) << 24) | (d.getUint8(at + 1) << 16) | (d.getUint8(at) << 8)).toSigned(32)) / 2147483648,
            4 => d.getInt32(at, Endian.little) / 2147483648,
            _ => 0.0,
          };
        }
        sum += v;
        at += bytes;
      }
      out[f] = sum / i.channels;
    }
    return out;
  }

  /// [samples] at [from] Hz, resampled to [to] Hz (linear).
  static Float32List resample(Float32List samples, int from, int to) {
    if (from == to || from <= 0) return samples;
    final ratio = from / to;
    final n = (samples.length / ratio).floor();
    final out = Float32List(n);
    for (var i = 0; i < n; i++) {
      final x = i * ratio;
      final a = x.floor();
      final f = x - a;
      final b = a + 1 < samples.length ? samples[a + 1] : 0.0;
      out[i] = samples[a] * (1 - f) + b * f;
    }
    return out;
  }
}
