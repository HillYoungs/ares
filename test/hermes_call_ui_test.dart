import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/hermes_call_config.dart';
import 'package:hermes_android/core/services/hermes_call_engine.dart';
import 'package:hermes_android/core/services/hermes_call_transport.dart';
import 'package:hermes_android/core/widgets/hermes_call_screen.dart';
import 'package:hermes_android/core/widgets/hermes_call_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeCallEngine extends HermesCallEngine {
  _FakeCallEngine()
    : super(
        transport: HermesCallTransport(
          const HermesCallConfig(baseUrl: 'https://voice.example:9443'),
        ),
      );

  HermesCallState _state = HermesCallState.listening;
  bool _active = true;
  bool _muted = false;
  int startCalls = 0;
  int stopCalls = 0;
  String? _error;

  @override
  HermesCallState get state => _state;

  @override
  bool get active => _active;

  @override
  bool get engaged => _active;

  @override
  bool get holdsMicrophone => _active;

  @override
  bool get muted => _muted;

  @override
  String get userCaption => 'what time is it';

  @override
  String get assistantCaption => 'It is 11 PM.';

  @override
  String get ackCaption => '';

  @override
  String? get errorMessage => _error;

  void setTestState(HermesCallState state, {String? error}) {
    _state = state;
    _active = state != HermesCallState.idle;
    _error = error;
    notifyListeners();
  }

  @override
  Future<bool> start() async {
    startCalls++;
    _state = HermesCallState.connecting;
    _active = true;
    notifyListeners();
    _state = HermesCallState.listening;
    notifyListeners();
    return true;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    _state = HermesCallState.idle;
    _active = false;
    notifyListeners();
  }

  @override
  void setMuted(bool muted) {
    _muted = muted;
    notifyListeners();
  }
}

void main() {
  testWidgets('HermesCallScreen renders captions and controls', (tester) async {
    final engine = _FakeCallEngine();
    await tester.pumpWidget(
      MaterialApp(home: HermesCallScreen(engine: engine, autoStart: false)),
    );
    await tester.pump();

    expect(find.text('Listening…'), findsOneWidget);
    expect(find.text('what time is it'), findsOneWidget);
    expect(find.text('It is 11 PM.'), findsOneWidget);
    expect(find.text('Mute'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('hermes-call-mute')));
    await tester.pump();
    expect(engine.muted, isTrue);
    expect(find.text('Unmute'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('hermes-call-end')));
    await tester.pumpAndSettle();
    expect(engine.stopCalls, 1);
  });

  testWidgets('HermesCallScreen shows an error and retries', (tester) async {
    final engine = _FakeCallEngine();
    engine.setTestState(
      HermesCallState.idle,
      error: 'Could not reach the voice bridge',
    );
    await tester.pumpWidget(
      MaterialApp(home: HermesCallScreen(engine: engine, autoStart: false)),
    );
    await tester.pump();

    expect(find.text('Could not connect'), findsOneWidget);
    expect(find.text('Could not reach the voice bridge'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('hermes-call-retry')));
    await tester.pump();
    expect(engine.startCalls, 1);
  });

  testWidgets('HermesCallSettingsPanel loads and saves the bridge URL', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: HermesCallSettingsPanel())),
    );
    await tester.pumpAndSettle();

    final urlField = find.byKey(const ValueKey('hermes-call-url'));
    expect(urlField, findsOneWidget);
    await tester.enterText(urlField, 'https://voice.example:9443/');
    await tester.tap(find.byKey(const ValueKey('hermes-call-save')));
    await tester.pumpAndSettle();

    expect(find.text('Saved'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(HermesCallConfigStore.storageKey);
    expect(raw, isNotNull);
    final config = HermesCallConfig.fromJson(
      (raw == null) ? null : jsonDecode(raw),
    );
    expect(config.baseUrl, 'https://voice.example:9443/');
  });
}
