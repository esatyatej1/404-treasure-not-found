import 'package:cipher_hunt/rival_banner_view.dart';
import 'package:cipher_hunt/rival_news.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

const _banner = RivalBanner(tone: RivalTone.rival, title: 'Round 3 cleared', line: 'Team Kraken finished first.');

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  var done = 0, mutes = 0, taps = 0;
  setUp(() => done = mutes = taps = 0);

  Future<void> show(
    WidgetTester tester, {
    RivalBanner banner = _banner,
    bool muted = false,
    bool still = false,
  }) =>
      tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.14), disableAnimations: still),
          child: Stack(children: [
            child!,
            Positioned.fill(
              child: RivalBannerView(banner: banner, muted: muted, onDone: () => done++, onMute: () => mutes++),
            ),
          ]),
        ),
        home: Scaffold(
          body: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => taps++,
            child: const SizedBox.expand(),
          ),
        ),
      ));

  testWidgets('shows the text and calls onDone once', (tester) async {
    await show(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Round 3 cleared'), findsOneWidget);
    expect(find.text('Team Kraken finished first.'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 2900));
    expect(done, 0);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(seconds: 5));
    expect(done, 1);
  });

  testWidgets('taps pass through; the mute button works and takes no focus', (tester) async {
    await show(tester);
    await tester.pump(const Duration(seconds: 1));
    for (final f in [
      find.text('Round 3 cleared'),
      find.text('Team Kraken finished first.'),
      find.byIcon(Icons.flag),
    ]) {
      await tester.tapAt(tester.getCenter(f));
    }
    // Bare paper, just above the title.
    await tester.tapAt(tester.getTopLeft(find.text('Round 3 cleared')) + const Offset(100, -4));
    expect(taps, 4);
    final focus = FocusManager.instance.primaryFocus;
    await tester.tap(find.byIcon(Icons.volume_up));
    await tester.pump();
    expect(mutes, 1);
    expect(taps, 4);
    expect(FocusManager.instance.primaryFocus, focus);
  });

  testWidgets('muted shows the off icon', (tester) async {
    await show(tester, muted: true);
    expect(find.byIcon(Icons.volume_off), findsOneWidget);
  });

  testWidgets('quiet is a thin strip without a mute button', (tester) async {
    await show(tester,
        banner: const RivalBanner(tone: RivalTone.finale, title: 'Heads up', line: 'They finished.', quiet: true));
    await tester.pump(const Duration(seconds: 1));
    final text = find.text('Heads up  They finished.');
    expect(tester.getSize(find.ancestor(of: text, matching: find.byType(Container)).first).height,
        lessThanOrEqualTo(34));
    expect(find.byIcon(Icons.volume_up), findsNothing);
    await tester.tapAt(tester.getCenter(text));
    expect(taps, 1);
    await tester.pump(const Duration(seconds: 4));
    expect(done, 1);
  });

  testWidgets('finale shakes at the start, but not with animations off', (tester) async {
    const finale = RivalBanner(tone: RivalTone.finale, title: 'Final round', line: 'Open.');
    for (final still in [false, true]) {
      await tester.pumpWidget(const SizedBox());
      await show(tester, banner: finale, still: still);
      await tester.pump(const Duration(milliseconds: 160));
      final early = tester.getCenter(find.text('Final round')).dx;
      await tester.pump(const Duration(seconds: 1));
      final late = tester.getCenter(find.text('Final round')).dx;
      expect(early == late, still);
    }
    await tester.pump(const Duration(seconds: 3));
    expect(done, 1); // only the second banner ran to the end
  });

  testWidgets('every tone fits a 360 px screen with long names', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final long = 'W' * 40;
    for (final tone in RivalTone.values) {
      for (final quiet in [false, true]) {
        await tester.pumpWidget(const SizedBox());
        await show(tester,
            banner: RivalBanner(tone: tone, title: long, line: '$long $long finished.', quiet: quiet));
        await tester.pump(const Duration(seconds: 1));
        expect(tester.takeException(), isNull, reason: '$tone quiet=$quiet');
        expect(find.textContaining(long), findsWidgets);
      }
    }
  });
}
