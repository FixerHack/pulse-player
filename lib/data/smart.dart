import 'dart:convert';
import 'dart:math';

import 'db.dart';

/// Поля, за якими будуються правила розумних плейлистів.
enum SmartField {
  title('Назва', SmartType.text),
  artist('Виконавець', SmartType.text),
  album('Альбом', SmartType.text),
  genre('Жанр', SmartType.text),
  format('Формат файлу', SmartType.text),
  year('Рік', SmartType.number),
  playCount('Кількість прослуховувань', SmartType.number),
  duration('Тривалість (сек)', SmartType.number),
  bpm('BPM', SmartType.number),
  addedAt('Додано', SmartType.date),
  lastPlayed('Останнє прослуховування', SmartType.date),
  liked('Улюблене', SmartType.bool);

  const SmartField(this.label, this.type);
  final String label;
  final SmartType type;
}

enum SmartType { text, number, date, bool }

enum SmartOp {
  contains('містить', SmartType.text),
  notContains('не містить', SmartType.text),
  isText('дорівнює', SmartType.text),
  isNotText('не дорівнює', SmartType.text),
  eq('=', SmartType.number),
  gt('більше ніж', SmartType.number),
  lt('менше ніж', SmartType.number),
  inLast('за останні N днів', SmartType.date),
  notInLast('не за останні N днів', SmartType.date),
  never('ніколи', SmartType.date),
  isTrue('так', SmartType.bool),
  isFalse('ні', SmartType.bool);

  const SmartOp(this.label, this.type);
  final String label;
  final SmartType type;

  static List<SmartOp> forType(SmartType t) => values.where((o) => o.type == t).toList();
}

enum SmartSort {
  random('Випадково'),
  mostPlayed('Найчастіше слухані'),
  leastPlayed('Найрідше слухані'),
  recentlyAdded('Нещодавно додані'),
  recentlyPlayed('Нещодавно слухані'),
  title('За назвою'),
  artist('За виконавцем');

  const SmartSort(this.label);
  final String label;
}

class SmartCond {
  SmartCond(this.field, this.op, [this.value = '']);
  SmartField field;
  SmartOp op;
  String value;

  Map<String, dynamic> toJson() => {'f': field.name, 'o': op.name, 'v': value};
  factory SmartCond.fromJson(Map<String, dynamic> j) => SmartCond(
    SmartField.values.asNameMap()[j['f']] ?? SmartField.title,
    SmartOp.values.asNameMap()[j['o']] ?? SmartOp.contains,
    (j['v'] ?? '').toString(),
  );

  bool test(Song s, DateTime now) {
    String text() => switch (field) {
      SmartField.title => s.title,
      SmartField.artist => s.artist,
      SmartField.album => s.album,
      SmartField.genre => s.genre,
      SmartField.format => s.format,
      _ => '',
    };
    num? number() => switch (field) {
      SmartField.year => s.year,
      SmartField.playCount => s.playCount,
      SmartField.duration => s.durationMs / 1000,
      SmartField.bpm => s.bpm,
      _ => null,
    };
    DateTime? date() => switch (field) {
      SmartField.addedAt => s.addedAt,
      SmartField.lastPlayed => s.lastPlayedAt,
      _ => null,
    };
    final v = value.trim().toLowerCase();
    final n = num.tryParse(value.trim().replaceAll(',', '.'));
    switch (op) {
      case SmartOp.contains:
        return text().toLowerCase().contains(v);
      case SmartOp.notContains:
        return !text().toLowerCase().contains(v);
      case SmartOp.isText:
        return text().toLowerCase() == v;
      case SmartOp.isNotText:
        return text().toLowerCase() != v;
      case SmartOp.eq:
        final x = number();
        return x != null && n != null && (x - n).abs() < 0.5;
      case SmartOp.gt:
        final x = number();
        return x != null && n != null && x > n;
      case SmartOp.lt:
        final x = number();
        return x != null && n != null && x < n;
      case SmartOp.inLast:
        final d = date();
        return d != null && n != null && now.difference(d).inHours < n * 24;
      case SmartOp.notInLast:
        final d = date();
        return d == null || (n != null && now.difference(d).inHours >= n * 24);
      case SmartOp.never:
        return date() == null;
      case SmartOp.isTrue:
        return s.liked;
      case SmartOp.isFalse:
        return !s.liked;
    }
  }
}

