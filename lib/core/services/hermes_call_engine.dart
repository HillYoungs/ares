import 'dart:async';

import 'package:flutter/foundation.dart';

import 'connection_mutation_barrier.dart';
import 'hermes_call_session.dart';
import 'hermes_call_transport.dart';

enum HermesCallState { idle, connecting, listening, thinking, speaking }

typedef HermesCallSessionFactory =
    HermesCallSession Function(HermesCallTransport transport);

/// Call-scoped state machine for the Pipecat Hermes Voice bridge.
///
/// The server drives the call: it transcribes the user, runs Hermes and
/// streams the reply text over `/ws`. The engine maps those frames to the
/// same listening/thinking/speaking vocabulary the rest of Ares uses and keeps
/// the call captions the screen renders. It never opens a peer on its own.
class HermesCallEngine extends ChangeNotifier {
  HermesCallEngine({
    required this.transport,
    HermesCallSessionFactory? sessionFactory,
    this.connectionId,
    this.settleDuration = const Duration(milliseconds: 1500),
  }) : _sessionFactory =
           sessionFactory ?? ((t) => HermesCallSession(transport: t)) {
    final id = connectionId;
    if (id != null) {
      _accountEpoch = ConnectionMutationBarrier.capture(id);
      ConnectionMutationBarrier.addListener(_onAccountBarrier);
    }
  }

  final HermesCallTransport transport;
  final HermesCallSessionFactory _sessionFactory;
  final String? connectionId;
  final Duration settleDuration;

  Object? _accountEpoch;
  HermesCallSession? _session;
  HermesCallState _state = HermesCallState.idle;
  String _userCaption = '';
  String _assistantCaption = '';
  String _ackCaption = '';
  String? _errorMessage;
  String? _endReason;
  bool _starting = false;
  bool _muted = false;
  bool _disposed = false;
  int _run = 0;
  Future<bool>? _startFlight;
  Timer? _settleTimer;

  HermesCallState get state => _state;
  bool get active => _session?.active == true;
  bool get engaged => _session != null || _starting;
  bool get starting => _starting;
  bool get holdsMicrophone => _session?.holdsMicrophone ?? false;
  bool get muted => _muted;
  String get userCaption => _userCaption;
  String get assistantCaption => _assistantCaption;
  String get ackCaption => _ackCaption;
  String? get errorMessage => _errorMessage;
  String? get endReason => _endReason;
  String? get sessionId => _session?.pcId;

  /// Unexpected session close (connection lost, remote disconnect, dispose).
  /// A stop initiated here does not call it; the caller already knows.
  void Function(String reason)? onClosed;
  void Function(String message)? onError;

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  void _onAccountBarrier() {
    final id = connectionId;
    if (_disposed || id == null) return;
    if (!ConnectionMutationBarrier.isCurrent(id, _accountEpoch)) {
      _accountEpoch = ConnectionMutationBarrier.capture(id);
      unawaited(stop());
    }
  }

  Future<bool> start() async {
    if (_disposed) return false;
    final flight = _startFlight;
    if (flight != null) return flight;
    final future = _start();
    _startFlight = future;
    try {
      return await future;
    } finally {
      if (identical(_startFlight, future)) _startFlight = null;
    }
  }

  Future<bool> _start() async {
    if (_session != null) await stop();
    if (_disposed) return false;
    final run = ++_run;
    _starting = true;
    _state = HermesCallState.connecting;
    _errorMessage = null;
    _endReason = null;
    _muted = false;
    _userCaption = '';
    _assistantCaption = '';
    _ackCaption = '';
    _safeNotify();

    HermesCallSession? session;
    try {
      final current = _sessionFactory(transport);
      session = current;
      _session = current;
      current.onEvent = (frame) {
        if (_disposed || run != _run || !identical(_session, current)) return;
        _handleFrame(frame);
      };
      current.onError = (message) {
        if (_disposed || run != _run || !identical(_session, current)) return;
        _errorMessage = message;
        _safeNotify();
        onError?.call(message);
      };
      current.onClosed = (reason) {
        if (_disposed || run != _run || !identical(_session, current)) return;
        _handleClosed(current, reason);
      };
      final ok = await current.start();
      if (_disposed || run != _run) {
        if (identical(_session, current)) _session = null;
        current.dispose();
        return false;
      }
      if (!ok) {
        _starting = false;
        if (identical(_session, current)) _session = null;
        current.dispose();
        _state = HermesCallState.idle;
        _errorMessage ??= 'Could not start the call';
        _safeNotify();
        return false;
      }
      _starting = false;
      _state = HermesCallState.listening;
      _safeNotify();
      return true;
    } catch (error) {
      if (_disposed || run != _run) return false;
      _starting = false;
      _state = HermesCallState.idle;
      _errorMessage = '$error';
      if (identical(_session, session)) _session = null;
      session?.dispose();
      _safeNotify();
      return false;
    }
  }

  void Function(Map<String, dynamic> frame)? onFrame;

  void _handleFrame(Map<String, dynamic> frame) {
    onFrame?.call(frame);
    final type = frame['type']?.toString();
    final text = frame['text']?.toString() ?? '';
    switch (type) {
      case 'user':
        _settleTimer?.cancel();
        _userCaption = text;
        _assistantCaption = '';
        _ackCaption = '';
        _state = HermesCallState.thinking;
        _safeNotify();
      case 'assistant_ack':
        _settleTimer?.cancel();
        _ackCaption = text;
        _state = HermesCallState.speaking;
        _scheduleSettle();
        _safeNotify();
      case 'assistant_start':
        _settleTimer?.cancel();
        _assistantCaption = '';
        _state = HermesCallState.speaking;
        _safeNotify();
      case 'assistant_delta':
        _settleTimer?.cancel();
        _assistantCaption += text;
        _state = HermesCallState.speaking;
        _safeNotify();
      case 'assistant_end':
        _scheduleSettle();
        _safeNotify();
      default:
        // `incoming_call` is handled by the ring/incoming layer, not a session.
        break;
    }
  }

  void _scheduleSettle() {
    _settleTimer?.cancel();
    _settleTimer = Timer(settleDuration, () {
      if (_disposed || _state != HermesCallState.speaking) return;
      _state = HermesCallState.listening;
      _safeNotify();
    });
  }

  void _handleClosed(HermesCallSession session, String reason) {
    _settleTimer?.cancel();
    if (identical(_session, session)) _session = null;
    _starting = false;
    _muted = false;
    _state = HermesCallState.idle;
    _endReason = reason;
    _safeNotify();
    onClosed?.call(reason);
    session.dispose();
  }

  void setMuted(bool muted) {
    if (_disposed) return;
    _muted = muted;
    _session?.setMuted(muted);
    _safeNotify();
  }

  Future<void> stop() async {
    _run++;
    _starting = false;
    _settleTimer?.cancel();
    _settleTimer = null;
    final session = _session;
    _session = null;
    if (session != null) {
      session.onEvent = null;
      session.onError = null;
      session.onClosed = null;
      await session.stop('stopped');
      session.dispose();
    }
    if (_disposed) return;
    _muted = false;
    _state = HermesCallState.idle;
    _endReason = 'stopped';
    _safeNotify();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _run++;
    _starting = false;
    _settleTimer?.cancel();
    _settleTimer = null;
    if (connectionId != null) {
      ConnectionMutationBarrier.removeListener(_onAccountBarrier);
    }
    final session = _session;
    _session = null;
    if (session != null) {
      session.onEvent = null;
      session.onError = null;
      session.onClosed = null;
      unawaited(session.stop('disposed').then((_) => session.dispose()));
    }
    super.dispose();
  }
}
