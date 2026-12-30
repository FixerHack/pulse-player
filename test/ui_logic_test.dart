import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pulse/core/platform.dart';
import 'package:pulse/download/downloader.dart';
import 'package:pulse/online/match.dart';

void main() {
  test('версія в застосунку збігається з pubspec.yaml', () {
    final v = RegExp(r'^version: ([\d.]+)', multiLine: true).firstMatch(File('pubspec.yaml').readAsStringSync());
    expect(appVersion, v!.group(1));
  });

  test('посилання дістається з будь-якого тексту', () {
    expect(Downloader.extractUrl('Слухай https://youtu.be/abc?si=1 тут'), 'https://youtu.be/abc?si=1');
    expect(Downloader.extractUrl('youtu.be/abc'), 'https://youtu.be/abc');
    expect(Downloader.extractUrl('spotify:track:4cOdK2wGLETKBW3PvgPWqT'), startsWith('spotify:'));
    expect(Downloader.extractUrl('Бумбокс Вахтерам'), isNull);
    expect(Downloader.extractUrl('AC/DC thunderstruck'), isNull);
    expect(Downloader.extractUrl(null), isNull);
  });

  test('виконавці через кому, але не всередині імені', () {
    expect(splitArtists('Бумбокс, Jamala feat. Pianoбой'), ['Бумбокс', 'Jamala', 'Pianoбой']);
    expect(splitArtists('Tyler, The Creator'), ['Tyler, The Creator']);
    expect(firstArtist('Earth, Wind & Fire'), 'Earth, Wind & Fire');
  });
}
