import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:onnxruntime_v2/onnxruntime_v2.dart';

import 'audio_decode.dart';

/// One finished stem on the device.
class LocalStem {
  const LocalStem(this.name, this.path, this.peaks);

  final String name;
  final String path;
  final List<double> peaks;
}

/// Stem separation on this computer: HT-Demucs v4 (4 or 6 stems) as an ONNX model, run with ONNX
/// Runtime in a background isolate. The song is cut into 7.8 s pieces that overlap by a quarter,
/// and the pieces' stems are cross-faded back together and written straight to WAV files, so a
/// long song never has to fit in memory as stems.
///
/// The models: input `mix` (1, 2, 343980) at 44.1 kHz, output `stems` (1, S, 2, 343980) with
/// S = 4 (drums, bass, other, vocals) or 6 (the same, then guitar, piano).
class Demucs {
  Demucs._();

  static const rate = 44100;
  static const segment = 343980; // 7.8 s
  static const sources = ['Drums', 'Bass', 'Other', 'Vocals'];
  static const sources6 = ['Drums', 'Bass', 'Other', 'Vocals', 'Guitar', 'Piano'];

  /// The files a separation writes, given the model's [modelSources] and the [stems] asked for:
  /// 2 is vocals and everything else added up; otherwise one file per source.
  static List<String> outputNames(List<String> modelSources, int stems) =>
      stems == 2 ? const ['Vocals', 'Instrumental'] : modelSources;

  /// Whether this computer can separate songs (the audio decoder and ONNX Runtime are here).
  static bool get supported => (Platform.isMacOS || Platform.isLinux || Platform.isWindows) && AudioDecode.instance != null;

  /// Separates [input] into [outDir] with the model at [model], whose outputs are
  /// [modelSources] in order. [stems]: as many as the model gives (4 or 6), or 2 (vocals and
  /// instrumental). [onProgress] gets 0–1. Cancel with [cancel].
  static Future<List<LocalStem>> separate({
    required String model,
    required String input,
    required String outDir,
    int stems = 4,
    List<String> modelSources = sources,
    void Function(double)? onProgress,
    Completer<void>? cancel,
  }) async {
    final port = ReceivePort();
    final errors = ReceivePort();
    final done = Completer<List<LocalStem>>();
    final isolate = await Isolate.spawn(
      _work,
      _Job(port.sendPort, model, input, outDir, stems, modelSources),
      onError: errors.sendPort,
      debugName: 'stem separation',
    );
    errors.listen((e) {
      if (!done.isCompleted) done.completeError(Exception(e is List && e.isNotEmpty ? e.first : '$e'));
    });
    port.listen((m) {
      if (m is double) {
        onProgress?.call(m);
      } else if (m is String) {
        if (!done.isCompleted) done.completeError(Exception(m));
      } else if (m is List) {
        if (!done.isCompleted) {
          done.complete([for (final s in m) LocalStem(s[0] as String, s[1] as String, (s[2] as List).cast<double>())]);
        }
      }
    });
    cancel?.future.then((_) {
      if (!done.isCompleted) {
        isolate.kill(priority: Isolate.immediate);
        done.completeError(const SeparationCancelled());
      }
    });
    try {
      return await done.future;
    } finally {
      port.close();
      errors.close();
    }
  }

  static Future<void> _work(_Job job) async {
    try {
      job.port.send(0.0);
      final audio = AudioDecode.instance?.decode(job.input, rate: rate);
      if (audio == null) throw 'This computer can\'t decode audio for separation.';
      job.port.send(0.03);
      final out = _run(job, audio);
      job.port.send(out);
    } catch (e) {
      job.port.send(e is String ? e : 'Separation failed: $e');
    }
  }

