import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/hermes_call_config.dart';
import 'package:hermes_android/core/services/hermes_call_engine.dart';
import 'package:hermes_android/core/services/hermes_call_session.dart';
import 'package:hermes_android/core/services/hermes_call_transport.dart';

class _FakeSession extends HermesCallSession {
  _FakeSession(HermesCallTransport transport) : super(transport: transport);

  bool startResult = true;
  bool started = false;
  bool stopped = false;
  bool disposed = false;
  int muteCalls = 0;
  bool _fakeActive = false;
  bool _fakeMuted = false;

  @override
  bool get active => _fakeActive;

  @override
  bool get holdsMicrophone => _fakeActive;

  @override
  bool get muted => _fakeMuted;

  @override
  String? get pcId => _fakeActive ? 'pc-1' : null;

  @override
  Future<bool> start() async {
    if (!startResult) return false;
    started = true;
    _fakeActive = true;
    return true;
  }

  @override
  Future<void> stop([String reason = 'stopped']) async {
    stopped = true;
    _fakeActive = false;
  }

  @override
  void setMuted(bool muted) {
    muteCalls++;
    _fakeMuted = muted;
  }

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }

  void finish(String reason) {
    onClosed?.call(reason);
  }
}

void main() {
  late HermesCallTransport transport;
  late _FakeSession session;
  late HermesCallEngine engine;

  setUp(() {
    transport = HermesCallTransport(
      const HermesCallConfig(baseUrl: 'https://call.test:9443'),
      sendJson: (_, _, _, _) async => const {},
      connectSocket: (_, _) => throw StateError('unused'),
    );
    session = _FakeSession(transport);
    engine = HermesCallEngine(
      transport: transport,
      sessionFactory: (_) => session,
      settleDuration: const Duration(milliseconds: 10),
    );
  });

  tearDown(() {
    engine.dispose();
    transport.dispose();
  });

  test('start moves to listening and drives captions from ws frames', () async {
    expect(await engine.start(), isTrue);
    expect(session.started, isTrue);
    expect(engine.state, HermesCallState.listening);
    expect(engine.engaged, isTrue);
    expect(engine.active, isTrue);
    expect(engine.holdsMicrophone, isTrue);

    session.onEvent?.call({'type': 'user', 'text': '现在几点'});
    expect(engine.state, HermesCallState.thinking);
    expect(engine.userCaption, '现在几点');

    session.onEvent?.call({'type': 'assistant_ack', 'text': '我听到了'});
    expect(engine.state, HermesCallState.speaking);
    expect(engine.ackCaption, '我听到了');

    session.onEvent?.call({'type': 'assistant_start'});
    session.onEvent?.call({'type': 'assistant_delta', 'text': '现在'});
    session.onEvent?.call({'type': 'assistant_delta', 'text': '十点。'});
    expect(engine.assistantCaption, '现在十点。');

    session.onEvent?.call({'type': 'assistant_end'});
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(engine.state, HermesCallState.listening);
  });

  test('a failed start stays idle and exposes the error', () async {
    session.startResult = false;
    expect(await engine.start(), isFalse);
    expect(engine.state, HermesCallState.idle);
    expect(engine.engaged, isFalse);
    expect(engine.errorMessage, isNotNull);
  });

  test('mute delegates to the session and keeps engine state', () async {
    await engine.start();
    engine.setMuted(true);
    expect(session.muteCalls, 1);
    expect(engine.muted, isTrue);
    engine.setMuted(false);
    expect(session.muteCalls, 2);
    expect(engine.muted, isFalse);
  });

  test('stop clears the active session and state', () async {
    await engine.start();
    await engine.stop();
    expect(session.stopped, isTrue);
    expect(engine.state, HermesCallState.idle);
    expect(engine.engaged, isFalse);
    expect(engine.active, isFalse);
    expect(engine.endReason, 'stopped');
  });

  test('remote close is announced through onClosed', () async {
    final reasons = <String>[];
    engine.onClosed = reasons.add;
    await engine.start();
    session.finish('connection_lost');
    expect(reasons, ['connection_lost']);
    expect(engine.state, HermesCallState.idle);
    expect(engine.engaged, isFalse);
    expect(session.disposed, isTrue);
  });

  test('onFrame mirrors every ws frame before state mapping', () async {
    final frames = <Map<String, dynamic>>[];
    engine.onFrame = frames.add;
    await engine.start();
    session.onEvent?.call({'type': 'reasoning_delta', 'text': '先查一下'});
    session.onEvent?.call({
      'type': 'tool_start',
      'tool': 'terminal',
      'label': 'ls -la',
      'tool_call_id': 'tool-1',
    });
    expect(frames.map((frame) => frame['type']), [
      'reasoning_delta',
      'tool_start',
    ]);
    expect(frames.first['text'], '先查一下');
    expect(frames.last['label'], 'ls -la');
  });

  test('dispose while active stops the session', () async {
    await engine.start();
    engine.dispose();
    await Future<void>.delayed(Duration.zero);
    expect(session.stopped, isTrue);
    // Dispose is idempotent.
    engine.dispose();
  });
}
