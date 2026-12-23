import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'pause.dart';
import 'theme.dart';

/// The final call, as the server read it (backend finalcall.py): the first team
/// to finish Round 10 wins unless another team reaches Round 10 in time.
class FinalCall {
  FinalCall({required this.code, required this.team, required this.seconds, this.running = true}) : _at = HuntPause.now();

  final String code; // the team that finished first
  final String team;
  final int seconds; // left when it was read
  final bool running; // false: time is up and the hunt has ended
  final DateTime _at;

  /// Seconds left now; stands still while the game is paused.
  int get left => math.max(0, seconds - HuntPause.now().difference(_at).inSeconds);

  String get clock => '${left ~/ 60}:${(left % 60).toString().padLeft(2, '0')}';

  static FinalCall? fromJson(Map<String, dynamic>? j) => j == null
      ? null
      : FinalCall(
          code: j['code'] as String,
          team: j['team'] as String,
          seconds: j['seconds'] as int,
          running: j['running'] as bool,
        );
}

/// The countdown bar. On team screens it sits above the page, so it covers
/// nothing; the TV shows it larger, under its header.
class FinalCallBar extends StatefulWidget {
  const FinalCallBar(this.call, {super.key, this.mine = false, this.watching = false, this.scale = 1});
  final FinalCall call;
  final bool mine; // shown to the team that finished first
  final bool watching; // the TV and the organisers: speaks about the teams, not to them
  final double scale;

  @override
  State<FinalCallBar> createState() => _FinalCallBarState();
}

class _FinalCallBarState extends State<FinalCallBar> {
  late final Timer _t = Timer.periodic(const Duration(milliseconds: 500), (_) => setState(() {}));

  @override
  void initState() {
    super.initState();
    _t;
  }

  @override
  void dispose() {
    _t.cancel();
    super.dispose();
  }

  String get _line {
    final c = widget.call;
    if (!c.running) return 'Time is up. No other team reached Round 10, so the hunt is over.';
    if (widget.mine) return 'If no other team reaches Round 10 in time, the treasure is yours!';
    if (widget.watching) return '${c.team} finished Round 10! Another team must reach it in time, or they win.';
    return '${c.team} finished Round 10! Reach Round 10 in time, or they win.';
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.call, s = widget.scale;
    return Material(
      color: HuntColors.seal,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 14 * s, vertical: 6 * s),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(c.running ? Icons.hourglass_bottom_rounded : Icons.flag_rounded, size: 20 * s, color: HuntColors.cream),
          SizedBox(width: 10 * s),
          Flexible(
            child: Text(_line,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: HuntFonts.body(fontSize: 15 * s, height: 1.15, fontWeight: FontWeight.w600, color: HuntColors.cream)),
          ),
          if (c.running) ...[
            SizedBox(width: 14 * s),
            Text(c.clock,
                style: HuntFonts.display(fontSize: 22 * s, color: HuntColors.cream)
                    .copyWith(fontFeatures: const [FontFeature.liningFigures(), FontFeature.tabularFigures()])),
          ],
        ]),
      ),
    );
  }
}
