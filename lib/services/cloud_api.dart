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
        throw CloudError(res.statusCode, 'not_qsounds', 'That address answered, but it is not the Qsounds server.');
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

  static Map<String, List<String>> _errors(dynamic e) {
    if (e is! Map) return const {};
    return {
      for (final entry in e.entries)
        entry.key.toString(): entry.value is List ? [for (final m in entry.value as List) m.toString()] : [entry.value.toString()],
    };
  }
}
