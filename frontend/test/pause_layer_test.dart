import 'package:cipher_hunt/api.dart';
import 'package:cipher_hunt/main.dart';
import 'package:cipher_hunt/pause.dart';
import 'package:cipher_hunt/pause_layer.dart';
import 'package:cipher_hunt/sabotage_layer.dart';
import 'package:cipher_hunt/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _pause = Broadcast(id: 1, paused: true, kind: 'pause', message: 'Lunch is served');
const _running = Broadcast(id: 1);

void _login(String? user) {
  HuntApi.token = user == null ? null : 'token';
  HuntApi.myUsername = user;
}

/// Counts taps and key presses, so a test can tell whether input gets through
/// and whether the state survived.
class _Probe extends StatefulWidget {
  const _Probe();
  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  int taps = 0, keys = 0;
  final focus = FocusNode();

  @override
  void dispose() {
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Focus(
          focusNode: focus,
          autofocus: true,
          onKeyEvent: (_, e) {
            if (e is KeyDownEvent) setState(() => keys++);
            return KeyEventResult.handled;
          },
          child: Center(child: TextButton(onPressed: () => setState(() => taps++), child: Text('taps $taps keys $keys'))),
        ),
      );
}

Future<void> _pump(WidgetTester tester, {Size size = const Size(1200, 800), bool seat = false}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(HuntFonts.bodyScale)),
      child: PauseLayer(seatPhone: seat, child: child!),
    ),
    home: const _Probe(),
  ));
  await tester.pump();
}

Future<void> _apply(WidgetTester tester, Broadcast b) async {
  HuntPause.apply(b);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
}

Future<void> _tapChild(WidgetTester tester) async {
  await tester.tapAt(tester.getCenter(find.textContaining('taps')));
  await tester.pump();
}

