@Tags(['online'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:pulse/online/ytmusic.dart';

/// Мережеві тести (запуск: flutter test --tags online).
void main() {
  test('пошук YouTube Music повертає пісні з виконавцем, тривалістю й обкладинкою', () async {
    final r = await YtMusic.search('бумбокс вахтерам');
    expect(r, isNotEmpty);
    final first = r.first;
    expect(first.id, isNotNull);
    expect(first.title.toLowerCase(), contains('вахтер'));
    expect(first.artist.toLowerCase(), contains('бумбокс'));
    expect(first.durationSec, greaterThan(60));
    expect(first.thumb, contains('w544-h544'));
  });

  test('якісна обкладинка за id відео', () async {
    final url = await YtMusic.coverUrl('pqIbm7H6E1w');
    expect(url, isNotNull);
    expect(url, contains('w1200-h1200'));
  });
}
