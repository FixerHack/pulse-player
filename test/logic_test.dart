import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pulse/analysis/dsp.dart';
import 'package:pulse/data/db.dart';
import 'package:pulse/data/smart.dart';
import 'package:pulse/online/online.dart';

Song _song(int id, {String title = 't', String artist = '', int plays = 0, DateTime? added, DateTime? last, bool liked = false}) =>
    Song(
      id: id,
      title: title,
      artist: artist,
      album: '',
      albumArtist: '',
      genre: '',
      durationMs: 180000,
      fileName: '$id.mp3',
      fileHash: 'h$id',
      fileSize: 1,
      format: 'mp3',
      addedAt: added ?? DateTime(2026, 1, 1),
      playCount: plays,
      lastPlayedAt: last,
      liked: liked,
    );

void main() {
  group('Lyrics.parse', () {
    test('синхронізований LRC', () {
      final l = Lyrics.parse('[ar:Someone]\n[00:01.50]Перший рядок\n[00:05.00]Другий\n[01:02.3]Третій\n');
      expect(l.synced, isTrue);
      expect(l.lines.length, 3);
      expect(l.lines[0].time, const Duration(seconds: 1, milliseconds: 500));
      expect(l.lines[2].time, const Duration(minutes: 1, seconds: 2, milliseconds: 300));
      expect(l.lines[1].text, 'Другий');
    });

    test('кілька міток на рядку', () {
      final l = Lyrics.parse('[00:10.00][00:30.00]Приспів\n[00:20.00]Куплет\n[00:40.00]Кінець');
      expect(l.lines.map((e) => e.text).toList(), ['Приспів', 'Куплет', 'Приспів', 'Кінець']);
    });

    test('звичайний текст', () {
      final l = Lyrics.parse('Просто текст\nбез міток');
      expect(l.synced, isFalse);
      expect(l.plain, contains('без міток'));
    });
  });

  group('SmartRules', () {
    final now = DateTime.now();
    final songs = [
      _song(1, artist: 'Okean Elzy', plays: 10, last: now.subtract(const Duration(days: 1))),
      _song(2, artist: 'Boombox', plays: 0, added: now.subtract(const Duration(days: 3))),
      _song(3, artist: 'Okean Elzy', plays: 5, last: now.subtract(const Duration(days: 90)), liked: true),
    ];

    test('усі умови', () {
      final r = SmartRules(conds: [
        SmartCond(SmartField.artist, SmartOp.contains, 'okean'),
        SmartCond(SmartField.playCount, SmartOp.gt, '6'),
      ]);
      expect(r.apply(songs).map((s) => s.id), [1]);
    });

    test('будь-яка умова + сортування', () {
      final r = SmartRules(
        matchAll: false,
        conds: [SmartCond(SmartField.liked, SmartOp.isTrue), SmartCond(SmartField.lastPlayed, SmartOp.never)],
        sort: SmartSort.mostPlayed,
      );
      expect(r.apply(songs).map((s) => s.id), [3, 2]);
    });

    test('давно не слухали та ліміт', () {
      final r = SmartRules(
        conds: [SmartCond(SmartField.lastPlayed, SmartOp.notInLast, '30')],
        sort: SmartSort.title,
        limit: 1,
      );
      expect(r.apply(songs).length, 1);
    });

    test('JSON туди-назад', () {
      final r = SmartRules(conds: [SmartCond(SmartField.year, SmartOp.lt, '2000')], limit: 5);
      final back = SmartRules.parse(jsonEncode(r.toJson()));
      expect(back.conds.single.field, SmartField.year);
      expect(back.limit, 5);
    });
  });

  group('Аналіз', () {
    test('BPM синтетичного ритму 120', () {
      // 30 с клацань кожні 0.5 с (120 BPM).
      final n = analysisRate * 30;
      final x = Float32List(n);
      final period = analysisRate ~/ 2;
      for (var i = 0; i < n; i++) {
        final k = i % period;
        if (k < 400) x[i] = (sin(2 * pi * 150 * i / analysisRate) * exp(-k / 80)).toDouble();
      }
      final r = analyzePcm(x);
      expect(r.bpm, isNotNull);
      expect(r.bpm!, closeTo(120, 2));
      expect(r.wave.length, waveBins);
      expect(r.spec.length % specBands, 0);
    });

    test('тональність чистого тону A (440 Гц)', () {
      final n = analysisRate * 20;
      final x = Float32List.fromList(List.generate(n, (i) => 0.3 * sin(2 * pi * 440 * i / analysisRate)));
      final key = analyzePcm(x).camelot;
      expect(key, isNotNull);
      // A мажор або A мінор.
      expect(['11B', '8A'], contains(key));
      expect(camelotToName('8A'), 'Am');
    });

    test('гучність: тихіший сигнал має меншу гучність', () {
      final n = analysisRate * 5;
      final loud = Float32List.fromList(List.generate(n, (i) => 0.5 * sin(2 * pi * 300 * i / analysisRate)));
      final quiet = Float32List.fromList(List.generate(n, (i) => 0.05 * sin(2 * pi * 300 * i / analysisRate)));
      final a = analyzePcm(loud).loudness!, b = analyzePcm(quiet).loudness!;
      expect(a - b, closeTo(20, 0.5));
    });
  });
}
