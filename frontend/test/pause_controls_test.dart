import 'dart:async';

import 'package:cipher_hunt/admin_screen.dart';
import 'package:cipher_hunt/api.dart';
import 'package:cipher_hunt/pause.dart';
import 'package:cipher_hunt/pause_controls.dart';
import 'package:cipher_hunt/team_home_screen.dart';
import 'package:cipher_hunt/theme.dart';
import 'package:cipher_hunt/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeApi extends HuntApi {
  final calls = <String>[];
  Object? fail;
  Completer<void>? hold;

  Future<void> _do(String call, Broadcast b) async {
    calls.add(call);
    await hold?.future;
    if (fail != null) throw fail!;
    HuntPause.apply(b);
  }

  @override
  Future<void> adminPause({String message = ''}) =>
      _do('pause:$message', Broadcast(id: 1, paused: true, kind: 'pause', message: message));
  @override
  Future<void> adminAnnounce(String message, {String title = ''}) =>
      _do('announce:$title:$message', Broadcast(id: 2, paused: true, kind: 'announcement', title: title, message: message));
  @override
  Future<void> adminResume() => _do('resume', const Broadcast(id: 3));
  @override
  Future<Map<String, dynamic>> adminOverview() async => throw ApiException('No overview');
  @override
  Future<Dashboard> dashboard() async => throw ApiException('No dashboard');
}

const _announcement =
    Broadcast(id: 5, paused: true, kind: 'announcement', title: 'Lunch', message: 'Food is in the hall.');

Finder _button(String label) => find.text(label.toUpperCase());
FilledButton _send(WidgetTester t) =>
    t.widget(find.ancestor(of: find.text('Send and pause'), matching: find.bySubtype<FilledButton>()));

void main() {
  late _FakeApi api;
  setUp(() {
    HuntPause.reset();
    api = _FakeApi();
  });
  tearDown(() => HuntApi.myUsername = null);

  Future<void> show(WidgetTester tester, Widget child, {Size size = const Size(360, 740)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      builder: (context, c) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(HuntFonts.bodyScale)),
        child: c!,
      ),
      home: child,
    ));
    await tester.pump(const Duration(milliseconds: 50));
  }

  Widget card() => Scaffold(body: SingleChildScrollView(child: PauseCard(api: api)));
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  for (final width in const [360.0, 1280.0]) {
    testWidgets('card shows running and paused at $width', (tester) async {
      await show(tester, card(), size: Size(width, 740));
      expect(find.text('Game is running'), findsOneWidget);
      expect(_button('Pause the game'), findsOneWidget);
      expect(_button('Send announcement'), findsOneWidget);

      HuntPause.apply(const Broadcast(id: 4, paused: true, kind: 'pause'));
      await tester.pump();
      expect(find.text('Game is paused for everyone'), findsOneWidget);
      expect(_button('Resume the game'), findsOneWidget);
      expect(_button('Send announcement'), findsOneWidget);

      HuntPause.apply(_announcement);
      await tester.pump();
      expect(find.text('Lunch'), findsOneWidget);
      expect(find.text('Food is in the hall.'), findsOneWidget);
      expect(_button('Change announcement'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('pause works without a message', (tester) async {
    await show(tester, card());
    await tester.tap(_button('Pause the game'));
    await settle(tester);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Pause for everyone'));
    await settle(tester);
    expect(api.calls, ['pause:']);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Game is paused for everyone'), findsOneWidget);
  });

  testWidgets('a blank announcement cannot be sent; a written one can', (tester) async {
    await show(tester, card());
    await tester.tap(_button('Send announcement'));
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(_send(tester).onPressed, isNull);
    await tester.enterText(find.byType(TextField).last, '  \n ');
    await tester.pump();
    expect(_send(tester).onPressed, isNull);
    await tester.enterText(find.byType(TextField).last, 'Come to the lobby');
    await tester.pump();
    await tester.tap(find.text('Send and pause'));
    await settle(tester);
    expect(api.calls, ['announce::Come to the lobby']);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('changing an announcement starts from its text, and a failure keeps it', (tester) async {
    HuntPause.apply(_announcement);
    await show(tester, card());
    await tester.tap(_button('Change announcement'));
    await settle(tester);
    expect(find.widgetWithText(TextField, 'Lunch'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'Food is outside.');
    await tester.pump();
    api
      ..fail = ApiException('Server is busy')
      ..hold = Completer<void>();
    await tester.tap(find.text('Send and pause'));
    await tester.pump();
    expect(_send(tester).onPressed, isNull, reason: 'no double send');
    api.hold!.complete();
    await settle(tester);
    expect(find.text('Server is busy'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Food is outside.'), findsOneWidget);
    expect(_send(tester).onPressed, isNotNull);
    expect(api.calls, hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('resume is one tap and sends once', (tester) async {
    HuntPause.apply(_announcement);
    await show(tester, card());
    api.hold = Completer<void>();
    await tester.tap(_button('Resume the game'));
    await tester.pump();
    await tester.tap(find.byType(GoldButton));
    api.hold!.complete();
    await settle(tester);
    expect(api.calls, ['resume']);
    expect(find.text('Game is running'), findsOneWidget);
  });

  testWidgets('the console has the card even when the overview fails', (tester) async {
    await show(tester, AdminScreen(api: api));
    expect(find.byType(PauseCard), findsOneWidget);
    expect(find.text('No overview'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  for (final width in const [360.0, 700.0, 1100.0, 1280.0]) {
    testWidgets('admin home has pause and announce at $width', (tester) async {
      HuntApi.myUsername = 'admin';
      await show(tester, TeamHomeScreen(api: api), size: Size(width, 740));
      expect(_button('Pause'), findsOneWidget);
      expect(_button('Announce'), findsOneWidget);
      expect(tester.takeException(), isNull);
      HuntPause.apply(_announcement);
      await tester.pump();
      expect(_button('Resume'), findsOneWidget);
      await tester.tap(_button('Announce'));
      await settle(tester);
      expect(find.text('Change the announcement'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('teams do not get the controls', (tester) async {
    HuntApi.myUsername = 'test1';
    await show(tester, TeamHomeScreen(api: api));
    expect(find.byType(PauseControls), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
