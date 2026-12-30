import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Чи зараз користувач вводить текст (фокус у полі вводу).
///
/// Фокус належить внутрішньому віджету `Focus` поля, а не самому `EditableText`,
/// тому перевіряти треба предків.
bool isTypingText() {
  final ctx = FocusManager.instance.primaryFocus?.context;
  if (ctx == null) return false;
  return ctx.widget is EditableText || ctx.findAncestorStateOfType<EditableTextState>() != null;
}

/// Клавіша, що спрацьовує лише поза полями вводу. Під час набору тексту вона не «з'їдається»,
/// а доходить до поля (пробіл, вставка, перехід по словах…).
class NotTypingActivator extends SingleActivator {
  const NotTypingActivator(super.trigger, {super.control, super.shift, super.alt, super.includeRepeats});

  @override
  bool accepts(KeyEvent event, HardwareKeyboard state) => super.accepts(event, state) && !isTypingText();
}
