import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// One event pushed from the Android native incoming-call channel.
///
/// Native sends `{type: "incoming", from, message}` to ring the in-app banner
/// and `{type: "dismissed"}` when the native call UI was answered or closed.
@immutable
class HermesCallIncomingEvent {
  const HermesCallIncomingEvent({
    required this.type,
    this.from = '',
    this.message = '',
  });

  static const String typeIncoming = 'incoming';
  static const String typeDismissed = 'dismissed';

  final String type;
  final String from;
  final String message;

  bool get isIncoming => type == typeIncoming;

  bool get isDismissed => type == typeDismissed;

  /// Tolerantly decodes a raw platform event. Returns `null` for malformed
  /// frames, non-map values, and unknown event types so a bad frame can never
  /// break the stream.
  static HermesCallIncomingEvent? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final type = raw['type']?.toString().trim() ?? '';
    if (type != typeIncoming && type != typeDismissed) return null;
    return HermesCallIncomingEvent(
      type: type,
      from: raw['from']?.toString() ?? '',
      message: raw['message']?.toString() ?? '',
    );
  }
}

/// Dart wrapper around the Android native incoming-call channel:
/// `com.hermesagent.hermes_android/voice_call` (methods) and
/// `com.hermesagent.hermes_android/voice_call_events` (stream).
///
/// Every platform call degrades safely (returns `null`/`false`/empty stream)
/// when the native plugin is missing (non-Android, tests) or throws, so the UI
/// never has to guard against [MissingPluginException] or [PlatformException].
class HermesCallIncoming {
  HermesCallIncoming({MethodChannel? methodChannel, EventChannel? eventChannel})
    : _methodChannel = methodChannel ?? defaultMethodChannel,
      _eventChannel = eventChannel ?? defaultEventChannel;

  static const String channelName = 'com.hermesagent.hermes_android/voice_call';
  static const String eventChannelName =
      'com.hermesagent.hermes_android/voice_call_events';

  static const MethodChannel defaultMethodChannel = MethodChannel(channelName);
  static const EventChannel defaultEventChannel = EventChannel(
    eventChannelName,
  );

  static const String methodGetInitialIncoming = 'getInitialIncoming';
  static const String methodStartListening = 'startListening';
  static const String methodStopListening = 'stopListening';
  static const String methodCallStarted = 'callStarted';
  static const String methodDismissIncoming = 'dismissIncoming';
  static const String methodListening = 'listening';

  final MethodChannel _methodChannel;
  final EventChannel _eventChannel;

  final StreamController<HermesCallIncomingEvent> _controller =
      StreamController<HermesCallIncomingEvent>.broadcast();
  StreamSubscription<dynamic>? _subscription;
  bool _subscribed = false;
  bool _closed = false;

  /// Broadcast stream of parsed incoming-call events. Subscribes to the native
  /// event channel lazily; errors such as a missing plugin are swallowed and
  /// the stream simply stays silent.
  Stream<HermesCallIncomingEvent> get events {
    _ensureSubscribed();
    return _controller.stream;
  }

  void _ensureSubscribed() {
    if (_closed || _subscribed) return;
    _subscribed = true;
    try {
      _subscription = _eventChannel.receiveBroadcastStream().listen(
        _onEvent,
        onError: _onError,
        onDone: _onDone,
        cancelOnError: false,
      );
    } catch (_) {
      // EventChannel unavailable (e.g. non-Android): degrade to an empty
      // stream instead of throwing into the UI.
      _subscribed = false;
    }
  }

  void _onEvent(dynamic raw) {
    if (_closed || _controller.isClosed) return;
    final event = HermesCallIncomingEvent.tryParse(raw);
    if (event != null) _controller.add(event);
  }

  void _onError(Object error, StackTrace stackTrace) {
    // PlatformException / MissingPluginException / stream errors are ignored:
    // the incoming-call listener is best-effort and must not crash the app.
  }

  void _onDone() {
    _subscribed = false;
  }

  /// One-shot consume of a call that rang while the app was cold-starting.
  ///
  /// Returns `null` when there is no pending call, on non-Android platforms,
  /// or when the channel fails.
  Future<Map<String, dynamic>?> takeInitialIncoming() async {
    try {
      final raw = await _methodChannel.invokeMethod<Object?>(
        methodGetInitialIncoming,
      );
      if (raw is! Map) return null;
      return raw.map((key, value) => MapEntry(key.toString(), value));
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Asks native to start the background listener for incoming calls.
  Future<bool> startListening({required String baseUrl, String token = ''}) {
    return _invokeBool(methodStartListening, {
      'baseUrl': baseUrl,
      'token': token,
    });
  }

  /// Stops the native incoming-call listener.
  Future<bool> stopListening() => _invokeBool(methodStopListening);

  /// Tells native that the in-app call UI accepted the call (dismiss ring).
  Future<bool> callStarted() => _invokeBool(methodCallStarted);

  /// Dismisses the native incoming-call notification/banner without answering.
  Future<bool> dismissIncoming() => _invokeBool(methodDismissIncoming);

  /// Whether the native listener is currently running.
  Future<bool> isListening() => _invokeBool(methodListening);

  Future<bool> _invokeBool(
    String method, [
    Map<String, dynamic>? arguments,
  ]) async {
    try {
      final result = await _methodChannel.invokeMethod<Object?>(
        method,
        arguments,
      );
      return result == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Cancels the native event subscription and closes the event stream.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    final subscription = _subscription;
    _subscription = null;
    try {
      await subscription?.cancel();
    } catch (_) {}
    if (!_controller.isClosed) {
      await _controller.close();
    }
  }

  /// Fire-and-forget alias for [close], matching the other call services.
  void dispose() {
    unawaited(close());
  }
}
