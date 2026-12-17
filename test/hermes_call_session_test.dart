import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:hermes_android/core/services/hermes_call_config.dart';
import 'package:hermes_android/core/services/hermes_call_session.dart';
import 'package:hermes_android/core/services/hermes_call_transport.dart';

import 'support/fake_live_webrtc.dart';

class _BackendRequest {
  _BackendRequest(this.method, this.uri, this.body);
  final String method;
  final Uri uri;
  final Map<String, dynamic>? body;
}

class FakeHermesSocket implements HermesCallSocket {
  final StreamController<Map<String, dynamic>> controller =
      StreamController<Map<String, dynamic>>.broadcast();
  bool closed = false;

  @override
  Stream<Map<String, dynamic>> get frames => controller.stream;

  void emit(Map<String, dynamic> frame) => controller.add(frame);

  Future<void> remoteDone() => controller.close();

  @override
  Future<void> close() async {
    closed = true;
    if (!controller.isClosed) await controller.close();
  }
}

void main() {
  late FakeLivePeer peer;
  late FakeLiveTrack track;
  late FakeLiveStream stream;
  late FakeHermesSocketHolder socket;
  late List<_BackendRequest> requests;
  late HermesCallTransport transport;

  setUp(() {
    peer = FakeLivePeer();
    track = FakeLiveTrack();
    stream = FakeLiveStream(track);
    socket = FakeHermesSocketHolder();
    requests = <_BackendRequest>[];
    transport = HermesCallTransport(
      const HermesCallConfig(baseUrl: 'https://call.test:9443'),
      sendJson: (method, uri, body, headers) async {
        requests.add(_BackendRequest(method, uri, body));
        if (uri.path == '/api/offer') {
          return {
            'sdp': 'v=0\r\nanswer\r\n',
            'type': 'answer',
            'pc_id': 'pc-1',
          };
        }
        return const {'ok': true};
      },
      connectSocket: (_, _) => socket.socket,
    );
  });

  tearDown(() => socket.dispose());

  HermesCallSession newSession() => HermesCallSession(
    transport: transport,
    peerConnectionFactory: () async => peer,
    microphoneFactory: () async => stream,
  );

  test(
    'start negotiates offer/answer, opens events and holds the mic',
    () async {
      final session = newSession();
      final frames = <Map<String, dynamic>>[];
      session.onEvent = frames.add;

      final started = await session.start();

      expect(started, isTrue);
      expect(session.active, isTrue);
      expect(session.holdsMicrophone, isTrue);
      expect(session.pcId, 'pc-1');
      expect(peer.local?.sdp, fakeLiveOffer);
      expect(peer.local?.type, 'offer');
      expect(peer.remote?.sdp, 'v=0\r\nanswer\r\n');
      expect(peer.remote?.type, 'answer');
      expect(track.stopped, isFalse);

      socket.socket.emit({'type': 'assistant_delta', 'text': '你好'});
      await Future<void>.delayed(Duration.zero);
      expect(frames, [
        {'type': 'assistant_delta', 'text': '你好'},
      ]);

      await session.stop();
      expect(session.active, isFalse);
      expect(session.holdsMicrophone, isFalse);
      expect(track.stopped, isTrue);
      expect(peer.closed, isTrue);
      expect(socket.socket.closed, isTrue);
    },
  );

  test(
    'queues trickle ICE until pc_id arrives, then patches candidates',
    () async {
      final session = newSession();
      final started = session.start();
      await Future<void>.delayed(Duration.zero);
      // The offer is still in flight; this candidate must wait for pc_id.
      if (!session.active) {
        peer.emitIce(RTCIceCandidate('candidate:queued', '0', 0));
      }
      await started;

      peer.emitIce(RTCIceCandidate('candidate:after', '0', 0));
      await Future<void>.delayed(Duration.zero);

      final ice = requests.where((r) => r.uri.path == '/api/ice').toList();
      expect(ice, isNotEmpty);
      expect(ice.last.method, 'PATCH');
      expect(ice.last.body?['pc_id'], 'pc-1');
      final candidates = ice.last.body?['candidates'] as List;
      expect(candidates.last, {
        'candidate': 'candidate:after',
        'sdpMid': '0',
        'sdpMLineIndex': 0,
      });
    },
  );

  test(
    'remote socket close ends the session and reports connection_lost',
    () async {
      final session = newSession();
      final closed = <String>[];
      session.onClosed = closed.add;
      await session.start();

      await socket.socket.remoteDone();
      await Future<void>.delayed(Duration.zero);

      expect(session.active, isFalse);
      expect(session.holdsMicrophone, isFalse);
      expect(closed, ['connection_lost']);
      expect(track.stopped, isTrue);
    },
  );

  test(
    'stop during an in-flight offer cancels start and cleans resources',
    () async {
      final hold = Completer<void>();
      final transportSlow = HermesCallTransport(
        const HermesCallConfig(baseUrl: 'https://call.test:9443'),
        sendJson: (method, uri, body, headers) async {
          if (uri.path == '/api/offer') {
            await hold.future;
            return {'sdp': 'v=0\r\nafter-cancel\r\n', 'pc_id': 'pc-1'};
          }
          return const {'ok': true};
        },
        connectSocket: (_, _) => socket.socket,
      );
      final session = HermesCallSession(
        transport: transportSlow,
        peerConnectionFactory: () async => peer,
        microphoneFactory: () async => stream,
      );
      final started = session.start();
      await Future<void>.delayed(Duration.zero);
      await session.stop();
      hold.complete();

      expect(await started, isFalse);
      expect(session.active, isFalse);
      expect(peer.closed, isTrue);
      expect(track.stopped, isTrue);
    },
  );

  test('mute toggles the microphone track', () async {
    final session = newSession();
    await session.start();
    expect(track.enabled, isTrue);
    session.setMuted(true);
    expect(track.enabled, isFalse);
    expect(session.muted, isTrue);
    session.setMuted(false);
    expect(track.enabled, isTrue);
  });

  test('a failed offer surfaces onError and leaves the session idle', () async {
    final bad = HermesCallTransport(
      const HermesCallConfig(baseUrl: 'https://call.test:9443'),
      sendJson: (_, _, _, _) async => {'sdp': '', 'pc_id': ''},
      connectSocket: (_, _) => socket.socket,
    );
    final session = HermesCallSession(
      transport: bad,
      peerConnectionFactory: () async => peer,
      microphoneFactory: () async => stream,
    );
    final errors = <String>[];
    session.onError = errors.add;

    expect(await session.start(), isFalse);
    expect(session.active, isFalse);
    expect(errors, isNotEmpty);
    expect(peer.closed, isTrue);
    expect(track.stopped, isTrue);
  });
}

class FakeHermesSocketHolder {
  late final FakeHermesSocket socket = FakeHermesSocket();
  void dispose() {
    if (!socket.controller.isClosed) socket.controller.close();
  }
}
