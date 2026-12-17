import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/widgets/hermes_incoming_call_dialog.dart';

Widget _wrap(Widget child) {
  return MaterialApp(
    home: Scaffold(body: Center(child: child)),
  );
}

void main() {
  testWidgets('renders from, message and both action buttons', (tester) async {
    await tester.pumpWidget(
      _wrap(
        HermesIncomingCallDialog(
          from: 'Alice',
          message: 'Are you free to talk?',
          onAnswer: () {},
          onDismiss: () {},
        ),
      ),
    );

    expect(find.text('Incoming Hermes call'), findsOneWidget);
    expect(find.byIcon(Icons.call_rounded), findsOneWidget);
    expect(find.byKey(const ValueKey('hermes-incoming-from')), findsOneWidget);
    expect(find.text('From Alice'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('hermes-incoming-message')),
      findsOneWidget,
    );
    expect(find.text('Are you free to talk?'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('hermes-incoming-answer')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('hermes-incoming-dismiss')),
      findsOneWidget,
    );
    expect(find.text('Answer'), findsOneWidget);
    expect(find.text('Dismiss'), findsOneWidget);
  });

  testWidgets('Answer invokes onAnswer exactly once', (tester) async {
    var answers = 0;
    var dismissals = 0;
    await tester.pumpWidget(
      _wrap(
        HermesIncomingCallDialog(
          from: 'Alice',
          message: 'Pick up',
          onAnswer: () => answers++,
          onDismiss: () => dismissals++,
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('hermes-incoming-answer')));
    await tester.pump();

    expect(answers, 1);
    expect(dismissals, 0);
  });

  testWidgets('Dismiss invokes onDismiss exactly once', (tester) async {
    var answers = 0;
    var dismissals = 0;
    await tester.pumpWidget(
      _wrap(
        HermesIncomingCallDialog(
          from: 'Alice',
          message: 'Pick up',
          onAnswer: () => answers++,
          onDismiss: () => dismissals++,
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('hermes-incoming-dismiss')));
    await tester.pump();

    expect(dismissals, 1);
    expect(answers, 0);
  });

  testWidgets('omits from and message when empty but keeps buttons usable', (
    tester,
  ) async {
    var answers = 0;
    var dismissals = 0;
    await tester.pumpWidget(
      _wrap(
        HermesIncomingCallDialog(
          onAnswer: () => answers++,
          onDismiss: () => dismissals++,
        ),
      ),
    );

    expect(find.byKey(const ValueKey('hermes-incoming-from')), findsNothing);
    expect(find.byKey(const ValueKey('hermes-incoming-message')), findsNothing);
    expect(find.textContaining('From '), findsNothing);

    final answerButton = tester.widget<FilledButton>(
      find.byKey(const ValueKey('hermes-incoming-answer')),
    );
    final dismissButton = tester.widget<TextButton>(
      find.byKey(const ValueKey('hermes-incoming-dismiss')),
    );
    expect(answerButton.onPressed, isNotNull);
    expect(dismissButton.onPressed, isNotNull);

    await tester.tap(find.byKey(const ValueKey('hermes-incoming-answer')));
    await tester.pump();
    expect(answers, 1);
    expect(dismissals, 0);

    await tester.tap(find.byKey(const ValueKey('hermes-incoming-dismiss')));
    await tester.pump();
    expect(dismissals, 1);
    expect(answers, 1);
  });
}
