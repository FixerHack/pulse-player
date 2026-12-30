import 'dart:io';

/// Записує файл через тимчасовий і перейменування: якщо застосунок уб'ють посеред запису,
/// лишиться попередня ціла версія, а не обірваний JSON.
Future<void> writeAtomic(String path, String text) async {
  final tmp = File('$path.tmp');
  await tmp.writeAsString(text, flush: true);
  await tmp.rename(path);
}
