import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'theme.dart';
import 'widgets.dart';

/// Round 5 - Rapid Fire Gauntlet. 20 mini-puzzles, 6 seconds each. The server
/// runs the clock, so the only way through is a quick human brain.
class RapidScreen extends StatefulWidget {
  const RapidScreen({super.key, required this.api});
  final HuntApi api;

  @override
  State<RapidScreen> createState() => _RapidScreenState();
}

class _RapidScreenState extends State<RapidScreen> {
  static const _feedbackMs = 2000;
  static const _shapes = {
    'triangle': Icons.change_history_rounded,
    'circle': Icons.circle_outlined,
    'square': Icons.crop_square_rounded,
    'star': Icons.star_border_rounded,
  };

  RapidState? _s;
  String? _loadError;
  String? _error;
  bool _busy = false;

  // the question on screen
  RapidQuestion? _q;
  DateTime _qStart = DateTime.now(); // when its window opened, on this device
  bool _answered = false;
  String? _chosen;
  RapidVerdict? _verdict;
  int _countdown = 0; // 3-2-1 before the first question

  final _focus = FocusNode();
  Timer? _tick;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _load();
    _tick = Timer.periodic(const Duration(milliseconds: 50), (_) => _onTick());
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
      final s = await widget.api.rapidState();
      if (!mounted) return;
      setState(() {
        _s = s;
        _loadError = null;
      });
      // came back mid-question (reload): pick it up with the time that is left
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
      final s = await widget.api.rapidStart();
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

