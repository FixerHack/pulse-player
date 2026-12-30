import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/atomic_file.dart';
import '../core/paths.dart';
import '../data/db.dart';
import '../data/library.dart';
import 'sounds.dart';

/// Party Mode: «сет» — сценарій-таймлайн із блоків, який виконується автоматично,
/// а діджей може втрутитися (Далі, Пауза, Пропустити, Аварійна зупинка, Soundboard).

enum BlockKind { track, pause, hold, effect, transition, announce }

enum TransitionKind { cut, crossfade, fadeOutPause }

/// Ефект у певний момент треку («на 1:32 — airhorn»).
class CueEffect {
  CueEffect({required this.atMs, required this.soundId});
  int atMs;
  String soundId;

  Map<String, dynamic> toJson() => {'at': atMs, 'sound': soundId};
  static CueEffect fromJson(Map<String, dynamic> j) =>
      CueEffect(atMs: (j['at'] as num?)?.toInt() ?? 0, soundId: '${j['sound']}');
}

/// Один крок сету. Поля використовуються залежно від [kind]:
/// - track: [songHash], [cueInMs], [cueOutMs], [gainDb], [fadeInMs], [fadeOutMs], [cues];
/// - pause: [durationMs];
/// - hold: [songHash]? (без треку — тиша), [cueInMs]..[cueOutMs] — відрізок, що зациклюється;
/// - effect: [soundId], [wait] (чекати кінця звуку чи грати поверх наступного блоку), [gainDb];
/// - transition: [transition], [durationMs] (crossfade/fade), [pauseMs] (для fadeOutPause);
/// - announce: [soundId] (свій запис), [gainDb], [duckMusic].
class SetBlock {
  SetBlock({
    required this.kind,
    String? id,
    this.songHash,
    this.cueInMs = 0,
    this.cueOutMs,
    this.gainDb = 0,
    this.fadeInMs = 0,
    this.fadeOutMs = 0,
    List<CueEffect>? cues,
    this.durationMs = 16000,
    this.soundId,
    this.wait = false,
    this.transition = TransitionKind.crossfade,
    this.pauseMs = 2000,
    this.duckMusic = true,
  }) : id = id ?? _newId(),
       cues = cues ?? [];

  final String id;
  BlockKind kind;
  String? songHash;
  int cueInMs;
  int? cueOutMs;
  double gainDb;
  int fadeInMs;
  int fadeOutMs;
  List<CueEffect> cues;
  int durationMs;
  String? soundId;
  bool wait;
  TransitionKind transition;
  int pauseMs;
  bool duckMusic;

  static final _rnd = Random();
  static String _newId() =>
      '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${_rnd.nextInt(1 << 20).toRadixString(36)}';

  factory SetBlock.track(String hash) => SetBlock(kind: BlockKind.track, songHash: hash);
  factory SetBlock.pause([int ms = 16000]) => SetBlock(kind: BlockKind.pause, durationMs: ms);
  factory SetBlock.hold() => SetBlock(kind: BlockKind.hold);
  factory SetBlock.effect(String soundId) => SetBlock(kind: BlockKind.effect, soundId: soundId);
  factory SetBlock.transition([TransitionKind t = TransitionKind.crossfade]) =>
      SetBlock(kind: BlockKind.transition, transition: t, durationMs: 6000);
  factory SetBlock.announce(String soundId) => SetBlock(kind: BlockKind.announce, soundId: soundId, wait: true);

