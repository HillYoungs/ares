import 'dart:async';

import 'package:flutter/material.dart';

import '../../nextgen/theme/nextgen_theme.dart';
import '../services/hermes_call_engine.dart';

/// What the route popped with: closing the screen ends the call; system back
/// or the minimize button only hides it and keeps the call alive in the
/// composer.
enum HermesCallScreenResult { ended, minimized }

/// Full-screen UI for a Hermes Voice call. The engine stays owned by the
/// caller (the chat view) so wake-word/microphone arbitration follows the
/// call's lifetime; this screen only renders the state and captions.
class HermesCallScreen extends StatefulWidget {
  const HermesCallScreen({
    super.key,
    required this.engine,
    this.autoStart = true,
    this.allowMinimize = true,
  });

  final HermesCallEngine engine;
  final bool autoStart;

  /// Chat-originated calls can shrink into the composer strip; a call opened
  /// from a remote ring has no composer behind it, so it stays full-screen
  /// until the user ends it.
  final bool allowMinimize;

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
      Navigator.of(context).pop(HermesCallScreenResult.ended);
    }
  }

  void _minimize() {
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop(HermesCallScreenResult.minimized);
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
    final c = NgColors.of(context);
    return PopScope(
      canPop: widget.allowMinimize,
      child: Scaffold(
        backgroundColor: c.background,
        body: SafeArea(
          child: ListenableBuilder(
            listenable: _engine,
            builder: (context, _) {
              final state = _engine.state;
              final error = _engine.errorMessage;
              final assistant = _engine.assistantCaption.trim();
              final user = _engine.userCaption.trim();
              final ack = _engine.ackCaption.trim();
              final failed = state == HermesCallState.idle && error != null;
              return Padding(
                padding: const EdgeInsets.fromLTRB(18, 8, 18, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        if (widget.allowMinimize)
                          IconButton(
                            key: const ValueKey('hermes-call-minimize'),
                            tooltip: 'Minimize to chat',
                            onPressed: _ending ? null : _minimize,
                            icon: Icon(
                              Icons.keyboard_arrow_down,
                              color: c.text2,
                            ),
                          )
                        else
                          const SizedBox(width: 48),
                        Expanded(
                          child: Text(
                            'HERMES VOICE',
                            textAlign: TextAlign.center,
                            style: NgType.eyebrow.copyWith(
                              color: c.text3,
                              letterSpacing: 2.2,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Close',
                          onPressed: _ending ? null : _end,
                          icon: Icon(Icons.close, color: c.text2),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: failed ? c.dangerSoft : c.surface2,
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(
                            color: failed ? c.danger : c.stroke,
                          ),
                        ),
                        child: Text(
                          _statusLabel(state),
                          key: const ValueKey('hermes-call-status'),
                          style: NgType.label.copyWith(
                            color: failed ? c.danger : c.text,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 22),
                    Center(
                      child: Container(
                        width: 176,
                        height: 176,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: c.surface,
                          border: Border.all(
                            color: state == HermesCallState.idle
                                ? c.stroke
                                : c.accent,
                            width: state == HermesCallState.idle ? 1 : 2,
                          ),
                        ),
                        child: Center(
                          child: Container(
                            width: 128,
                            height: 128,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: state == HermesCallState.speaking
                                  ? c.accent
                                  : state == HermesCallState.listening
                                  ? c.accentSoft
                                  : c.surface2,
                            ),
                            child: Icon(
                              state == HermesCallState.connecting
                                  ? Icons.hourglass_top_rounded
                                  : state == HermesCallState.speaking
                                  ? Icons.graphic_eq_rounded
                                  : state == HermesCallState.listening
                                  ? Icons.mic_none_rounded
                                  : failed
                                  ? Icons.error_outline
                                  : Icons.call,
                              color: state == HermesCallState.speaking
                                  ? c.onAccent
                                  : state == HermesCallState.listening
                                  ? c.accent
                                  : c.text3,
                              size: 50,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 22),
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
                                  style: NgType.bodySmall.copyWith(
                                    color: c.danger,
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
                            if (user.isEmpty &&
                                assistant.isEmpty &&
                                ack.isEmpty &&
                                error == null)
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Text(
                                  'Speak naturally — Hermes answers here and '
                                  'pens the full reasoning and tool calls into '
                                  'the chat behind this call.',
                                  textAlign: TextAlign.center,
                                  style: NgType.bodySmall.copyWith(
                                    color: c.text3,
                                  ),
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
                              foregroundColor: _engine.muted
                                  ? c.accent
                                  : c.text,
                              minimumSize: const Size(0, 52),
                              side: BorderSide(
                                color: _engine.muted ? c.accent : c.stroke,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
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
                              backgroundColor: c.danger,
                              foregroundColor: Colors.white,
                              minimumSize: const Size(0, 52),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (state == HermesCallState.idle)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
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
    final c = NgColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label.toUpperCase(),
            style: NgType.eyebrow.copyWith(color: c.text3, letterSpacing: 1.1),
          ),
          const SizedBox(height: 4),
          Text(
            text,
            style: NgType.body.copyWith(
              color: muted ? c.text2 : c.text,
              fontWeight: muted ? FontWeight.w400 : FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

/// Compact strip shown in the chat composer while a call is running and the
/// full-screen call page is minimized. Tapping the strip re-opens the call.
class HermesCallInlineBar extends StatelessWidget {
  const HermesCallInlineBar({
    super.key,
    required this.engine,
    required this.onOpen,
    required this.onEnd,
  });

  final HermesCallEngine engine;
  final VoidCallback onOpen;
  final VoidCallback onEnd;

  String _label(HermesCallState state) {
    switch (state) {
      case HermesCallState.idle:
        return engine.errorMessage == null ? 'Ready' : 'Call unavailable';
      case HermesCallState.connecting:
        return 'Connecting…';
      case HermesCallState.listening:
        return 'On call · listening';
      case HermesCallState.thinking:
        return 'On call · thinking';
      case HermesCallState.speaking:
        return 'On call · speaking';
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = NgColors.of(context);
    return ListenableBuilder(
      listenable: engine,
      builder: (context, _) {
        final active = engine.state != HermesCallState.idle;
        return Container(
          key: const ValueKey('hermes-call-inline'),
          margin: const EdgeInsets.only(right: 4),
          constraints: const BoxConstraints(maxWidth: 188),
          decoration: BoxDecoration(
            color: c.accentSoft,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: c.accent),
          ),
          child: InkWell(
            key: const ValueKey('hermes-call-inline-open'),
            borderRadius: BorderRadius.circular(12),
            onTap: onOpen,
            child: Padding(
              padding: const EdgeInsets.only(left: 10, right: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    active ? Icons.graphic_eq : Icons.call_end,
                    size: 16,
                    color: c.accent,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      _label(engine.state),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: NgType.caption.copyWith(
                        color: c.accentText,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('hermes-call-inline-mute'),
                    visualDensity: VisualDensity.compact,
                    tooltip: engine.muted ? 'Unmute' : 'Mute',
                    onPressed: active
                        ? () => engine.setMuted(!engine.muted)
                        : null,
                    icon: Icon(
                      engine.muted ? Icons.mic_off : Icons.mic,
                      size: 18,
                      color: c.accentText,
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('hermes-call-inline-end'),
                    visualDensity: VisualDensity.compact,
                    tooltip: 'End call',
                    onPressed: onEnd,
                    icon: Icon(Icons.call_end, size: 18, color: c.danger),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
