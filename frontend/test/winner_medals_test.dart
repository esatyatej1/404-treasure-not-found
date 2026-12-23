import 'dart:io';

import 'package:cipher_hunt/api.dart';
import 'package:cipher_hunt/sabotage_layer.dart';
import 'package:cipher_hunt/theme.dart';
import 'package:cipher_hunt/winner_reveal.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

TeamStanding _team(String code, String name, {int? skipped}) {
  final rounds = [
    for (var n = 1; n <= 10; n++)
      n == skipped
          ? RoundProgress(n, 'pending', 0, access: 'skipped')
          : RoundProgress(n, 'completed', 100 + n, done: 5, total: 5, access: 'done', seconds: 60 * n),
  ];
  return TeamStanding(
    code: code,
    teamName: name,
    leader: 'Asha',
    size: 4,
    rounds: rounds,
    completed: rounds.where((r) => r.status == 'completed').length,
    totalScore: rounds.fold(0, (sum, r) => sum + r.score),
    rank: 1,
    clock: GameClock(started: true, ended: true, seconds: 3723),
    finished: true,
  );
}

Dashboard _board(List<TeamStanding> teams, HuntResult result) => Dashboard(
      [for (var n = 1; n <= 10; n++) RoundInfo(n, 'Round $n', 'game', 'live')],
      teams,
      10,
      hunt: GameClock(started: true, seconds: 4000),
      result: result,
    );

/// [alone] leaves out second and third place, so the chest comes at once.
RevealData _won({int? skipped, bool alone = false}) => RevealData.result(
      _board(
        [_team('A', 'Night Owls', skipped: skipped), _team('B', 'Sea Dogs'), _team('C', 'Lost Compass')],
        HuntResult(decided: true, id: 'r1', places: [('A', 1), if (!alone) ...[('B', 2), ('C', 3)]]),
      ),
    );

const _keys = ['decoder', 'saboteur', 'funniest', 'ghost', 'keys', 'rapid', 'maze', 'shadow', 'talker', 'hints', 'finest', 'brave'];

/// [n] awards for as many teams; the third is a funny chat with the longest quote allowed.
List<Award> _awards(int n) => [
      for (var i = 0; i < n; i++)
        Award(
          key: _keys[i],
          title: 'Award number ${i + 1}',
          code: i == 0 ? 'A' : 'T$i',
          teamName: i == 1 ? 'The Extraordinary Treasure Seekers Of EST' : 'Crew ${i + 1}',
          line: 'Reached the Ghost Room in ${i + 1} min 30 s',
          quote: i == 2 ? 'Sir, my grandmother forgot this password and she cannot open her pickle jar, please help her out ra, one time' : '',
        ),
    ];

RevealData _withAwards(int n) => RevealData.result(
      _board([_team('A', 'Night Owls'), _team('B', 'Sea Dogs')],
          HuntResult(decided: true, id: 'r1', places: const [('A', 1), ('B', 2)], awards: _awards(n))),
    );

RevealData _tied() => RevealData.result(_board(
      [_team('A', 'Night Owls'), _team('B', 'Sea Dogs')],
      const HuntResult(decided: true, id: 'r2', places: [('A', 1), ('B', 1)]),
    ));

RevealData _finale() {
  final me = _team('A', 'Night Owls');
  return RevealData.finale(_board([me, _team('B', 'Sea Dogs')], const HuntResult(waiting: 1)), me);
}

/// The show animates for ever, so time is stepped by hand (never pumpAndSettle).
Future<void> _run(WidgetTester tester, double seconds) async {
  for (var i = 0; i < (seconds * 10).round(); i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _open(WidgetTester tester, Size size, RevealData data, {VoidCallback? onClose}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: WinnerReveal(data: data, onClose: onClose ?? () {})));
}

/// Every medal title is on screen and fully faded in.
void _expectMedals(WidgetTester tester, Size size) {
  expect(roundHonours.keys, List.generate(10, (i) => i + 1));
  for (final (title, line) in roundHonours.values) {
    for (final p in tester.renderObjectList<RenderParagraph>(find.text(line))) {
      expect(p.didExceedMaxLines, isFalse, reason: '"$line" is cut off');
    }
    final text = find.text(title);
    expect(text, findsOneWidget, reason: title);
    final box = tester.getRect(text);
    expect((Offset.zero & size).contains(box.topLeft) && (Offset.zero & size).contains(box.bottomRight), isTrue,
        reason: '$title is off screen at $box');
    for (final o in tester.widgetList<Opacity>(find.ancestor(of: text, matching: find.byType(Opacity)))) {
      expect(o.opacity, 1, reason: '$title is still faded');
    }
  }
}