  SetBlock copy() => SetBlock.fromJson(jsonDecode(jsonEncode(toJson())) as Map<String, dynamic>, newId: true);

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind.name,
    if (songHash != null) 'song': songHash,
    if (cueInMs != 0) 'cueIn': cueInMs,
    if (cueOutMs != null) 'cueOut': cueOutMs,
    if (gainDb != 0) 'gain': gainDb,
    if (fadeInMs != 0) 'fadeIn': fadeInMs,
    if (fadeOutMs != 0) 'fadeOut': fadeOutMs,
    if (cues.isNotEmpty) 'cues': cues.map((c) => c.toJson()).toList(),
    'duration': durationMs,
    if (soundId != null) 'sound': soundId,
    'wait': wait,
    'transition': transition.name,
    'pause': pauseMs,
    'duck': duckMusic,
  };

  static SetBlock fromJson(Map<String, dynamic> j, {bool newId = false}) => SetBlock(
    id: newId ? null : j['id'] as String?,
    kind: BlockKind.values.asNameMap()[j['kind']] ?? BlockKind.pause,
    songHash: j['song'] as String?,
    cueInMs: (j['cueIn'] as num?)?.toInt() ?? 0,
    cueOutMs: (j['cueOut'] as num?)?.toInt(),
    gainDb: (j['gain'] as num?)?.toDouble() ?? 0,
    fadeInMs: (j['fadeIn'] as num?)?.toInt() ?? 0,
    fadeOutMs: (j['fadeOut'] as num?)?.toInt() ?? 0,
    cues: [
      for (final c in (j['cues'] as List? ?? const [])) CueEffect.fromJson((c as Map).cast<String, dynamic>()),
    ],
    durationMs: (j['duration'] as num?)?.toInt() ?? 16000,
    soundId: j['sound'] as String?,
    wait: j['wait'] as bool? ?? false,
    transition: TransitionKind.values.asNameMap()[j['transition']] ?? TransitionKind.crossfade,
    pauseMs: (j['pause'] as num?)?.toInt() ?? 2000,
    duckMusic: j['duck'] as bool? ?? true,
  );
}

class PartySet {
  PartySet({required this.id, required this.name, List<SetBlock>? blocks, DateTime? updatedAt})
    : blocks = blocks ?? [],
      updatedAt = updatedAt ?? DateTime.now();

  final String id;
  String name;
  List<SetBlock> blocks;
  DateTime updatedAt;

  Map<String, dynamic> toJson() => {
    'format': 'pulse-set/1',
    'id': id,
    'name': name,
    'updatedAt': updatedAt.millisecondsSinceEpoch,
    'blocks': blocks.map((b) => b.toJson()).toList(),
  };

  static PartySet fromJson(Map<String, dynamic> j) => PartySet(
    id: '${j['id']}',
    name: (j['name'] as String?) ?? 'Сет',
    updatedAt: DateTime.fromMillisecondsSinceEpoch((j['updatedAt'] as num?)?.toInt() ?? 0),
    blocks: [for (final b in (j['blocks'] as List? ?? const [])) SetBlock.fromJson((b as Map).cast<String, dynamic>())],
  );
}

/// Тривалість відтворюваного відрізка треку з урахуванням cue-точок.
int trackSpanMs(SetBlock b, Song? s) {
  final total = s?.durationMs ?? 0;
  final out = (b.cueOutMs ?? total).clamp(0, total > 0 ? total : 1 << 31);
  return max(0, out - b.cueInMs);
}

/// Сети й звуки Party Mode. Зберігаються як файли в `<root>/party`.
class PartyStore extends ChangeNotifier {
  PartyStore(this.library);
  final Library library;

  final List<PartySet> sets = [];
  final List<PartySound> sounds = [];

  /// Пади Soundboard: id звуків (до 12 — F1…F12, перші 9 також на клавішах 1…9).
  List<String> pads = [];
  static const padCount = 12;

  static Directory get dir => Directory(p.join(AppPaths.root.path, 'party'));
  static Directory get setsDir => Directory(p.join(dir.path, 'sets'));
  static Directory get soundsDir => Directory(p.join(dir.path, 'sounds'));
  static File get _soundsIndex => File(p.join(dir.path, 'sounds.json'));

