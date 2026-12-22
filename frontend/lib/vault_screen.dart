import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'api.dart';
import 'theme.dart';
import 'widgets.dart';

/// Round 3 - Code Breaker. A five-rung cipher ladder, then a four-lock vault.
/// Every team gets its own set of words, riddles and symbols.
class VaultScreen extends StatefulWidget {
  const VaultScreen({super.key, required this.api});
  final HuntApi api;

  @override
  State<VaultScreen> createState() => _VaultScreenState();
}

class _VaultScreenState extends State<VaultScreen> {
  static const _alpha = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';

  VaultState? _s;
  DateTime _fetchedAt = DateTime.now();
  String? _loadError;
  String? _message;
  bool _messageGood = false;
  String? _answerError;
  bool _busy = false;
  bool _skipNext = false; // admin test skip
  int _shownStep = 0;

  final _answer = TextEditingController();
  List<int> _wheel = []; // digits or letters, depending on the lock
  final List<int> _picked = []; // symbol indices, in tap order

  Timer? _tick;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _load();
    _tick = Timer.periodic(const Duration(milliseconds: 500), (_) {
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
    _answer.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------- data
  Future<void> _load() async {
    try {
      _apply(await widget.api.vaultState());
      if (mounted) setState(() => _loadError = null);
    } catch (e) {
      if (mounted) setState(() => _loadError = e.toString());
    }
  }

  void _apply(VaultState s) {
    if (!mounted) return;
    setState(() {
      _s = s;
      _fetchedAt = DateTime.now();
      if (s.step != _shownStep) {
        _shownStep = s.step;
        _answer.clear();
        _answerError = null;
        _picked.clear();
        _wheel = List.filled(s.puzzle?.length ?? 0, 0);
      }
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
        _apply(await widget.api.vaultStart());
      });

  Future<void> _hint() => _run(() async {
        _apply(await widget.api.vaultHint());
      });

  Future<void> _submit() async {
    final p = _s?.puzzle;
    if (p == null) return;
    final String text;
    if ((_s?.isAdmin ?? false) && _skipNext) {
      // TESTING: admin skip sends a placeholder; the server accepts it.
      _skipNext = false;
      text = 'skip';
    } else switch (p.kind) {
      case 'digits':
        text = _wheel.join();
      case 'word':
        text = _wheel.map((i) => _alpha[i]).join();
      case 'symbols':
        if (_picked.length != p.pick && !(_s?.isAdmin ?? false)) {
          setState(() => _answerError = 'Tap exactly ${p.pick} symbols first');
          return;
        }
        text = _picked.join(',');
      default:
        text = _answer.text.trim().isEmpty && (_s?.isAdmin ?? false) ? 'skip' : _answer.text.trim();
        if (text.isEmpty) {
          setState(() => _answerError = 'Enter an answer first');
          return;
        }
    }
    await _run(() async {
      final r = await widget.api.vaultAnswer(text);
      _message = r.ok ? '${r.message}  +${r.points} pts' : r.message;
      _messageGood = r.ok;
      _apply(r.state);
    });
  }

  // ------------------------------------------------------------ helpers
  int get _elapsed {
    final s = _s;
    if (s == null) return 0;
    if (s.finished || !s.started) return s.elapsedSeconds;
    return s.elapsedSeconds + DateTime.now().difference(_fetchedAt).inSeconds;
  }

  int get _lockLeft {
    final s = _s;
    if (s == null) return 0;
    return math.max(0, s.lockSeconds - DateTime.now().difference(_fetchedAt).inSeconds);
  }

  static String _mmss(num secs) {
    final s = secs.isNaN || secs < 0 ? 0 : secs.floor();
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  BoxDecoration _card({bool gold = false}) => HuntStyle.card(gold: gold);

  // -------------------------------------------------------------- build
  @override
  Widget build(BuildContext context) {
    final s = _s;
    return Scaffold(
      body: Stack(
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
                            AdminSkipBar(round: 3, onSkip: _busy ? null : () { _skipNext = true; _submit(); }),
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
    );
  }

  Widget _header(VaultState? s) => RoundTopBar(
        round: 3,
        title: 'Code Breaker',
        icon: Icons.vpn_key_rounded,
        trailing: [
          if (s != null && s.started) _pill(Icons.timer_outlined, _mmss(_elapsed), HuntColors.parchment),
          if (s != null && s.started) const SizedBox(width: 8),
          if (s != null && s.started) _pill(Icons.stars_rounded, '${s.score} pts', HuntColors.gold),
        ],
      );

  Widget _pill(IconData icon, String text, Color c) =>
      HuntPill(icon: icon, text: text, color: c);

  List<Widget> _body(VaultState? s) {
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
  Widget _adminBar(VaultState s) => Container(
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.all(14),
        decoration: _card(gold: true),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              s.setNo == null
                  ? 'Admin test mode: pick any set (restarts Round 3)'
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
                    : (_) => _run(() async {
                          _message = null;
                          _shownStep = 0;
                          _apply(await widget.api.vaultAdminSet(n));
                        }),
              ),
          ]),
        ]),
      );

  // -------------------------------------------------------------- intro
  Widget _intro(VaultState s) {
    final live = s.roundStatus == 'live';
    final closed = s.roundStatus == 'closed';
    Widget rule(IconData i, String t) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(i, size: 20, color: HuntColors.seal),
            const SizedBox(width: 12),
            Expanded(
                child: Text(t, style: const TextStyle(color: HuntColors.parchment, fontSize: 16, height: 1.35))),
          ]),
        );
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(24),
      decoration: _card(gold: true),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Code Breaker',
              style: HuntFonts.display(fontSize: 28, fontWeight: FontWeight.w800, color: HuntColors.parchment)),
          const SizedBox(height: 6),
          const Text('Climb a ladder of ciphers, then crack the vault it leads to.',
              style: TextStyle(color: HuntColors.muted, fontSize: 15)),
          const SizedBox(height: 20),
          rule(Icons.stairs_rounded,
              'The ladder: 5 encrypted words, each a different cipher. Some answers are keys for the next rung.'),
          rule(Icons.lock_outline_rounded,
              'The vault: 4 locks. A number dial, word wheels, a symbol order, then a master code. Your ladder answers are the clues.'),
          rule(Icons.edit_note_rounded, 'Keep a pen and paper close. You will want to write things down.'),
          rule(Icons.group_off_rounded, 'Your team has its own words and riddles. No other team has the same ones.'),
          rule(Icons.stars_rounded,
              'Up to ${s.maxScore - 100} points over 9 steps. Hints cost points, and each wrong answer costs 2.'),
          rule(Icons.bolt_rounded, 'Finish in 20 minutes for +100 bonus. It fades to 0 at 50 minutes.'),
          rule(Icons.timer_off_outlined, '5 wrong answers in a row lock you out for 20 seconds.'),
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
                            ? 'Round 3 has closed.'
                            : 'Round 3 is still sealed. It opens once your earlier trials are done and the organisers have started the hunt.',
                        style: const TextStyle(color: HuntColors.parchment, height: 1.4))),
              ]),
            )
          else
            GoldButton(label: 'Start round 3', icon: Icons.play_arrow_rounded, loading: _busy, onTap: _start),
          if (_message != null && !_messageGood)
            Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(_message!, style: const TextStyle(color: HuntColors.danger))),
        ],
      ),
    );
  }

  // ------------------------------------------------------------ playing
  List<Widget> _playing(VaultState s) {
    final p = s.puzzle;
    return [
      const SizedBox(height: 8),
      _stepper(s),
      const SizedBox(height: 12),
      if (_lockLeft > 0)
        Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: HuntColors.danger.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(3),
            border: Border.all(color: HuntColors.danger.withValues(alpha: 0.5)),
          ),
          child: Row(children: [
            const Icon(Icons.timer_off_outlined, color: HuntColors.danger, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text('Locked for $_lockLeft more seconds. Think it through.',
                  style: const TextStyle(color: HuntColors.parchment, fontSize: 15.5)),
            ),
          ]),
        ),
      if (p != null) _puzzle(p),
      if (_message != null)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Row(children: [
            Icon(_messageGood ? Icons.check_circle_rounded : Icons.info_outline_rounded,
                size: 18, color: _messageGood ? HuntColors.forest : HuntColors.danger),
            const SizedBox(width: 8),
            Expanded(
                child: Text(_message!,
                    style: TextStyle(
                        color: _messageGood ? HuntColors.forest : HuntColors.danger, fontSize: 15.5, fontWeight: FontWeight.w600))),
          ]),
        ),
      const SizedBox(height: 14),
      _hints(s),
      if (s.answers.isNotEmpty) ...[const SizedBox(height: 14), _solvedList(s)],
    ];
  }

  Widget _stepper(VaultState s) {
    Color col(VaultStep p) => p.status == 'solved'
        ? HuntColors.forest
        : p.status == 'current'
            ? HuntColors.gold
            : HuntColors.line;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: _card(),
      child: Column(children: [
        Row(children: [
          for (final p in s.steps)
            Expanded(
              child: Container(
                height: 8,
                margin: EdgeInsets.only(right: p.k == s.steps.length ? 0 : (p.k == 5 ? 10 : 4)),
                decoration: BoxDecoration(color: col(p), borderRadius: BorderRadius.circular(4)),
              ),
            ),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
              flex: 5,
              child: Text('Ladder: ${s.steps.where((e) => e.k <= 5 && e.status == 'solved').length} of 5',
                  style: const TextStyle(color: HuntColors.muted, fontSize: 14.5, fontWeight: FontWeight.w700))),
          Expanded(
              flex: 4,
              child: Text('Vault: ${s.steps.where((e) => e.k > 5 && e.status == 'solved').length} of 4',
                  textAlign: TextAlign.right,
                  style: const TextStyle(color: HuntColors.muted, fontSize: 14.5, fontWeight: FontWeight.w700))),
        ]),
      ]),
    );
  }

  Widget _puzzle(VaultPuzzle p) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: _card(),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(p.title, style: HuntFonts.display(fontSize: 21, fontWeight: FontWeight.w800, color: HuntColors.parchment)),
        const SizedBox(height: 6),
        Text(p.text, style: const TextStyle(color: HuntColors.parchment, fontSize: 16.5, height: 1.4)),
        const SizedBox(height: 16),
        if (p.kind == 'cipher')
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 12),
            decoration: BoxDecoration(
              color: HuntColors.panelHi,
              borderRadius: BorderRadius.circular(3),
              border: Border.all(color: HuntColors.gold.withValues(alpha: 0.4)),
            ),
            child: SelectableText(p.cipher,
                textAlign: TextAlign.center,
                style: HuntFonts.code(fontSize: 30, letterSpacing: 5, color: HuntColors.parchment)),
          ),
        if (p.kind == 'digits' || p.kind == 'word') _wheels(p),
        if (p.kind == 'symbols') _symbols(p),
        const SizedBox(height: 16),
        if (p.kind == 'cipher' || p.kind == 'master')
          _textRow(p.kind == 'master' ? 'Master code' : 'Your answer', p.kind == 'master' ? 'e.g. ABC12' : 'Type the plain word')
        else
          Row(children: [
            if (p.kind == 'symbols')
              OutlinedButton(
                onPressed: _picked.isEmpty ? null : () => setState(() => _picked.clear()),
                child: const Text('Clear'),
              ),
            if (p.kind == 'symbols') const SizedBox(width: 10),
            Expanded(
              child: GoldButton(
                  label: p.kind == 'symbols' ? 'Try the lock' : 'Turn the lock',
                  icon: Icons.lock_open_rounded,
                  height: 52,
                  loading: _busy,
                  onTap: _submit),
            ),
          ]),
        if (_answerError != null && (p.kind == 'symbols'))
          Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_answerError!, style: const TextStyle(color: HuntColors.danger, fontSize: 14))),
      ]),
    );
  }

  Widget _textRow(String label, String hint) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: const TextStyle(color: HuntColors.parchment, fontWeight: FontWeight.w600, fontSize: 15.5)),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(
          child: TextField(
            controller: _answer,
            textCapitalization: TextCapitalization.characters,
            onChanged: (_) => setState(() => _answerError = null),
            onSubmitted: (_) => _submit(),
            style: HuntFonts.code(color: HuntColors.parchment, fontSize: 20, letterSpacing: 2),
            decoration: InputDecoration(
              hintText: hint,
              errorText: _answerError,
              filled: true,
              fillColor: HuntColors.panelHi,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(3)),
            ),
          ),
        ),
        const SizedBox(width: 10),
        SizedBox(
          width: 140,
          child: GoldButton(label: 'Submit', icon: Icons.check_rounded, height: 52, loading: _busy, onTap: _submit),
        ),
      ]),
    ]);
  }

  Widget _wheels(VaultPuzzle p) {
    if (_wheel.length != p.length) _wheel = List.filled(p.length, 0);
    final isDigit = p.kind == 'digits';
    final mod = isDigit ? 10 : 26;
    Widget arrow(IconData i, VoidCallback on) => InkWell(
          onTap: on,
          child: SizedBox(width: 42, height: 34, child: Icon(i, color: HuntColors.seal)),
        );
    return Wrap(spacing: 8, runSpacing: 8, children: [
      for (var i = 0; i < _wheel.length; i++)
        Container(
          decoration: BoxDecoration(
            color: HuntColors.panelHi,
            borderRadius: BorderRadius.circular(3),
            border: Border.all(color: HuntColors.line),
          ),
          child: Column(children: [
            arrow(Icons.keyboard_arrow_up_rounded, () => setState(() => _wheel[i] = (_wheel[i] + 1) % mod)),
            Text(isDigit ? '${_wheel[i]}' : _alpha[_wheel[i]],
                style: HuntFonts.code(fontSize: 28, color: HuntColors.parchment)),
            arrow(Icons.keyboard_arrow_down_rounded, () => setState(() => _wheel[i] = (_wheel[i] + mod - 1) % mod)),
          ]),
        ),
    ]);
  }

  Widget _symbols(VaultPuzzle p) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 10, runSpacing: 10, children: [
        for (var i = 0; i < p.symbols.length; i++)
          InkWell(
            borderRadius: BorderRadius.circular(3),
            onTap: _picked.contains(i) || _picked.length >= p.pick
                ? null
                : () => setState(() {
                      _picked.add(i);
                      _answerError = null;
                    }),
            child: Opacity(
              opacity: _picked.contains(i) ? 0.35 : 1,
              child: Container(
                width: 62,
                height: 62,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: HuntColors.panelHi,
                  borderRadius: BorderRadius.circular(3),
                  border: Border.all(color: HuntColors.line),
                ),
                child: Text(p.symbols[i], style: const TextStyle(fontSize: 30)),
              ),
            ),
          ),
      ]),
      const SizedBox(height: 14),
      const Text('Your order:', style: TextStyle(color: HuntColors.muted, fontSize: 15)),
      const SizedBox(height: 6),
      Row(children: [
        for (var n = 0; n < p.pick; n++)
          Container(
            width: 44,
            height: 44,
            margin: const EdgeInsets.only(right: 8),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(3),
              border: Border.all(color: n < _picked.length ? HuntColors.gold : HuntColors.line),
            ),
            child: Text(n < _picked.length ? p.symbols[_picked[n]] : '${n + 1}',
                style: TextStyle(fontSize: n < _picked.length ? 22 : 15, color: HuntColors.muted)),
          ),
      ]),
    ]);
  }

  Widget _hints(VaultState s) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: _card(),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.lightbulb_outline_rounded, color: HuntColors.gold, size: 20),
          const SizedBox(width: 10),
          const Expanded(
            child: Text('Stuck?',
                style: TextStyle(color: HuntColors.parchment, fontWeight: FontWeight.w700, fontSize: 15)),
          ),
          if (s.hintsLeft > 0)
            OutlinedButton(
              onPressed: _busy ? null : _hint,
              style: OutlinedButton.styleFrom(
                foregroundColor: HuntColors.gold,
                side: const BorderSide(color: HuntColors.gold),
              ),
              child: Text('Get hint (−${s.nextHintCost} pts)'),
            )
          else
            const Text('No hints left', style: TextStyle(color: HuntColors.muted, fontSize: 14)),
        ]),
        for (var i = 0; i < s.hints.length; i++)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Hint ${i + 1}  ',
                  style: const TextStyle(color: HuntColors.seal, fontWeight: FontWeight.w700, fontSize: 15)),
              Expanded(
                  child: Text(s.hints[i],
                      style: const TextStyle(color: HuntColors.parchment, fontSize: 15.5, height: 1.35))),
            ]),
          ),
      ]),
    );
  }

  static const _names = {
    '1': 'Rung 1',
    '2': 'Rung 2',
    '3': 'Rung 3',
    '4': 'Rung 4',
    '5': 'Rung 5',
    '6': 'Lock 1',
    '7': 'Lock 2',
    '8': 'Lock 3',
    '9': 'Lock 4',
  };

  Widget _solvedList(VaultState s) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: _card(),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Eyebrow('Your notebook'),
        const SizedBox(height: 10),
        for (final e in s.answers.entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(children: [
              const Icon(Icons.check_circle_rounded, color: HuntColors.forest, size: 18),
              const SizedBox(width: 10),
              Text('${_names[e.key]}:  ', style: const TextStyle(color: HuntColors.muted)),
              Flexible(
                child: Text(e.value,
                    style: HuntFonts.code(color: HuntColors.parchment, fontSize: 17, letterSpacing: 1.5)),
              ),
            ]),
          ),
      ]),
    );
  }

  // ------------------------------------------------------------- result
  Widget _result(VaultState s) {
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(26),
      decoration: _card(gold: true),
      child: Column(children: [
        const Icon(Icons.emoji_events_rounded, color: HuntColors.gold, size: 52),
        const SizedBox(height: 10),
        Text('Round 3 complete',
            style: HuntFonts.display(fontSize: 26, fontWeight: FontWeight.w800, color: HuntColors.parchment)),
        const SizedBox(height: 6),
        Text('${s.score} of ${s.maxScore} points  ·  ${_mmss(s.elapsedSeconds)}',
            style: const TextStyle(color: HuntColors.parchment, fontSize: 17, fontWeight: FontWeight.w700)),
        const SizedBox(height: 18),
        for (final p in s.steps)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Text('${_names['${p.k}']}:  ${p.points} pts', style: const TextStyle(color: HuntColors.muted)),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Text('Speed bonus:  ${s.bonus} pts', style: const TextStyle(color: HuntColors.muted)),
        ),
        const SizedBox(height: 14),
        const Text('Your score is on the leaderboard. Go back to the map to reveal the next trial.',
            textAlign: TextAlign.center, style: TextStyle(color: HuntColors.parchment, height: 1.4)),
      ]),
    );
  }
}