/// The app's fonts come from the web, which tests cannot reach; the test font
/// that replaces them draws every letter as a full square, about twice as wide.
/// Roboto ships with Flutter and is still a little wider than EB Garamond.
Future<void> _loadFonts() async {
  final file = File('${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf');
  final bytes = ByteData.sublistView(file.readAsBytesSync());
  final families = {
    for (final w in FontWeight.values) ...[
      HuntFonts.display(fontWeight: w).fontFamily!,
      for (final s in FontStyle.values) HuntFonts.body(fontWeight: w, fontStyle: s).fontFamily!,
    ],
  };
  for (final f in families) {
    await (FontLoader(f)..addFont(Future.value(bytes))).load();
  }
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('the TV plays each finished team once, closes by itself, then shows the winner', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    HuntApi.latest.value = null;
    SabotageLayer.suspended.value = true;
    addTearDown(() {
      SabotageLayer.suspended.value = false;
      HuntApi.latest.value = null;
    });
    await tester.pumpWidget(const MaterialApp(home: WinnerLayer(child: SizedBox())));
    final teams = [_team('A', 'Night Owls'), _team('B', 'Sea Dogs')];
    void poll([HuntResult result = const HuntResult(waiting: 1)]) => HuntApi.latest.value = _board(teams, result);

    poll();
    await _run(tester, 8);
    expect(find.text('Night Owls'), findsOneWidget);
    expect(find.text('A crew has reached the treasure'), findsOneWidget);
    poll(); // the second team waits its turn
    await _run(tester, 1);
    expect(find.text('Sea Dogs'), findsNothing);
    await _run(tester, 20);
    expect(find.byType(WinnerReveal), findsNothing);

    poll();
    await _run(tester, 8);
    expect(find.text('Sea Dogs'), findsOneWidget);
    await _run(tester, 20);
    poll(); // both seen: nothing repeats
    await _run(tester, 1);
    expect(find.byType(WinnerReveal), findsNothing);

    poll(const HuntResult(decided: true, id: 'tv1', places: [('A', 1), ('B', 2)]));
    await _run(tester, 1.5);
    expect(find.text('The hunt is over'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final size in const [Size(1280, 800), Size(375, 812)]) {
    final at = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('the winner gets ten medals with points at $at', (tester) async {
      await _open(tester, size, _won());
      await _run(tester, 30);
      _expectMedals(tester, size);
      for (var n = 1; n <= 10; n++) {
        expect(find.text(roundHonours[n]!.$2), findsOneWidget);
        expect(find.text('${100 + n} gold coins'), findsOneWidget);
      }
      expect(find.text('Not finished'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a skipped round reads Not finished at $at', (tester) async {
      await _open(tester, size, _won(skipped: 8));
      await _run(tester, 30);
      _expectMedals(tester, size);
      expect(find.text('Not finished'), findsOneWidget);
      expect(find.text(roundHonours[8]!.$2), findsNothing);
      expect(find.text('0 gold coins'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the finale shows medals before the winner is decided at $at', (tester) async {
      await _open(tester, size, _finale());
      await _run(tester, 20); // the TV closes it by itself
      _expectMedals(tester, size);
      expect(find.text('101 gold coins'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('tied winners get medals without points at $at', (tester) async {
      await _open(tester, size, _tied());
      await _run(tester, 30);
      _expectMedals(tester, size);
      expect(find.textContaining('gold coins'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    for (final n in [1, 2, 4, 5, 10, 12]) {
      testWidgets('$n awards come after the medals and fit at $at', (tester) async {
        await _open(tester, size, _withAwards(n));
        await _run(tester, 60);
        expect(find.text(roundHonours[1]!.$1), findsNothing);
        for (final a in _awards(n)) {
          final box = tester.getRect(find.text(a.teamName));
          expect((Offset.zero & size).contains(box.topLeft) && (Offset.zero & size).contains(box.bottomRight), isTrue,
              reason: '${a.teamName} is off screen at $box');
          expect(find.textContaining(a.quote.isEmpty ? a.line : a.quote), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('awards that arrive during the show still get their turn, taps move on at $at', (tester) async {
      var closed = 0;
      addTearDown(() => HuntApi.latest.value = null);
      await _open(tester, size, _won(alone: true), onClose: () => closed++);
      await _run(tester, 3);
      HuntApi.latest.value = _board([_team('A', 'Night Owls')], HuntResult(decided: true, id: 'other', awards: _awards(3)));
      HuntApi.latest.value = _board([_team('A', 'Night Owls')], HuntResult(decided: true, id: 'r1', awards: _awards(2)));
      await _run(tester, 18.5); // all medals are in
      final middle = size.center(Offset.zero);
      expect(find.text('Awards for everyone'), findsNothing);
      await tester.tapAt(middle);
      await _run(tester, 1);
      expect(find.text('Awards for everyone'), findsOneWidget);
      await tester.tapAt(middle); // still being read out
      await _run(tester, 3);
      expect(closed, 0);
      expect(find.text('Award number 2'), findsOneWidget);
      expect(find.text('Award number 3'), findsNothing);
      await tester.tapAt(middle);
      await tester.pump();
      expect(closed, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a tap skips to the medals and a later tap closes at $at', (tester) async {
      var closed = 0;
      await _open(tester, size, _won(alone: true), onClose: () => closed++);
      final middle = size.center(Offset.zero);
      final first = find.text(roundHonours[1]!.$1);

      await _run(tester, 3); // the chest is still shut: a tap does nothing
      await tester.tapAt(middle);
      await _run(tester, 1);
      expect(first, findsNothing);

      await _run(tester, 4); // t = 8 s, well before the medals come by themselves
      expect(first, findsNothing);
      await tester.tapAt(middle);
      await _run(tester, 1);
      expect(first, findsOneWidget);

      await tester.tapAt(middle); // medals still arriving: must not close
      await _run(tester, 1);
      expect(closed, 0);

      await _run(tester, 7);
      _expectMedals(tester, size);
      await tester.tapAt(middle);
      await tester.pump();
      expect(closed, 1);
      expect(tester.takeException(), isNull);
    });
  }
}