  Future<void> init() async {
    await setsDir.create(recursive: true);
    await soundsDir.create(recursive: true);
    await BuiltinSounds.ensure(soundsDir.path);
    sounds
      ..clear()
      ..addAll(BuiltinSounds.list(soundsDir.path));
    try {
      if (await _soundsIndex.exists()) {
        final j = jsonDecode(await _soundsIndex.readAsString()) as Map<String, dynamic>;
        for (final s in (j['custom'] as List? ?? const [])) {
          final snd = PartySound.fromJson((s as Map).cast<String, dynamic>(), soundsDir.path);
          if (File(snd.path).existsSync()) sounds.add(snd);
        }
        pads = (j['pads'] as List? ?? const []).map((e) => '$e').toList();
      }
    } catch (e) {
      debugPrint('party sounds load failed: $e');
    }
    if (pads.isEmpty) pads = BuiltinSounds.defaultPads;
    sets.clear();
    for (final f in setsDir.listSync().whereType<File>().where((f) => f.path.endsWith('.json'))) {
      try {
        sets.add(PartySet.fromJson(jsonDecode(f.readAsStringSync()) as Map<String, dynamic>));
      } catch (e) {
        debugPrint('party set ${f.path} broken: $e');
      }
    }
    sets.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    notifyListeners();
  }

  PartySet? byId(String id) => sets.where((s) => s.id == id).firstOrNull;
  PartySound? sound(String? id) => id == null ? null : sounds.where((s) => s.id == id).firstOrNull;

  Song? song(String? hash) =>
      hash == null ? null : library.songs.where((s) => s.fileHash == hash).firstOrNull;

  Future<PartySet> create(String name, {List<SetBlock>? blocks}) async {
    final s = PartySet(
      id: DateTime.now().microsecondsSinceEpoch.toRadixString(36),
      name: name,
      blocks: blocks,
    );
    sets.insert(0, s);
    await save(s);
    return s;
  }

  Future<void> save(PartySet s) async {
    s.updatedAt = DateTime.now();
    final f = File(p.join(setsDir.path, '${s.id}.json'));
    await writeAtomic(f.path, const JsonEncoder.withIndent(' ').convert(s.toJson()));
    notifyListeners();
  }

  Future<PartySet> duplicate(PartySet s) =>
      create('${s.name} (копія)', blocks: s.blocks.map((b) => b.copy()).toList());

  Future<void> delete(PartySet s) async {
    sets.remove(s);
    final f = File(p.join(setsDir.path, '${s.id}.json'));
    if (await f.exists()) await f.delete();
    notifyListeners();
  }

  /// Свій звук (ефект або оголошення): файл копіюється в папку Pulse.
  Future<PartySound> addSound(String path, {String? name}) async {
    final ext = p.extension(path).toLowerCase();
    final id = 'c${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';
    final dest = p.join(soundsDir.path, '$id$ext');
    await File(path).copy(dest);
    final s = PartySound(id: id, name: name ?? p.basenameWithoutExtension(path), path: dest, builtIn: false);
    sounds.add(s);
    await _saveSounds();
    return s;
  }

  Future<void> renameSound(PartySound s, String name) async {
    s.name = name;
    await _saveSounds();
  }

  Future<void> deleteSound(PartySound s) async {
    if (s.builtIn) return;
    sounds.remove(s);
    pads = pads.map((id) => id == s.id ? '' : id).toList();
    try {
      await File(s.path).delete();
    } catch (_) {}
    await _saveSounds();
  }

  Future<void> setPad(int i, String? soundId) async {
    while (pads.length < padCount) {
      pads.add('');
    }
    pads[i] = soundId ?? '';
    await _saveSounds();
  }

  Future<void> _saveSounds() async {
    await writeAtomic(
      _soundsIndex.path,
      jsonEncode({
        'custom': sounds.where((s) => !s.builtIn).map((s) => s.toJson()).toList(),
        'pads': pads,
      }),
    );
    notifyListeners();
  }

  /// Орієнтовна тривалість сету (утримання й ефекти поверх музики не враховуються).
  int totalMs(PartySet set) {
    var total = 0;
    for (var i = 0; i < set.blocks.length; i++) {
      final b = set.blocks[i];
      switch (b.kind) {
        case BlockKind.track:
          total += trackSpanMs(b, song(b.songHash));
        case BlockKind.pause:
          total += b.durationMs;
        case BlockKind.hold:
          break;
        case BlockKind.effect || BlockKind.announce:
          if (b.wait) total += sound(b.soundId)?.durationMs ?? 0;
        case BlockKind.transition:
          if (b.transition == TransitionKind.crossfade) total -= b.durationMs;
          if (b.transition == TransitionKind.fadeOutPause) total += b.pauseMs;
      }
    }
    return max(0, total);
  }
}
