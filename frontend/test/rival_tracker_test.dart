import 'dart:typed_data';

import 'package:cipher_hunt/rival_news.dart';
import 'package:cipher_hunt/rival_sound.dart';
import 'package:cipher_hunt/rival_tracker.dart';
import 'package:flutter_test/flutter_test.dart';

RivalFinish fin(String code, {int round = 2, int place = 2, String at = 't', bool last = false, bool done = false}) =>
    RivalFinish(code: code, name: 'N$code', round: round, place: place, at: at, reachedFinal: last, huntDone: done);

RivalNews news(List<RivalFinish> f, {String me = 'ME', int? round = 3, Map<String, int> ranks = const {}}) =>
    RivalNews(myCode: me, myRound: round, ranks: ranks, finishes: f);

/// A tracker with an empty baseline, then one poll.
List<RivalBanner> after(List<RivalFinish> f, {int? round = 3}) =>
    (RivalTracker()..take(news([], round: round))).take(news(f, round: round));

void main() {
  test('baseline, reset and team change replay nothing', () {
    final t = RivalTracker();
    expect(t.take(news([fin('A')])), isEmpty);
    expect(t.take(news([fin('A')])), isEmpty);
    expect(t.take(news([fin('A'), fin('B')], me: 'OTHER')), isEmpty);
    t.reset();
    expect(t.take(news([fin('A'), fin('C')], me: 'OTHER')), isEmpty);
  });

  test('a finish removed by the organiser shows again when redone', () {
    final t = RivalTracker()..take(news([]));
    expect(t.take(news([fin('A')])), hasLength(1));
    expect(t.take(news([])), isEmpty);
    expect(t.take(news([fin('A')])), hasLength(1));
  });

  test('my own finish: ordinals, first, hunt done', () {
    String line(int place) => after([fin('ME', place: place)]).single.line;
    expect(line(1), "You're the first team to clear it!");
    for (final e in {2: '2nd', 3: '3rd', 4: '4th', 11: '11th', 12: '12th', 13: '13th', 21: '21st', 112: '112th'}.entries) {
      expect(line(e.key), '${e.value} team to clear it.');
    }
    final b = after([fin('ME')]).single;
    expect([b.tone, b.title], [RivalTone.mine, 'Round 2 done!']);
    final d = after([fin('ME', done: true, last: true)]).single;
    expect([d.tone, d.title, d.line], [RivalTone.mine, 'Hunt complete!', 'You finished every round.']);
  });

  test('several of my own at once were filled in by the organisers: no banners', () {
    expect(after([fin('ME', round: 1), fin('ME', round: 2)]), isEmpty);
  });

  test('rival texts', () {
    List<Object> one(RivalFinish f, {int round = 3}) {
      final b = after([f], round: round).single;
      return [b.tone, b.title, b.line];
    }

    expect(one(fin('A', done: true, last: true, place: 1)),
        [RivalTone.finale, 'NA finished the hunt!', 'Every round cleared. Can you catch them?']);
    expect(one(fin('A', last: true, place: 1)),
        [RivalTone.finale, 'NA reached the final round!', 'They are facing The Guardian now.']);
    expect(one(fin('A', place: 1), round: 2), [RivalTone.first, 'FIRST! NA', 'First team to clear Round 2.']);
    expect(one(fin('A'), round: 2), [RivalTone.rival, 'NA escaped Round 2!', "You're still inside. Hurry!"]);
    expect(one(fin('A', place: 4)), [RivalTone.rival, 'NA cleared Round 2', 'Team number 4 to do it.']);
  });

  test('quiet in audio and timed rounds only', () {
    for (var r = 1; r <= 10; r++) {
      expect(after([fin('A')], round: r).single.quiet, [1, 5, 6, 7].contains(r), reason: 'round $r');
    }
    expect(after([fin('A')], round: null).single.quiet, false);
  });

  test('overtaken, measured from the last fresh finish', () {
    final t = RivalTracker()..take(news([], ranks: {'ME': 1, 'A': 2}));
    // A poll without a fresh finish must not move the reference ranks.
    expect(t.take(news([], ranks: {'ME': 2, 'A': 1})), isEmpty);
    final b = t.take(news([fin('A', place: 2)], ranks: {'ME': 2, 'A': 1})).single;
    expect([b.tone, b.title, b.line],
        [RivalTone.overtaken, 'NA passed you!', "They cleared Round 2. You're now #2."]);
    // Already ahead: not passed again.
    final c = t.take(news([fin('A', place: 2), fin('A', round: 3)], ranks: {'ME': 2, 'A': 1})).single;
    expect(c.tone, RivalTone.rival);
  });

  test('no overtake when a rank is missing', () {
    final t = RivalTracker()..take(news([], ranks: {'ME': 1}));
    expect(t.take(news([fin('A')], ranks: {'ME': 2, 'A': 1})).single.tone, RivalTone.rival);
  });

  test('only the latest finish of a team says it passed me', () {
    final t = RivalTracker()..take(news([], ranks: {'ME': 1, 'A': 2}));
    final out = t.take(news([fin('A'), fin('A', round: 3)], ranks: {'ME': 2, 'A': 1}));
    expect([for (final b in out) b.tone], [RivalTone.rival, RivalTone.overtaken]);
  });

  test('order: mine first, then rivals oldest first', () {
    final out = after([fin('A', round: 4), fin('B', round: 5), fin('ME')]);
    expect([for (final b in out) b.title], ['Round 2 done!', 'NA cleared Round 4', 'NB cleared Round 5']);
  });

  test('merging', () {
    final two = after([fin('A'), fin('B')]).single;
    expect([two.tone, two.title, two.line], [RivalTone.rival, '2 teams cleared Round 2', 'NA and NB.']);
    final four = after([fin('A'), fin('B'), fin('C'), fin('D')], round: 2).single;
    expect(four.title, '4 teams cleared Round 2');
    expect(four.line, "NA, NB and 2 more. You're still inside!");
    expect(after([fin('A'), fin('ME'), fin('B', round: 4)]), hasLength(3));
    for (final special in [fin('C', place: 1), fin('C', last: true), fin('C', done: true)]) {
      expect(after([fin('A'), fin('B'), special]), hasLength(3));
    }
    final t = RivalTracker()..take(news([], ranks: {'ME': 1, 'A': 2, 'B': 3}));
    expect(t.take(news([fin('A'), fin('B')], ranks: {'ME': 2, 'A': 1, 'B': 3})), hasLength(2));
  });

  test('sound: mute is remembered and play never throws', () {
    for (final muted in [true, false]) {
      RivalSound.muted = muted;
      expect(RivalSound.muted, muted);
      for (final tone in RivalTone.values) {
        expect(() => RivalSound.play(tone), returnsNormally);
      }
    }
  });

  test('sound: short, soft, click-free WAV', () {
    for (final tone in RivalTone.values) {
      final bytes = RivalSound.wav(tone);
      expect(String.fromCharCodes(bytes.sublist(0, 4)), 'RIFF');
      final data = ByteData.sublistView(bytes, 44);
      final samples = [for (var i = 0; i < data.lengthInBytes; i += 2) data.getInt16(i, Endian.little)];
      expect(samples.length, lessThanOrEqualTo((0.9 * RivalSound.rate).round()));
      expect(samples.every((s) => s.abs() <= 8192), isTrue);
      expect([samples.first, samples.last], [0, 0]);
    }
  });

  test('first to clear a round wins over passed you, and says so', () {
    final t = RivalTracker()..take(const RivalNews(myCode: 'A', ranks: {'A': 1, 'B': 1}));
    final b = t.take(const RivalNews(myCode: 'A', ranks: {'A': 2, 'B': 1}, finishes: [
      RivalFinish(code: 'B', name: 'Falcons', round: 1, place: 1, at: 'x'),
    ])).single;
    expect(b.tone, RivalTone.first);
    expect(b.line, "First team to clear Round 1. You're now #2.");
  });
}
