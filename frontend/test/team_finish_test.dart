// What a team sees on its own screens when it is done: its finishing place and
// its gold, and nothing about who is winning or who won. That is for the TV.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:cipher_hunt/api.dart';
import 'package:cipher_hunt/rival_news.dart';
import 'package:cipher_hunt/rival_tracker.dart';
import 'package:cipher_hunt/team_home_screen.dart';
import 'package:cipher_hunt/theme.dart';
import 'package:cipher_hunt/winner_reveal.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

TeamStanding _team(String code, String name, int gold, int rank, int? place) => TeamStanding(
      code: code,
      teamName: name,
      leader: 'Asha',
      size: 5,
      rounds: [
        for (var n = 1; n <= 10; n++)
          RoundProgress(n, n == 10 && place == null ? 'pending' : 'completed', gold ~/ 10,
              done: 5, total: 5, access: n == 10 && place == null ? 'closed' : 'done', seconds: 60),
      ],
      completed: place == null ? 9 : 10,
      totalScore: gold,
      rank: rank,
      clock: GameClock(started: true, ended: true, seconds: 3723),
      finished: place != null,
      finishPlace: place,
    );

/// Night Owls finished first with 3000. Sea Dogs came later with 3005 and win.
Dashboard _board({bool decided = false}) => Dashboard(
      [for (var n = 1; n <= 10; n++) RoundInfo(n, 'Round $n', 'game', 'live')],
      [_team('B', 'Sea Dogs', 3005, 1, 2), _team('A', 'Night Owls', 3000, 2, 1), _team('C', 'Lost Compass', 900, 3, null)],
      10,
      hunt: GameClock(started: true, seconds: 4000),
      result: decided
          ? const HuntResult(decided: true, id: 'r1', places: [('B', 1), ('A', 2), ('C', 3)])
          : const HuntResult(waiting: 1),
    );

class _Api extends HuntApi {
  _Api(this.board);
  final Dashboard board;
  @override
  Future<Dashboard> dashboard() async => board;
}

void _login(String code) {
  HuntApi.token = 't';
  HuntApi.myUsername = 'crew';
  HuntApi.me = Team(code: code, teamName: code, leader: 'Asha', members: const [], size: 5);
}

Future<void> _run(WidgetTester tester, double seconds) async {
  for (var i = 0; i < (seconds * 10).round(); i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Saves the screen as a picture when SHOTS names a folder.
Future<void> _shot(WidgetTester tester, String name) async {
  final dir = Platform.environment['SHOTS'];
  if (dir == null) return;
  final box = tester.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey('shot')));
  await tester.runAsync(() async {
    final image = await box.toImage();
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
}

Future<void> _show(WidgetTester tester, Size size, Widget child) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(RepaintBoundary(key: const ValueKey('shot'), child: MaterialApp(home: child)));
}

void _noOutcome() {
  for (final word in ['Sea Dogs', 'inner', 'won', 'reveal', 'Rank', 'RANK', 'RACE', 'still at sea', 'behind', 'lead']) {
    expect(find.textContaining(word), findsNothing, reason: word);
  }
}

void main() {
  setUpAll(() async {
    final root = '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
    Future<void> load(String family, String file) async => (FontLoader(family)
          ..addFont(Future.value(ByteData.sublistView(File('$root/$file').readAsBytesSync()))))
        .load();
    await load('MaterialIcons', 'MaterialIcons-Regular.otf');
    for (final w in FontWeight.values) {
      await load(HuntFonts.display(fontWeight: w).fontFamily!, 'Roboto-Regular.ttf');
      for (final s in FontStyle.values) {
        await load(HuntFonts.body(fontWeight: w, fontStyle: s).fontFamily!, 'Roboto-Regular.ttf');
      }
    }
  });
  tearDown(() {
    HuntApi.latest.value = null;
    HuntApi.token = HuntApi.me = HuntApi.myUsername = null;
  });

  for (final size in const [Size(1280, 800), Size(375, 812)]) {
    final at = '${size.width.toInt()}x${size.height.toInt()}';

    for (final decided in [false, true]) {
      testWidgets('the finish screen: place and gold only at $at, decided: $decided', (tester) async {
        _login('A');
        await _show(tester, size, const WinnerLayer(child: SizedBox()));
        HuntApi.latest.value = _board(decided: decided);
        await _run(tester, 30);
        expect(find.text('You finished 1st'), findsOneWidget);
        expect(find.text('with 3000 gold coins'), findsOneWidget);
        expect(find.text('Golden ears'), findsNothing); // no medals
        _noOutcome();
        expect(tester.takeException(), isNull);
        if (!decided) await _shot(tester, 'finish_$at');
        await tester.tapAt(size.center(Offset.zero));
        await tester.pump();
        expect(find.byType(WinnerReveal), findsNothing);
      });

      testWidgets('the team page of a finished team at $at, decided: $decided', (tester) async {
        _login('A');
        await _show(tester, size, TeamHomeScreen(api: _Api(_board(decided: decided))));
        await _run(tester, 3);
        expect(find.text('You finished 1st with 3000 gold coins.'), findsOneWidget);
        expect(find.text('1st'), findsOneWidget);
        _noOutcome();
        expect(tester.takeException(), isNull);
        if (decided) await _shot(tester, 'home_$at');
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets('a team out of time is only told the hunt is over at $at', (tester) async {
      _login('C');
      await _show(tester, size, WinnerLayer(child: TeamHomeScreen(api: _Api(_board(decided: true)))));
      HuntApi.latest.value = _board(decided: true);
      await _run(tester, 3);
      expect(find.byType(WinnerReveal), findsNothing);
      expect(find.text('The hunt is over. Your crew has 900 gold coins.'), findsOneWidget);
      _noOutcome();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  test('a later finisher with more gold is still told 2nd', () {
    final d = RevealData.finished(_board().teams.first);
    expect((d.headline, d.stats), ('You finished 2nd', 'with 3005 gold coins'));
  });

  test('a finished team hears nothing more about rivals', () {
    RivalNews news(List<RivalFinish> f) => RivalNews(myCode: 'A', ranks: const {'A': 1, 'B': 2}, finishes: f);
    const mine = RivalFinish(code: 'A', name: 'A', round: 10, place: 1, at: '1', huntDone: true);
    const theirs = RivalFinish(code: 'B', name: 'B', round: 10, place: 2, at: '2', huntDone: true);
    final t = RivalTracker()..take(news(const []));
    expect(t.take(news(const [mine])).single.title, 'Hunt complete!');
    expect(t.take(news(const [mine, theirs])), isEmpty);
  });
}
