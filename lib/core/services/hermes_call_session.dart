import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'hermes_call_transport.dart';

typedef HermesCallPeerFactory = Future<RTCPeerConnection> Function();
typedef HermesCallMicrophoneFactory = Future<MediaStream> Function();
typedef HermesCallFrameCallback = void Function(Map<String, dynamic> frame);

/// Owns one SmallWebRTC peer and its `/ws` event socket against the Pipecat
/// Hermes Voice bridge.
///
/// The session is deliberately smaller than [GptLiveConversation]: the bridge
/// is an audio-only call with server-driven transcripts, so there is no data
/// channel and no vendor delegation. Lifecycle rules mirror the GPT-Live
/// conversation: one peer and microphone at a time, teardown cancels an
/// in-flight start, and late callbacks never notify after dispose.
class HermesCallSession extends ChangeNotifier {
  HermesCallSession({
    required this.transport,
    this.peerConnectionFactory,
    this.microphoneFactory,
  });

  final HermesCallTransport transport;
  final HermesCallPeerFactory? peerConnectionFactory;
  final HermesCallMicrophoneFactory? microphoneFactory;

  HermesCallFrameCallback? onEvent;
  void Function(String message)? onError;
  void Function(String reason)? onClosed;

  RTCPeerConnection? _peer;
  MediaStream? _microphone;
  HermesCallSocket? _socket;
  StreamSubscription<Map<String, dynamic>>? _socketSubscription;
  String? _pcId;
  final List<Map<String, dynamic>> _pendingCandidates = [];

  bool _active = false;
  bool _closed = false;
  bool _disposed = false;
  bool _muted = false;
  int _run = 0;
  int? _startingRun;
  Future<bool>? _startFlight;
  Future<void>? _finishing;

  bool get active => _active;
  bool get holdsMicrophone => _microphone != null;
  String? get pcId => _pcId;
  bool get muted => _muted;

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  Future<RTCPeerConnection> _createPeer() => createPeerConnection(
    <String, dynamic>{'iceServers': <Map<String, dynamic>>[]},
    <String, dynamic>{},
  );

  Future<MediaStream> _defaultGetUserMedia() =>
      RTCFactoryNative.instance.navigator.mediaDevices.getUserMedia({
        'audio': {
          'autoGainControl': true,
          'echoCancellation': true,
          'noiseSuppression': true,
        },
      });

  Future<bool> start() async {
    if (_disposed) return false;
    final flight = _startFlight;
    if (flight != null) return flight;
    final future = _startOnce();
    _startFlight = future;
    try {
      return await future;
    } finally {
      if (identical(_startFlight, future)) _startFlight = null;
    }
  }

