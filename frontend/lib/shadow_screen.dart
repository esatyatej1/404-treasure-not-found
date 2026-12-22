import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'theme.dart';
import 'widgets.dart';

/// Round 6 - Shadow Lab. 12 spatial puzzles about solids made of blocks, in
/// three tiers. The team turns the solid on screen; the server keeps the clock.
class ShadowScreen extends StatefulWidget {
  const ShadowScreen({super.key, required this.api});
  final HuntApi api;

  @override
  State<ShadowScreen> createState() => _ShadowScreenState();
}

class _ShadowScreenState extends State<ShadowScreen> {
  static const _feedbackMs = 2600;
  static const _letters = 'ABCD';
  static const _names = {
    'top': 'Top shadow',
    'front': 'Front view',
    'side': 'Side view',
    'count': 'Block count',
    'fill': 'Fill the box',
    'match': 'Same solid',
    'net': 'Fold the net',
    'shadows': 'Two shadows',
  };
  static const _tierLines = {
    1: 'Warm-up. Small solids: shadows from above, the front and the side, and a block count.',
    2: 'Bigger solids. Count them, fill a box, read a top shadow and find a turned copy.',
    3: 'Expert. Fold coloured cube nets, match two shadows at once, and beware of mirror images.',
  };

  ShadowState? _s;
  String? _loadError;
  String? _error;
  bool _busy = false;

  ShadowQuestion? _q;
  DateTime _qStart = DateTime.now();
  bool _answered = false;
  String? _chosen;
  ShadowVerdict? _verdict;
  int _countdown = 0;

