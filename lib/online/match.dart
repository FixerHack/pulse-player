/// Порівняння назв треків між сервісами (Spotify → YouTube Music, заміна недоступних відео).
library;

import 'dart:math';

/// Трек, який треба знайти: відомі назва, виконавець і тривалість.
class WantedTrack {
  const WantedTrack({
    required this.title,
    this.artist = '',
    this.album = '',
    this.durationSec,
    this.coverUrl,
    this.year,
  });
  final String title;

  /// Виконавці через кому.
  final String artist;
  final String album;
  final int? durationSec;
  final String? coverUrl;
  final int? year;
}

/// Значущі слова без вмісту дужок.
Set<String> matchWords(String s) => s
    .toLowerCase()
    .replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), ' ')
    .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
    .where((w) => w.length > 1)
    .toSet();

/// «Пісня - Remastered 2011», «Пісня - DJ X Remix» → «Пісня»: уточнення версії порівнюємо окремо.
String _baseTitle(String s) {
  final m = RegExp(r'^(.+?)\s+[-–—]\s+(.+)$').firstMatch(s);
  if (m == null) return s;
  final note = RegExp(
    r'\b(remaster\w*|version|edit|mono|stereo|mix|bonus|single|feat|ft|from|soundtrack)\b',
    caseSensitive: false,
  );
  return versionsOf(m[2]!).isNotEmpty || note.hasMatch(m[2]!) ? m[1]! : s;
}

Set<String> _allWords(String s) =>
    _fold(s).split(RegExp(r'[^\p{L}\p{N}]+', unicode: true)).where((w) => w.length > 1).toSet();

/// Назва в канонічному вигляді — щоб упізнати той самий трек у бібліотеці.
String normTitle(String s) =>
    _fold(_baseTitle(s))
        .replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), '')
        .replaceAll(RegExp(r'\s(feat|ft)\.?\s.*$'), '')
        .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
        .trim();

/// Кома між виконавцями, але не всередині імені («Tyler, The Creator», «Earth, Wind & Fire»).
final _artistSep = RegExp(
  r',(?!\s*(?:the creator|wind (?:&|and) fire)\b)\s*|\s+(?:feat|ft)\.?\s+|\s*;\s*',
  caseSensitive: false,
);

/// Перший (головний) виконавець зі списку через кому чи «feat.».
String firstArtist(String s) => s.split(_artistSep).first.trim();

/// Окремі виконавці з рядка «A, B feat. C». Знак «&» не ділимо: так пишуться назви гуртів.
List<String> splitArtists(String s) =>
    s.split(_artistSep).map((a) => a.trim()).where((a) => a.isNotEmpty).toList();

/// Версії запису. Пісня й, скажімо, її ремікс — різні речі: качаємо саме те, що просили.
final _versions = <String, RegExp>{
  for (final (name, words) in const [
    ('гачі', r'gachi\p{L}*|гач[іи]\p{L}*|right version|billy herrington|van darkholme'),
    ('ремікс', r'remix\p{L}*|rmx|bootleg|рем[іи]кс\p{L}*|бутлег'),
    ('мешап', r'mash[ -]?up|м[еэ]шап'),
    ('кавер', r'covers?|covered|tribute|кавер\p{L}*'),
    (
      'караоке',
      r'karaoke|instrumental|backing track|караоке|інструментал\p{L}*|инструментал\p{L}*|мінус|минус',
    ),
    (
      'темп',
      r'nightcore|daycore|slowed|sped|speed(?:ed)?[ -]?up|reverb|8d|'
          r'прискорен\p{L}*|сповільнен\p{L}*|уповільнен\p{L}*|ускорен\p{L}*|замедлен\p{L}*',
    ),
    ('бас', r'bass[ -]?boost\p{L}*|басс?буст\p{L}*'),
    ('концерт', r'live|unplugged|наживо|концерт\p{L}*'),
    ('акустика', r'acoustic|акусти\p{L}*'),
    ('пародія', r'parody|пароді\p{L}*|пароди\p{L}*'),
    ('лоуфай', r'lo-?fi'),
    ('демо', r'demo|демо'),
    ('фонк', r'phonk\p{L}*|фонк\p{L}*'),
    ('перезапис', r"\p{L}+['’]s version|re-?recorded|перезапис\p{L}*"),
  ])
    name: RegExp('(?<![\\p{L}\\p{N}])(?:$words)(?![\\p{L}\\p{N}])', caseSensitive: false, unicode: true),
};

/// Які версії названо в рядку («Пісня (Gachi Remix)» → гачі, ремікс).
Set<String> versionsOf(String s) => {
  for (final e in _versions.entries)
    if (e.value.hasMatch(s)) e.key,
  if (s.contains('♂')) 'гачі',
};