  static List<List<Object>> _run(_Job job, StereoAudio audio) {
    OrtEnv.instance.init();
    final opts = OrtSessionOptions()
      ..setIntraOpNumThreads(max(1, Platform.numberOfProcessors - 1))
      ..setSessionGraphOptimizationLevel(GraphOptimizationLevel.ortEnableAll);
    final session = OrtSession.fromFile(File(job.model), opts);
    final runOpts = OrtRunOptions();

    final total = audio.frames;
    const overlap = segment ~/ 4;
    const stride = segment - overlap;
    final chunks = max(1, (total + stride - 1) ~/ stride);
    final window = Float32List(segment)..fillRange(0, segment, 1);
    for (var i = 0; i < overlap; i++) {
      final f = i / (overlap - 1);
      window[i] = f;
      window[segment - 1 - i] = f;
    }

    // What gets written: every source, or vocals + everything else.
    final n = job.sources.length;
    final vocals = job.sources.indexOf('Vocals');
    if (vocals < 0) throw 'The separator has no vocals output.';
    final names = outputNames(job.sources, job.stems);
    final writers = [for (final n in names) _WavWriter('${job.outDir}${Platform.pathSeparator}$n.wav', total)];

    // Running sums for the piece being built (cross-fades span two pieces).
    final acc = [for (var s = 0; s < n; s++) [Float32List(segment), Float32List(segment)]];
    final weight = Float32List(segment);
    final input = Float32List(2 * segment);
    final data = calloc<Pointer<Void>>();
    final getData = OrtEnv.instance.ortApiPtr.ref.GetTensorMutableData
        .cast<NativeFunction<Pointer<Void> Function(Pointer<Void>, Pointer<Pointer<Void>>)>>()
        .asFunction<Pointer<Void> Function(Pointer<Void>, Pointer<Pointer<Void>>)>();

    try {
      for (var c = 0; c < chunks; c++) {
        final start = c * stride;
        final end = min(start + segment, total);
        final len = end - start;
        input.fillRange(0, input.length, 0);
        input.setRange(0, len, audio.left, start);
        input.setRange(segment, segment + len, audio.right, start);

        final tensor = OrtValueTensor.createTensorWithDataList(input, [1, 2, segment]);
        final outs = session.run(runOpts, {'mix': tensor});
        tensor.release();
        final out = outs.first!;
        final status = getData(Pointer<Void>.fromAddress(out.address), data);
        if (status.address != 0) throw 'The separator could not read its result.';
        final stems = data.value.cast<Float>().asTypedList(n * 2 * segment);
        for (var s = 0; s < n; s++) {
          for (var ch = 0; ch < 2; ch++) {
            final a = acc[s][ch];
            final base = (s * 2 + ch) * segment;
            for (var i = 0; i < len; i++) {
              a[i] += stems[base + i] * window[i];
            }
          }
        }
        for (var i = 0; i < len; i++) {
          weight[i] += window[i];
        }
        for (final o in outs) {
          o?.release();
        }

        // Everything before the next piece's start is final: write it, then slide along.
        final last = c == chunks - 1;
        final ready = last ? len : stride;
        _write(writers, acc, weight, ready, job.stems, vocals);
        if (!last) {
          for (var s = 0; s < n; s++) {
            for (var ch = 0; ch < 2; ch++) {
              final a = acc[s][ch];
              a.setRange(0, segment - stride, a, stride);
              a.fillRange(segment - stride, segment, 0);
            }
          }
          weight.setRange(0, segment - stride, weight, stride);
          weight.fillRange(segment - stride, segment, 0);
        }
        job.port.send(0.03 + 0.97 * (c + 1) / chunks);
      }
      return [for (var i = 0; i < names.length; i++) [names[i], writers[i].path, writers[i].finish()]];
    } catch (_) {
      for (final w in writers) {
        w.abandon();
      }
      rethrow;
    } finally {
      calloc.free(data);
      runOpts.release();
      session.release();
      opts.release();
    }
  }

