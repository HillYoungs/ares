import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/hermes_call_config.dart';
import 'package:hermes_android/core/services/hermes_call_transport.dart';

class _Request {
  _Request(this.method, this.uri, this.body, this.headers);
  final String method;
  final Uri uri;
  final Map<String, dynamic>? body;
  final Map<String, String> headers;
}

class _FakeSocket implements HermesCallSocket {
  _FakeSocket(this.uri, this.headers);
  final Uri uri;
  final Map<String, String> headers;
  final StreamController<Map<String, dynamic>> controller =
      StreamController<Map<String, dynamic>>.broadcast();
  bool closed = false;

  @override
  Stream<Map<String, dynamic>> get frames => controller.stream;

  void emit(Map<String, dynamic> frame) => controller.add(frame);

  @override
  Future<void> close() async {
    if (closed) return;
    closed = true;
    await controller.close();
  }
}

void main() {
  const config = HermesCallConfig(
    baseUrl: 'https://call.test:9443/',
    token: 'secret-token',
  );

  test(
    'offer posts SDP to /api/offer and parses the snake_case answer',
    () async {
      final requests = <_Request>[];
      final transport = HermesCallTransport(
        config,
        sendJson: (method, uri, body, headers) async {
          requests.add(_Request(method, uri, body, headers));
          return {
            'sdp': 'v=0\r\nanswer\r\n',
            'type': 'answer',
            'pc_id': 'SmallWebRTCConnection#1-abc',
          };
        },
      );

      final answer = await transport.offer(sdp: 'v=0\r\noffer\r\n');

      expect(requests, hasLength(1));
      expect(requests.single.method, 'POST');
      expect(
        requests.single.uri.toString(),
        'https://call.test:9443/api/offer',
      );
      expect(requests.single.body, {
        'sdp': 'v=0\r\noffer\r\n',
        'type': 'offer',
      });
      expect(requests.single.headers['authorization'], 'Bearer secret-token');
      expect(answer.sdp, 'v=0\r\nanswer\r\n');
      expect(answer.pcId, 'SmallWebRTCConnection#1-abc');
      expect(answer.type, 'answer');
    },
  );

  test('offer also accepts camelCase pcId and defaults answer type', () async {
    final transport = HermesCallTransport(
      config,
      sendJson: (_, _, _, _) async => {'sdp': 'answer', 'pcId': 'pc-1'},
    );
    final answer = await transport.offer(sdp: 'offer');
    expect(answer.pcId, 'pc-1');
    expect(answer.type, 'answer');
  });

  test('offer rejects missing SDP or pc_id', () async {
    final transport = HermesCallTransport(
      config,
      sendJson: (_, _, _, _) async => {'sdp': 'answer'},
    );
    expect(
      () => transport.offer(sdp: 'offer'),
      throwsA(isA<HermesCallTransportException>()),
    );
  });

  test('sendIce sends pc_id and skips empty lists', () async {
    final requests = <_Request>[];
    final transport = HermesCallTransport(
      config,
      sendJson: (method, uri, body, headers) async {
        requests.add(_Request(method, uri, body, headers));
        return const {'ok': true};
      },
    );
    await transport.sendIce(pcId: 'pc-1', candidates: const []);
    expect(requests, isEmpty);

    await transport.sendIce(
      pcId: 'pc-1',
      candidates: const [
        {'candidate': 'candidate:1', 'sdpMid': '0', 'sdpMLineIndex': 0},
      ],
    );
    expect(requests.single.method, 'PATCH');
    expect(requests.single.uri.toString(), 'https://call.test:9443/api/ice');
    expect(requests.single.body?['pc_id'], 'pc-1');
    expect((requests.single.body?['candidates'] as List).single, {
      'candidate': 'candidate:1',
      'sdpMid': '0',
      'sdpMLineIndex': 0,
    });
  });

  test('health, ring and events use their expected endpoints', () async {
    final requests = <_Request>[];
    final sockets = <_FakeSocket>[];
    final transport = HermesCallTransport(
      config,
      sendJson: (method, uri, body, headers) async {
        requests.add(_Request(method, uri, body, headers));
        if (uri.path == '/health') return const {'ok': true};
        return const {'ok': true, 'clients': 2};
      },
      connectSocket: (uri, headers) {
        final socket = _FakeSocket(uri, headers);
        sockets.add(socket);
        return socket;
      },
    );

    expect(await transport.health(), isTrue);
    final ring = await transport.ring(from: 'Hermes', message: 'test');
    expect(ring['clients'], 2);
    final socket = transport.openEvents();

    expect(requests.map((r) => '${r.method} ${r.uri.path}'), [
      'GET /health',
      'POST /ring',
    ]);
    expect(requests.last.body, {'from': 'Hermes', 'message': 'test'});
    expect(sockets.single.uri.toString(), 'wss://call.test:9443/ws');
    expect(sockets.single.headers['authorization'], 'Bearer secret-token');
    expect(identical(socket, sockets.single), isTrue);
  });

  test('openEvents rejects after dispose', () {
    final transport = HermesCallTransport(
      config,
      sendJson: (_, _, _, _) async => const {},
      connectSocket: (_, _) => _FakeSocket(Uri(), const {}),
    );
    transport.dispose();
    expect(
      () => transport.openEvents(),
      throwsA(isA<HermesCallTransportException>()),
    );
  });
}
