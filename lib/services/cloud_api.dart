import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// An error from the Qsounds server, with a message that can be shown as it is.
class CloudError implements Exception {
  const CloudError(this.status, this.code, this.message, {this.errors = const {}});

  final int status; // 0 = could not reach the server
  final String code;
  final String message;

  /// Form errors by field ("email": ["…"]), from validation failures.
  final Map<String, List<String>> errors;

  bool get signedOut => status == 401;
  bool get offline => status == 0;

  String? field(String name) => errors[name]?.firstOrNull;

  @override
  String toString() => message;
}

/// One answer from the server: what the envelope's "data", "message" and "meta" held.
class CloudResponse {
  const CloudResponse(this.data, {this.message, this.meta = const {}});

  final dynamic data;
  final String? message;
  final Map<String, dynamic> meta;

  Map<String, dynamic> get map => data is Map ? Map<String, dynamic>.from(data as Map) : const {};
  List<dynamic> get list => data is List ? data as List : const [];
}

/// Talks to the Qsounds server (Laravel, /api/v1): JSON over HTTPS with a Sanctum bearer token.
///
/// Every answer uses one envelope:
///   { "success": true,  "message": "…", "data": …, "meta": {…} }
///   { "success": false, "message": "…", "code": "…", "errors": {…} }
class CloudApi {
  CloudApi(String serverUrl, {this.token}) : base = apiBase(serverUrl);

  /// ".../api/v1" for a server address: "qsounds.app", "https://qsounds.app/", ".../api".
  static String apiBase(String typed) {
    var u = typed.trim();
    if (u.isEmpty) return '';
    if (!u.startsWith('http://') && !u.startsWith('https://')) u = 'https://$u';
    u = u.replaceAll(RegExp(r'/+$'), '');
    if (u.endsWith('/api/v1')) return u;
    if (u.endsWith('/api')) return '$u/v1';
    return '$u/api/v1';
  }

  final String base;
  String? token;

  static final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..idleTimeout = const Duration(seconds: 20);

  Future<CloudResponse> get(String path, {Map<String, String>? query}) => _send('GET', path, query: query);
  Future<CloudResponse> post(String path, [Map<String, dynamic>? body]) => _send('POST', path, body: body ?? const {});
  Future<CloudResponse> put(String path, Map<String, dynamic> body) => _send('PUT', path, body: body);
  Future<CloudResponse> patch(String path, Map<String, dynamic> body) => _send('PATCH', path, body: body);
  Future<CloudResponse> delete(String path, [Map<String, dynamic>? body]) => _send('DELETE', path, body: body);

