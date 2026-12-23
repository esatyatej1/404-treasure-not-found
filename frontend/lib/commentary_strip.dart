import 'dart:async';

import 'package:flutter/material.dart';

import 'api.dart';
import 'theme.dart';

/// The TV's bottom row: [child] (the ticker), swapped for a few seconds for
/// each new line from the AI commentator.
class CommentaryStrip extends StatefulWidget {
  const CommentaryStrip({super.key, required this.lines, required this.u, required this.child});
  final List<CommentaryLine> lines; // newest first
  final double u; // the ticker's scale unit
  final Widget child;

  @override
  State<CommentaryStrip> createState() => _CommentaryStripState();
}

class _CommentaryStripState extends State<CommentaryStrip> {
  static const _hold = Duration(seconds: 7);
  static const _staleMs = 20000; // older than this is not worth replaying

  final Set<int> _seen = {};
  final List<CommentaryLine> _waiting = []; // oldest first
  CommentaryLine? _line;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _take();
  }

  @override
  void didUpdateWidget(CommentaryStrip old) {
    super.didUpdateWidget(old);
    _take();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _take() {
    for (final l in widget.lines.reversed) {
      if (_seen.add(l.id) && l.ageMs <= _staleMs) _waiting.add(l);
    }
    if (_waiting.length > 2) _waiting.removeRange(0, _waiting.length - 2);
    if (_line == null) _next();
  }

  // Only ever called just before a build, or inside setState.
  void _next() {
    _line = _waiting.isEmpty ? null : _waiting.removeAt(0);
    if (_line != null) {
      _timer = Timer(_hold, () => setState(_next));
    }
  }

  @override
  Widget build(BuildContext context) {
    final line = _line;
    return SizedBox(
      height: 58 * widget.u,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 400),
        layoutBuilder: (current, previous) =>
            Stack(fit: StackFit.expand, children: [...previous, ?current]),
        child: line == null
            ? KeyedSubtree(key: const ValueKey('ticker'), child: widget.child)
            : _card(line),
      ),
    );
  }

  Widget _card(CommentaryLine line) {
    final u = widget.u;
    TextStyle style(double size, Color color) =>
        HuntFonts.body(fontSize: size * u * HuntFonts.bodyScale, fontWeight: FontWeight.w700, color: color);
    return Container(
      key: ValueKey(line.id),
      decoration: BoxDecoration(
        color: HuntColors.panel,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: HuntColors.muted, width: 1.4),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: HuntColors.seal,
            padding: EdgeInsets.symmetric(horizontal: 22 * u),
            child: Row(children: [
              Icon(Icons.mic, size: 25 * u, color: HuntColors.cream),
              SizedBox(width: 8 * u),
              Text('LIVE', style: style(22, HuntColors.cream)),
            ]),
          ),
          Expanded(
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 20 * u),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(line.text, maxLines: 1, softWrap: false, style: style(29, HuntColors.parchment)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
