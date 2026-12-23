// The final call bar fits every screen, and the rules page explains it.
import 'package:cipher_hunt/api.dart';
import 'package:cipher_hunt/final_call.dart';
import 'package:cipher_hunt/rules_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (w, scale) in [(1600.0, 1.7), (1280.0, 1.36), (375.0, 1.0)]) {
    testWidgets('the bar fits at ${w.toInt()}', (t) async {
      t.view.physicalSize = Size(w, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final call = FinalCall(code: 'A', team: 'The Extremely Long Named Treasure Crew', seconds: 599);
      await t.pumpWidget(MaterialApp(
          home: Column(children: [
        FinalCallBar(call, watching: true, scale: scale),
        FinalCallBar(call, scale: scale),
        FinalCallBar(call, mine: true, scale: scale),
        FinalCallBar(FinalCall(code: 'A', team: 'X', seconds: 0, running: false), scale: scale),
      ])));
      expect(t.takeException(), isNull);
      expect(find.text('9:59'), findsNWidgets(3));
      expect(find.textContaining('Time is up'), findsOneWidget);
    });
  }

  testWidgets('the rules page explains the 10 minutes', (t) async {
    await t.pumpWidget(MaterialApp(home: RulesScreen(api: HuntApi(), readOnly: true)));
    expect(find.textContaining('10 minutes to reach Round 10'), findsOneWidget);
  });
}