  final _num = TextEditingController();
  final _numFocus = FocusNode();
  String? _numError;
  final _focus = FocusNode();
  Timer? _tick;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _load();
    _tick = Timer.periodic(const Duration(milliseconds: 100), (_) => _onTick());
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
    _numFocus.dispose();
    _num.dispose();
    super.dispose();
  }

  int _perTier(ShadowState s) => math.max(1, s.total ~/ math.max(1, s.tiers.length));
  int _tierOf(ShadowState s, int idx) => (idx ~/ _perTier(s) + 1).clamp(1, s.tiers.length);

  // ------------------------------------------------------------- data
  Future<void> _load() async {
    try {
      final s = await widget.api.shadowState();
      if (!mounted) return;
      setState(() {
        _s = s;
        _loadError = null;
      });
      if (s.pending != null && _q == null) _show(s.pending!);
    } catch (e) {
      if (mounted) setState(() => _loadError = e.toString());
    }
  }

  Future<void> _start() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final s = await widget.api.shadowStart();
      if (!mounted) return;
      setState(() => _s = s);
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } catch (_) {
      setState(() => _error = 'Cannot reach the hunt server. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _begin() {
    _focus.requestFocus();
    setState(() => _countdown = 3);
    Timer.periodic(const Duration(milliseconds: 800), (t) {
      if (!mounted) return t.cancel();
      if (_countdown <= 1) {
        t.cancel();
        setState(() => _countdown = 0);
        _next();
      } else {
        setState(() => _countdown--);
      }
    });
  }

  Future<void> _next() async {
    try {
      final r = await widget.api.shadowNext();
      if (!mounted) return;
      setState(() {
        _s = r.state;
        _error = null;
      });
      if (r.missed != null && r.state.pending == null) {
        setState(() => _verdict = r.missed);
        return;
      }
      if (r.state.pending != null) _show(r.state.pending!);
    } on ApiException catch (e) {
      setState(() => _error = e.message);
      _load();
    } catch (_) {
      setState(() => _error = 'Cannot reach the hunt server. Tap "Continue" to try again.');
    }
  }

  void _show(ShadowQuestion q) {
    setState(() {
      _q = q;
      _qStart = DateTime.now().subtract(Duration(milliseconds: q.windowMs - q.remainingMs));
      _answered = false;
      _chosen = null;
      _verdict = null;
      _num.clear();
      _numError = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (q.kind == 'number') {
        _numFocus.requestFocus();
      } else {
        _focus.requestFocus();
      }
    });
  }

  int get _elapsedMs => DateTime.now().difference(_qStart).inMilliseconds;

  void _onTick() {
    if (!mounted) return;
    final q = _q;
    if (q != null && !_answered && _elapsedMs >= q.windowMs) {
      _submit(null);
      return;
    }
    if (q != null && !_answered) setState(() {});
  }

  void _submitNumber() {
    final v = _num.text.trim();
    if (v.isEmpty) {
      setState(() => _numError = 'Enter a number first');
      return;
    }
    _submit(v);
  }

  Future<void> _submit(String? choice) async {
    final q = _q;
    if (q == null || _answered) return;
    setState(() {
      _answered = true;
      _chosen = choice;
      _numError = null;
    });
    try {
      final v = await widget.api.shadowAnswer(q.idx, choice);
      if (!mounted) return;
      setState(() {
        _verdict = v;
        _s = v.state;
      });
    } on ApiException catch (e) {
      setState(() => _error = e.message);
      await _load();
    } catch (_) {
      setState(() => _error = 'Cannot reach the hunt server.');
    }
    await Future<void>.delayed(const Duration(milliseconds: _feedbackMs));
    if (!mounted) return;
    final s = _s;
    setState(() {
      _q = null;
      _verdict = null;
    });
    if (s == null || s.finished || _error != null) return;
    // A new tier gets its own ready screen (the clock is not running there).
    if (s.current % _perTier(s) != 0) _next();
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final q = _q;
    if (q == null || _answered || q.kind != 'choice') return KeyEventResult.ignored;
    const keys = [
      [LogicalKeyboardKey.digit1, LogicalKeyboardKey.keyA],
      [LogicalKeyboardKey.digit2, LogicalKeyboardKey.keyB],
      [LogicalKeyboardKey.digit3, LogicalKeyboardKey.keyC],
      [LogicalKeyboardKey.digit4, LogicalKeyboardKey.keyD],
    ];
    for (var i = 0; i < q.options.length && i < 4; i++) {
      if (keys[i].contains(e.logicalKey)) {
        _submit(_letters[i]);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  // -------------------------------------------------------------- build
  @override
  Widget build(BuildContext context) {
    final s = _s;
    return Scaffold(
      body: Focus(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: _onKey,
        child: Stack(children: [
          const Positioned.fill(child: HuntBackdrop(calm: true)),
          SafeArea(
            child: Column(children: [
              _header(s),
              if (s != null && _narrow && _stats(s).isNotEmpty)
                Container(
                width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: const BoxDecoration(
                    color: HuntColors.panel, border: Border(bottom: BorderSide(color: HuntColors.line))),
                  child: Wrap(spacing: 8, runSpacing: 6, alignment: WrapAlignment.center, children: _stats(s)),
                ),
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1120),
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                      children: [
                        if (s != null && s.isAdmin && _q == null) _adminBar(s),
                        if (s != null && s.isAdmin && _q != null && !_answered)
                          AdminSkipBar(round: 6, label: 'Skip puzzle', onSkip: () => _submit('SKIP')),
                        ..._body(s),
                      ],
                    ),
                  ),
                ),
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  bool get _narrow => MediaQuery.sizeOf(context).width < 560;

  /// Live numbers. On a phone the title needs the room, so they get a strip of
  /// their own under the top bar.
  List<Widget> _stats(ShadowState s) => [
        if (s.started && !s.finished)
          HuntPill(
              icon: Icons.format_list_numbered_rounded,
              text: '${((_q?.idx ?? s.current) + 1).clamp(1, s.total)} of ${s.total}',
              color: HuntColors.parchment),
        if (s.started) HuntPill(icon: Icons.stars_rounded, text: '${s.score} pts', color: HuntColors.gold),
      ];

  Widget _header(ShadowState? s) => RoundTopBar(
        round: 6,
        title: 'Shadow Lab',
        icon: Icons.view_in_ar_rounded,
        trailing: [
          if (s != null && !_narrow) Wrap(spacing: 8, children: _stats(s)),
        ],
      );

  List<Widget> _body(ShadowState? s) {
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
    if (_q != null) return [_progress(s), const SizedBox(height: 12), _question(s, _q!)];
    if (s.finished) return [_result(s)];
    return [_progress(s), const SizedBox(height: 12), _ready(s)];
  }

  // ------------------------------------------------------- admin set picker
  Widget _adminBar(ShadowState s) => Container(
        margin: const EdgeInsets.only(top: 8, bottom: 4),
        padding: const EdgeInsets.all(14),
        decoration: HuntStyle.card(gold: true),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              s.setNo == null
                  ? 'Admin test mode: pick any set (restarts Round 6)'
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
                    : (_) async {
                        setState(() => _busy = true);
                        try {
                          final ns = await widget.api.shadowAdminSet(n);
                          if (mounted) setState(() => _s = ns);
                        } catch (e) {
                          if (mounted) setState(() => _error = e.toString());
                        } finally {
                          if (mounted) setState(() => _busy = false);
                        }
                      },
              ),
          ]),
        ]),
      );

  // -------------------------------------------------------------- intro
  Widget _intro(ShadowState s) {
    final live = s.roundStatus == 'live';
    final closed = s.roundStatus == 'closed';
    Widget rule(IconData i, String t) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(i, size: 19, color: HuntColors.teal),
            const SizedBox(width: 12),
            Expanded(child: Text(t, style: const TextStyle(color: HuntColors.parchment, fontSize: 15.5, height: 1.4))),
          ]),
        );
    String secs(int t) => s.tiers.length >= t ? '${s.tiers[t - 1].windowMs ~/ 1000}' : '?';
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(24),
      decoration: HuntStyle.card(gold: true),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 24, runSpacing: 16, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text('Shadow Lab',
                style: HuntFonts.display(fontSize: 28, fontWeight: FontWeight.w800, color: HuntColors.goldLight)),
            const SizedBox(height: 6),
            const Text('See it from every side. In your head.',
                style: TextStyle(color: HuntColors.muted, fontSize: 15)),
          ]),
          Container(
            width: 220,
            height: 170,
            decoration: BoxDecoration(
              color: HuntColors.panelHi,
              borderRadius: BorderRadius.circular(3),
              border: Border.all(color: HuntColors.line),
            ),
            child: SolidView(solid: _demoSolid, interactive: false, autoSpin: true),
          ),
        ]),
        const SizedBox(height: 20),
        rule(Icons.view_in_ar_rounded,
            '${s.total} puzzles about solids made of blocks. Drag a solid to turn it and tilt it, then answer one question about it.'),
        rule(Icons.layers_outlined,
            'Gravity rules: every block sits on the floor or on another block. Nothing floats, so you can always work out the hidden ones.'),
        rule(Icons.flag_outlined,
            'The floor is marked FRONT and R (the right side). Top shadows are drawn with the FRONT edge at the bottom.'),
        rule(Icons.stacked_bar_chart_rounded,
            'Three tiers of four. Tier 1: ${secs(1)} s a puzzle. Tier 2: ${secs(2)} s. Tier 3: ${secs(3)} s, with cube nets, two shadows at once and mirror-image traps.'),
        rule(Icons.timer_outlined,
            'One try per puzzle. The server keeps the clock: leaving or reloading does not stop it. You get a break before each tier.'),
        rule(Icons.stars_rounded,
            '10 points for each right answer, plus a speed bonus that grows each tier. Up to ${s.maxScore} points in all.'),
        rule(Icons.keyboard_rounded, 'On a laptop, keys A to D (or 1 to 4) pick an answer.'),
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
                          ? 'Round 6 has closed.'
                          : 'Round 6 is still sealed. It opens once your earlier trials are done and the organisers have started the hunt.',
                      style: const TextStyle(color: HuntColors.parchment, height: 1.4))),
            ]),
          )
        else
          GoldButton(label: 'Start Round 6', icon: Icons.play_arrow_rounded, loading: _busy, onTap: _start),
        if (_error != null)
          Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_error!, style: const TextStyle(color: HuntColors.danger))),
      ]),
    );
  }

  static final _demoSolid = ShadowSolid(3, 3, 3, [
    [3, 2, 1],
    [2, 1, 0],
    [1, 0, 0],
  ]);

  // ------------------------------------------------------------ progress
  Widget _progress(ShadowState s) {
    final byIdx = {for (final h in s.history) h.idx: h};
    final per = _perTier(s);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: HuntStyle.card(),
      child: Row(children: [
        for (var i = 0; i < s.total; i++)
          Expanded(
            child: Container(
              height: 8,
              margin: EdgeInsets.only(right: i == s.total - 1 ? 0 : ((i + 1) % per == 0 ? 10 : 3)),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(2),
                color: byIdx[i] != null
                    ? (byIdx[i]!.correct ? HuntColors.forest : HuntColors.danger)
                    : i == s.current
                        ? HuntColors.gold
                        : HuntColors.line,
              ),
            ),
          ),
      ]),
    );
  }

  // --------------------------------------------- ready / between tiers
  Widget _ready(ShadowState s) {
    final v = _verdict;
    final tier = _tierOf(s, s.current);
    final t = s.tiers.firstWhere((x) => x.tier == tier, orElse: () => ShadowTier(tier, 60000, 6));
    return Container(
      padding: const EdgeInsets.all(26),
      decoration: HuntStyle.card(gold: true),
      child: Column(children: [
        if (_countdown > 0) ...[
          Text('$_countdown',
              style: HuntFonts.display(fontSize: 72, fontWeight: FontWeight.w800, color: HuntColors.goldLight)),
          const Text('Get ready…', style: TextStyle(color: HuntColors.muted, fontSize: 15)),
        ] else ...[
          Text('Tier $tier of ${s.tiers.length}',
              style: HuntFonts.display(fontSize: 15, color: HuntColors.teal)),
          const SizedBox(height: 8),
          Text(
              s.current % _perTier(s) == 0
                  ? (s.current == 0 ? 'Ready when your team is' : 'Tier $tier is next')
                  : 'Puzzle ${s.current + 1} of ${s.total} is next',
              textAlign: TextAlign.center,
              style: HuntFonts.display(fontSize: 24, fontWeight: FontWeight.w800, color: HuntColors.goldLight)),
          const SizedBox(height: 10),
          Text(_tierLines[tier] ?? '',
              textAlign: TextAlign.center, style: const TextStyle(color: HuntColors.parchment, fontSize: 16, height: 1.45)),
          const SizedBox(height: 6),
          Text('${t.windowMs ~/ 1000} seconds a puzzle, up to ${10 + t.speedMax} points each',
              textAlign: TextAlign.center,
              style: const TextStyle(color: HuntColors.gold, fontSize: 15, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          if (v != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text('Puzzle ${v.idx + 1} ran out while you were away. The answer was ${v.answer}.',
                  textAlign: TextAlign.center, style: const TextStyle(color: HuntColors.danger)),
            ),
          const SizedBox(height: 10),
          GoldButton(
              label: s.current == 0 ? 'Go' : 'Continue',
              icon: Icons.play_arrow_rounded,
              onTap: () {
                setState(() {
                  _error = null;
                  _verdict = null;
                });
                _begin();
              }),
        ],
        if (_error != null)
          Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: HuntColors.danger))),
      ]),
    );
  }

  // ------------------------------------------------------------ question
  Widget _question(ShadowState s, ShadowQuestion q) {
    final el = _elapsedMs;
    final left = (q.windowMs - el).clamp(0, q.windowMs);
    final frac = (left / q.windowMs).clamp(0.0, 1.0);
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: HuntStyle.card(gold: true),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
            decoration: HuntStyle.pill(HuntColors.teal),
            child: Text('Tier ${q.tier}',
                style: const TextStyle(
                    color: HuntColors.teal, fontWeight: FontWeight.w700, fontSize: 14)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(q.title,
                overflow: TextOverflow.ellipsis, style: HuntFonts.display(color: HuntColors.parchment, fontSize: 16)),
          ),
          Text(_answered ? '' : '${(left / 1000).toStringAsFixed(0)} s',
              style: TextStyle(
                  color: frac < 0.25 ? HuntColors.danger : HuntColors.parchment,
                  fontWeight: FontWeight.w800,
                  fontSize: 16,
                  fontFeatures: const [FontFeature.tabularFigures()])),
        ]),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: LinearProgressIndicator(
            value: _answered ? 0 : frac,
            minHeight: 7,
            backgroundColor: HuntColors.line,
            color: frac < 0.25 ? HuntColors.danger : HuntColors.gold,
          ),
        ),
        const SizedBox(height: 16),
        Text(q.prompt,
            style: const TextStyle(color: HuntColors.parchment, fontSize: 19, fontWeight: FontWeight.w700, height: 1.3)),
        if (q.hint.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(q.hint, style: const TextStyle(color: HuntColors.muted, fontSize: 14, height: 1.35)),
        ],
        const SizedBox(height: 16),
        LayoutBuilder(builder: (context, box) {
          final wide = box.maxWidth >= 820;
          final visual = _visual(q, wide ? 430 : 300);
          final answers = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (q.kind == 'number') _numberInput(q) else _options(q),
            const SizedBox(height: 12),
            _feedback(q),
          ]);
          if (!wide) return Column(children: [visual, const SizedBox(height: 16), answers]);
          return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: box.maxWidth * 0.5, child: visual),
            const SizedBox(width: 18),
            Expanded(child: answers),
          ]);
        }),
      ]),
    );
  }

  BoxDecoration get _stageBox => BoxDecoration(
        color: HuntColors.panelHi,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: HuntColors.muted),
      );

  Widget _visual(ShadowQuestion q, double height) {
    if (q.type == 'shadows' && q.views != null) {
      Widget view(String label, ShadowGrid g, bool top) => Expanded(
            child: Column(children: [
              Text(label,
                  style: const TextStyle(
                      color: HuntColors.teal, fontWeight: FontWeight.w700, fontSize: 14)),
              const SizedBox(height: 10),
              SizedBox(
                height: height - 120,
                child: CustomPaint(
                    size: Size.infinite, painter: GridPainter(g, frontEdge: top, floor: !top)),
              ),
            ]),
          );
      return Container(
        height: height,
        padding: const EdgeInsets.all(18),
        decoration: _stageBox,
        child: Column(children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            view('From above', q.views!['top']!, true),
            const SizedBox(width: 18),
            view('From the front', q.views!['front']!, false),
          ]),
          const Spacer(),
          const Text('Both shadows belong to one of the four solids.',
              style: TextStyle(color: HuntColors.muted, fontSize: 14)),
        ]),
      );
    }
    return Container(
      height: height,
      decoration: _stageBox,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: SolidView(key: ValueKey('q${q.idx}'), solid: q.solid, cube: q.cube),
      ),
    );
  }

  Widget _options(ShadowQuestion q) {
    final solids = q.options.isNotEmpty && q.options.first.solid != null;
    return LayoutBuilder(builder: (context, box) {
      final w = (box.maxWidth - 12) / 2;
      return Wrap(spacing: 12, runSpacing: 12, children: [
        for (var i = 0; i < q.options.length && i < 4; i++)
          SizedBox(width: w, height: solids ? 215 : 175, child: _optionCard(q, i)),
      ]);
    });
  }

  Widget _optionCard(ShadowQuestion q, int i) {
    final letter = _letters[i];
    final o = q.options[i];
    final ans = _verdict?.answer;
    final isAns = ans == letter;
    final isChosen = _chosen == letter;
    var border = HuntColors.line;
    var bg = HuntColors.panelHi;
    if (ans != null && isAns) {
      border = HuntColors.forest;
      bg = HuntColors.forest.withValues(alpha: 0.16);
    } else if (isChosen) {
      border = ans == null ? HuntColors.gold : HuntColors.danger;
      bg = (ans == null ? HuntColors.gold : HuntColors.danger).withValues(alpha: 0.14);
    }
    // every option drawn at the same scale, so size gives nothing away
    var fitW = 1, fitH = 1;
    for (final x in q.options) {
      final g = x.grid ?? x.net;
      if (g != null) {
        fitW = math.max(fitW, g.w);
        fitH = math.max(fitH, g.h);
      }
    }
    final Widget picture;
    if (o.grid != null) {
      picture = CustomPaint(
          painter: GridPainter(o.grid!,
              frontEdge: q.type == 'top', floor: q.type != 'top', fitW: fitW, fitH: fitH));
    } else if (o.net != null) {
      picture = CustomPaint(painter: GridPainter(o.net!, net: true, fitW: fitW, fitH: fitH));
    } else {
      // option solids turn slowly, so no stack stays hidden behind another
      picture = SolidView(
          key: ValueKey('o${q.idx}-$i'), solid: o.solid, interactive: false, labels: q.type == 'shadows');
    }
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: _answered ? null : () => _submit(letter),
        borderRadius: BorderRadius.circular(3),
        hoverColor: HuntColors.gold.withValues(alpha: 0.12),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(3),
            border: Border.all(color: border, width: (ans != null && isAns) || isChosen ? 2 : 1),
          ),
          padding: const EdgeInsets.all(10),
          child: Stack(children: [
            Positioned.fill(
              child: Padding(
                // flat grids start clear of the letter badge
                padding: EdgeInsets.fromLTRB(o.grid != null ? 28 : 14, 4, 4, 0),
                child: picture,
              ),
            ),
            Positioned(
              left: 0,
              top: 0,
              child: Container(
                width: 26,
                height: 26,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: HuntColors.panelHi,
                  border: Border.all(color: border == HuntColors.line ? HuntColors.gold.withValues(alpha: 0.6) : border),
                ),
                child: Text(letter,
                    style: const TextStyle(color: HuntColors.goldLight, fontWeight: FontWeight.w800, fontSize: 14, height: 1.1)),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _numberInput(ShadowQuestion q) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: _stageBox,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Your answer',
            style: TextStyle(color: HuntColors.teal, fontWeight: FontWeight.w700, fontSize: 14)),
        const SizedBox(height: 10),
        TextField(
          controller: _num,
          focusNode: _numFocus,
          enabled: !_answered,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)],
          textAlign: TextAlign.center,
          style: HuntFonts.body(fontSize: 34, fontWeight: FontWeight.w700, color: HuntColors.goldLight),
          decoration: InputDecoration(
            hintText: '0',
            errorText: _numError,
            filled: true,
            fillColor: HuntColors.panel,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(3)),
          ),
          onChanged: (_) {
            if (_numError != null) setState(() => _numError = null);
          },
          // onEditingComplete (not onSubmitted) keeps the focus, so a team
          // that pressed Enter too early can type straight away.
          onEditingComplete: _submitNumber,
        ),
        const SizedBox(height: 12),
        GoldButton(
            label: 'Lock answer',
            icon: Icons.lock_rounded,
            loading: _answered && _verdict == null,
            onTap: _answered ? null : _submitNumber),
        const SizedBox(height: 8),
        const Text('One try only. Press Enter or the button.',
            textAlign: TextAlign.center, style: TextStyle(color: HuntColors.muted, fontSize: 14)),
      ]),
    );
  }

  Widget _feedback(ShadowQuestion q) {
    final v = _verdict;
    return Container(
      constraints: const BoxConstraints(minHeight: 28),
      child: v == null
          ? (_error != null
              ? Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: HuntColors.danger))
              : null)
          : Text(
              v.correct
                  ? 'Correct, +${v.points} points'
                  : v.late || _chosen == null
                      ? 'Time is up. The answer was ${v.answer}.'
                      : 'Not this time. The answer was ${v.answer}.',
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: v.correct ? HuntColors.forest : HuntColors.danger, fontWeight: FontWeight.w800, fontSize: 17)),
    );
  }

  // ------------------------------------------------------------- result
  Widget _result(ShadowState s) {
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(26),
      decoration: HuntStyle.card(gold: true),
      child: Column(children: [
        const Icon(Icons.emoji_events_rounded, color: HuntColors.gold, size: 52),
        const SizedBox(height: 10),
        Text('Round 6 complete',
            style: HuntFonts.display(fontSize: 26, fontWeight: FontWeight.w800, color: HuntColors.goldLight)),
        const SizedBox(height: 6),
        Text('${s.score} of ${s.maxScore} points, ${s.correct} of ${s.total} right',
            style: const TextStyle(color: HuntColors.parchment, fontSize: 17, fontWeight: FontWeight.w700)),
        const SizedBox(height: 18),
        Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
          for (final h in s.history)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: (h.correct ? HuntColors.forest : HuntColors.danger).withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(3),
                border: Border.all(color: (h.correct ? HuntColors.forest : HuntColors.danger).withValues(alpha: 0.6)),
              ),
              child: Text('${h.idx + 1}. ${_names[h.type] ?? h.type}  ${h.correct ? '+${h.points}' : 'missed'}',
                  style: TextStyle(
                      color: h.correct ? HuntColors.forest : HuntColors.danger,
                      fontSize: 14,
                      fontWeight: FontWeight.w700)),
            ),
        ]),
        const SizedBox(height: 14),
        const Text('Your score is on the leaderboard.',
            textAlign: TextAlign.center, style: TextStyle(color: HuntColors.parchment, height: 1.4)),
      ]),
    );
  }
}

