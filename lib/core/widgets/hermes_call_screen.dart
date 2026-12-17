import 'dart:async';

import 'package:flutter/material.dart';

import '../services/hermes_call_engine.dart';

/// Full-screen UI for a Hermes Voice call. The engine stays owned by the
/// caller (the chat view) so wake-word/microphone arbitration follows the
/// call's lifetime; this screen only renders the state and captions.
class HermesCallScreen extends StatefulWidget {
  const HermesCallScreen({
    super.key,
    required this.engine,
    this.autoStart = true,
  });

  final HermesCallEngine engine;
  final bool autoStart;

  @override
  State<HermesCallScreen> createState() => _HermesCallScreenState();
}

class _HermesCallScreenState extends State<HermesCallScreen> {
  bool _ending = false;

  HermesCallEngine get _engine => widget.engine;

  @override
  void initState() {
    super.initState();
    if (widget.autoStart &&
        !_engine.engaged &&
        _engine.state == HermesCallState.idle) {
      unawaited(_engine.start());
    }
  }

  Future<void> _end() async {
    if (_ending) return;
    setState(() => _ending = true);
    await _engine.stop();
    if (mounted && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  String _statusLabel(HermesCallState state) {
    switch (state) {
      case HermesCallState.idle:
        return _engine.errorMessage == null ? 'Ready' : 'Could not connect';
      case HermesCallState.connecting:
        return 'Connecting…';
      case HermesCallState.listening:
        return 'Listening…';
      case HermesCallState.thinking:
        return 'Thinking…';
      case HermesCallState.speaking:
        return 'Speaking…';
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: const Color(0xFF0B0F17),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: _engine,
          builder: (context, _) {
            final state = _engine.state;
            final error = _engine.errorMessage;
            final assistant = _engine.assistantCaption.trim();
            final user = _engine.userCaption.trim();
            final ack = _engine.ackCaption.trim();
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'HERMES VOICE',
                          style: TextStyle(
                            color: Colors.white70,
                            fontSize: 12,
                            letterSpacing: 2.4,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        onPressed: _ending ? null : _end,
                        icon: const Icon(Icons.close, color: Colors.white70),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Center(
                    child: Text(
                      _statusLabel(state),
                      key: const ValueKey('hermes-call-status'),
                      style: TextStyle(
                        color: state == HermesCallState.idle && error != null
                            ? const Color(0xFFFF8A80)
                            : Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Center(
                    child: Container(
                      width: 184,
                      height: 184,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: state == HermesCallState.speaking
                              ? const [Color(0xFF4C6FFF), Color(0xFF9C6BFF)]
                              : state == HermesCallState.connecting
                              ? const [Color(0xFF2A3347), Color(0xFF1C2434)]
                              : const [Color(0xFF1A4C7A), Color(0xFF15304D)],
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: scheme.primary.withValues(alpha: 0.25),
                            blurRadius: 36,
                            spreadRadius: 4,
                          ),
                        ],
                      ),
                      child: Center(
                        child: Icon(
                          state == HermesCallState.connecting
                              ? Icons.hourglass_top_rounded
                              : state == HermesCallState.speaking
                              ? Icons.graphic_eq_rounded
                              : Icons.mic_none_rounded,
                          size: 54,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Expanded(
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (error != null && state == HermesCallState.idle)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: Text(
                                error,
                                key: const ValueKey('hermes-call-error'),
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: Color(0xFFFF8A80),
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          if (ack.isNotEmpty)
                            _CaptionBlock(
                              label: 'Hermes',
                              text: ack,
                              muted: true,
                            ),
                          if (user.isNotEmpty)
                            _CaptionBlock(label: 'You', text: user),
                          if (assistant.isNotEmpty)
                            _CaptionBlock(
                              label: 'Hermes',
                              text: assistant,
                              key: const ValueKey(
                                'hermes-call-assistant-caption',
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const ValueKey('hermes-call-mute'),
                          onPressed: _engine.active
                              ? () => _engine.setMuted(!_engine.muted)
                              : null,
                          icon: Icon(
                            _engine.muted
                                ? Icons.mic_off_rounded
                                : Icons.mic_rounded,
                          ),
                          label: Text(_engine.muted ? 'Unmute' : 'Mute'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            minimumSize: const Size(0, 56),
                            side: const BorderSide(color: Colors.white24),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton.icon(
                          key: const ValueKey('hermes-call-end'),
                          onPressed: _ending ? null : _end,
                          icon: const Icon(Icons.call_end_rounded),
                          label: const Text('End call'),
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFFD94242),
                            foregroundColor: Colors.white,
                            minimumSize: const Size(0, 56),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (state == HermesCallState.idle)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: TextButton(
                        key: const ValueKey('hermes-call-retry'),
                        onPressed: _ending
                            ? null
                            : () {
                                unawaited(_engine.start());
                              },
                        child: const Text('Try again'),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _CaptionBlock extends StatelessWidget {
  const _CaptionBlock({
    super.key,
    required this.label,
    required this.text,
    this.muted = false,
  });

  final String label;
  final String text;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              color: Colors.white54,
              fontSize: 11,
              letterSpacing: 1.2,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            text,
            style: TextStyle(
              color: muted ? Colors.white54 : Colors.white,
              fontSize: 17,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }
}
