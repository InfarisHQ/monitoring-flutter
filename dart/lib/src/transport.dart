import 'package:http/http.dart' as http;

/// Result of one request to the ingest.
class TransportResponse {
  const TransportResponse(this.statusCode, {this.retryAfter});

  final int statusCode;

  /// From a `Retry-After` header in seconds, when present.
  final Duration? retryAfter;
}

/// Sends one JSON body. Throws on a network failure; the client retries.
abstract class Transport {
  Future<TransportResponse> send(
    Uri url,
    Map<String, String> headers,
    String body,
  );

  void close() {}
}

/// [Transport] over `package:http` (works on iOS, Android, desktop and web).
class HttpTransport implements Transport {
  HttpTransport({
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
  }) : _client = client ?? http.Client();

  final http.Client _client;
  final Duration timeout;

  @override
  Future<TransportResponse> send(
    Uri url,
    Map<String, String> headers,
    String body,
  ) async {
    final res =
        await _client.post(url, headers: headers, body: body).timeout(timeout);
    final retry = int.tryParse(res.headers['retry-after'] ?? '');
    return TransportResponse(
      res.statusCode,
      retryAfter: retry != null && retry >= 0 ? Duration(seconds: retry) : null,
    );
  }

  @override
  void close() => _client.close();
}