void main() {
  setUp(() {
    HuntPause.reset();
    SabotageLayer.suspended.value = false;
    _login(null);
  });
  tearDown(() {
    HuntPause.reset();
    SabotageLayer.suspended.value = false;
    _login(null);
  });

  testWidgets('a team is blocked, keeps its state, and gets keys back on resume', (tester) async {
    _login('sharks');
    await _pump(tester);
    await _tapChild(tester);
    final state = tester.state<_ProbeState>(find.byType(_Probe));
    state.focus.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    await tester.pump();
    expect((state.taps, state.keys), (1, 1));

    await _apply(tester, _pause);
    expect(find.text('Game paused'), findsOneWidget);
    expect(find.text('Lunch is served'), findsOneWidget);
    expect(find.text('Organiser login'), findsNothing);
    expect(find.text('Resume'), findsNothing);
    expect(find.semantics.byLabel(RegExp('taps')), findsNothing);
    await _tapChild(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    state.focus.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    await tester.pump();
    expect((state.taps, state.keys), (1, 1));

    await _apply(tester, _running);
    expect(find.text('Game paused'), findsNothing);
    expect(find.text('Game on!'), findsOneWidget);
    expect(tester.state<_ProbeState>(find.byType(_Probe)), same(state));
    expect(state.focus.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    await _tapChild(tester);
    expect((state.taps, state.keys), (2, 2));
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Game on!'), findsNothing);
  });

  testWidgets('the admin gets a strip and can keep working', (tester) async {
    _login('admin');
    await _pump(tester, size: const Size(360, 640));
    await _apply(tester, _pause);
    expect(find.text('Game paused for everyone'), findsOneWidget);
    expect(find.text('Game paused'), findsNothing);
    await _tapChild(tester);
    expect(find.text('taps 1 keys 0'), findsOneWidget);

    await _apply(tester, const Broadcast(id: 2, paused: true, kind: 'announcement', message: 'Hello'));
    expect(find.text('Announcement showing to everyone'), findsOneWidget);

    // The test server refuses everything: the strip says so and stays usable.
    await tester.tap(find.text('Resume'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.widget<FilledButton>(find.byWidgetPredicate((w) => w is FilledButton)).onPressed, isNotNull);
    expect(tester.getSize(find.byType(_Probe)).height, lessThan(640 - 50));
    expect(tester.takeException(), isNull);

    await _apply(tester, const Broadcast(id: 2));
    expect(find.text('Resume'), findsNothing);
    expect(tester.getSize(find.byType(_Probe)).height, 640);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('the TV board shows the full screen, with Resume for the admin', (tester) async {
    _login('admin');
    await _pump(tester);
    await _apply(tester, _pause);
    expect(find.text('Game paused'), findsNothing);
    SabotageLayer.suspended.value = true;
    tester.binding.scheduleFrame();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Game paused'), findsOneWidget);
    expect(find.text('RESUME GAME'), findsOneWidget);
    expect(find.text('Game paused for everyone'), findsNothing);

    _login(null);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(find.text('Game paused'), findsOneWidget);
    expect(find.text('RESUME GAME'), findsNothing);
    expect(find.text('Organiser login'), findsNothing);
  });

  testWidgets('seat phones are blocked with no way out', (tester) async {
    await _pump(tester, seat: true);
    await _apply(tester, _pause);
    expect(find.text('Game paused'), findsOneWidget);
    expect(find.text('Organiser login'), findsNothing);
  });

  testWidgets('organiser login hides the screen until a team logs in or something new is sent', (tester) async {
    await _pump(tester);
    await _apply(tester, _pause);
    await tester.tap(find.text('Organiser login'));
    await tester.pump();
    expect(find.text('Game paused'), findsNothing);
    await _tapChild(tester);
    expect(find.text('taps 1 keys 0'), findsOneWidget);

    await _apply(tester, const Broadcast(id: 2, paused: true, kind: 'pause'));
    expect(find.text('Game paused'), findsOneWidget);
    await tester.tap(find.text('Organiser login'));
    await tester.pump();

    _login('sharks');
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(find.text('Game paused'), findsOneWidget);
    expect(find.text('Organiser login'), findsNothing);

    _login('admin');
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(find.text('Game paused'), findsNothing);
    expect(find.text('Game paused for everyone'), findsOneWidget);
  });

  final long = List.filled(50, 'nine char').join(' '); // 499 characters
  for (final size in const [Size(360, 640), Size(640, 360), Size(768, 1024), Size(1920, 1080)]) {
    testWidgets('announcements fit $size', (tester) async {
      _login('sharks');
      await _pump(tester, size: size);
      await _apply(tester, const Broadcast(
          id: 1, paused: true, kind: 'announcement', title: 'Lunch', message: 'Come to the lobby.\nBring your crew.'));
      expect(find.text('Announcement'), findsOneWidget);
      expect(find.text('Lunch'), findsOneWidget);
      final short = find.text('Come to the lobby.\nBring your crew.');
      expect(short, findsOneWidget);
      expect(find.text('Game paused'), findsNothing);
      expect(find.textContaining('All clocks are stopped'), findsOneWidget);
      if (size.width == 1920) expect(tester.widget<Text>(short).style!.fontSize, greaterThan(70));

      await _apply(tester, Broadcast(id: 2, paused: true, kind: 'announcement', message: long));
      expect(tester.takeException(), isNull);
      final text = find.text(long);
      expect(text, findsOneWidget);
      final area = find.ancestor(of: text, matching: find.byType(SingleChildScrollView));
      if (size.width >= 768) {
        expect(tester.getSize(text).height, lessThanOrEqualTo(tester.getSize(area).height));
      } else {
        final before = tester.getTopLeft(text).dy;
        await tester.drag(area, const Offset(0, -80));
        await tester.pump();
        expect(tester.getTopLeft(text).dy, lessThan(before));
      }

      await _apply(tester, Broadcast(id: 3, paused: true, kind: 'pause', message: long));
      expect(find.text('Game paused'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('covers the real app, login way out included', (tester) async {
    await tester.pumpWidget(const CipherHuntApp());
    await _apply(tester, _pause);
    expect(find.text('Game paused'), findsOneWidget);
    expect(find.text('Organiser login'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('game time stands still during a pause and then carries on', () async {
    HuntPause.apply(const Broadcast());
    HuntPause.apply(const Broadcast(id: 1, paused: true, kind: 'pause'));
    final frozen = HuntPause.now();
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(HuntPause.now(), frozen);
    HuntPause.apply(const Broadcast(id: 1, totalPausedMs: 120));
    final after = HuntPause.now();
    expect(after.difference(frozen).inMilliseconds, inInclusiveRange(-5, 100));
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(HuntPause.now().difference(after).inMilliseconds, greaterThanOrEqualTo(50));
  });
}