final _usualNote = RegExp(
  r'(?<!\p{L})(?:original|album|single|radio|full|official|clean|explicit)\s+(?:mix|version|edit|cut)(?!\p{L})',
  caseSensitive: false,
  unicode: true,
);
final _alteredNote = RegExp(
  r'(?<!\p{L})(?:hard ?style|hard ?bass|techno|house|trap|drill|jersey|dnb|drum (?:and|&|n) bass|dub(?:step)?|'
  r'edit|flip|vip|mix|version|верс[іи]я|extended|orchestr\p{L}*|symphon\p{L}*|piano|guitar|metal|rock|punk|jazz|'
  r'8[- ]?bit|ai|tiktok|rework|refix|medley|a ?cap+ella|session|concert|festival|fest|tour|фестиваль|тур)(?!\p{L})|@',
  caseSensitive: false,
  unicode: true,
);

/// Чи це особливий запис: концерт, ремікс, «(Hardstyle)», «(LIVE @ Москва)».
/// Його обрали саме таким, тож іншим записом тієї самої пісні його не заміняємо.
bool isSpecialVersion(String title) {
  if (versionsOf(title).isNotEmpty) return true;
  // Решту слів шукаємо лише в уточненні: «House of the Rising Sun» — просто назва.
  final notes = [
    for (final m in RegExp(r'[(\[](.*?)[)\]]').allMatches(title)) m.group(1)!,
    ...title.split(RegExp(r'\s(?:[-–—]|\|)\s')).skip(2),
  ];
  return notes.any((n) => _alteredNote.hasMatch(n.replaceAll(_usualNote, ' ')));
}

/// Чи це той самий різновид запису: концертна версія чи ремікс — інша пісня, ніж оригінал.
bool sameVariant(String a, String b) {
  final x = versionsOf(a), y = versionsOf(b);
  if (x.length != y.length || !x.containsAll(y)) return false;
  // Обидва — ремікси, але від різних авторів.
  final p = _detail(a), q = _detail(b);
  return p.isEmpty || q.isEmpty || p.any(q.contains);
}

/// «Скрябин» і «Скрябін», «Beyonce» і «Beyoncé» — той самий виконавець.
String _fold(String s) {
  const from = 'іїєґёéèêëáàâäãåíìîïóòôöõøúùûüñçšžčćłý', to = 'ииегеeeeeaaaaaaiiiioooooouuuuncszccly';
  final b = StringBuffer();
  for (final ch in s.toLowerCase().split('')) {
    final i = from.indexOf(ch);
    b.write(i < 0 ? ch : to[i]);
  }
  return b.toString();
}

/// Частка слів імені, що є у знайденому (1 — точно він). Досить одного з кількох виконавців.
double _artistOverlap(String wanted, String got) {
  final plain = _artistWords(wanted, got);
  return plain < 1 && _cyrillic.hasMatch('$wanted$got')
      ? max(plain, _artistWords(_sound(wanted), _sound(got)))
      : plain;
}

double _artistWords(String wanted, String got) {
  String compact(String s) => _fold(s).replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');
  final words = matchWords(_fold(got)), whole = compact(got);
  var best = 0.0;
  for (final a in splitArtists(wanted)) {
    final c = compact(a);
    // Канал «RickAstleyVEVO» пишеться разом.
    if (c.length >= 3 && whole.contains(c)) return 1;
    final w = matchWords(_fold(a)).difference(const {'the', 'dj'});
    if (w.isEmpty) continue;
    final part = w.where(words.contains).length / w.length;
    if (part > best) best = part;
  }
  return best;
}

final _cyrillic = RegExp(r'\p{Script=Cyrillic}', unicode: true);

/// Один рядок кирилицею, інший — ні: «ДУЛО» і «DULO».
bool _otherAlphabet(String a, String b) => _cyrillic.hasMatch(a) != _cyrillic.hasMatch(b);

const _latin = {
  'а': 'a', 'б': 'b', 'в': 'v', 'г': 'g', 'ґ': 'g', 'д': 'd', 'е': 'e', 'ё': 'e', 'є': 'e', 'ж': 'ž', //
  'з': 'z', 'и': 'i', 'і': 'i', 'ї': 'i', 'й': 'i', 'к': 'k', 'л': 'l', 'м': 'm', 'н': 'n', 'о': 'o',
  'п': 'p', 'р': 'r', 'с': 's', 'т': 't', 'у': 'u', 'ф': 'f', 'х': 'g', 'ц': 'k', 'ч': 'č', 'ш': 'š',
  'щ': 'š', 'ъ': '', 'ы': 'i', 'ь': '', 'э': 'e', 'ю': 'iu', 'я': 'ia',
};

