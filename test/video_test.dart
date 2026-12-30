import 'package:flutter_test/flutter_test.dart';
import 'package:pulse/online/ytmusic.dart';
import 'package:pulse/video/video_service.dart';
import 'package:pulse/video/video_sync.dart';

void main() {
  Duration ms(int v) => Duration(milliseconds: v);

  test('відео наздоганяє звук швидкістю, а велику різницю — перемотуванням', () {
    expect(syncAction(ms(3000), 1), isA<SeekVideo>());
    expect(syncAction(ms(-3000), 1), isA<SeekVideo>());
    expect((syncAction(ms(20), 1) as SetVideoRate).rate, 1);
    expect((syncAction(ms(500), 1) as SetVideoRate).rate, greaterThan(1));
    expect((syncAction(ms(-500), 1) as SetVideoRate).rate, lessThan(1));
    expect((syncAction(ms(0), 1.5) as SetVideoRate).rate, 1.5);
  });

  test('пояснення, чому відео немає', () {
    const ugc = VideoCandidate(id: 'a', title: 't', channel: 'c', durationSec: 1);
    const omv = VideoCandidate(id: 'b', title: 't', channel: 'c', durationSec: 1, official: true);
    expect(VideoService.whyNone(found: 0, moving: const []), contains('немає відео'));
    expect(VideoService.whyNone(found: 4, moving: const []), contains('статичною'));
    expect(VideoService.whyNone(found: 4, moving: const [ugc]), contains('аматорське'));
    expect(VideoService.whyNone(found: 4, moving: const [omv]), isNull);
    expect(VideoService.explain("ERROR: Sign in to confirm you're not a bot"), contains('обмежив'));
    expect(VideoService.explain(Exception('SocketException: Failed host lookup')), contains('інтернет'));
  });

  test('різниця сходиться до нуля без коливань', () {
    var drift = 1.4;
    for (var i = 0; i < 40; i++) {
      final a = syncAction(ms((drift * 1000).round()), 1);
      drift -= ((a as SetVideoRate).rate - 1) * 0.5;
      expect(drift, greaterThan(-0.08));
    }
    expect(drift.abs(), lessThan(0.1));
  });
}
