import 'package:cipher_hunt/admin_screen.dart';
import 'package:cipher_hunt/api.dart';
import 'package:cipher_hunt/sabotage_layer.dart';
import 'package:cipher_hunt/termination_layer.dart';
import 'package:cipher_hunt/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeApi extends HuntApi {
  final calls = <String>[];
  bool out = false;

  @override
  Future<void> adminTerminate(String code, {required bool terminated, String reason = ''}) async {
    calls.add('$code:$terminated:$reason');
    out = terminated;
  }

  @override
  Future<List<Map<String, dynamic>>> adminPlaying() async => [
        {
          'code': 'AAA', 'team_name': 'The Very Long Named Alphas', 'username': 'alpha', 'is_test': false,
          'now': 3, 'next': null, 'finished': false, 'terminated': out, 'reason': out ? 'Used AI' : '',
          'rounds': [{'round': 3, 'access': 'playing', 'set': 4, 'done': 2, 'total': 9, 'unit': 'STEP'}],
        }
      ];
  @override
  Future<Map<String, dynamic>> adminOverview() async => {
        'teams': 1, 'max_teams': 10, 'backups': <String>[],
        'hunt': {'started': true, 'ended': false, 'running': true, 'seconds': 5},
        'rounds': [{'number': 1, 'name': 'Whisper Chain', 'status': 'live', 'sets_in_use': 1, 'completed': 0}, {'number': 3, 'name': 'Code Breaker', 'status': 'live', 'sets_in_use': 1, 'completed': 0}],
      };
}

Widget _app(Widget home, {Widget Function(Widget)? wrap}) => MaterialApp(
      builder: (context, c) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(HuntFonts.bodyScale)),
        child: wrap == null ? c! : wrap(c!),
      ),
      home: home,
    );

void _size(WidgetTester t, double w) {
  t.view.physicalSize = Size(w, 1600);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

void main() {
  tearDown(() {
    HuntApi.token = null;
    HuntApi.myUsername = null;
    SabotageLayer.suspended.value = false;
  });

  for (final width in const [430.0, 1280.0]) {
    testWidgets('admin terminates a team and brings it back at $width', (tester) async {
      _size(tester, width);
      final api = _FakeApi();
      await tester.pumpWidget(_app(AdminScreen(api: api)));
      Future<void> settle() async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
      }

      Finder button(String label) => width < 620 ? find.byTooltip(label) : find.widgetWithText(OutlinedButton, label);
      await settle();
      await tester.ensureVisible(button('Terminate'));
      await settle();
      await tester.tap(button('Terminate'));
      await settle();
      await tester.tap(find.text('Cancel'));
      await settle();
      expect(api.calls, isEmpty);

      await tester.tap(button('Terminate'));
      await settle();
      await tester.tap(find.widgetWithText(ChoiceChip, 'Used AI'));
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Terminate'));
      await settle();
      expect(api.calls, ['AAA:true:Used AI']);
      expect(find.text('Terminated  ·  Used AI'), findsOneWidget);

      await Scrollable.ensureVisible(tester.element(button('Bring back')), alignment: 0.5);
      await settle();
      await tester.tap(button('Bring back'));
      await settle();
      await tester.tap(find.widgetWithText(FilledButton, 'Bring back'));
      await settle();
      expect(api.calls.last, 'AAA:false:');
      expect(button('Terminate'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('a terminated team is covered, then let back in', (tester) async {
    _size(tester, 360);
    var state = const Termination();
    var taps = 0;
    HuntApi.token = 't';
    HuntApi.myUsername = 'alpha';
    await tester.pumpWidget(_app(
      Scaffold(body: Center(child: TextButton(onPressed: () => taps++, child: const Text('Play')))),
      wrap: (c) => TerminationLayer(fetch: () async => state, logout: () async => HuntApi.token = null, child: c),
    ));
    final title = find.text('Your team has been terminated');
    await tester.pump(const Duration(seconds: 2));
    expect(title, findsNothing);

    state = const Termination(terminated: true, reason: 'Used AI');
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(title, findsOneWidget);
    expect(find.text('Reason: Used AI'), findsOneWidget);
    await tester.tap(find.text('Play'), warnIfMissed: false);
    expect(taps, 0);

    SabotageLayer.suspended.value = true; // the TV board is public
    tester.binding.scheduleFrame(); // in the app this changes during a frame
    await tester.pump();
    await tester.pump();
    expect(title, findsNothing);
    SabotageLayer.suspended.value = false;
    tester.binding.scheduleFrame(); // in the app this changes during a frame
    await tester.pump();
    await tester.pump();
    expect(title, findsOneWidget);

    state = const Termination();
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(title, findsNothing);
    await tester.tap(find.text('Play'));
    expect(taps, 1);

    state = const Termination(terminated: true);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    await tester.tap(find.textContaining(RegExp('log out', caseSensitive: false)));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(HuntApi.token, isNull);
    expect(title, findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