  Future<bool> _startOnce() async {
    if (_disposed || _active || _startingRun != null) return false;
    final run = ++_run;
    _startingRun = run;
    bool cancelled() => _disposed || run != _run;
    RTCPeerConnection? peer;
    MediaStream? microphone;
    HermesCallSocket? socket;
    StreamSubscription<Map<String, dynamic>>? subscription;

    Future<void> abandon() => _release(
      peer: peer,
      microphone: microphone,
      socket: socket,
      subscription: subscription,
    );

    try {
      if (_peer != null ||
          _microphone != null ||
          _socket != null ||
          _finishing != null) {
        await _finish('restart');
        if (cancelled()) return false;
      }
      _closed = false;
      _pcId = null;
      _pendingCandidates.clear();
      _muted = false;

      peer = await (peerConnectionFactory ?? _createPeer)();
      if (cancelled()) return false;
      _peer = peer;
      peer.onConnectionState = (state) {
        if (!identical(_peer, peer)) return;
        if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
            state ==
                RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
          unawaited(_finish('connection_lost'));
        }
      };
      peer.onIceCandidate = (candidate) {
        if (!identical(_peer, peer) || cancelled()) return;
        final raw = candidate.candidate;
        if (raw == null || raw.isEmpty) return;
        final payload = <String, dynamic>{
          'candidate': raw,
          'sdpMid': candidate.sdpMid,
          'sdpMLineIndex': candidate.sdpMLineIndex,
        };
        final pcId = _pcId;
        if (pcId == null) {
          _pendingCandidates.add(payload);
        } else {
          unawaited(_sendIce(pcId, [payload]));
        }
      };

      microphone = await (microphoneFactory ?? _defaultGetUserMedia)();
      if (cancelled()) return false;
      _microphone = microphone;
      for (final track in microphone.getAudioTracks()) {
        await peer.addTrack(track, microphone);
        if (cancelled()) return false;
      }

      final offer = await peer.createOffer();
      if (cancelled()) return false;
      await peer.setLocalDescription(offer);
      if (cancelled()) return false;
      final sdp = (await peer.getLocalDescription())?.sdp ?? '';
      if (cancelled()) return false;
      if (sdp.trim().isEmpty) {
        throw StateError('Missing local SDP offer');
      }

      final answer = await transport.offer(sdp: sdp);
      if (cancelled()) return false;
      _pcId = answer.pcId;
      await peer.setRemoteDescription(
        RTCSessionDescription(answer.sdp, answer.type),
      );
      if (cancelled()) return false;

      final queued = List<Map<String, dynamic>>.of(_pendingCandidates);
      _pendingCandidates.clear();
      if (queued.isNotEmpty) {
        await _sendIce(answer.pcId, queued);
        if (cancelled()) return false;
      }

      socket = transport.openEvents();
      if (cancelled()) {
        await socket.close();
        return false;
      }
      _socket = socket;
      subscription = socket.frames.listen(
        (frame) {
          if (identical(_socket, socket)) onEvent?.call(frame);
        },
        onError: (Object error, StackTrace stackTrace) {
          if (!identical(_socket, socket)) return;
          onError?.call('$error');
          unawaited(_finish('events_error'));
        },
        onDone: () {
          if (identical(_socket, socket)) {
            unawaited(_finish('connection_lost'));
          }
        },
        cancelOnError: false,
      );
      _socketSubscription = subscription;
      _active = true;
      _safeNotify();
      return true;
    } catch (error) {
      if (cancelled()) {
        await abandon();
        return false;
      }
      onError?.call('$error');
      await _finish('start_failed', notifyClosed: false);
      return false;
    } finally {
      if (_startingRun == run) _startingRun = null;
    }
  }

  Future<void> _sendIce(
    String pcId,
    List<Map<String, dynamic>> candidates,
  ) async {
    try {
      await transport.sendIce(pcId: pcId, candidates: candidates);
    } catch (error) {
      onError?.call('$error');
    }
  }

  void setMuted(bool muted) {
    if (_disposed) return;
    _muted = muted;
    for (final track in _microphone?.getAudioTracks() ?? const []) {
      track.enabled = !muted;
    }
    _safeNotify();
  }

  Future<void> stop([String reason = 'stopped']) async {
    _run++;
    _startingRun = null;
    await _finish(reason);
  }

  Future<void> _finish(String reason, {bool notifyClosed = true}) {
    _run++;
    _startingRun = null;
    if (_closed) return _finishing ?? Future<void>.value();
    final wasActive = _active;
    _closed = true;
    _active = false;
    _startFlight = null;
    final peer = _peer;
    final microphone = _microphone;
    final socket = _socket;
    final subscription = _socketSubscription;
    // Clear first so our own close is never mistaken for a remote close.
    _peer = null;
    _microphone = null;
    _socket = null;
    _socketSubscription = null;
    _pcId = null;
    _pendingCandidates.clear();
    return _finishing = () async {
      await _release(
        peer: peer,
        microphone: microphone,
        socket: socket,
        subscription: subscription,
      );
      _finishing = null;
      if (!_disposed) {
        notifyListeners();
        if (notifyClosed && wasActive) onClosed?.call(reason);
      }
    }();
  }

  static Future<void> _release({
    RTCPeerConnection? peer,
    MediaStream? microphone,
    HermesCallSocket? socket,
    StreamSubscription<Map<String, dynamic>>? subscription,
  }) async {
    try {
      await subscription?.cancel();
    } catch (_) {}
    try {
      await socket?.close();
    } catch (_) {}
    for (final track in microphone?.getTracks() ?? const <MediaStreamTrack>[]) {
      try {
        await track.stop();
      } catch (_) {}
    }
    try {
      await microphone?.dispose();
    } catch (_) {}
    try {
      await peer?.close();
    } catch (_) {}
    try {
      await peer?.dispose();
    } catch (_) {}
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(stop('disposed'));
    super.dispose();
  }
}
