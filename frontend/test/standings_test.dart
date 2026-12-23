import 'package:cipher_hunt/api.dart';
import 'package:cipher_hunt/winner_reveal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

TeamStanding _team(String code, int gold, int rank, {bool finished = false, bool isTest = false}) => TeamStanding(
      code: code,
      teamName: 'Crew $code',
      leader: 'Asha',
      size: 5,
      rounds: const [],
      completed: finished ? 10 : 8,
      totalScore: gold,
      rank: rank,
      clock: GameClock(started: true, ended: finished, seconds: 100),
      finished: finished,
      isTest: isTest,
    );

Dashboard _board(List<TeamStanding> teams, [HuntResult result = const HuntResult()]) =>
    Dashboard(const [], teams, 8, hunt: GameClock(started: true, seconds: 200), result: result);

void main() {
  test('places follow the server order, not the gold', () {
    final d = _board([_team('A', 3065, 1, finished: true), _team('B', 3324, 2), _team('C', 3200, 3)]);
    expect([for (final (t, p) in d.standings()) (t.code, p)], [('A', 1), ('B', 2), ('C', 3)]);
  });

  test('level teams share a place and the hidden test team leaves no gap', () {
    final d = _board([_team('T', 500, 1, isTest: true), _team('A', 400, 2), _team('B', 400, 2), _team('C', 300, 4)]);
    expect([for (final (t, p) in d.standings()) (t.code, p)], [('A', 1), ('B', 1), ('C', 3)]);
    expect(d.standings(me: 'T').first.$1.code, 'T');
  });

  const places = HuntResult(decided: true, id: 'r', places: [('A', 1), ('B', 2), ('C', 3)]);

  testWidgets('the reveal says why a richer crew came second', (tester) async {
    for (final size in const [Size(1920, 1080), Size(390, 844)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final d = _board([_team('A', 3065, 1, finished: true), _team('B', 3324, 2), _team('C', 3200, 3)], places);
      final data = RevealData.result(d);
      expect(data.names, ['Crew A']);
      await tester.pumpWidget(MaterialApp(home: WinnerReveal(key: ValueKey(size), data: data, onClose: () {})));
      for (var i = 0; i < 150; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('did not finish'), findsNWidgets(2));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }
  });

  test('no such note when nobody finished', () {
    final d = _board([_team('A', 300, 1), _team('B', 200, 2), _team('C', 100, 3)], places);
    expect(RevealData.result(d).runnersUp.any((r) => r.$4), isFalse);
  });
}
