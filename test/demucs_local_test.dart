// Separates a real song on this computer. Needs the model and a song, so it only runs when
// asked: QS_DEMUCS_MODEL=/path/htdemucs_fp16weights.onnx QS_DEMUCS_SONG=/path/song.mp3
// (and QS_DEMUCS_MODEL6=/path/htdemucs_6s_fp16weights.onnx for 6 stems)
// with DYLD_LIBRARY_PATH (ONNX Runtime) and DYLD_FRAMEWORK_PATH (flutter_soloud) set.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:qsounds_xpro/audio/separator/audio_decode.dart';
import 'package:qsounds_xpro/audio/separator/demucs.dart';
import 'package:qsounds_xpro/audio/separator/separator_model.dart';
import 'package:qsounds_xpro/services/stems_service.dart';
import 'package:qsounds_xpro/data/song.dart';

void main() {
  final model = Platform.environment['QS_DEMUCS_MODEL'];
  final song = Platform.environment['QS_DEMUCS_SONG'];
  final model6 = Platform.environment['QS_DEMUCS_MODEL6'];

  test('the model table: each model its own file, pinned url, size and hash', () {
    expect(SeparatorModel.all.map((m) => m.fileName).toSet().length, SeparatorModel.all.length);
    for (final m in SeparatorModel.all) {
      expect(m.url, matches(RegExp(r'^https://huggingface\.co/[^/]+/[^/]+/resolve/[0-9a-f]{40}/')));
      expect(m.url.endsWith('/${m.fileName}'), isTrue);
      expect(m.sha256Hex, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(m.bytes, greaterThan(100000000));
      expect(m.sources, contains('Vocals'));
    }
    expect(SeparatorModel.four.sources, Demucs.sources);
    expect(SeparatorModel.six.sources, Demucs.sources6);
    expect(SeparatorModel.four.size, '166 MB');
  });

  test('stem counts pick the model and name the files', () {
    expect(SeparatorModel.forStems(2), same(SeparatorModel.four));
    expect(SeparatorModel.forStems(4), same(SeparatorModel.four));
    expect(SeparatorModel.forStems(6), same(SeparatorModel.six));
    expect(Demucs.outputNames(SeparatorModel.forStems(6).sources, 6), ['Drums', 'Bass', 'Other', 'Vocals', 'Guitar', 'Piano']);
    expect(Demucs.outputNames(SeparatorModel.forStems(4).sources, 4), ['Drums', 'Bass', 'Other', 'Vocals']);
    expect(Demucs.outputNames(SeparatorModel.forStems(2).sources, 2), ['Vocals', 'Instrumental']);
  });

  test('resampling keeps a tone at the same pitch and length', () {
    final x = Float32List(48000);
    for (var i = 0; i < x.length; i++) {
      x[i] = (i % 48 < 24) ? 0.5 : -0.5; // 1 kHz square at 48 kHz
    }
    final y = AudioDecode.resample(x, 48000, 44100);
    expect(y.length, 44100);
    var crossings = 0;
    for (var i = 1; i < y.length; i++) {
      if ((y[i - 1] < 0) != (y[i] < 0)) crossings++;
    }
    expect(crossings, inInclusiveRange(1990, 2010)); // still 1 kHz
  });

  test('key from chords: the chord heard longest', () {
    expect(StemsService.keyFromChords(const [ChordSpan(0, 10, 'Am'), ChordSpan(10, 14, 'F'), ChordSpan(14, 30, 'Am7')]), 'A Minor');
    expect(StemsService.keyFromChords(const [ChordSpan(0, 10, 'Ebmaj7'), ChordSpan(10, 12, 'Cm')]), 'Eb Major');
    expect(StemsService.keyFromChords(const []), isNull);
  });

  test('separates a real song on this computer', () async {
    final out = Directory.systemTemp.createTempSync('demucs');
    final t = Stopwatch()..start();
    var last = 0.0;
    final stems = await Demucs.separate(model: model!, input: song!, outDir: out.path, onProgress: (p) => last = p);
    // ignore: avoid_print
    print('separated in ${t.elapsed.inSeconds}s into ${out.path}: ${stems.map((s) => '${s.name} ${File(s.path).lengthSync() ~/ 1024} KB').join(', ')}');
    expect(last, closeTo(1, 1e-9));
    expect(stems.map((s) => s.name), ['Drums', 'Bass', 'Other', 'Vocals']);
    for (final s in stems) {
      expect(File(s.path).existsSync(), isTrue);
      expect(s.peaks, isNotEmpty);
    }
  }, skip: model == null || song == null ? 'set QS_DEMUCS_MODEL and QS_DEMUCS_SONG' : false, timeout: const Timeout(Duration(minutes: 30)));

  test('separates a real song into 6 stems on this computer', () async {
    final out = Directory.systemTemp.createTempSync('demucs6');
    final t = Stopwatch()..start();
    final stems = await Demucs.separate(model: model6!, input: song!, outDir: out.path, stems: 6, modelSources: SeparatorModel.six.sources);
    // ignore: avoid_print
    print('separated in ${t.elapsed.inSeconds}s into ${out.path}: ${stems.map((s) => '${s.name} ${File(s.path).lengthSync() ~/ 1024} KB').join(', ')}');
    expect(stems.map((s) => s.name), SeparatorModel.six.sources);
    for (final s in stems) {
      expect(File(s.path).existsSync(), isTrue);
      expect(s.peaks, isNotEmpty);
    }
  }, skip: model6 == null || song == null ? 'set QS_DEMUCS_MODEL6 and QS_DEMUCS_SONG' : false, timeout: const Timeout(Duration(minutes: 30)));
}