/// Звучання назви незалежно від абетки: «Обійми» і «Obiymy», «ДУЛО» і «DULO» дають одне й те саме.
/// Порівняння грубе (г = х, ц = к: «ц» пишуть і як ts, і як c), тому годиться лише для рядків різними абетками.
String _sound(String s) {
  final b = StringBuffer();
  for (final ch in s.toLowerCase().split('')) {
    b.write(_latin[ch] ?? ch);
  }
  var t = _fold(b.toString().replaceAll('ž', '1').replaceAll('č', '2').replaceAll('š', '3'));
  // Лише після _fold: він перетворює літери з діакритикою.
  for (final (from, to) in const [
    ("'", ''), ('’', ''), ('ʹ', ''), ('ʼ', ''), ('`', ''), ('´', ''), //
    ('shch', '3'), ('sch', '3'), ('sh', '3'), ('zh', '1'), ('ch', '2'), ('kh', 'g'), ('th', 't'), ('ph', 'f'),
    ('ts', 'k'), ('ck', 'k'), ('oo', 'u'), ('yo', 'e'), ('jo', 'e'), ('ye', 'e'), ('je', 'e'),
    ('x', 'ks'), ('c', 'k'), ('q', 'k'), ('w', 'v'), ('h', 'g'), ('y', 'i'), ('j', 'i'),
  ]) {
    t = t.replaceAll(from, to);
  }
  return t.replaceAllMapped(RegExp(r'(\p{L})\1+', unicode: true), (m) => m[1]!);
}

Set<String> _soundWords(String s) =>
    _sound(s).split(RegExp(r'[^\p{L}\p{N}]+', unicode: true)).where((w) => w.isNotEmpty).toSet();

/// Ключ для пошуку того самого треку в бібліотеці; збіг ще треба підтвердити через [sameName].
String soundKey(String s) => _sound(s).replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ').trim();

/// Та сама назва чи ім'я: буквально або іншою абеткою.
bool sameName(String a, String b) =>
    a.toLowerCase() == b.toLowerCase() || (_otherAlphabet(a, b) && soundKey(a) == soundKey(b));

/// Слова уточнення: «Пісня (DJ X Remix)», «Пісня - DJ X Remix» → dj, x, remix.
Set<String> _detail(String title) {
  final parts = [
    for (final m in RegExp(r'[(\[](.*?)[)\]]').allMatches(title)) m.group(1)!,
    ...title.split(RegExp(r'\s[-–—]\s')).skip(1),
  ].where((p) => versionsOf(p).isNotEmpty).join(' ');
  return parts
      .toLowerCase()
      .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
      .where((w) => w.length > 1 && versionsOf(w).isEmpty)
      .toSet()
      .difference(const {
        'dj',
        'version',
        'official',
        'video',
        'audio',
        'edit',
        'mix',
        'the',
        'by',
        'feat',
        'ft',
      });
}

/// Чи знайдене — інша версія, ніж просили: ремікс замість оригіналу або навпаки.
bool otherVersion(WantedTrack w, {required String title, String artist = '', String album = ''}) {
  final want = versionsOf('${w.title} ${w.artist}'), got = versionsOf('$title $artist');
  // Концертний альбом не завжди пише «Live» біля кожної пісні.
  if (got.difference(want).difference(versionsOf(w.album)).isNotEmpty) return true;
  if (want.difference(got).difference(versionsOf(album)).isNotEmpty) return true;
  if (want.contains('ремікс')) {
    // Просили ремікс від X — ремікс від Y не підходить.
    final detail = _detail(w.title);
    final words = '$title $artist'.toLowerCase().split(RegExp(r'[^\p{L}\p{N}]+', unicode: true)).toSet();
    if (detail.isNotEmpty && detail.where(words.contains).length * 2 < detail.length) return true;
  }
  return false;
}

final _brackets = RegExp(r'\(.*?\)|\[.*?\]');

/// Нижче цього значення збіг вважаємо випадковим.
const minMatchScore = 1.2;