class SmartRules {
  SmartRules({this.matchAll = true, List<SmartCond>? conds, this.sort = SmartSort.random, this.limit})
    : conds = conds ?? [];
  bool matchAll;
  List<SmartCond> conds;
  SmartSort sort;
  int? limit;

  SmartRules copy() => SmartRules.fromJson(jsonDecode(jsonEncode(toJson())) as Map<String, dynamic>);

  Map<String, dynamic> toJson() => {
    'all': matchAll,
    'conds': conds.map((c) => c.toJson()).toList(),
    'sort': sort.name,
    'limit': limit,
  };

  factory SmartRules.fromJson(Map<String, dynamic> j) => SmartRules(
    matchAll: j['all'] as bool? ?? true,
    conds: [
      for (final c in (j['conds'] as List? ?? const []))
        SmartCond.fromJson((c as Map).cast<String, dynamic>()),
    ],
    sort: SmartSort.values.asNameMap()[j['sort']] ?? SmartSort.random,
    limit: j['limit'] as int?,
  );

  static SmartRules parse(String s) {
    try {
      return SmartRules.fromJson(jsonDecode(s) as Map<String, dynamic>);
    } catch (_) {
      return SmartRules();
    }
  }

  /// Сід для випадкового порядку: стабільний протягом сеансу.
  static final _sessionSeed = Random().nextInt(1 << 30);

  List<Song> apply(List<Song> songs, {int seed = 0}) {
    final now = DateTime.now();
    var out = songs.where((s) {
      if (conds.isEmpty) return true;
      return matchAll ? conds.every((c) => c.test(s, now)) : conds.any((c) => c.test(s, now));
    }).toList();
    switch (sort) {
      case SmartSort.random:
        out.shuffle(Random(_sessionSeed ^ seed));
      case SmartSort.mostPlayed:
        out.sort((a, b) => b.playCount.compareTo(a.playCount));
      case SmartSort.leastPlayed:
        out.sort((a, b) => a.playCount.compareTo(b.playCount));
      case SmartSort.recentlyAdded:
        out.sort((a, b) => b.addedAt.compareTo(a.addedAt));
      case SmartSort.recentlyPlayed:
        out.sort((a, b) => (b.lastPlayedAt ?? DateTime(0)).compareTo(a.lastPlayedAt ?? DateTime(0)));
      case SmartSort.title:
        out.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
      case SmartSort.artist:
        out.sort((a, b) => a.artist.toLowerCase().compareTo(b.artist.toLowerCase()));
    }
    if (limit != null && limit! > 0 && out.length > limit!) out = out.sublist(0, limit!);
    return out;
  }

  /// Готові розумні плейлисти, які створюються при першому запуску.
  static List<(String, SmartRules)> get defaults => [
    (
      'Найчастіше',
      SmartRules(
        conds: [SmartCond(SmartField.playCount, SmartOp.gt, '0')],
        sort: SmartSort.mostPlayed,
        limit: 50,
      ),
    ),
    (
      'Нові за 30 днів',
      SmartRules(conds: [SmartCond(SmartField.addedAt, SmartOp.inLast, '30')], sort: SmartSort.recentlyAdded),
    ),
    (
      'Ще не слухали',
      SmartRules(conds: [SmartCond(SmartField.lastPlayed, SmartOp.never)], sort: SmartSort.random),
    ),
    (
      'Давно не слухали',
      SmartRules(
        conds: [
          SmartCond(SmartField.playCount, SmartOp.gt, '2'),
          SmartCond(SmartField.lastPlayed, SmartOp.notInLast, '60'),
        ],
        sort: SmartSort.random,
      ),
    ),
  ];
}