// ======================================================== 3D solid view
const _edgeInk = Color(0xFF2C1A08);

/// A solid (or a single coloured cube) that turns by itself and can be
/// dragged: sideways to turn it, up and down to tilt it.
class SolidView extends StatefulWidget {
  const SolidView(
      {super.key, this.solid, this.cube, this.interactive = true, this.autoSpin = true, this.labels = true});
  final ShadowSolid? solid;
  final Map<String, String>? cube;
  final bool interactive;
  final bool autoSpin;
  final bool labels;

  @override
  State<SolidView> createState() => _SolidViewState();
}

class _SolidViewState extends State<SolidView> with SingleTickerProviderStateMixin {
  static const _yaw0 = -0.65;
  static const _pitch0 = 0.6;
  double _yaw = _yaw0;
  double _pitch = _pitch0;
  late bool _spin = widget.autoSpin;
  bool _drag = false;
  Duration _last = Duration.zero;
  late final Ticker _ticker;

  bool get _isCube => widget.cube != null;
  // A solid can't be seen straight from above or level with the floor: the
  // views have to be worked out, not just read off the screen.
  double get _minP => _isCube ? -1.45 : 0.22;
  double get _maxP => _isCube ? 1.45 : 1.1;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick)..start();
  }

  void _onTick(Duration t) {
    final dt = (t - _last).inMicroseconds / 1e6;
    _last = t;
    if (_spin && !_drag && dt > 0 && dt < 0.25) setState(() => _yaw += dt * 0.42);
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  Widget _btn(IconData icon, String tip, VoidCallback onTap) => Tooltip(
        message: tip,
        child: Material(
          color: HuntColors.panel,
          shape: const CircleBorder(side: BorderSide(color: HuntColors.muted)),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: Padding(padding: const EdgeInsets.all(9), child: Icon(icon, size: 19, color: HuntColors.goldLight)),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final paint = CustomPaint(
      size: Size.infinite,
      painter: SolidPainter(solid: widget.solid, cube: widget.cube, yaw: _yaw, pitch: _pitch, labels: widget.labels),
    );
    if (!widget.interactive) return paint;
    return Stack(children: [
      Positioned.fill(
        child: MouseRegion(
          cursor: _drag ? SystemMouseCursors.grabbing : SystemMouseCursors.grab,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanStart: (_) => setState(() => _drag = true),
            onPanUpdate: (d) => setState(() {
              _yaw += d.delta.dx * 0.011;
              _pitch = (_pitch + d.delta.dy * 0.009).clamp(_minP, _maxP);
            }),
            onPanEnd: (_) => setState(() => _drag = false),
            onPanCancel: () => setState(() => _drag = false),
            child: paint,
          ),
        ),
      ),
      Positioned(
        left: 12,
        bottom: 12,
        child: Row(children: [
          _btn(_spin ? Icons.pause_rounded : Icons.play_arrow_rounded, _spin ? 'Pause the spin' : 'Spin',
              () => setState(() => _spin = !_spin)),
          const SizedBox(width: 8),
          _btn(Icons.restart_alt_rounded, 'Reset the view', () => setState(() {
                _yaw = _yaw0;
                _pitch = _pitch0;
              })),
        ]),
      ),
      const Positioned(
        right: 14,
        bottom: 18,
        child: IgnorePointer(
          child: Row(children: [
            Icon(Icons.pan_tool_alt_outlined, size: 15, color: HuntColors.muted),
            SizedBox(width: 6),
            Text('Drag to turn and tilt', style: TextStyle(color: HuntColors.muted, fontSize: 14)),
          ]),
        ),
      ),
    ]);
  }
}

