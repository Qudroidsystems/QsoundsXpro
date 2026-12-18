import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

/// The separation model kept on this computer: downloaded once (166 MB), checked, then reused.
///
/// HT-Demucs v4 (Meta, MIT-licensed code) exported to ONNX with fp16-stored weights.
/// The weights' own licence is debated (research use?): check before selling the app with it.
class SeparatorModel {
  SeparatorModel._();

  static const fileName = 'htdemucs_fp16weights.onnx';
  static const bytes = 165612636;
  static const url = 'https://huggingface.co/adowu/htdemucs-onnx/resolve/e6b688a9a9f977e2efaba79d0f18b9b0cfc606ea/htdemucs_fp16weights.onnx';

  /// SHA-256 of the file, so a broken or changed download is never used.
  static const sha256Hex = _sha;

  static Future<File> file() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}models');
    await dir.create(recursive: true);
    return File('${dir.path}${Platform.pathSeparator}$fileName');
  }

  static Future<bool> present() async {
    final f = await file();
    return await f.exists() && await f.length() == bytes;
  }

  static Future<String>? _downloading;

  /// The model's path, downloading it first if needed. [onProgress] gets 0–1. A download cut
  /// off part way carries on from where it stopped next time.
  static Future<String> ensure({void Function(double)? onProgress}) {
    return _downloading ??= _ensure(onProgress).whenComplete(() => _downloading = null);
  }

  static Future<String> _ensure(void Function(double)? onProgress) async {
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

const _sha = 'd05c269d0178d2a72ad484b10b11dd370193fc923201c3b27a99f848745db70a';
