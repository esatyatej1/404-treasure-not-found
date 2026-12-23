import 'package:cipher_hunt/api.dart';
import 'package:cipher_hunt/final_call.dart';
import 'package:cipher_hunt/pause.dart';
import 'package:cipher_hunt/rival_layer.dart';
import 'package:cipher_hunt/rival_news.dart';
import 'package:cipher_hunt/sabotage_layer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _done = RivalFinish(code: 'B', name: 'Falcons', round: 4, place: 2, at: '2026-12-22T10:00:00');

void main() {
  var finishes = <RivalFinish>[];
  setUp(() {
    finishes = [];
    HuntApi.token = 'token';
    HuntPause.apply(const Broadcast());
  });
  tearDown(() {
    HuntApi.token = null;
    SabotageLayer.suspended.value = false;
    HuntPause.apply(const Broadcast());
  });

  Future<void> start(WidgetTester t) async {
    await t.pumpWidget(MaterialApp(
      builder: (_, child) => RivalLayer(
        fetch: () async => RivalNews(myCode: 'A', myRound: 2, ranks: const {'A': 1, 'B': 2}, finishes: [...finishes]),
        child: child!,
      ),
      home: const Scaffold(),
    ));
    await poll(t);
    finishes = [_done];
  }

  testWidgets('a rival finishing shows once, then goes away', (t) async {
    await start(t);
    expect(find.textContaining('Falcons'), findsNothing);
    await poll(t);
    expect(find.textContaining('Falcons'), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
    await poll(t);
    await poll(t);
    expect(find.textContaining('Falcons'), findsNothing);
  });

  testWidgets('waits for the end of a pause', (t) async {
    await start(t);
    HuntPause.apply(const Broadcast(id: 1, paused: true, kind: 'pause'));
    await poll(t);
    expect(find.textContaining('Falcons'), findsNothing);
    HuntPause.apply(const Broadcast(id: 1));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.textContaining('Falcons'), findsOneWidget);
  });

  testWidgets('never on the TV or when logged out', (t) async {
    await start(t);
    SabotageLayer.suspended.value = true;
    await poll(t);
    expect(find.textContaining('Falcons'), findsNothing);
    SabotageLayer.suspended.value = false;
    HuntApi.token = null;
    await poll(t);
    expect(find.textContaining('Falcons'), findsNothing);
  });

  testWidgets('the final call shows above the page, keeps the page, and goes away', (t) async {
    FinalCall? call;
    await t.pumpWidget(MaterialApp(
      builder: (_, child) => RivalLayer(
        fetch: () async => RivalNews(myCode: 'A', finalCall: call),
        child: child!,
      ),
      home: const Scaffold(body: TextField()),
    ));
    await poll(t);
    await t.enterText(find.byType(TextField), 'half an answer');
    expect(find.byType(FinalCallBar), findsNothing);

    call = FinalCall(code: 'B', team: 'Falcons', seconds: 600);
    await poll(t);
    expect(find.textContaining('Falcons finished Round 10! Reach'), findsOneWidget);
    expect(find.text('half an answer'), findsOneWidget);
    expect(t.getTopLeft(find.byType(Scaffold)).dy, t.getBottomLeft(find.byType(FinalCallBar)).dy);

    call = FinalCall(code: 'A', team: 'Us', seconds: 600);
    await poll(t);
    expect(find.textContaining('the treasure is yours'), findsOneWidget);

    call = null;
    await poll(t);
    expect(find.byType(FinalCallBar), findsNothing);
    expect(find.text('half an answer'), findsOneWidget);
  });

  test('the final call clock stands still in a pause', () {
    final c = FinalCall(code: 'B', team: 'Falcons', seconds: 65);
    expect(c.clock, '1:05');
    HuntPause.apply(const Broadcast(id: 1, paused: true, kind: 'pause'));
    expect(c.left, 65);
  });
}

Future<void> poll(WidgetTester t) async {
  await t.pump(const Duration(seconds: 2));
  await t.pump();
  await t.pump(const Duration(milliseconds: 600));
}
