import 'package:cipher_hunt/instructions_screen.dart';
import 'package:cipher_hunt/round_guide.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final size in const [Size(1280, 800), Size(375, 812)]) {
    testWidgets('all ten rounds are listed at $size and round 7 can be opened directly', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const MaterialApp(home: InstructionsScreen(round: 7)));
      await tester.pump();
      await tester.pump();
      expect(roundGuides.map((g) => g.number), List.generate(10, (i) => i + 1));
      for (final g in roundGuides) {
        expect(find.text(g.title), findsOneWidget);
      }
      expect(tester.getTopLeft(find.text('Black Market')).dy, inInclusiveRange(0, size.height));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