  /// Sends a file (multipart form) with some text fields; [onProgress] gets 0–1 while uploading.
  Future<CloudResponse> upload(String path, File file, {String field = 'file', Map<String, String> fields = const {}, void Function(double)? onProgress}) async {
    if (base.isEmpty) throw const CloudError(0, 'no_server', 'No Qsounds server is set up.');
    try {
      final boundary = '----qsounds${DateTime.now().microsecondsSinceEpoch}';
      final name = file.uri.pathSegments.isEmpty ? 'audio' : file.uri.pathSegments.last;
      final head = StringBuffer();
      fields.forEach((k, v) {
        head.write('--$boundary\r\nContent-Disposition: form-data; name="$k"\r\n\r\n$v\r\n');
      });
      head.write('--$boundary\r\nContent-Disposition: form-data; name="$field"; filename="${name.replaceAll('"', '')}"\r\nContent-Type: application/octet-stream\r\n\r\n');
      final headBytes = utf8.encode(head.toString());
      final tailBytes = utf8.encode('\r\n--$boundary--\r\n');
      final size = await file.length();

      final req = await _http.openUrl('POST', Uri.parse('$base$path')).timeout(const Duration(seconds: 15));
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (token != null) req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      req.headers.contentType = ContentType('multipart', 'form-data', parameters: {'boundary': boundary});
      req.contentLength = headBytes.length + size + tailBytes.length;
      req.add(headBytes);
      var sent = 0;
      await for (final chunk in file.openRead()) {
        req.add(chunk);
        sent += chunk.length;
        onProgress?.call(size == 0 ? 1 : sent / size);
      }
      req.add(tailBytes);
      final res = await req.close().timeout(const Duration(minutes: 5));
      return _read(res);
    } on CloudError {
      rethrow;
    } on SocketException {
      throw const CloudError(0, 'offline', 'You are offline, or the Qsounds server cannot be reached.');
    } on TimeoutException {
      throw const CloudError(0, 'timeout', 'The upload took too long. Check the internet connection.');
    }
  }

  /// Sends a file as the raw request body (no multipart form): the other fields go in the query,
  /// the file name in an X-Filename header. For hosts whose firewall refuses multipart uploads.
  Future<CloudResponse> uploadRaw(String path, File file, {Map<String, String> fields = const {}, void Function(double)? onProgress}) async {
    if (base.isEmpty) throw const CloudError(0, 'no_server', 'No Qsounds server is set up.');
    try {
      final name = file.uri.pathSegments.isEmpty ? 'audio' : file.uri.pathSegments.last;
      final size = await file.length();
      var uri = Uri.parse('$base$path');
      if (fields.isNotEmpty) uri = uri.replace(queryParameters: {...uri.queryParameters, ...fields});
      final req = await _http.openUrl('POST', uri).timeout(const Duration(seconds: 15));
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (token != null) req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      req.headers.contentType = ContentType('application', 'octet-stream');
      req.headers.set('X-Filename', Uri.encodeComponent(name));
      req.contentLength = size;
      var sent = 0;
      await for (final chunk in file.openRead()) {
        req.add(chunk);
        sent += chunk.length;
        onProgress?.call(size == 0 ? 1 : sent / size);
      }
      final res = await req.close().timeout(const Duration(minutes: 5));
      return _read(res);
    } on CloudError {
      rethrow;
    } on SocketException {
      throw const CloudError(0, 'offline', 'You are offline, or the Qsounds server cannot be reached.');
    } on TimeoutException {
      throw const CloudError(0, 'timeout', 'The upload took too long. Check the internet connection.');
    }
  }

  /// Downloads [url] (a full URL from the server, or a path under the API) to [to].
  Future<void> download(String url, File to, {void Function(double)? onProgress}) async {
    final uri = url.startsWith('http') ? Uri.parse(url) : Uri.parse('$base$url');
    try {
      final req = await _http.getUrl(uri).timeout(const Duration(seconds: 15));
      if (token != null) req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      final res = await req.close().timeout(const Duration(minutes: 5));
      if (res.statusCode >= 400) throw CloudError(res.statusCode, 'download_failed', 'Could not download a stem (${res.statusCode}).');
      await to.parent.create(recursive: true);
      final part = File('${to.path}.part');
      final sink = part.openWrite();
      final total = res.contentLength;
      var got = 0;
      await for (final chunk in res) {
        sink.add(chunk);
        got += chunk.length;
        if (total > 0) onProgress?.call(got / total);
      }
      await sink.close();
      await part.rename(to.path);
    } on CloudError {
      rethrow;
    } on SocketException {
      throw const CloudError(0, 'offline', 'You are offline, or the Qsounds server cannot be reached.');
    }
  }

  Future<CloudResponse> _read(HttpClientResponse res) async {
    final text = await res.transform(utf8.decoder).join();
    Map<String, dynamic> j;
    try {
      final decoded = text.isEmpty ? <String, dynamic>{} : jsonDecode(text);
      j = decoded is Map ? Map<String, dynamic>.from(decoded) : <String, dynamic>{'data': decoded};
    } catch (_) {
      throw _notJson(res.statusCode, text);
    }
    if (res.statusCode >= 400 || j['success'] == false) {
      throw CloudError(res.statusCode >= 400 ? res.statusCode : 422, j['code']?.toString() ?? 'error',
          j['message']?.toString() ?? 'The server said no (${res.statusCode}).', errors: _errors(j['errors']));
    }
    return CloudResponse(j['data'], message: j['message']?.toString(), meta: j['meta'] is Map ? Map<String, dynamic>.from(j['meta'] as Map) : const {});
  }

  Future<CloudResponse> _send(String method, String path, {Map<String, dynamic>? body, Map<String, String>? query}) async {
    if (base.isEmpty) throw const CloudError(0, 'no_server', 'No Qsounds server is set up.');
    try {
      var uri = Uri.parse('$base$path');
      if (query != null && query.isNotEmpty) uri = uri.replace(queryParameters: {...uri.queryParameters, ...query});
      final req = await _http.openUrl(method, uri).timeout(const Duration(seconds: 12));
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (token != null) req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      if (body != null) {
        final bytes = utf8.encode(jsonEncode(body));
        req.headers.contentType = ContentType.json;
        req.contentLength = bytes.length;
        req.add(bytes);
      }
      final res = await req.close().timeout(const Duration(seconds: 30));
      final text = await res.transform(utf8.decoder).join();
      Map<String, dynamic> j;
      try {
        final decoded = text.isEmpty ? <String, dynamic>{} : jsonDecode(text);
        j = decoded is Map ? Map<String, dynamic>.from(decoded) : <String, dynamic>{'data': decoded};
      } catch (_) {
        throw _notJson(res.statusCode, text);
      }
      if (res.statusCode >= 400 || j['success'] == false) {
        throw CloudError(
          res.statusCode >= 400 ? res.statusCode : 422,
          j['code']?.toString() ?? 'error',
          j['message']?.toString() ?? 'The server said no (${res.statusCode}).',
          errors: _errors(j['errors']),
        );
      }
      return CloudResponse(
        j['data'],
        message: j['message']?.toString(),
        meta: j['meta'] is Map ? Map<String, dynamic>.from(j['meta'] as Map) : const {},
      );
    } on CloudError {
      rethrow;
    } on TimeoutException {
      throw const CloudError(0, 'timeout', 'The server did not answer in time. Check the internet connection.');
    } on SocketException {
      throw const CloudError(0, 'offline', 'You are offline, or the Qsounds server cannot be reached.');
    } on HandshakeException {
      throw const CloudError(0, 'ssl', 'The server\'s security certificate was refused.');
    } on HttpException {
      throw const CloudError(0, 'offline', 'The connection to the Qsounds server was lost. Try again.');
    } on FormatException {
      throw const CloudError(0, 'bad_address', 'The server address does not look right.');
    }
  }

  /// An answer that is not the server's JSON. Usually the web server in front of Laravel (nginx,
  /// a firewall, a proxy) refused the request before the app saw it, so say what that status means.
  static CloudError _notJson(int status, String text) {
    final by = RegExp(r'<center>(nginx|cloudflare|apache)[^<]*</center>', caseSensitive: false).firstMatch(text)?.group(1);
    final who = by == null ? 'The web server' : 'The web server ($by)';
    switch (status) {
      case 413:
        return CloudError(status, 'too_large', '$who refused the file because it is too big ($status). Its upload limit needs raising.');
      case 403:
        return CloudError(status, 'blocked', '$who blocked this request before it reached Qsounds ($status Forbidden). A firewall rule on the server is refusing it.');
      case 404:
        return CloudError(status, 'not_found', 'Nothing answers at this address ($status). Check the Qsounds server address.');
      case 502:
      case 503:
      case 504:
        return CloudError(status, 'server_down', 'The Qsounds server is not running or is busy right now ($status). Try again shortly.');
    }
    if (status >= 500) return CloudError(status, 'server_error', 'The Qsounds server had a problem ($status). Try again shortly.');
    return CloudError(status, 'not_qsounds', 'That address answered ($status), but it is not the Qsounds server.');
  }

  static Map<String, List<String>> _errors(dynamic e) {
    if (e is! Map) return const {};
    return {
      for (final entry in e.entries)
        entry.key.toString(): entry.value is List ? [for (final m in entry.value as List) m.toString()] : [entry.value.toString()],
    };
  }
}