/// Draws a gravity solid (or one coloured cube) in orthographic 3D.
/// x runs to the right, y up, z towards the FRONT.
class SolidPainter extends CustomPainter {
  SolidPainter({this.solid, this.cube, required this.yaw, required this.pitch, this.labels = true});
  final ShadowSolid? solid;
  final Map<String, String>? cube;
  final double yaw;
  final double pitch;
  final bool labels;

  static const _faces = [
    (n: [1, 0, 0], c: [[1, 0, 0], [1, 1, 0], [1, 1, 1], [1, 0, 1]], k: 'E'),
    (n: [-1, 0, 0], c: [[0, 0, 0], [0, 0, 1], [0, 1, 1], [0, 1, 0]], k: 'W'),
    (n: [0, 1, 0], c: [[0, 1, 0], [0, 1, 1], [1, 1, 1], [1, 1, 0]], k: 'U'),
    (n: [0, -1, 0], c: [[0, 0, 0], [1, 0, 0], [1, 0, 1], [0, 0, 1]], k: 'D'),
    (n: [0, 0, 1], c: [[0, 0, 1], [1, 0, 1], [1, 1, 1], [0, 1, 1]], k: 'S'),
    (n: [0, 0, -1], c: [[0, 0, 0], [0, 1, 0], [1, 1, 0], [1, 0, 0]], k: 'N'),
  ];
  static const _solidShade = {
    // Oak blocks: lit top, mid front and back, dark sides.
    'U': Color(0xFFE6B761),
    'S': Color(0xFFBE8538),
    'N': Color(0xFFBE8538),
    'E': Color(0xFF87551F),
    'W': Color(0xFF87551F),
    'D': Color(0xFF573610),
  };
  static const _cubeShade = {'U': 0.0, 'S': 0.1, 'N': 0.1, 'E': 0.2, 'W': 0.2, 'D': 0.3};