/// Наскільки знайдений трек схожий на потрібний (0 — точно не той).
double matchScore(
  WantedTrack w, {
  required String title,
  required String artist,
  String album = '',
  String uploader = '',
  int? durationSec,
}) {
  if (otherVersion(w, title: title, artist: '$artist $uploader', album: album)) return 0;
  final bare = _baseTitle(w.title).replaceAll(RegExp(r'\s(feat|ft)\.?\s.*$', caseSensitive: false), '');
  var want = matchWords(_fold(bare));
  final got = _allWords('$title $artist');
  var translit = false;
  double overlap;
  if (want.isEmpty) {
    // Назва з самих символів («?», «÷») — порівнюємо буквально.
    if (title.trim().toLowerCase() != w.title.trim().toLowerCase()) return 0;
    overlap = 1;
  } else {
    overlap = want.where(got.contains).length / want.length;
    if (overlap < 1 && _otherAlphabet(w.title, title)) {
      // Офіційний реліз буває підписаний латиницею: «ДУЛО» → «DULO».
      final a = _soundWords(bare.replaceAll(_brackets, ' ')), b = _soundWords('$title $artist');
      final part = a.isEmpty ? 0.0 : a.where(b.contains).length / a.length;
      if (part > overlap) {
        overlap = part;
        want = a;
        translit = true;
      }
    }
    if (overlap < 0.6) return 0;
  }
  var score = overlap;
  final gap = w.durationSec == null || durationSec == null ? null : (w.durationSec! - durationSec).abs();
  if (w.artist.trim().isNotEmpty) {
    final who = _artistOverlap(w.artist, '$title $artist $uploader');
    if (who < 0.5) {
      // Чужий виконавець — кавер або інша пісня. Виняток — те саме ім'я іншою абеткою
      // («Бумбокс» / «Boombox»), якщо тривалість збігається майже до секунди.
      final sameAlphabet = _cyrillic.hasMatch(w.artist) == _cyrillic.hasMatch(artist);
      if (sameAlphabet || gap == null || gap > 3) return 0;
    }
    score += 0.7 * who;
  }
  // У назві цього не видно, але пісня — з концертного альбому, якого не просили.
  if (versionsOf(album).difference(versionsOf('${w.title} ${w.album}')).isNotEmpty) score -= 0.3;
  if (gap != null) {
    if (gap > 15) return 0;
    score += 0.6 * (1 - gap / 15);
  }
  // Зайві слова в назві — ознака переробки, якої немає в переліку версій.
  final extra = translit
      ? _soundWords(_baseTitle(title).replaceAll(_brackets, ' '))
            .difference(want)
            .difference(_soundWords(w.artist))
            .length
      : matchWords(_fold(_baseTitle(title))).difference(want).difference(_allWords(w.artist)).length;
  score -= (0.08 * extra).clamp(0, 0.4);
  if (!sameVariant(title, w.title)) score -= 0.4;
  // Одна пісня буває на кількох релізах — беремо з того альбому, який просили.
  if (w.album.isNotEmpty && normTitle(album) == normTitle(w.album)) score += 0.3;
  return score < 0 ? 0 : score;
}

/// Назва відео «Виконавець - Пісня (Official Video)» → (виконавець, пісня).
(String?, String) splitVideoTitle(String raw) {
  // Позначку версії («Gachi Remix Video», «| Live») лишаємо: інакше ремікс виглядав би оригіналом.
  String unlessVersion(Match m) => versionsOf(m[0]!).isEmpty ? '' : m[0]!;
  var t = raw
      .replaceAllMapped(
        RegExp(
          r'\s*[\(\[][^\)\]]*(?<!\p{L})(official|lyrics?|video|audio|visuali[sz]er|hd|hq|4k|mv|прем.?єра|кліп|клип|текст)(?!\p{L})[^\)\]]*[\)\]]',
          caseSensitive: false,
          unicode: true,
        ),
        unlessVersion,
      )
      .replaceAllMapped(RegExp(r'\s*\|.*$'), unlessVersion)
      .replaceAll(
        RegExp(
          r'(?<![-–—])(?:\s+(?:official|music|lyrics?|офіційн\p{L}*|официальн\p{L}*))+\s+(?:video|audio|кліп|клип|відео|видео)\s*$|'
          r'(?<![-–—])\s+(?:кліп|клип)\s*$|\.(?:mp4|mp3|avi|mkv|webm)\s*$',
          caseSensitive: false,
          unicode: true,
        ),
        '',
      )
      .trim();
  if (t.isEmpty) t = raw.trim();
  final m = RegExp(r'^(.{1,80}?)\s+[-–—]\s+(.+)$').firstMatch(t);
  return m == null ? (null, t) : (m.group(1)!.trim(), m.group(2)!.trim());
}

/// Ключ джерела: id відео YouTube або адреса без параметрів — щоб упізнати вже завантажене.
String? sourceKey(String? url) {
  if (url == null || !url.startsWith('http')) return null;
  final u = Uri.tryParse(url);
  if (u == null) return null;
  return youtubeId(url) ?? '${u.host.replaceFirst('www.', '').replaceFirst('m.', '')}${u.path}'.toLowerCase();
}

/// Ідентифікатор відео YouTube (watch?v=, youtu.be/, shorts/).
String? youtubeId(String url) {
  final u = Uri.tryParse(url);
  if (u == null) return null;
  if (u.host.contains('youtu.be')) return u.pathSegments.firstOrNull;
  if (!u.host.contains('youtube.com')) return null;
  final v = u.queryParameters['v'];
  if (v != null && v.isNotEmpty) return v;
  if (u.pathSegments.length >= 2 && u.pathSegments.first == 'shorts') return u.pathSegments[1];
  return null;
}
