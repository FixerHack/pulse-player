import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pulse/party/party_set.dart';
import 'package:pulse/party/sounds.dart';

void main() {
  test('сет переживає збереження в JSON без втрат', () {
    final s = PartySet(
      id: 'x',
      name: 'Випускний',
      blocks: [
        SetBlock.track('abc')
          ..cueInMs = 12000
          ..cueOutMs = 95000
          ..fadeInMs = 2000
          ..gainDb = -3
          ..cues.add(CueEffect(atMs: 60000, soundId: 'b_airhorn')),
        SetBlock.transition(TransitionKind.fadeOutPause)
          ..durationMs = 4000
          ..pauseMs = 1500,
        SetBlock.hold(),
        SetBlock.pause(16000),
        SetBlock.effect('b_siren')..wait = true,
        SetBlock.announce('c1')..duckMusic = false,
      ],
    );
    final back = PartySet.fromJson(s.toJson());
    expect(back.name, 'Випускний');
    expect(back.blocks.map((b) => b.kind), s.blocks.map((b) => b.kind));
    final t = back.blocks.first;
    expect([t.cueInMs, t.cueOutMs, t.fadeInMs, t.gainDb], [12000, 95000, 2000, -3]);
    expect(t.cues.single.soundId, 'b_airhorn');
    expect(back.blocks[1].transition, TransitionKind.fadeOutPause);
    expect(back.blocks[1].pauseMs, 1500);
    expect(back.blocks[4].wait, isTrue);
    expect(back.blocks[5].duckMusic, isFalse);
    // Копія блоку має новий id, але ті самі налаштування.
    final copy = t.copy();
    expect(copy.id, isNot(t.id));
    expect(copy.cueOutMs, 95000);
  });

  test('вбудовані звуки генеруються як коректні WAV', () async {
    final dir = await Directory.systemTemp.createTemp('pulse_snd');
    try {
      await BuiltinSounds.ensure(dir.path);
      final list = BuiltinSounds.list(dir.path);
      expect(list.length, greaterThanOrEqualTo(8));
      for (final s in list) {
        final bytes = await File(s.path).readAsBytes();
        expect(String.fromCharCodes(bytes.sublist(0, 4)), 'RIFF', reason: s.name);
        expect(String.fromCharCodes(bytes.sublist(8, 12)), 'WAVE', reason: s.name);
        final samples = (bytes.length - 44) ~/ 2;
        expect(samples / 44100 * 1000, closeTo(s.durationMs, 5), reason: s.name);
        // Не тиша й без кліпінгу.
        final data = ByteData.sublistView(bytes, 44);
        var peak = 0;
        for (var i = 0; i < samples; i++) {
          final v = data.getInt16(i * 2, Endian.little).abs();
          if (v > peak) peak = v;
        }
        expect(peak, inInclusiveRange(20000, 32767), reason: s.name);
      }
    } finally {
      await dir.delete(recursive: true);
    }
  });
}