  /// 3-2-1, then the first question. Also used to resume after a break.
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
      final r = await widget.api.rapidNext();
      if (!mounted) return;
      setState(() {
        _s = r.state;
        _error = null;
      });
      if (r.missed != null && r.state.pending == null) {
        // the last question ran out while we were away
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

  void _show(RapidQuestion q) {
    setState(() {
      _q = q;
      _qStart = DateTime.now().subtract(Duration(milliseconds: q.windowMs - q.remainingMs));
      _answered = false;
      _chosen = null;
      _verdict = null;
    });
    _focus.requestFocus();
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

  Future<void> _submit(String? choice, {bool force = false}) async {
    final q = _q;
    if (q == null || _answered) return;
    if (!force && choice != null && _elapsedMs < q.mediaMs && q.type == 'memory') return; // still flashing
    setState(() {
      _answered = true;
      _chosen = choice;
    });
    try {
      final v = await widget.api.rapidAnswer(q.idx, choice);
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
    if (s != null && !s.finished && _error == null) _next();
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final q = _q;
    if (q == null || _answered || q.options.isEmpty) return KeyEventResult.ignored;
    const keys = [LogicalKeyboardKey.digit1, LogicalKeyboardKey.digit2, LogicalKeyboardKey.digit3, LogicalKeyboardKey.digit4];
    final i = keys.indexOf(e.logicalKey);
    if (i < 0 || i >= q.options.length) return KeyEventResult.ignored;
    _submit(q.options[i]);
    return KeyEventResult.handled;
  }

  /// The puzzle colours come from the server tuned for a dark page. Each one is
  /// shown in a deeper shade of the same hue so it reads on paper; flashes,
  /// inks, shapes and answer dots all go through here, so they always match.
  static const _onPaper = {
    '#E24B4A': Color(0xFFC4211C), // red
    '#378ADD': Color(0xFF1B68B8), // blue
    '#4FA52B': Color(0xFF2F7A14), // green
    '#EF9F27': Color(0xFFCB7A00), // amber
    '#9A6BEA': Color(0xFF6A3BC2), // purple
    '#E05A93': Color(0xFFD23C86), // pink
  };

  static Color _hex(String h) =>
      _onPaper[h.toUpperCase()] ?? Color(int.parse('FF${h.substring(1)}', radix: 16));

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
        child: Stack(children: [
          const Positioned.fill(child: HuntBackdrop(calm: true)),
          SafeArea(
            child: Column(children: [
              _header(s),
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 760),
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                      children: [
                        if (s != null && s.isAdmin && _q == null) _adminBar(s),
                        if (s != null && s.isAdmin && _q != null && !_answered)
                          AdminSkipBar(round: 5, label: 'Skip question', onSkip: () => _submit('SKIP', force: true)),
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

  Widget _header(RapidState? s) => RoundTopBar(
        round: 5,
        title: 'Rapid Fire',
        icon: Icons.bolt_rounded,
        trailing: [
          if (s != null && s.started && !s.finished)
            _pill(Icons.format_list_numbered_rounded,
                '${((_q?.idx ?? s.current) + 1).clamp(1, s.total)} / ${s.total}', HuntColors.parchment),
          if (s != null && s.started) const SizedBox(width: 8),
          if (s != null && s.started) _pill(Icons.stars_rounded, '${s.score} pts', HuntColors.gold),
        ],
      );

  Widget _pill(IconData icon, String text, Color c) =>
      HuntPill(icon: icon, text: text, color: c);

  List<Widget> _body(RapidState? s) {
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
    if (_q != null) return [_progress(s), const SizedBox(height: 12), _question(_q!)];
    if (s.finished) return [_result(s)];
    return [_progress(s), const SizedBox(height: 12), _ready(s)];
  }

  // ------------------------------------------------------- admin set picker
  Widget _adminBar(RapidState s) => Container(
        margin: const EdgeInsets.only(top: 8, bottom: 4),
        padding: const EdgeInsets.all(14),
        decoration: _card(gold: true),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              s.setNo == null
                  ? 'Admin test mode: pick any set (restarts Round 5)'
                  : 'Admin test mode: playing set ${s.setNo} (tap another to restart on it)',
              style: const TextStyle(
                  color: HuntColors.gold, fontWeight: FontWeight.w700, fontSize: 14.5)),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (var n = 1; n <= s.setsTotal; n++)
              ChoiceChip(
                label: Text('Set $n'),
                selected: s.setNo == n,
                showCheckmark: false,
                selectedColor: HuntColors.seal,
                labelStyle: TextStyle(
                    color: s.setNo == n ? HuntColors.cream : HuntColors.parchment, fontWeight: FontWeight.w700),
                onSelected: _busy
                    ? null
                    : (_) async {
                        setState(() => _busy = true);
                        try {
                          final ns = await widget.api.rapidAdminSet(n);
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
  Widget _intro(RapidState s) {
    final live = s.roundStatus == 'live';
    final closed = s.roundStatus == 'closed';
    Widget rule(IconData i, String t) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(i, size: 20, color: HuntColors.seal),
            const SizedBox(width: 12),
            Expanded(child: Text(t, style: const TextStyle(color: HuntColors.parchment, fontSize: 16, height: 1.35))),
          ]),
        );
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(24),
      decoration: _card(gold: true),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Rapid Fire Gauntlet',
            style: HuntFonts.display(fontSize: 28, fontWeight: FontWeight.w800, color: HuntColors.parchment)),
        const SizedBox(height: 6),
        const Text('No time to ask anyone else. Not even a machine.',
            style: TextStyle(color: HuntColors.muted, fontSize: 15)),
        const SizedBox(height: 20),
        rule(Icons.bolt_rounded,
            '${s.total} quick puzzles back to back. Each one gives you ${s.answerMs ~/ 1000} seconds to answer.'),
        rule(Icons.extension_outlined,
            'Ciphers (Caesar, Atbash), colour traps, colour flashes to remember, shapes to count, an odd one to spot, quick maths and number sequences.'),
        rule(Icons.palette_outlined,
            'Colour trap: a colour word printed in a different ink. Read the question. It asks for the ink, but later it sometimes asks what the word says.'),
        rule(Icons.visibility_outlined,
            'Memory questions flash colours first. Watch closely: the answers appear only when the flashing stops.'),
        rule(Icons.timer_outlined,
            'The server keeps the clock. Leaving, reloading or pausing does not stop it. Too slow counts as wrong.'),
        rule(Icons.stars_rounded,
            '10 points for each right answer, plus up to 10 more for speed. Up to ${s.maxScore} points in all.'),
        rule(Icons.keyboard_rounded, 'On a laptop, keys 1 to 4 pick the answers from left to right.'),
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
                          ? 'Round 5 has closed.'
                          : 'Round 5 is still sealed. It opens once your earlier trials are done and the organisers have started the hunt.',
                      style: const TextStyle(color: HuntColors.parchment, height: 1.4))),
            ]),
          )
        else
          GoldButton(label: 'Start round 5', icon: Icons.play_arrow_rounded, loading: _busy, onTap: _start),
        if (_error != null)
          Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_error!, style: const TextStyle(color: HuntColors.danger))),
      ]),
    );
  }

  // ------------------------------------------------------------ progress
  Widget _progress(RapidState s) {
    final byIdx = {for (final h in s.history) h.idx: h};
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: _card(),
      child: Row(children: [
        for (var i = 0; i < s.total; i++)
          Expanded(
            child: Container(
              height: 8,
              margin: EdgeInsets.only(right: i == s.total - 1 ? 0 : 3),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(4),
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

  // --------------------------------------------- ready / between sessions
  Widget _ready(RapidState s) {
    final v = _verdict;
    return Container(
      padding: const EdgeInsets.all(26),
      decoration: _card(gold: true),
      child: Column(children: [
        if (_countdown > 0) ...[
          Text('$_countdown',
              style: HuntFonts.display(fontSize: 72, fontWeight: FontWeight.w800, color: HuntColors.seal)),
          const Text('Get ready…', style: TextStyle(color: HuntColors.muted, fontSize: 15)),
        ] else ...[
          const Icon(Icons.bolt_rounded, color: HuntColors.gold, size: 46),
          const SizedBox(height: 8),
          Text(s.current == 0 ? 'Ready when your team is' : 'Question ${s.current + 1} of ${s.total} is next',
              textAlign: TextAlign.center,
              style: HuntFonts.display(fontSize: 22, fontWeight: FontWeight.w800, color: HuntColors.parchment)),
          const SizedBox(height: 8),
          if (v != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text('Question ${v.idx + 1} ran out while you were away. The answer was ${v.answer}.',
                  textAlign: TextAlign.center, style: const TextStyle(color: HuntColors.danger)),
            ),
          const Text(
              'Once you go, the questions keep coming without a break. Sit together, one person on the screen.',
              textAlign: TextAlign.center,
              style: TextStyle(color: HuntColors.parchment, fontSize: 16, height: 1.4)),
          const SizedBox(height: 18),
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
  Widget _question(RapidQuestion q) {
    final el = _elapsedMs;
    final inMedia = q.type == 'memory' && el < q.mediaMs;
    final answerLeft = (q.windowMs - el).clamp(0, q.windowMs);
    final frac = inMedia ? 1.0 : (answerLeft / (q.windowMs - (q.type == 'memory' ? q.mediaMs : 0))).clamp(0.0, 1.0);
    final v = _verdict;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: _card(gold: true),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Eyebrow(q.title, color: HuntColors.seal),
          const Spacer(),
          Text(
              _answered
                  ? ''
                  : inMedia
                      ? 'Watch…'
                      : '${(answerLeft / 1000).toStringAsFixed(1)} s',
              style: TextStyle(
                  color: frac < 0.35 ? HuntColors.danger : HuntColors.parchment,
                  fontWeight: FontWeight.w700,
                  fontSize: 17,
                  fontFeatures: const [FontFeature.tabularFigures()])),
        ]),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: _answered ? 0 : frac,
            minHeight: 7,
            backgroundColor: HuntColors.line,
            color: frac < 0.35 ? HuntColors.danger : HuntColors.gold,
          ),
        ),
        const SizedBox(height: 16),
        Text(inMedia ? 'Watch the colours…' : q.prompt,
            textAlign: TextAlign.center,
            style: const TextStyle(color: HuntColors.parchment, fontSize: 20, fontWeight: FontWeight.w700)),
        if (q.show.isNotEmpty) ...[
          const SizedBox(height: 14),
          Text(q.show,
              textAlign: TextAlign.center,
              style: HuntFonts.code(fontSize: 36, color: HuntColors.parchment, letterSpacing: 3)),
        ],
        const SizedBox(height: 16),
        _stage(q, el, inMedia),
        if (q.options.isNotEmpty && !inMedia) ...[
          const SizedBox(height: 16),
          _options(q),
        ],
        const SizedBox(height: 12),
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 28),
          child: v == null
              ? (_error != null
                  ? Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: HuntColors.danger))
                  : null)
              : Text(
                  v.correct
                      ? 'Correct  +${v.points}'
                      : v.late || _chosen == null
                          ? 'Too slow. Answer: ${_label(q, v.answer)}'
                          : 'Wrong. Answer: ${_label(q, v.answer)}',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: v.correct ? HuntColors.forest : HuntColors.danger,
                      fontWeight: FontWeight.w800,
                      fontSize: 16)),
        ),
      ]),
    );
  }

  String _label(RapidQuestion q, String answer) {
    if (q.type == 'odd') {
      final i = int.tryParse(answer) ?? 0;
      final cols = q.data['cols'] as int;
      return 'row ${i ~/ cols + 1}, column ${i % cols + 1}';
    }
    return answer;
  }

  Widget _stage(RapidQuestion q, int el, bool inMedia) {
    switch (q.type) {
      case 'stroop':
        return Container(
          height: 110,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: HuntColors.panelHi,
            borderRadius: BorderRadius.circular(3),
            border: Border.all(color: HuntColors.line),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(q.data['word'] as String,
                style: HuntFonts.code(fontSize: 56, letterSpacing: 5, color: _hex(q.data['ink'] as String))),
          ),
        );
      case 'memory':
        final flash = (q.data['flash'] as List).cast<String>();
        final step = q.data['step_ms'] as int;
        final on = q.data['on_ms'] as int;
        final i = el ~/ step;
        final lit = inMedia && i < flash.length && el % step < on;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 60),
          height: 110,
          decoration: BoxDecoration(
            color: lit ? _hex(flash[i]) : HuntColors.panelHi,
            borderRadius: BorderRadius.circular(3),
            border: Border.all(color: HuntColors.line),
          ),
          alignment: Alignment.center,
          child: inMedia ? null : const Icon(Icons.help_outline_rounded, color: HuntColors.muted, size: 34),
        );
      case 'count':
        final cells = (q.data['cells'] as List).cast<Map>();
        final cols = q.data['cols'] as int;
        return _grid(cols, [
          for (final c in cells)
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Icon(_shapes[c['s']] ?? Icons.circle_outlined, color: _hex(c['c'] as String), size: 26),
            ),
        ]);
      case 'odd':
        final chars = (q.data['chars'] as List).cast<String>();
        final cols = q.data['cols'] as int;
        final ans = _verdict?.answer;
        return _grid(cols, [
          for (var i = 0; i < chars.length; i++)
            InkWell(
              onTap: _answered ? null : () => _submit('$i'),
              borderRadius: BorderRadius.circular(3),
              child: Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(3),
                  color: ans == '$i'
                      ? HuntColors.forest.withValues(alpha: 0.35)
                      : _chosen == '$i'
                          ? HuntColors.danger.withValues(alpha: 0.35)
                          : Colors.transparent,
                ),
                child: Text(chars[i],
                    style: HuntFonts.code(fontSize: 26, color: HuntColors.parchment)),
              ),
            ),
        ]);
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _grid(int cols, List<Widget> kids) => Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: HuntColors.panelHi,
          borderRadius: BorderRadius.circular(3),
          border: Border.all(color: HuntColors.line),
        ),
        child: GridView.count(
          crossAxisCount: cols,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 4,
          crossAxisSpacing: 4,
          children: kids,
        ),
      );

  Widget _options(RapidQuestion q) {
    final palette = (q.data['palette'] as Map?)?.cast<String, dynamic>();
    final ans = _verdict?.answer;
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth >= 520 ? (box.maxWidth - 30) / 4 : (box.maxWidth - 10) / 2;
      return Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.center, children: [
        for (var i = 0; i < q.options.length; i++)
          SizedBox(
            width: w,
            height: 58,
            child: OutlinedButton(
              onPressed: _answered ? null : () => _submit(q.options[i]),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                foregroundColor: HuntColors.parchment,
                disabledForegroundColor: HuntColors.parchment,
                backgroundColor: ans != null && q.options[i].toUpperCase() == ans.toUpperCase()
                    ? HuntColors.forest.withValues(alpha: 0.3)
                    : _chosen == q.options[i]
                        ? HuntColors.danger.withValues(alpha: 0.3)
                        : HuntColors.panelHi,
                side: BorderSide(
                    color: palette != null && palette[q.options[i]] != null
                        ? _hex(palette[q.options[i]] as String)
                        : HuntColors.line,
                    width: palette != null ? 2 : 1),
              ),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Text('${i + 1}  ', style: const TextStyle(color: HuntColors.muted, fontSize: 14)),
                if (palette != null && palette[q.options[i]] != null) ...[
                  Container(
                      width: 14,
                      height: 14,
                      decoration:
                          BoxDecoration(color: _hex(palette[q.options[i]] as String), shape: BoxShape.circle)),
                  const SizedBox(width: 8),
                ],
                Flexible(
                  child: Text(q.options[i],
                      overflow: TextOverflow.ellipsis,
                      style: HuntFonts.code(fontSize: 18, letterSpacing: 0.5)),
                ),
              ]),
            ),
          ),
      ]);
    });
  }

  // ------------------------------------------------------------- result
  Widget _result(RapidState s) {
    const names = {
      'caesar': 'Caesar', 'atbash': 'Atbash', 'stroop': 'Colour trap', 'memory': 'Memory',
      'count': 'Count', 'odd': 'Spot it', 'math': 'Maths', 'series': 'Sequence',
    };
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(26),
      decoration: _card(gold: true),
      child: Column(children: [
        const Icon(Icons.emoji_events_rounded, color: HuntColors.gold, size: 52),
        const SizedBox(height: 10),
        Text('Round 5 complete',
            style: HuntFonts.display(fontSize: 26, fontWeight: FontWeight.w800, color: HuntColors.parchment)),
        const SizedBox(height: 6),
        Text('${s.score} of ${s.maxScore} points  ·  ${s.correct} of ${s.total} right',
            style: const TextStyle(color: HuntColors.parchment, fontSize: 17, fontWeight: FontWeight.w700)),
        const SizedBox(height: 18),
        Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
          for (final h in s.history)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: (h.correct ? HuntColors.forest : HuntColors.danger).withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(3),
                border: Border.all(color: (h.correct ? HuntColors.forest : HuntColors.danger).withValues(alpha: 0.6)),
              ),
              child: Text(
                  '${h.idx + 1}. ${names[h.type] ?? h.type}  ${h.correct ? '+${h.points}' : '×'}',
                  style: TextStyle(
                      color: h.correct ? HuntColors.forest : HuntColors.danger, fontSize: 14, fontWeight: FontWeight.w700)),
            ),
        ]),
        const SizedBox(height: 14),
        const Text('Your score is on the leaderboard.',
            textAlign: TextAlign.center, style: TextStyle(color: HuntColors.parchment, height: 1.4)),
      ]),
    );
  }
}
