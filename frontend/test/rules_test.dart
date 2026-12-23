// The rules page after login, and the instructions on each round's first page.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:cipher_hunt/api.dart';
import 'package:cipher_hunt/round_guide.dart';
import 'package:cipher_hunt/rules_screen.dart';
import 'package:cipher_hunt/team_home_screen.dart';
import 'package:cipher_hunt/theme.dart';
import 'package:cipher_hunt/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _Api extends HuntApi {
  @override
  Future<Dashboard> dashboard() async => throw Exception('offline');
}

void _login(String user) {
  HuntApi.token = 't';
  HuntApi.myUsername = user;
  HuntApi.me = Team(code: 'A', teamName: 'Night Owls', leader: 'Asha', members: const [], size: 5);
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
  await tester.pumpWidget(RepaintBoundary(
    key: const ValueKey('shot'),
    child: MaterialApp(
      builder: (c, w) => MediaQuery(
          data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(HuntFonts.bodyScale)), child: w!),
      home: child,
    ),
  ));
  await tester.pump(const Duration(milliseconds: 300));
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
    RulesScreen.forget();
    HuntApi.token = null;
    HuntApi.me = null;
    HuntApi.myUsername = null;
  });

  for (final (name, size) in const [('wide', Size(1280, 1100)), ('phone', Size(375, 812))]) {
    testWidgets('a team must agree to the rules before its rounds ($name)', (tester) async {
      _login('crew');
      final api = _Api();
      expect(RulesScreen.entry(api), isA<RulesScreen>());
      await _show(tester, size, RulesScreen.entry(api));
      expect(find.textContaining('immediate termination'), findsOneWidget);
      expect(find.text('No AI'), findsOneWidget);
      expect(find.text('No removing QR codes'), findsOneWidget);
      await _shot(tester, 'rules_$name');

      // Later rounds are sealed, so the rules may not name them.
      for (final g in roundGuides) {
        expect(find.textContaining(g.title), findsNothing);
      }

      final button = find.byType(GoldButton);
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(TeamHomeScreen), findsNothing);

      await tester.tap(find.byType(Checkbox));
      await tester.pump();
      await tester.ensureVisible(find.byType(GoldButton));
      await tester.tap(find.byType(GoldButton));
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(find.byType(TeamHomeScreen), findsOneWidget);
      expect(RulesScreen.entry(api), isA<TeamHomeScreen>());
      expect(tester.takeException(), isNull);
      await _shot(tester, 'home_$name');

      _login('other');
      expect(RulesScreen.agreed, isFalse, reason: 'another team on the same laptop agrees for itself');
      await tester.pumpWidget(const SizedBox());
    });
  }

  test('the organiser goes straight in', () {
    _login('admin');
    expect(RulesScreen.entry(_Api()), isA<TeamHomeScreen>());
  });

  for (final g in roundGuides) {
    testWidgets('round ${g.number} instructions end with the fair play rules', (tester) async {
      for (final size in const [Size(900, 1300), Size(375, 2600)]) {
        await _show(
            tester,
            size,
            Scaffold(
                backgroundColor: HuntColors.panel,
                body: SingleChildScrollView(padding: const EdgeInsets.all(24), child: RoundRules(g.number))));
        expect(find.text('How to play'), findsOneWidget);
        expect(find.textContaining('Do not remove any QR code'), findsOneWidget);
        expect(tester.takeException(), isNull);
        if (size.width == 900) await _shot(tester, 'round_${g.number}');
      }
    });
  }
}
