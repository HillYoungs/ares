import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:web_socket_channel/io.dart';

import 'hermes_call_config.dart';

@immutable
class HermesCallOfferAnswer {
  const HermesCallOfferAnswer({
    required this.sdp,
    required this.pcId,
    this.type = 'answer',
  });

  final String sdp;
  final String pcId;
  final String type;
}

/// A JSON request sender, injected by tests so the transport can run without
/// real HTTP.
typedef HermesCallJsonSender =
    Future<Map<String, dynamic>> Function(
      String method,
      Uri uri,
      Map<String, dynamic>? body,
      Map<String, String> headers,
    );

/// A live event socket opened against the bridge `/ws` endpoint.
abstract interface class HermesCallSocket {
  Stream<Map<String, dynamic>> get frames;
  Future<void> close();
}

typedef HermesCallSocketConnector =
    HermesCallSocket Function(Uri uri, Map<String, String> headers);

class HermesCallTransportException implements Exception {
  const HermesCallTransportException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Wire client for the Pipecat SmallWebRTC bridge: offer/answer, trickle ICE
/// and the `/ws` event stream (`user`, `assistant_ack`, `assistant_start`,
/// `assistant_delta`, `assistant_end`, `incoming_call`).
class HermesCallTransport {
  HermesCallTransport(
    this.config, {
    HermesCallJsonSender? sendJson,
    HermesCallSocketConnector? connectSocket,
    http.Client? client,
    this.requestTimeout = const Duration(seconds: 15),
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null {
    _sendJson = sendJson ?? _defaultSendJson;
    _connectSocket = connectSocket ?? _defaultConnectSocket;
  }

  final HermesCallConfig config;
  final Duration requestTimeout;
  late final HermesCallJsonSender _sendJson;
  late final HermesCallSocketConnector _connectSocket;
  final http.Client _client;
  final bool _ownsClient;

  bool _disposed = false;

  Uri _baseUri() {
    var raw = config.normalizedBaseUrl;
    if (raw.isEmpty) {
      throw const HermesCallTransportException('Missing call server URL');
    }
    if (!raw.contains('://')) raw = 'https://$raw';
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.host.isEmpty) {
      throw HermesCallTransportException('Invalid call server URL: $raw');
    }
    return uri;
  }

  Uri _httpUri(String path) => Uri.parse('${config.normalizedBaseUrl}/$path');

  Uri _eventUri() {
    final base = _baseUri();
    final scheme = base.scheme == 'http' ? 'ws' : 'wss';
    final port = base.hasPort ? ':${base.port}' : '';
    return Uri.parse('$scheme://${base.host}$port/ws');
  }

  Map<String, String> _headers() {
    final headers = <String, String>{
      'accept': 'application/json',
      'content-type': 'application/json',
    };
    final token = config.token.trim();
    if (token.isNotEmpty) headers['authorization'] = 'Bearer $token';
    return headers;
  }

  Future<Map<String, dynamic>> _defaultSendJson(
    String method,
    Uri uri,
    Map<String, dynamic>? body,
    Map<String, String> headers,
  ) async {
    final request = http.Request(method, uri);
    request.headers.addAll(headers);
    if (body != null) request.body = jsonEncode(body);
    final streamed = await _client.send(request).timeout(requestTimeout);
    final response = await http.Response.fromStream(
      streamed,
    ).timeout(requestTimeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HermesCallTransportException(
        'HTTP ${response.statusCode} from ${uri.path}',
      );
    }
    if (response.body.trim().isEmpty) return const <String, dynamic>{};
    final decoded = jsonDecode(response.body);
    if (decoded is! Map) {
      throw HermesCallTransportException('Invalid JSON from ${uri.path}');
    }
    return decoded.map((key, value) => MapEntry(key.toString(), value));
  }

  HermesCallSocket _defaultConnectSocket(Uri uri, Map<String, String> headers) {
    final channel = IOWebSocketChannel.connect(
      uri,
      headers: headers.isEmpty ? null : headers,
      pingInterval: const Duration(seconds: 25),
    );
    return _IoHermesCallSocket(channel);
  }

  /// Reads the bridge health (`GET /health`). Used by the settings probe.
  Future<bool> health() async {
    try {
      final body = await _sendJson('GET', _httpUri('health'), null, _headers());
      return body['ok'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<HermesCallOfferAnswer> offer({
    required String sdp,
    String type = 'offer',
  }) async {
    final body = await _sendJson('POST', _httpUri('api/offer'), {
      'sdp': sdp,
      'type': type,
    }, _headers());
    final answer = body['sdp']?.toString() ?? '';
    final pcId = (body['pc_id'] ?? body['pcId'])?.toString() ?? '';
    if (answer.trim().isEmpty || pcId.trim().isEmpty) {
      throw const HermesCallTransportException(
        'Offer answer missing SDP or pc_id',
      );
    }
    final answerType = body['type']?.toString();
    return HermesCallOfferAnswer(
      sdp: answer,
      pcId: pcId,
      type: answerType == null || answerType.isEmpty ? 'answer' : answerType,
    );
  }

  Future<void> sendIce({
    required String pcId,
    required List<Map<String, dynamic>> candidates,
  }) async {
    if (candidates.isEmpty) return;
    await _sendJson('PATCH', _httpUri('api/ice'), {
      'pc_id': pcId,
      'candidates': candidates,
    }, _headers());
  }

  /// Opens the bridge's server-to-client transcript/event socket.
  HermesCallSocket openEvents() {
    if (_disposed) {
      throw const HermesCallTransportException('Transport disposed');
    }
    return _connectSocket(_eventUri(), _headers());
  }

  /// Opens a socket for [HermesCallTransport] testing without a call session.
  Future<Map<String, dynamic>> ring({
    String from = 'Hermes',
    String message = '来电',
  }) async {
    return _sendJson('POST', _httpUri('ring'), {
      'from': from,
      'message': message,
    }, _headers());
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (_ownsClient) {
      _client.close();
    }
  }
}

class _IoHermesCallSocket implements HermesCallSocket {
  _IoHermesCallSocket(this._channel) {
    _subscription = _channel.stream.listen(
      _onData,
      onError: _onError,
      onDone: _onDone,
      cancelOnError: false,
    );
  }

  final IOWebSocketChannel _channel;
  final StreamController<Map<String, dynamic>> _controller =
      StreamController<Map<String, dynamic>>.broadcast();
  StreamSubscription<dynamic>? _subscription;
  bool _closed = false;

  @override
  Stream<Map<String, dynamic>> get frames => _controller.stream;

  void _onData(dynamic raw) {
    if (raw is! String) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        _controller.add(
          decoded.map((key, value) => MapEntry(key.toString(), value)),
        );
      }
    } catch (_) {
      // A malformed frame must not take the call socket down.
    }
  }

  void _onError(Object error, StackTrace stackTrace) {
    if (!_controller.isClosed) {
      _controller.addError(error, stackTrace);
    }
  }

  void _onDone() {
    if (_closed) return;
    _closed = true;
    if (!_controller.isClosed) {
      unawaited(_controller.close());
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await _subscription?.cancel();
    } catch (_) {}
    try {
      await _channel.sink.close();
    } catch (_) {}
    if (!_controller.isClosed) {
      await _controller.close();
    }
  }
}
