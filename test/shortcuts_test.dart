import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pulse/ui/shortcuts.dart';

void main() {
  testWidgets('пробіл у полі вводу не керує плеєром, поза полем — керує', (tester) async {
    var toggled = 0;
    final field = FocusNode(), outside = FocusNode();
    addTearDown(field.dispose);
    addTearDown(outside.dispose);
    KeyEventResult? leaked;
    await tester.pumpWidget(
      MaterialApp(
        home: Focus(
          // Сюди подія доходить, лише якщо комбінації її не «з'їли» — тоді ОС вставляє символ.
          onKeyEvent: (_, e) {
            if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.space)
              leaked = KeyEventResult.ignored;
            return KeyEventResult.ignored;
          },
          child: CallbackShortcuts(
            bindings: {
              const NotTypingActivator(LogicalKeyboardKey.space, includeRepeats: false): () => toggled++,
            },
            child: Scaffold(
              body: Column(
                children: [
                  TextField(focusNode: field),
                  Focus(focusNode: outside, child: const SizedBox(width: 10, height: 10)),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    field.requestFocus();
    await tester.pump();
    expect(isTypingText(), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(toggled, 0);
    expect(leaked, isNotNull, reason: 'пробіл має дійти до поля');

    leaked = null;
    outside.requestFocus();
    await tester.pump();
    expect(isTypingText(), isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(toggled, 1);
    expect(leaked, isNull);
  });
}
