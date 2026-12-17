import 'package:flutter/material.dart';

import '../../nextgen/theme/nextgen_theme.dart';

/// Prompt shown when a remote Hermes client places an incoming voice/video
/// call to this device while the app is in the foreground.
class HermesIncomingCallDialog extends StatelessWidget {
  const HermesIncomingCallDialog({
    super.key,
    this.from = '',
    this.message = '',
    required this.onAnswer,
    required this.onDismiss,
  });

  final String from;
  final String message;
  final VoidCallback onAnswer;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final c = NgColors.of(context);
    final hasFrom = from.trim().isNotEmpty;
    final hasMessage = message.trim().isNotEmpty;
    return AlertDialog(
      backgroundColor: c.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: c.stroke),
      ),
      icon: Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(shape: BoxShape.circle, color: c.accentSoft),
        child: Icon(Icons.call_rounded, color: c.accent, size: 26),
      ),
      title: Text(
        'Incoming Hermes call',
        textAlign: TextAlign.center,
        style: NgType.heading.copyWith(color: c.text),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (hasFrom)
            Text(
              'From $from',
              key: const ValueKey('hermes-incoming-from'),
              style: NgType.bodySmall.copyWith(
                color: c.text,
                fontWeight: FontWeight.w600,
              ),
            ),
          if (hasFrom && hasMessage) const SizedBox(height: 8),
          if (hasMessage)
            Text(
              message,
              key: const ValueKey('hermes-incoming-message'),
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: NgType.bodySmall.copyWith(color: c.text2),
            ),
        ],
      ),
      actions: [
        TextButton(
          key: const ValueKey('hermes-incoming-dismiss'),
          onPressed: onDismiss,
          child: Text('Dismiss', style: TextStyle(color: c.text2)),
        ),
        FilledButton(
          key: const ValueKey('hermes-incoming-answer'),
          style: FilledButton.styleFrom(
            backgroundColor: c.accent,
            foregroundColor: c.onAccent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          onPressed: onAnswer,
          child: const Text('Answer'),
        ),
      ],
    );
  }
}
