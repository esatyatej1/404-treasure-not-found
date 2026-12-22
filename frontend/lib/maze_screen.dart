import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'theme.dart';
import 'widgets.dart';

/// Round 4 - Shifting Maze. Three mazes of tiles; some tiles spin a quarter
/// turn every few moves. Plan the route through the layout that is coming.
class MazeScreen extends StatefulWidget {
  const MazeScreen({super.key, required this.api});
  final HuntApi api;

  @override
  State<MazeScreen> createState() => _MazeScreenState();
}

class _MazeScreenState extends State<MazeScreen> {
  // Inked map: dark ink rock, pale paper paths, tinted paths on the spinners.
  static const _corridor = HuntColors.panelHi;
  static const _spinner = Color(0xFF86C0B8);
  static const _spinnerSoon = Color(0xFFE6AE4C);
  static const _arrows = {'N': '↑', 'E': '→', 'S': '↓', 'W': '←', 'WAIT': 'wait'};

  MazeState? _s;
  DateTime _fetchedAt = DateTime.now();
  String? _loadError;
  String? _message;
  bool _messageGood = false;
  bool _busy = false;
  bool _preview = false;
  List<String> _hint = [];
  int _hintLeft = 0;
  final List<String> _queue = [];
  bool _draining = false;
  int _bump = 0;

