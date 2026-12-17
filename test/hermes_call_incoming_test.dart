import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/hermes_call_incoming.dart';

class _FakeStreamHandler extends MockStreamHandler {
  final Completer<MockStreamHandlerEventSink> _ready =
      Completer<MockStreamHandlerEventSink>();
  bool cancelled = false;
  Object? listenArguments;

  Future<MockStreamHandlerEventSink> get sink => _ready.future;

  @override
  void onListen(Object? arguments, MockStreamHandlerEventSink events) {
    listenArguments = arguments;
    if (!_ready.isCompleted) _ready.complete(events);
  }

  @override
  void onCancel(Object? arguments) {
    cancelled = true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const methodChannel = MethodChannel(HermesCallIncoming.channelName);
  const eventChannel = EventChannel(HermesCallIncoming.eventChannelName);

  TestDefaultBinaryMessenger messenger() =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  void mockMethods(Future<Object?>? Function(MethodCall call) handler) {
    messenger().setMockMethodCallHandler(methodChannel, handler);
  }

  setUp(() {
    messenger().setMockMethodCallHandler(methodChannel, null);
    messenger().setMockStreamHandler(eventChannel, null);
  });

  tearDown(() {
    messenger().setMockMethodCallHandler(methodChannel, null);
    messenger().setMockStreamHandler(eventChannel, null);
  });

  group('takeInitialIncoming', () {
    test('returns the pending call map from getInitialIncoming', () async {
      final calls = <MethodCall>[];
      mockMethods((call) async {
        calls.add(call);
        return {'from': 'Alice', 'message': 'Pick up'};
      });

      final incoming = HermesCallIncoming();
      final result = await incoming.takeInitialIncoming();

      expect(result, {'from': 'Alice', 'message': 'Pick up'});
      expect(calls.single.method, 'getInitialIncoming');
      expect(calls.single.arguments, isNull);
      await incoming.close();
    });

    test('returns null when native has no pending call', () async {
      mockMethods((call) async => null);
      final incoming = HermesCallIncoming();
      expect(await incoming.takeInitialIncoming(), isNull);
      await incoming.close();
    });

    test('returns null for a non-map platform value', () async {
      mockMethods((call) async => 'not-a-map');
      final incoming = HermesCallIncoming();
      expect(await incoming.takeInitialIncoming(), isNull);
      await incoming.close();
    });

    test('returns null on PlatformException', () async {
      mockMethods((call) async {
        throw PlatformException(code: 'boom', message: 'native failure');
      });
      final incoming = HermesCallIncoming();
      expect(await incoming.takeInitialIncoming(), isNull);
      await incoming.close();
    });

    test('returns null when the native plugin is missing', () async {
      final incoming = HermesCallIncoming();
      expect(await incoming.takeInitialIncoming(), isNull);
      await incoming.close();
    });
  });

  group('listener lifecycle methods', () {
    test(
      'startListening forwards baseUrl and token and returns bool',
      () async {
        final calls = <MethodCall>[];
        mockMethods((call) async {
          calls.add(call);
          return true;
        });

        final incoming = HermesCallIncoming();
        final started = await incoming.startListening(
          baseUrl: 'https://voice.example:9443',
          token: 'secret',
        );

        expect(started, isTrue);
        expect(calls.single.method, 'startListening');
        expect(calls.single.arguments, {
          'baseUrl': 'https://voice.example:9443',
          'token': 'secret',
        });
        await incoming.close();
      },
    );

    test('startListening defaults token to an empty string', () async {
      Map<String, dynamic>? args;
      mockMethods((call) async {
        args = (call.arguments as Map).cast<String, dynamic>();
        return true;
      });

      final incoming = HermesCallIncoming();
      expect(
        await incoming.startListening(baseUrl: 'https://voice.example:9443'),
        isTrue,
      );
      expect(args?['token'], '');
      await incoming.close();
    });

    test('each control method hits the matching native method', () async {
      final calls = <String>[];
      mockMethods((call) async {
        calls.add(call.method);
        return true;
      });

      final incoming = HermesCallIncoming();
      expect(await incoming.stopListening(), isTrue);
      expect(await incoming.callStarted(), isTrue);
      expect(await incoming.dismissIncoming(), isTrue);
      expect(await incoming.isListening(), isTrue);
      expect(calls, [
        'stopListening',
        'callStarted',
        'dismissIncoming',
        'listening',
      ]);
      await incoming.close();
    });

    test('false results are reported as false', () async {
      mockMethods((call) async => false);
      final incoming = HermesCallIncoming();
      expect(await incoming.stopListening(), isFalse);
      expect(await incoming.callStarted(), isFalse);
      expect(await incoming.dismissIncoming(), isFalse);
      expect(await incoming.isListening(), isFalse);
      await incoming.close();
    });

    test(
      'MissingPluginException and PlatformException degrade to false',
      () async {
        final missing = HermesCallIncoming();
        expect(
          await missing.startListening(baseUrl: 'https://voice.example:9443'),
          isFalse,
        );
        expect(await missing.stopListening(), isFalse);
        expect(await missing.callStarted(), isFalse);
        expect(await missing.dismissIncoming(), isFalse);
        expect(await missing.isListening(), isFalse);
        await missing.close();

        mockMethods((call) async {
          throw PlatformException(code: 'error', message: 'failed');
        });
        final failing = HermesCallIncoming();
        expect(
          await failing.startListening(baseUrl: 'https://voice.example:9443'),
          isFalse,
        );
        expect(await failing.stopListening(), isFalse);
        expect(await failing.callStarted(), isFalse);
        expect(await failing.dismissIncoming(), isFalse);
        expect(await failing.isListening(), isFalse);
        await failing.close();
      },
    );
  });

  group('events', () {
    test('parses incoming and dismissed events', () async {
      final handler = _FakeStreamHandler();
      messenger().setMockStreamHandler(eventChannel, handler);

      final incoming = HermesCallIncoming();
      final events = <HermesCallIncomingEvent>[];
      final subscription = incoming.events.listen(events.add);
      final sink = await handler.sink;

      sink.success({'type': 'incoming', 'from': 'Hermes', 'message': '来电'});
      sink.success({'type': 'dismissed'});
      await pumpEventQueue();

      expect(events, hasLength(2));
      expect(events[0].type, HermesCallIncomingEvent.typeIncoming);
      expect(events[0].isIncoming, isTrue);
      expect(events[0].from, 'Hermes');
      expect(events[0].message, '来电');
      expect(events[1].type, HermesCallIncomingEvent.typeDismissed);
      expect(events[1].isDismissed, isTrue);
      expect(events[1].from, '');
      expect(events[1].message, '');

      await subscription.cancel();
      await incoming.close();
      expect(handler.cancelled, isTrue);
    });

    test('tolerates malformed frames and missing fields', () async {
      final handler = _FakeStreamHandler();
      messenger().setMockStreamHandler(eventChannel, handler);

      final incoming = HermesCallIncoming();
      final events = <HermesCallIncomingEvent>[];
      final subscription = incoming.events.listen(events.add);
      final sink = await handler.sink;

      sink.success('not-a-map');
      sink.success(42);
      sink.success(null);
      sink.success({'type': 'mystery'});
      sink.success({'from': 'NoType', 'message': 'ignored'});
      sink.success({'type': 'incoming'});
      sink.success({'type': 'incoming', 'from': 'Bob', 'message': ''});
      await pumpEventQueue();

      expect(events, hasLength(2));
      expect(events[0].type, 'incoming');
      expect(events[0].from, '');
      expect(events[0].message, '');
      expect(events[1].from, 'Bob');
      expect(events[1].message, '');

      await subscription.cancel();
      await incoming.close();
    });

    test('stream errors do not break the stream or throw', () async {
      final handler = _FakeStreamHandler();
      messenger().setMockStreamHandler(eventChannel, handler);

      final incoming = HermesCallIncoming();
      final events = <HermesCallIncomingEvent>[];
      final subscription = incoming.events.listen(events.add);
      final sink = await handler.sink;

      sink.error(code: 'boom', message: 'native stream failed');
      sink.success({'type': 'dismissed'});
      await pumpEventQueue();

      expect(events, hasLength(1));
      expect(events.single.type, 'dismissed');

      await subscription.cancel();
      await incoming.close();
    });

    test('degrades to an empty stream when the plugin is missing', () async {
      final incoming = HermesCallIncoming();
      final events = <HermesCallIncomingEvent>[];
      final errors = <Object>[];
      final subscription = incoming.events.listen(
        events.add,
        onError: errors.add,
      );

      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(events, isEmpty);
      expect(errors, isEmpty);
      await subscription.cancel();
      await incoming.close();
    });

    test('close is idempotent and closes the event stream', () async {
      final handler = _FakeStreamHandler();
      messenger().setMockStreamHandler(eventChannel, handler);

      final incoming = HermesCallIncoming();
      final subscription = incoming.events.listen((_) {});
      await handler.sink;
      await subscription.cancel();
      await incoming.close();
      await incoming.close();
      incoming.dispose();

      await expectLater(incoming.events, emitsDone);
      expect(handler.cancelled, isTrue);
    });
  });
}
