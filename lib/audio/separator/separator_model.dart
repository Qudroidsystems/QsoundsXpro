import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

/// A separation model kept on this computer: downloaded once, checked, then reused. Only the
/// model a separation needs is downloaded.
///
/// HT-Demucs v4 (Meta, MIT-licensed code) exported to ONNX with fp16-stored weights.
/// The weights' own licence is debated (research use?): check before selling the app with it.
class SeparatorModel {
  const SeparatorModel._({required this.fileName, required this.bytes, required this.url, required this.sha256Hex, required this.sources});

  /// 4 stems: drums, bass, other, vocals (166 MB).
  static const four = SeparatorModel._(
    fileName: 'htdemucs_fp16weights.onnx',
    bytes: 165612636,
    url: 'https://huggingface.co/adowu/htdemucs-onnx/resolve/e6b688a9a9f977e2efaba79d0f18b9b0cfc606ea/htdemucs_fp16weights.onnx',
    sha256Hex: 'd05c269d0178d2a72ad484b10b11dd370193fc923201c3b27a99f848745db70a',
    sources: ['Drums', 'Bass', 'Other', 'Vocals'],
  );

  /// 6 stems: drums, bass, other, vocals, guitar, piano (HT-Demucs 6s, 136 MB; ONNX export MIT).
  static const six = SeparatorModel._(
    fileName: 'htdemucs_6s_fp16weights.onnx',
    bytes: 136428532,
    url: 'https://huggingface.co/StemSplitio/htdemucs-6s-onnx/resolve/49df9b6989cf2150840ea65b0bef77a2e471b678/htdemucs_6s_fp16weights.onnx',
    sha256Hex: '7ce55792e2231c93fbf92de95f5fd5b3a5e6c89f7db690dfd693e8f1dce56869',
    sources: ['Drums', 'Bass', 'Other', 'Vocals', 'Guitar', 'Piano'],
  );

  static const all = [four, six];

  /// The model for a separation into [stems] stems: 6 needs the 6-stem model; 2 and 4 use the
  /// 4-stem one.
  static SeparatorModel forStems(int stems) => stems == 6 ? six : four;

  final String fileName;
  final int bytes;
  final String url;

  /// SHA-256 of the file, so a broken or changed download is never used.
  final String sha256Hex;

  /// The model's output sources, in its order (input `mix` (1, 2, n), output `stems`
  /// (1, sources, 2, n)).
  final List<String> sources;

  /// Its size for people: "166 MB".
  String get size => '${(bytes / 1e6).round()} MB';

  Future<File> file() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}models');
    await dir.create(recursive: true);
    return File('${dir.path}${Platform.pathSeparator}$fileName');
  }

  Future<bool> present() async {
    final f = await file();
    return await f.exists() && await f.length() == bytes;
  }

  static final _downloading = <String, Future<String>>{};

  /// The model's path, downloading it first if needed. [onProgress] gets 0–1. A download cut
  /// off part way carries on from where it stopped next time.
  Future<String> ensure({void Function(double)? onProgress}) {
    return _downloading[fileName] ??= _ensure(onProgress).whenComplete(() => _downloading.remove(fileName));
  }

  Future<String> _ensure(void Function(double)? onProgress) async {
    final f = await file();
    if (await present()) return f.path;
    final part = File('${f.path}.part');
    final http = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      for (var attempt = 0;; attempt++) {
        try {
          var have = await part.exists() ? await part.length() : 0;
          if (have > bytes) {
            await part.delete();
            have = 0;
          }
          if (have < bytes) {
            final req = await http.getUrl(Uri.parse(url));
            if (have > 0) req.headers.set(HttpHeaders.rangeHeader, 'bytes=$have-');
            final res = await req.close();
            if (res.statusCode == 200) {
              have = 0; // the server sent it all again
            } else if (res.statusCode != 206) {
              throw HttpException('The model download failed (${res.statusCode}).');
            }
            final sink = part.openWrite(mode: have == 0 ? FileMode.write : FileMode.append);
            try {
              await for (final chunk in res.timeout(const Duration(seconds: 45))) {
                sink.add(chunk);
                have += chunk.length;
                onProgress?.call(have / bytes);
              }
            } finally {
              await sink.close();
            }
          }
          if (await part.length() != bytes) throw const HttpException('The model download stopped part way.');
          final digest = await sha256.bind(part.openRead()).first;
          if (digest.toString() != sha256Hex) {
            await part.delete();
            throw const HttpException('The downloaded model was damaged. Try again.');
          }
          await part.rename(f.path);
          return f.path;
        } on SocketException {
          if (attempt >= 4) rethrow;
        } on TimeoutException {
          if (attempt >= 4) rethrow;
        } on HttpException catch (e) {
          if (attempt >= 4 || e.message.contains('damaged')) rethrow;
        }
        await Future<void>.delayed(Duration(seconds: 2 << attempt));
      }
    } finally {
      http.close(force: true);
    }
  }
}