  final _focus = FocusNode();
  Timer? _tick;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _load();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    _poll = Timer.periodic(const Duration(seconds: 5), (_) {
      final s = _s;
      if (s != null && !s.started && s.roundStatus != 'live') _load();
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _poll?.cancel();
    _focus.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------- data
  Future<void> _load() async {
    try {
      _apply(await widget.api.mazeState());
      if (mounted) setState(() => _loadError = null);
    } catch (e) {
      if (mounted) setState(() => _loadError = e.toString());
    }
  }

  void _apply(MazeState s) {
    if (!mounted) return;
    setState(() {
      if (_s != null && _s!.level != s.level) _preview = false;
      _s = s;
      _fetchedAt = DateTime.now();
    });
  }

  Future<void> _run(Future<void> Function() job) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await job();
    } on ApiException catch (e) {
      _flash(e.message, good: false);
      _load();
    } catch (_) {
      _flash('Cannot reach the hunt server. Try again.', good: false);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _flash(String text, {required bool good}) {
    if (!mounted) return;
    setState(() {
      _message = text;
      _messageGood = good;
    });
  }

  Future<void> _start() => _run(() async {
        _message = null;
        _apply(await widget.api.mazeStart());
        _focus.requestFocus();
      });

  Future<void> _getHint() => _run(() async {
        final h = await widget.api.mazeHint();
        _hint = h.steps;
        _hintLeft = h.left;
        _message = null;
        _apply(h.state);
        _focus.requestFocus();
      });

  /// TESTING: admin/admin only. Clears the current maze at par.
  Future<void> _skip() => _run(() async {
        _queue.clear();
        final r = await widget.api.mazeAdminSkip();
        _hint = [];
        _message = '${r.message}  +${r.points} pts';
        _messageGood = true;
        _apply(r.state);
        _focus.requestFocus();
      });

  /// Moves are queued so quick key presses are not lost, and sent one by one.
  void _move(String d) {
    final s = _s;
    if (s == null || s.board == null || s.finished) return;
    if (_queue.length >= 3) return;
    _queue.add(d);
    _drain();
  }

  Future<void> _drain() async {
    if (_draining) return;
    _draining = true;
    try {
      while (_queue.isNotEmpty && mounted) {
        final d = _queue.removeAt(0);
        final b = _s?.board;
        if (b == null) break;
        if (d != 'WAIT' && b.target(d) == null) {
          _queue.clear();
          setState(() {
            _bump++;
            _message = 'A wall blocks that way.';
            _messageGood = false;
          });
          break;
        }
        try {
          final r = await widget.api.mazeMove(d);
          if (!mounted) return;
          setState(() {
            if (_hint.isNotEmpty && _hint.first == d) {
              _hint = _hint.sublist(1);
              _hintLeft = _hintLeft > 0 ? _hintLeft - 1 : 0;
            } else {
              _hint = [];
            }
            if (r.event == 'level' || r.event == 'finished') {
              _message = '${r.message}  +${r.points} pts';
              _messageGood = true;
              _hint = [];
              _queue.clear();
            } else if (r.message.isNotEmpty) {
              _message = r.message;
              _messageGood = r.event == 'key';
            } else if (!r.ok) {
              _message = r.message;
              _messageGood = false;
            } else if (!_messageGood) {
              _message = null;
            }
          });
          _apply(r.state);
        } on ApiException catch (e) {
          _queue.clear();
          _flash(e.message, good: false);
          _load();
        } catch (_) {
          _queue.clear();
          _flash('Cannot reach the hunt server. Try again.', good: false);
        }
      }
    } finally {
      _draining = false;
    }
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    String? d;
    if (k == LogicalKeyboardKey.arrowUp || k == LogicalKeyboardKey.keyW) d = 'N';
    if (k == LogicalKeyboardKey.arrowRight || k == LogicalKeyboardKey.keyD) d = 'E';
    if (k == LogicalKeyboardKey.arrowDown || k == LogicalKeyboardKey.keyS) d = 'S';
    if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.keyA) d = 'W';
    if (k == LogicalKeyboardKey.space || k == LogicalKeyboardKey.period) d = 'WAIT';
    if (k == LogicalKeyboardKey.keyP && e is KeyDownEvent) {
      setState(() => _preview = !_preview);
      return KeyEventResult.handled;
    }
    if (d == null) return KeyEventResult.ignored;
    _move(d);
    return KeyEventResult.handled;
  }

  // ------------------------------------------------------------ helpers
  int get _elapsed {
    final s = _s;
    if (s == null) return 0;
    if (s.finished || !s.started) return s.elapsedSeconds;
    return s.elapsedSeconds + DateTime.now().difference(_fetchedAt).inSeconds;
  }

  static String _mmss(num secs) {
    final s = secs < 0 ? 0 : secs.floor();
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  BoxDecoration _card({bool gold = false}) => HuntStyle.card(gold: gold);

  // -------------------------------------------------------------- build
  @override
  Widget build(BuildContext context) {
    final s = _s;
    return Scaffold(
      body: Focus(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: _onKey,
        child: Stack(
          children: [
            const Positioned.fill(child: HuntBackdrop(calm: true)),
            SafeArea(
              child: Column(
                children: [
                  _header(s),
                  Expanded(
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 760),
                        child: ListView(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                          children: [
                            if (s != null && s.isAdmin) _adminBar(s),
                            if (s != null && s.isAdmin && s.started && !s.finished)
                              AdminSkipBar(round: 4, label: 'Skip maze', onSkip: _busy ? null : _skip),
                            ..._body(s),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  bool get _narrow => MediaQuery.sizeOf(context).width < 560;

  // On a phone the title needs the room, so the clock and score sit above the maze.
  List<Widget> _stats(MazeState s) => [
        _pill(Icons.timer_outlined, _mmss(_elapsed), HuntColors.parchment),
        _pill(Icons.stars_rounded, '${s.score} pts', HuntColors.gold),
      ];

  Widget _header(MazeState? s) => RoundTopBar(
        round: 4,
        title: 'Shifting Maze',
        icon: Icons.grid_view_rounded,
        trailing: [
          if (s != null && s.started && !_narrow) Wrap(spacing: 8, children: _stats(s)),
        ],
      );

  Widget _pill(IconData icon, String text, Color c, {Color? border}) =>
      ColoredBox(color: HuntColors.panel, child: HuntPill(icon: icon, text: text, color: c, border: border));

  List<Widget> _body(MazeState? s) {
    if (s == null) {
      return [
        const SizedBox(height: 80),
        Center(
          child: _loadError != null
              ? Column(children: [
                  Text(_loadError!, style: const TextStyle(color: HuntColors.danger)),
                  const SizedBox(height: 12),
                  OutlinedButton(onPressed: _load, child: const Text('Try again')),
                ])
              : const CircularProgressIndicator(color: HuntColors.gold),
        ),
      ];
    }
    if (!s.started) return [_intro(s)];
    if (s.finished) return [_result(s)];
    return _playing(s);
  }

  // ------------------------------------------------------- admin set picker
  Widget _adminBar(MazeState s) => Container(
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.all(14),
        decoration: _card(gold: true),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              s.setNo == null
                  ? 'Admin test mode: pick any set (restarts Round 4)'
                  : 'Admin test mode: playing set ${s.setNo} (tap another to restart on it)',
              style: const TextStyle(
                  color: HuntColors.gold, fontWeight: FontWeight.w700, fontSize: 15)),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (var n = 1; n <= s.setsTotal; n++)
              ChoiceChip(
                label: Text('Set $n'),
                selected: s.setNo == n,
                onSelected: _busy
                    ? null
                    : (_) => _run(() async {
                          _message = null;
                          _hint = [];
                          _apply(await widget.api.mazeAdminSet(n));
                          _focus.requestFocus();
                        }),
              ),
          ]),
        ]),
      );

  // -------------------------------------------------------------- intro
  Widget _intro(MazeState s) {
    final live = s.roundStatus == 'live';
    final closed = s.roundStatus == 'closed';
    Widget rule(IconData i, String t) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(i, size: 19, color: HuntColors.teal),
            const SizedBox(width: 12),
            Expanded(
                child: Text(t, style: const TextStyle(color: HuntColors.parchment, fontSize: 15.5, height: 1.4))),
          ]),
        );
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(24),
      decoration: _card(gold: true),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Shifting Maze',
              style: HuntFonts.display(fontSize: 28, fontWeight: FontWeight.w800, color: HuntColors.goldLight)),
          const SizedBox(height: 6),
          const Text('The walls will not stay still. Plan for the maze that is coming, not the one you see.',
              style: TextStyle(color: HuntColors.muted, fontSize: 15)),
          const SizedBox(height: 20),
          rule(Icons.grid_view_rounded,
              '3 mazes, each bigger than the last: 7×7, 9×9, then 11×11. Start top left. The red X at the bottom right is the way out.'),
          rule(Icons.rotate_right_rounded,
              'Tiles with teal paths are spinners. Every few moves they all turn a quarter turn, the way their arrow shows. Paths open and close. They turn amber when the next move will spin them.'),
          rule(Icons.visibility_outlined,
              'Hold "Preview next turn" (or press P) to see the maze after the next spin. The counter shows when it happens.'),
          rule(Icons.hourglass_bottom_rounded,
              'Wait (space bar) spends one move standing still, so a spinner can come round. If you stand on a spinner, you turn with it.'),
          rule(Icons.key_rounded, 'Mazes 2 and 3: grab the key first. The exit stays sealed, marked with a lock, without it.'),
          rule(Icons.stars_rounded,
              'Up to ${s.maxScore - 100} points. Par is the fewest moves possible. Each move over par costs 3, each hint costs 15.'),
          rule(Icons.bolt_rounded, 'Finish all 3 in 12 minutes for +100 bonus. It fades to 0 at 35 minutes.'),
          rule(Icons.keyboard_rounded, 'Arrow keys or WASD to move, space to wait. On a phone, use the buttons.'),
          const SizedBox(height: 14),
          if (!live)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: HuntColors.panelHi,
                borderRadius: BorderRadius.circular(3),
                border: Border.all(color: HuntColors.line),
              ),
              child: Row(children: [
                Icon(closed ? Icons.lock_outline_rounded : Icons.hourglass_top_rounded, color: HuntColors.gold),
                const SizedBox(width: 12),
                Expanded(
                    child: Text(
                        closed
                            ? 'Round 4 has closed.'
                            : 'Round 4 is still sealed. It opens once your earlier trials are done and the organisers have started the hunt.',
                        style: const TextStyle(color: HuntColors.parchment, height: 1.4))),
              ]),
            )
          else
            GoldButton(label: 'Start Round 4', icon: Icons.play_arrow_rounded, loading: _busy, onTap: _start),
          if (_message != null && !_messageGood)
            Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(_message!, style: const TextStyle(color: HuntColors.danger))),
        ],
      ),
    );
  }

  // ------------------------------------------------------------ playing
  List<Widget> _playing(MazeState s) {
    final b = s.board!;
    return [
      const SizedBox(height: 8),
      _stepper(s),
      const SizedBox(height: 12),
      Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
        if (_narrow) ..._stats(s),
        _pill(Icons.rotate_right_rounded, 'Spin in ${b.nextTurnIn}',
            b.nextTurnIn == 1 ? HuntColors.gold : HuntColors.teal,
            border: b.nextTurnIn == 1 ? HuntColors.gold : null),
        _pill(Icons.directions_walk_rounded, 'Moves ${s.moves}, par ${b.par}',
            s.moves > b.par ? HuntColors.danger : HuntColors.parchment),
        if (b.key != null)
          _pill(b.hasKey ? Icons.key_rounded : Icons.key_off_rounded, b.hasKey ? 'Key found' : 'Key needed',
              b.hasKey ? HuntColors.gold : HuntColors.muted),
      ]),
      const SizedBox(height: 12),
      _boardView(b),
      if (_message != null)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(_messageGood ? Icons.check_circle_rounded : Icons.info_outline_rounded,
                size: 18, color: _messageGood ? HuntColors.forest : HuntColors.danger),
            const SizedBox(width: 8),
            Flexible(
                child: Text(_message!,
                    style: TextStyle(
                        color: _messageGood ? HuntColors.forest : HuntColors.danger, fontSize: 16, fontWeight: FontWeight.w700))),
          ]),
        ),
      const SizedBox(height: 14),
      _controls(),
      const SizedBox(height: 14),
      _hintCard(s),
    ];
  }

  Widget _stepper(MazeState s) {
    Color col(MazeLevel l) => l.status == 'solved'
        ? HuntColors.forest
        : l.status == 'current'
            ? HuntColors.gold
            : HuntColors.line;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: _card(),
      child: Row(children: [
        for (final l in s.levels)
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(right: l.k == s.levels.length ? 0 : 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(height: 8, decoration: BoxDecoration(color: col(l), borderRadius: BorderRadius.circular(2))),
                const SizedBox(height: 6),
                Text(
                    'Maze ${l.k}\n${l.size}×${l.size}${l.status == 'solved' ? ', ${l.points} pts' : ''}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: l.status == 'solved'
                            ? HuntColors.forest
                            : l.status == 'current'
                                ? HuntColors.gold
                                : HuntColors.muted,
                        fontSize: 14,
                        height: 1.25,
                        fontWeight: FontWeight.w700)),
              ]),
            ),
          ),
      ]),
    );
  }

  /// Cells the hint walks through, numbered in order.
  Map<String, String> _hintCells(MazeBoard b) {
    final out = <String, String>{};
    var r = b.pos[0], c = b.pos[1];
    for (var i = 0; i < _hint.length; i++) {
      final d = _hint[i];
      if (d == 'N') r--;
      if (d == 'S') r++;
      if (d == 'E') c++;
      if (d == 'W') c--;
      final k = '$r,$c';
      out[k] = out.containsKey(k) ? '${out[k]},${i + 1}' : '${i + 1}';
    }
    return out;
  }

  Widget _boardView(MazeBoard b) {
    return LayoutBuilder(builder: (context, box) {
      final side = box.maxWidth.clamp(200.0, 560.0);
      final t = side / b.size;
      final hints = _hintCells(b);
      final ahead = _preview ? 1 : 0;
      final soon = b.nextTurnIn == 1;
      final children = <Widget>[];
      for (var r = 0; r < b.size; r++) {
        for (var c = 0; c < b.size; c++) {
          final sp = b.spinAt(r, c);
          final turns = sp == null ? 0.0 : (sp.turns + sp.dir * ahead) / 4.0;
          children.add(Positioned(
            left: c * t,
            top: r * t,
            width: t,
            height: t,
            child: AnimatedRotation(
              turns: turns,
              duration: const Duration(milliseconds: 380),
              curve: Curves.easeInOutBack,
              child: CustomPaint(
                painter: _TilePainter(
                  mask: b.tiles[r][c],
                  color: sp == null
                      ? _corridor
                      : (soon ? _spinnerSoon : _spinner),
                ),
              ),
            ),
          ));
          if (sp != null) {
            children.add(Positioned(
              left: c * t + 1,
              top: r * t + 1,
              child: IgnorePointer(
                child: Icon(sp.dir > 0 ? Icons.rotate_right_rounded : Icons.rotate_left_rounded,
                    size: t * 0.28, color: HuntColors.cream),
              ),
            ));
          }
          final h = hints['$r,$c'];
          if (h != null) {
            children.add(Positioned(
              left: c * t,
              top: r * t,
              width: t,
              height: t,
              child: IgnorePointer(
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                    decoration: BoxDecoration(
                        color: HuntColors.goldLight, borderRadius: BorderRadius.circular(3)),
                    child: Text(h,
                        style: TextStyle(
                            color: HuntColors.cream, height: 1.1, fontWeight: FontWeight.w800, fontSize: (t * 0.28).clamp(9, 14))),
                  ),
                ),
              ),
            ));
          }
        }
      }
      Widget marker(List<int> p, IconData icon, Color c) => Positioned(
            left: p[1] * t,
            top: p[0] * t,
            width: t,
            height: t,
            child: IgnorePointer(child: Icon(icon, size: t * 0.55, color: c)),
          );
      final sealed = b.key != null && !b.hasKey;
      if (sealed) {
        children.add(marker(b.exit, Icons.lock_rounded, HuntColors.danger));
      } else {
        children.add(Positioned(
          left: b.exit[1] * t,
          top: b.exit[0] * t,
          width: t,
          height: t,
          child: const IgnorePointer(child: CustomPaint(painter: _CrossPainter())),
        ));
      }
      if (b.key != null && !b.hasKey) children.add(marker(b.key!, Icons.key_rounded, HuntColors.gold));

      // the player
      final pr = t * 0.62;
      children.add(AnimatedPositioned(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        left: b.pos[1] * t + (t - pr) / 2,
        top: b.pos[0] * t + (t - pr) / 2,
        width: pr,
        height: pr,
        child: TweenAnimationBuilder<double>(
          key: ValueKey(_bump),
          tween: Tween(begin: 1, end: 0),
          duration: const Duration(milliseconds: 300),
          builder: (_, v, child) => Transform.translate(offset: Offset(6 * v * (v > 0.5 ? 1 : -1), 0), child: child),
          child: Container(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: HuntColors.cyan,
              border: Border.all(color: HuntColors.cream, width: 2),
              boxShadow: const [BoxShadow(color: HuntColors.parchment, spreadRadius: 1.2)],
            ),
            child: Icon(Icons.sailing_rounded, size: pr * 0.6, color: HuntColors.cream),
          ),
        ),
      ));

      return Column(children: [
        Center(
          child: GestureDetector(
            onTap: () => _focus.requestFocus(),
            child: Container(
              width: side + 8,
              height: side + 8,
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: _preview ? HuntColors.gold : HuntColors.panel,
                borderRadius: BorderRadius.circular(3),
                border: Border.all(color: _preview ? HuntColors.gold : HuntColors.muted, width: _preview ? 2 : 1),
              ),
              child: ClipRect(child: Stack(children: children)),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Listener(
            onPointerDown: (_) => setState(() => _preview = true),
            onPointerUp: (_) => setState(() => _preview = false),
            onPointerCancel: (_) => setState(() => _preview = false),
            child: OutlinedButton.icon(
              onPressed: () {},
              style: OutlinedButton.styleFrom(
                foregroundColor: _preview ? HuntColors.cream : HuntColors.gold,
                backgroundColor: _preview ? HuntColors.gold : null,
                side: const BorderSide(color: HuntColors.gold),
              ),
              icon: const Icon(Icons.visibility_outlined, size: 18),
              label: Text(_preview ? 'Showing the next turn' : 'Hold: preview next turn'),
            ),
          ),
        ]),
      ]);
    });
  }

  Widget _controls() {
    Widget btn(String d, IconData icon, String tip) => Padding(
          padding: const EdgeInsets.all(4),
          child: SizedBox(
            width: 64,
            height: 52,
            child: OutlinedButton(
              onPressed: () {
                _move(d);
                _focus.requestFocus();
              },
              style: OutlinedButton.styleFrom(
                padding: EdgeInsets.zero,
                foregroundColor: HuntColors.parchment,
                side: const BorderSide(color: HuntColors.line),
                backgroundColor: HuntColors.panelHi,
              ),
              child: Tooltip(message: tip, child: Icon(icon, size: 26)),
            ),
          ),
        );
    return Column(children: [
      btn('N', Icons.keyboard_arrow_up_rounded, 'Up'),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        btn('W', Icons.keyboard_arrow_left_rounded, 'Left'),
        Padding(
          padding: const EdgeInsets.all(4),
          child: SizedBox(
            width: 64,
            height: 52,
            child: OutlinedButton(
              onPressed: () {
                _move('WAIT');
                _focus.requestFocus();
              },
              style: OutlinedButton.styleFrom(
                padding: EdgeInsets.zero,
                foregroundColor: HuntColors.teal,
                side: const BorderSide(color: HuntColors.teal),
                backgroundColor: HuntColors.panelHi,
              ),
              child: Text('Wait', style: HuntFonts.display(fontSize: 15)),
            ),
          ),
        ),
        btn('E', Icons.keyboard_arrow_right_rounded, 'Right'),
      ]),
      btn('S', Icons.keyboard_arrow_down_rounded, 'Down'),
    ]);
  }

  Widget _hintCard(MazeState s) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: _card(),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 14,
            runSpacing: 10,
            children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.lightbulb_outline_rounded, color: HuntColors.gold, size: 20),
            const SizedBox(width: 10),
            Text('Lost your way?', style: HuntFonts.display(color: HuntColors.parchment, fontSize: 17)),
          ]),
          if (s.hintsLeft > 0)
            OutlinedButton(
              onPressed: _busy ? null : _getHint,
              style: OutlinedButton.styleFrom(
                foregroundColor: HuntColors.gold,
                side: const BorderSide(color: HuntColors.gold),
                textStyle: HuntFonts.body(fontSize: 15, fontWeight: FontWeight.w700),
              ),
              child: Text('Next 4 moves  (−${s.hintCost} pts, ${s.hintsLeft} left)'),
            )
          else
            const Text('No hints left for this maze', style: TextStyle(color: HuntColors.muted, fontSize: 14)),
        ]),
        if (_hint.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
                'Best route: ${_hint.map((d) => _arrows[d]).join('  ')}   ($_hintLeft moves to the finish from here)',
                style: const TextStyle(color: HuntColors.goldLight, fontSize: 15.5, height: 1.4)),
          ),
      ]),
    );
  }

  // ------------------------------------------------------------- result
  Widget _result(MazeState s) {
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(26),
      decoration: _card(gold: true),
      child: Column(children: [
        const Icon(Icons.emoji_events_rounded, color: HuntColors.gold, size: 52),
        const SizedBox(height: 10),
        Text('Round 4 complete',
            style: HuntFonts.display(fontSize: 26, fontWeight: FontWeight.w800, color: HuntColors.goldLight)),
        const SizedBox(height: 6),
        Text('${s.score} of ${s.maxScore} points in ${_mmss(s.elapsedSeconds)}',
            style: const TextStyle(color: HuntColors.parchment, fontSize: 17, fontWeight: FontWeight.w700)),
        const SizedBox(height: 18),
        for (final l in s.levels)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Text('Maze ${l.k}:  ${l.points} pts  (${l.moves} moves, par ${l.par})',
                style: const TextStyle(color: HuntColors.muted, fontSize: 15)),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Text('Speed bonus:  ${s.bonus} pts', style: const TextStyle(color: HuntColors.muted, fontSize: 15)),
        ),
        const SizedBox(height: 14),
        const Text('Your score is on the leaderboard.',
            textAlign: TextAlign.center, style: TextStyle(color: HuntColors.parchment, height: 1.4)),
      ]),
    );
  }
}

