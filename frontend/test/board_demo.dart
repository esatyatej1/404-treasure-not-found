// The TV board with made-up teams that keep playing: no server, no real data.
// flutter run -d chrome -t test/board_demo.dart
import 'dart:async';
import 'dart:math';

import 'package:cipher_hunt/dashboard_screen.dart';
import 'package:flutter/material.dart';

import 'board_fake.dart';

void main() {
  final crew = sampleTeams();
  final rnd = Random();
  var n = 0;
  Timer.periodic(const Duration(seconds: 4), (_) {
    final playing = crew.where((t) => t.seconds > 0 && !t.finished).toList();
    for (final t in playing) {
      t.seconds += 4;
    }
    if (playing.isEmpty) return;
    final t = playing[rnd.nextInt(playing.length)];
    n++;
    n % 3 == 1 ? t.step(gold: 450, finish: true) : t.step(gold: 20 + rnd.nextInt(40));
  });
  runApp(MaterialApp(debugShowCheckedModeBanner: false, home: DashboardScreen(api: FakeApi(crew))));
}
