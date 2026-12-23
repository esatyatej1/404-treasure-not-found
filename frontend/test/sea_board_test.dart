import 'package:cipher_hunt/dashboard_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'board_fake.dart';

Future<void> _wait(WidgetTester tester, int seconds) async {
  for (var i = 0; i < seconds * 5; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  for (final (size, teams) in const [
    (Size(1920, 1080), 10),
    (Size(1366, 768), 10),
    (Size(1920, 1080), 3),
  ]) {
    testWidgets('$teams teams fit on ${size.width.toInt()} wide, with gaps and progress', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final crew = sampleTeams().take(teams).toList();
      await tester.pumpWidget(MaterialApp(home: DashboardScreen(api: FakeApi(crew))));
      await _wait(tester, 3);
      expect(tester.takeException(), isNull);
      expect(find.text('Code Crusaders'), findsOneWidget);
      expect(find.text(', 560 behind'), findsOneWidget);
      expect(find.text(', leading'), findsOneWidget);
      expect(find.text('Finished every round'), findsOneWidget);
      expect(find.textContaining('Black Market, Step 5/10'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('finishing a round and overtaking shows one ribbon, then clears', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final crew = sampleTeams();
    await tester.pumpWidget(MaterialApp(home: DashboardScreen(api: FakeApi(crew))));
    await _wait(tester, 3);
    expect(find.text('17,830'), findsOneWidget); // everyone's gold together
    crew[2].step(gold: 500, finish: true); // Test Team 1 passes Code Crusaders
    await _wait(tester, 3);
    expect(tester.takeException(), isNull);
    expect(find.text('finished Black Market'), findsOneWidget);
    expect(find.text('Up to 2nd place'), findsOneWidget);
    expect(find.text('+1480'), findsOneWidget);
    await _wait(tester, 5);
    expect(find.text('18,330'), findsOneWidget);
    expect(find.text('finished Black Market'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