/// One maze tile: dark ink rock with a pale path from the centre to each opening.
class _TilePainter extends CustomPainter {
  _TilePainter({required this.mask, required this.color});
  final int mask;
  final Color color;

  static const _rock = Color(0xFF4A3218);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final w = s * 0.5;
    final a = (s - w) / 2;
    final o = s * 0.06; // corner radius; the arms reach past it so no nick shows
    // No anti-aliasing, so neighbouring tiles meet without a hairline.
    final p = Paint()
      ..color = color
      ..isAntiAlias = false;
    canvas.drawRect(
        Rect.fromLTWH(0, 0, s, s),
        Paint()
          ..color = _rock
          ..isAntiAlias = false);
    if (mask != 0) canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(a, a, w, w), Radius.circular(o)), p);
    if (mask & 1 != 0) canvas.drawRect(Rect.fromLTWH(a, 0, w, a + o), p);
    if (mask & 2 != 0) canvas.drawRect(Rect.fromLTWH(a + w - o, a, a + o, w), p);
    if (mask & 4 != 0) canvas.drawRect(Rect.fromLTWH(a, a + w - o, w, a + o), p);
    if (mask & 8 != 0) canvas.drawRect(Rect.fromLTWH(0, a, a + o, w), p);
  }

  @override
  bool shouldRepaint(_TilePainter old) => old.mask != mask || old.color != color;
}

/// X marks the spot: the open exit, in wax red.
class _CrossPainter extends CustomPainter {
  const _CrossPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width * 0.17;
    final p = Paint()
      ..color = HuntColors.seal
      ..strokeCap = StrokeCap.round
      ..strokeWidth = size.width * 0.12;
    canvas.drawLine(c + Offset(-r, -r), c + Offset(r, r), p);
    canvas.drawLine(c + Offset(r, -r), c + Offset(-r, r), p);
  }

  @override
  bool shouldRepaint(_CrossPainter old) => false;
}
