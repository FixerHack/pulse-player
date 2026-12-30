import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Slider і Tooltip без OwnNode валять рушій на Windows, щойно до вікна звернеться
/// програма зі спеціальними можливостями (див. OwnNode у common.dart).
void main() {
  test('кожен Slider, Tooltip і PopupMenuButton загорнуто в OwnNode', () {
    final bare = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      final s = f.readAsStringSync();
      for (final m in RegExp(
        r'(?<![\w.])(?:Slider|RangeSlider|Tooltip|PopupMenuButton(?:<\w+>)?)\(',
      ).allMatches(s)) {
        if (!RegExp(r'OwnNode\(\s*child: $').hasMatch(s.substring(0, m.start))) {
          bare.add('${f.path}:${'\n'.allMatches(s.substring(0, m.start)).length + 1}');
        }
      }
    }
    expect(bare, isEmpty);
  });
}