  static Color _hex(String h) => Color(int.parse('FF${h.substring(1)}', radix: 16));

  @override
  void paint(Canvas canvas, Size size) {
    final s0 = solid;
    final isCube = cube != null;
    if (!isCube && s0 == null) return;
    final w = isCube ? 1 : s0!.w;
    final d = isCube ? 1 : s0!.d;
    final h = isCube ? 1 : s0!.h;
    final ox = w / 2, oy = h / 2, oz = d / 2;
    final ca = math.cos(yaw), sa = math.sin(yaw), cp = math.cos(pitch), sp = math.sin(pitch);

    (double, double, double) tf(double x, double y, double z) {
      final xr = x * ca + z * sa;
      final zr = -x * sa + z * ca;
      return (xr, y * cp - zr * sp, y * sp + zr * cp);
    }

    final showLabels = labels && !isCube;
    final radius = math.sqrt(w * w + d * d + h * h) / 2 + (showLabels ? 0.75 : 0.12);
    final scale = math.min(size.width, size.height) / (2 * radius);
    final cx = size.width / 2, cy = size.height / 2;
    Offset scr((double, double, double) p) => Offset(cx + p.$1 * scale, cy - p.$2 * scale);
    Offset at(double x, double y, double z) => scr(tf(x - ox, y - oy, z - oz));

    bool occ(int x, int y, int z) {
      if (isCube) return x == 0 && y == 0 && z == 0;
      if (x < 0 || z < 0 || y < 0 || x >= w || z >= d) return false;
      return y < s0!.heights[x][z];
    }

    // floor plate with its grid and the FRONT / R marks
    if (!isCube) {
      final floor = Path()
        ..addPolygon([at(0, 0, 0), at(w.toDouble(), 0, 0), at(w.toDouble(), 0, d.toDouble()), at(0, 0, d.toDouble())],
            true);
      canvas.drawPath(floor, Paint()..color = HuntColors.deep);
      final grid = Paint()
        ..color = const Color(0xFF9C7D49)
        ..strokeWidth = 1;
      for (var i = 0; i <= w; i++) {
        canvas.drawLine(at(i.toDouble(), 0, 0), at(i.toDouble(), 0, d.toDouble()), grid);
      }
      for (var j = 0; j <= d; j++) {
        canvas.drawLine(at(0, 0, j.toDouble()), at(w.toDouble(), 0, j.toDouble()), grid);
      }
      // front edge in wax red
      canvas.drawLine(
          at(0, 0, d.toDouble()),
          at(w.toDouble(), 0, d.toDouble()),
          Paint()
            ..color = HuntColors.seal
            ..strokeWidth = 2.5);
    }
    final lateLabels = <void Function()>[];
    if (showLabels) {
      final fs = (scale * 0.3).clamp(9.0, 15.0);
      // A mark nearer to the viewer than the solid's middle is painted over
      // it, one further away goes underneath.
      void label(String t, double x, double z) {
        final p3 = tf(x - ox, -oy, z - oz);
        void draw() {
          final tp = TextPainter(
              text: TextSpan(
                text: t,
                style: HuntFonts.display(
                    color: HuntColors.seal,
                    fontSize: fs * 1.2,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1,
                    shadows: const [
                      Shadow(color: HuntColors.panelHi, blurRadius: 3),
                      Shadow(color: HuntColors.panelHi, blurRadius: 3),
                    ])),
            textDirection: TextDirection.ltr,
          )..layout();
          final p = scr(p3);
          tp.paint(canvas, p - Offset(tp.width / 2, tp.height / 2));
        }

        if (p3.$3 > 0.3) {
          lateLabels.add(draw);
        } else {
          draw();
        }
      }

      label('FRONT', w / 2, d + 0.55);
      label('R', w + 0.5, d / 2);
    }

    // (voxel depth, face depth, path, colour). Equal cubes on a grid drawn back
    // to front by their centres never overlap wrongly in this projection.
    final faces = <(double, double, Path, Color)>[];
    void addVoxel(int x, int y, int z) {
      final vd = tf(x + 0.5 - ox, y + 0.5 - oy, z + 0.5 - oz).$3;
      for (final f in _faces) {
        if (occ(x + f.n[0], y + f.n[1], z + f.n[2])) continue;
        final nzr = -f.n[0] * sa + f.n[2] * ca;
        final nd = f.n[1] * sp + nzr * cp;
        if (nd <= 1e-4) continue;
        var depth = 0.0;
        final pts = <Offset>[];
        for (final c in f.c) {
          final p = tf(x + c[0] - ox, y + c[1] - oy, z + c[2] - oz);
          depth += p.$3;
          pts.add(scr(p));
        }
        final Color col;
        if (isCube) {
          col = Color.lerp(_hex(cube![f.k] ?? '#888888'), Colors.black, _cubeShade[f.k]!)!;
        } else {
          col = _solidShade[f.k]!;
        }
        faces.add((vd, depth / 4, Path()..addPolygon(pts, true), col));
      }
    }

    if (isCube) {
      addVoxel(0, 0, 0);
    } else {
      for (var x = 0; x < w; x++) {
        for (var z = 0; z < d; z++) {
          for (var y = 0; y < s0!.heights[x][z]; y++) {
            addVoxel(x, y, z);
          }
        }
      }
    }
    faces.sort((a, b) {
      final c = a.$1.compareTo(b.$1);
      return c != 0 ? c : a.$2.compareTo(b.$2);
    });
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = isCube ? 2.5 : 1.6
      ..strokeJoin = StrokeJoin.round
      ..color = _edgeInk;
    for (final f in faces) {
      canvas.drawPath(f.$3, Paint()..color = f.$4);
      canvas.drawPath(f.$3, edge);
    }
    for (final l in lateLabels) {
      l();
    }
  }

