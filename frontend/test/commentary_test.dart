import 'package:cipher_hunt/api.dart';
import 'package:cipher_hunt/commentary_strip.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget strip(List<CommentaryLine> lines) => MaterialApp(
        home: Scaffold(
          body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            CommentaryStrip(lines: lines, u: 1, child: const Text('ticker')),
          ]),
        ),
      );

  // Past the 400 ms cross-fade.
  Future<void> fade(WidgetTester t) async {
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    await t.pump();
  }

  testWidgets('shows a fresh line, returns to the child, never replays it', (t) async {
    const line = CommentaryLine(1, 'Red Foxes strike gold!', 0);
    await t.pumpWidget(strip(const []));
    expect(find.text('ticker'), findsOneWidget);
    await t.pumpWidget(strip(const [line]));
    await fade(t);
    expect(find.text('Red Foxes strike gold!'), findsOneWidget);
    expect(find.text('LIVE'), findsOneWidget);
    expect(find.text('ticker'), findsNothing);
    await t.pump(const Duration(seconds: 7));
    await fade(t);
    expect(find.text('ticker'), findsOneWidget);
    expect(find.text('Red Foxes strike gold!'), findsNothing);
    await t.pumpWidget(strip(const [CommentaryLine(1, 'Red Foxes strike gold!', 9000)]));
    await fade(t);
    expect(find.text('Red Foxes strike gold!'), findsNothing);
  });

  testWidgets('plays oldest first, keeping the newest two', (t) async {
    await t.pumpWidget(strip(const [
      CommentaryLine(3, 'third', 0),
      CommentaryLine(2, 'second', 1000),
      CommentaryLine(1, 'first', 2000),
    ]));
    expect(find.text('second'), findsOneWidget);
    expect(find.text('first'), findsNothing);
    await t.pump(const Duration(seconds: 7));
    await fade(t);
    expect(find.text('third'), findsOneWidget);
    await t.pump(const Duration(seconds: 7));
    await fade(t);
    expect(find.text('ticker'), findsOneWidget);
  });

  testWidgets('skips an old line', (t) async {
    await t.pumpWidget(strip(const [CommentaryLine(1, 'stale news', 20001)]));
    await fade(t);
    expect(find.text('stale news'), findsNothing);
    expect(find.text('ticker'), findsOneWidget);
  });

  testWidgets('a 160-character line does not overflow at width 800', (t) async {
    t.view.physicalSize = const Size(800, 600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final long = 'W' * 160;
    await t.pumpWidget(strip([CommentaryLine(1, long, 0)]));
    expect(find.text(long), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  test('JSON without commentary parses to empty', () {
    final json = <String, dynamic>{'rounds': [], 'teams': []};
    expect(Dashboard.fromJson(json).commentary, isEmpty);
    final d = Dashboard.fromJson({
      ...json,
      'commentary': [
        {'id': 4, 'text': 'hi', 'age_ms': 12}
      ],
    });
    expect((d.commentary.single.id, d.commentary.single.text, d.commentary.single.ageMs), (4, 'hi', 12));
  });
}
