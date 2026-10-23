import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'result.dart';

typedef TokenProvider = Future<String> Function();

class ApiResponse {
  const ApiResponse(this.status, this.body);
  final int status;
  final Map<String, dynamic> body;
}

/// Thin JSON-over-HTTP client. Maps transport errors to [Failure]s so
/// repositories never see exceptions.
class ApiClient {
  ApiClient({required this.baseUrl, required this.token, http.Client? client, this.headers = const {}})
      : _http = client ?? http.Client();

  final Uri baseUrl;
  final TokenProvider token;
  final http.Client _http;
  /// Extra headers on every request, e.g. X-Nkwa-Tenant for the patient app.
  final Map<String, String> headers;

  Future<Map<String, String>> _headers() async =>
      {...headers, 'Authorization': 'Bearer ${await token()}', 'Content-Type': 'application/json'};

  Future<Result<ApiResponse>> get(String path, [Map<String, String>? query]) =>
      _send(() async => _http.get(baseUrl.resolve(path).replace(queryParameters: query), headers: await _headers()));

  Future<Result<ApiResponse>> post(String path, [Object? body]) => _send(() async =>
      _http.post(baseUrl.resolve(path), headers: await _headers(), body: body == null ? null : jsonEncode(body)));

  Future<Result<ApiResponse>> _send(Future<http.Response> Function() call) async {
    try {
      final res = await call().timeout(const Duration(seconds: 15));
      final body = res.body.isEmpty ? <String, dynamic>{} : jsonDecode(res.body) as Map<String, dynamic>;
      return switch (res.statusCode) {
        403 when body['breakGlass'] == true => Err(BreakGlassRequired((body['patientId'] as String?) ?? '')),
        401 when (res.headers['www-authenticate'] ?? '').contains('insufficient_user_authentication') =>
          const Err(StepUpRequired()),
        401 || 403 => Err(AuthFailure(body['error'] as String? ?? const AuthFailure().message)),
        422 => Err(ValidationFailure(body['error'] as String? ?? 'Check the form and try again.')),
        >= 500 => const Err(ServerFailure()),
        _ => Ok(ApiResponse(res.statusCode, body)),
      };
    } on TimeoutException {
      return const Err(NetworkFailure());
    } on http.ClientException {
      // http wraps SocketException (io) and XHR errors (web) in ClientException.
      return const Err(NetworkFailure());
    }
  }

  /// GET returning a non-JSON body (CSV downloads).
  Future<Result<String>> getRaw(String path) async {
    try {
      final res = await _http.get(baseUrl.resolve(path), headers: await _headers()).timeout(const Duration(seconds: 60));
      if (res.statusCode == 401 && (res.headers['www-authenticate'] ?? '').contains('insufficient_user_authentication')) {
        return const Err(StepUpRequired());
      }
      if (res.statusCode == 401 || res.statusCode == 403) return const Err(AuthFailure());
      if (res.statusCode >= 400) return Err(ValidationFailure('Request failed (${res.statusCode})'));
      return Ok(res.body);
    } on TimeoutException {
      return const Err(NetworkFailure());
    } on http.ClientException {
      return const Err(NetworkFailure());
    }
  }

  /// POST returning a non-JSON body (file downloads). Yields (body, X-Claim-Count).
  Future<Result<(String, int)>> postRaw(String path) async {
    try {
      final res = await _http.post(baseUrl.resolve(path), headers: await _headers()).timeout(const Duration(seconds: 60));
      if (res.statusCode == 401 && (res.headers['www-authenticate'] ?? '').contains('insufficient_user_authentication')) {
        return const Err(StepUpRequired());
      }
      if (res.statusCode >= 400) {
        final msg = res.headers['content-type']?.contains('json') ?? false
            ? ((jsonDecode(res.body) as Map<String, dynamic>)['error'] as String? ?? 'Request failed')
            : 'Request failed (${res.statusCode})';
        return Err(res.statusCode == 401 || res.statusCode == 403 ? AuthFailure(msg) : ValidationFailure(msg));
      }
      return Ok((res.body, int.tryParse(res.headers['x-claim-count'] ?? '') ?? 0));
    } on TimeoutException {
      return const Err(NetworkFailure());
    } on http.ClientException {
      return const Err(NetworkFailure());
    }
  }

  /// Server-Sent Events as a stream of decoded `data:` payloads. Reconnects
  /// with backoff until the subscription is cancelled.
  Stream<Map<String, dynamic>> sse(String path) async* {
    var backoff = const Duration(seconds: 1);
    while (true) {
      try {
        final req = http.Request('GET', baseUrl.resolve(path))..headers.addAll(await _headers());
        req.headers['Accept'] = 'text/event-stream';
        final res = await _http.send(req);
        backoff = const Duration(seconds: 1);
        final data = StringBuffer();
        await for (final line in res.stream.transform(utf8.decoder).transform(const LineSplitter())) {
          if (line.startsWith('data:')) {
            data.write(line.substring(5).trim());
          } else if (line.isEmpty && data.isNotEmpty) {
            yield jsonDecode(data.toString()) as Map<String, dynamic>;
            data.clear();
          }
        }
      } on Exception {
        // fall through to reconnect
      }
      await Future<void>.delayed(backoff);
      backoff = Duration(seconds: (backoff.inSeconds * 2).clamp(1, 30));
    }
  }
}