  static void _write(List<_WavWriter> writers, List<List<Float32List>> acc, Float32List weight, int n, int stems, int vocals) {
    for (var w = 0; w < writers.length; w++) {
      final l = Float32List(n), r = Float32List(n);
      for (var i = 0; i < n; i++) {
        final k = max(weight[i], 1e-8);
        if (stems == 2) {
          // Vocals, or all the others added up.
          var a = 0.0, b = 0.0;
          for (var s = 0; s < acc.length; s++) {
            if ((s == vocals) != (w == 0)) continue;
            a += acc[s][0][i];
            b += acc[s][1][i];
          }
          l[i] = a / k;
          r[i] = b / k;
        } else {
          l[i] = acc[w][0][i] / k;
          r[i] = acc[w][1][i] / k;
        }
      }
      writers[w].add(l, r);
    }
  }
}

class SeparationCancelled implements Exception {
  const SeparationCancelled();

  @override
  String toString() => 'Separation cancelled.';
}

class _Job {
  const _Job(this.port, this.model, this.input, this.outDir, this.stems, this.sources);

  final SendPort port;
  final String model;
  final String input;
  final String outDir;
  final int stems;

  /// The model's outputs, in order.
  final List<String> sources;
}

/// Writes 16-bit stereo WAV as it goes, and keeps a 800-point waveform outline.
class _WavWriter {
  _WavWriter(this.path, int totalFrames) : _per = max(1, (totalFrames / _peakCount).ceil()) {
    _f = File('$path.part').openSync(mode: FileMode.write);
    _f.writeFromSync(Uint8List(44)); // the header, filled in at the end
  }

  static const _peakCount = 800;

  final String path;
  final int _per;
  late final RandomAccessFile _f;
  int _frames = 0;
  final _peaks = <double>[];
  double _peak = 0;
  int _inPeak = 0;

  void add(Float32List l, Float32List r) {
    final out = Int16List(l.length * 2);
    for (var i = 0; i < l.length; i++) {
      final a = l[i].clamp(-1.0, 1.0), b = r[i].clamp(-1.0, 1.0);
      out[2 * i] = (a * 32767).round();
      out[2 * i + 1] = (b * 32767).round();
      final m = max(a.abs(), b.abs());
      if (m > _peak) _peak = m;
      if (++_inPeak == _per) {
        _peaks.add(_peak);
        _peak = 0;
        _inPeak = 0;
      }
    }
    _f.writeFromSync(out.buffer.asUint8List());
    _frames += l.length;
  }

  /// Closes the file and returns its waveform outline (0–1).
  List<double> finish() {
    if (_inPeak > 0) _peaks.add(_peak);
    final data = _frames * 4;
    final h = ByteData(44);
    void tag(int at, String s) {
      for (var i = 0; i < 4; i++) {
        h.setUint8(at + i, s.codeUnitAt(i));
      }
    }

    tag(0, 'RIFF');
    h.setUint32(4, 36 + data, Endian.little);
    tag(8, 'WAVE');
    tag(12, 'fmt ');
    h.setUint32(16, 16, Endian.little);
    h.setUint16(20, 1, Endian.little); // PCM
    h.setUint16(22, 2, Endian.little);
    h.setUint32(24, Demucs.rate, Endian.little);
    h.setUint32(28, Demucs.rate * 4, Endian.little);
    h.setUint16(32, 4, Endian.little);
    h.setUint16(34, 16, Endian.little);
    tag(36, 'data');
    h.setUint32(40, data, Endian.little);
    _f.setPositionSync(0);
    _f.writeFromSync(h.buffer.asUint8List());
    _f.closeSync();
    File('$path.part').renameSync(path);
    final top = _peaks.fold<double>(0, max);
    return [for (final p in _peaks) top > 0 ? p / top : 0.0];
  }

  void abandon() {
    try {
      _f.closeSync();
    } catch (_) {}
    try {
      File('$path.part').deleteSync();
    } catch (_) {}
  }
}
