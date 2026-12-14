import 'dart:typed_data';

/// Writes samples (-1…1) as a 16-bit PCM WAV file in memory.
class Wav {
  Wav._();

  static Uint8List encode(Float32List mono, int sampleRate, {int channels = 2}) {
    final frames = mono.length;
    final dataBytes = frames * channels * 2;
    final b = ByteData(44 + dataBytes);
    void str(int at, String s) {
      for (var i = 0; i < s.length; i++) {
        b.setUint8(at + i, s.codeUnitAt(i));
      }
    }

    str(0, 'RIFF');
    b.setUint32(4, 36 + dataBytes, Endian.little);
    str(8, 'WAVE');
    str(12, 'fmt ');
    b.setUint32(16, 16, Endian.little); // fmt chunk size
    b.setUint16(20, 1, Endian.little); // PCM
    b.setUint16(22, channels, Endian.little);
    b.setUint32(24, sampleRate, Endian.little);
    b.setUint32(28, sampleRate * channels * 2, Endian.little); // byte rate
    b.setUint16(32, channels * 2, Endian.little); // block align
    b.setUint16(34, 16, Endian.little); // bits per sample
    str(36, 'data');
    b.setUint32(40, dataBytes, Endian.little);

    var at = 44;
    for (var i = 0; i < frames; i++) {
      final v = (mono[i].clamp(-1.0, 1.0) * 32767).round();
      for (var c = 0; c < channels; c++) {
        b.setInt16(at, v, Endian.little);
        at += 2;
      }
    }
    return b.buffer.asUint8List();
  }
}