  @override
  bool shouldRepaint(SolidPainter old) =>
      old.yaw != yaw || old.pitch != pitch || old.solid != solid || old.cube != cube || old.labels != labels;
}

/// Draws a flat grid: a shadow / silhouette, or a coloured cube net.
class GridPainter extends CustomPainter {
  GridPainter(this.g,
      {this.net = false, this.frontEdge = false, this.floor = false, this.fill = HuntColors.parchment, this.fitW, this.fitH});
  final ShadowGrid g;
  final int? fitW;
  final int? fitH;
  final bool net;
  final bool frontEdge;
  final bool floor;
  final Color fill;

  static Color _hex(String h) => Color(int.parse('FF${h.substring(1)}', radix: 16));

  @override
  void paint(Canvas canvas, Size size) {
    final labelH = frontEdge ? 18.0 : (floor ? 6.0 : 0.0);
    final cell = math.min(size.width / math.max(g.w, fitW ?? 0), (size.height - labelH) / math.max(g.h, fitH ?? 0));
    final gw = cell * g.w, gh = cell * g.h;
    final x0 = (size.width - gw) / 2, y0 = (size.height - labelH - gh) / 2;
    final r = Radius.circular(cell * 0.1);
    Rect rect(int c, int row) => Rect.fromLTWH(x0 + c * cell, y0 + row * cell, cell, cell).deflate(math.max(1.5, cell * 0.05));

    if (!net) {
      final empty = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = HuntColors.line;
      for (var c = 0; c < g.w; c++) {
        for (var row = 0; row < g.h; row++) {
          canvas.drawRRect(RRect.fromRectAndRadius(rect(c, row), r), empty);
        }
      }
    }
    for (var i = 0; i < g.cells.length; i++) {
      final c = g.cells[i];
      final rr = RRect.fromRectAndRadius(rect(c[0], c[1]), r);
      final col = net && g.colours[i] != null ? _hex(g.colours[i]!) : fill;
      canvas.drawRRect(rr, Paint()..color = col);
      if (net) {
        canvas.drawRRect(
            rr,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2
              ..color = _edgeInk);
      }
    }
    if (floor) {
      canvas.drawLine(
          Offset(x0 - 4, y0 + gh + 2),
          Offset(x0 + gw + 4, y0 + gh + 2),
          Paint()
            ..color = HuntColors.muted
            ..strokeWidth = 2);
    }
    if (frontEdge) {
      canvas.drawLine(
          Offset(x0, y0 + gh + 2),
          Offset(x0 + gw, y0 + gh + 2),
          Paint()
            ..color = HuntColors.seal
            ..strokeWidth = 2.5);
      final tp = TextPainter(
        text: TextSpan(
            text: 'FRONT',
            style: HuntFonts.display(
                color: HuntColors.seal, fontSize: 13.5, fontWeight: FontWeight.w800, letterSpacing: 1, height: 1.1)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(size.width / 2 - tp.width / 2, y0 + gh + 5));
    }
  }

  @override
  bool shouldRepaint(GridPainter old) => old.g != g || old.net != net;
}
