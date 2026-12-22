import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'api.dart';
import 'theme.dart';
import 'widgets.dart';

/// Round 2 - Hidden Clue Images. Three plates: spot the differences, find a
/// message hidden in the noise, count the triangles. Every team gets its own set.
class SpotScreen extends StatefulWidget {
  const SpotScreen({super.key, required this.api});
  final HuntApi api;

  @override
  State<SpotScreen> createState() => _SpotScreenState();
}

class _SpotScreenState extends State<SpotScreen> {
  SpotState? _s;
  DateTime _fetchedAt = DateTime.now();
  String? _loadError;
  String? _message;
  bool _messageGood = false;
  String? _answerError;
  bool _busy = false;
  bool _tapBusy = false;
  int _shownPlate = 0;

  final _answer = TextEditingController();
  double _contrast = 1;
  double _level = 0;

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
      _apply(await widget.api.spotState());
      if (mounted) setState(() => _loadError = null);
    } catch (e) {
      if (mounted) setState(() => _loadError = e.toString());
    }
  }

  void _apply(SpotState s) {
    if (!mounted) return;
    setState(() {
      _s = s;
      _fetchedAt = DateTime.now();
      if (s.plate != _shownPlate) {
        _shownPlate = s.plate;
        _answer.clear();
        _answerError = null;
        _contrast = 1;
        _level = 0;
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
        _apply(await widget.api.spotStart());
      });

  Future<void> _hint() => _run(() async {
        _apply(await widget.api.spotHint());
      });

  Future<void> _tap(double x, double y) async {
    if (_tapBusy || _lockLeft > 0) return;
    _tapBusy = true;
    try {
      final r = await widget.api.spotTap(x, y);
      _flash(r.message, good: r.result == 'hit');
      _apply(r.state);
    } on ApiException catch (e) {
      _flash(e.message, good: false);
      _load();
    } catch (_) {
      _flash('Cannot reach the hunt server. Try again.', good: false);
    } finally {
      _tapBusy = false;
    }
  }

  Future<void> _submit() async {
    final text = _answer.text.trim();
    if (text.isEmpty && !(_s?.isAdmin ?? false)) {
      setState(() => _answerError = 'Enter an answer first');
      return;
    }
    await _run(() async {
      final r = await widget.api.spotAnswer(text.isEmpty ? 'skip' : text);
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
                            AdminSkipBar(round: 2, onSkip: _busy ? null : () { _answer.clear(); _submit(); }),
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

  Widget _header(SpotState? s) => RoundTopBar(
        round: 2,
        title: 'Hidden Clue Images',
        icon: Icons.image_search_rounded,
        trailing: [
          if (s != null && s.started) _pill(Icons.timer_outlined, _mmss(_elapsed), HuntColors.parchment),
          if (s != null && s.started) const SizedBox(width: 8),
          if (s != null && s.started) _pill(Icons.stars_rounded, '${s.score} pts', HuntColors.gold),
        ],
      );

  Widget _pill(IconData icon, String text, Color c) =>
      HuntPill(icon: icon, text: text, color: c);

  List<Widget> _body(SpotState? s) {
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
  Widget _adminBar(SpotState s) => Container(
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.all(14),
        decoration: _card(gold: true),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              s.setNo == null
                  ? 'Admin test mode: pick any image set (restarts Round 2)'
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
                          _shownPlate = 0;
                          _apply(await widget.api.spotAdminSet(n));
                        }),
              ),
          ]),
        ]),
      );

  // -------------------------------------------------------------- intro
  Widget _intro(SpotState s) {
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
          Text('Hidden Clue Images',
              style: HuntFonts.display(fontSize: 28, fontWeight: FontWeight.w800, color: HuntColors.parchment)),
          const SizedBox(height: 6),
          const Text('Three plates. Each hides something in plain sight. Look closer than you think you need to.',
              style: TextStyle(color: HuntColors.muted, fontSize: 15)),
          const SizedBox(height: 20),
          rule(Icons.compare_rounded,
              'Plate 1: two desk photos hide 8 differences. Tap them in the lower photo. Some hide a letter, some are decoys.'),
          rule(Icons.visibility_outlined,
              'Plate 2: a message is buried in the picture. Something you already hold unlocks it.'),
          rule(Icons.change_history_rounded, 'Plate 3: a crowded field. Count carefully, and only what matters.'),
          rule(Icons.group_off_rounded, 'Your team has its own images. No other team sees your plates.'),
          rule(Icons.zoom_in_rounded, 'Pinch or scroll to zoom into any picture. Zoom is your friend.'),
          rule(Icons.stars_rounded,
              'Up to ${s.maxScore - 100} points over the 3 plates. Hints cost 10 then 20. Each wrong answer costs 2, each wrong tap costs 1.'),
          rule(Icons.bolt_rounded, 'Finish in 18 minutes for +100 bonus. It fades to 0 at 45 minutes.'),
          rule(Icons.timer_off_outlined, '5 wrong answers, or 10 empty taps, in a row lock you out for 20 seconds.'),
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
                            ? 'Round 2 has closed.'
                            : 'Round 2 is still sealed. It opens once your earlier trials are done and the organisers have started the hunt.',
                        style: const TextStyle(color: HuntColors.parchment, height: 1.4))),
              ]),
            )
          else
            GoldButton(label: 'Start round 2', icon: Icons.play_arrow_rounded, loading: _busy, onTap: _start),
          if (_message != null && !_messageGood)
            Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(_message!, style: const TextStyle(color: HuntColors.danger))),
        ],
      ),
    );
  }

  // ------------------------------------------------------------ playing
  List<Widget> _playing(SpotState s) {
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
              child: Text('Locked for $_lockLeft more seconds. Slow down and look closer.',
                  style: const TextStyle(color: HuntColors.parchment, fontSize: 15.5)),
            ),
          ]),
        ),
      if (s.plate == 1) ..._plate1(s),
      if (s.plate == 2) ..._plate2(s),
      if (s.plate == 3) ..._plate3(s),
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

  Widget _stepper(SpotState s) {
    const names = ['Spot', 'Reveal', 'Count'];
    return Row(children: [
      for (final p in s.plates)
        Expanded(
          child: Container(
            margin: EdgeInsets.only(right: p.k == 3 ? 0 : 8),
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              color: p.status == 'current'
                  ? HuntColors.gold.withValues(alpha: 0.14)
                  : p.status == 'solved'
                      ? HuntColors.forest.withValues(alpha: 0.12)
                      : HuntColors.panel,
              borderRadius: BorderRadius.circular(3),
              border: Border.all(
                  color: p.status == 'current'
                      ? HuntColors.gold
                      : p.status == 'solved'
                          ? HuntColors.forest.withValues(alpha: 0.6)
                          : HuntColors.line),
            ),
            child: Column(children: [
              Icon(
                  p.status == 'solved'
                      ? Icons.check_circle_rounded
                      : p.status == 'locked'
                          ? Icons.lock_outline_rounded
                          : Icons.radio_button_checked_rounded,
                  size: 18,
                  color: p.status == 'solved'
                      ? HuntColors.forest
                      : p.status == 'current'
                          ? HuntColors.gold
                          : HuntColors.muted),
              const SizedBox(height: 4),
              Text('Plate ${p.k}',
                  textAlign: TextAlign.center,
                  style: HuntFonts.display(
                      fontSize: 14, color: p.status == 'locked' ? HuntColors.muted : HuntColors.parchment)),
              Text(p.status == 'solved' ? '${names[p.k - 1]}  ·  ${p.points} pts' : names[p.k - 1],
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 14, color: p.status == 'solved' ? HuntColors.forest : HuntColors.muted)),
            ]),
          ),
        ),
    ]);
  }

  Widget _title(String t, String sub) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(t, style: HuntFonts.display(fontSize: 21, fontWeight: FontWeight.w800, color: HuntColors.parchment)),
        const SizedBox(height: 4),
        Text(sub, style: const TextStyle(color: HuntColors.muted, fontSize: 15.5, height: 1.35)),
      ]);

  // Plate 1 -----------------------------------------------------------
  List<Widget> _plate1(SpotState s) {
    return [
      Container(
        padding: const EdgeInsets.all(18),
        decoration: _card(),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _title('Plate 1  ·  Spot the differences',
              'Tap each difference in the lower photo. Six hide a letter; two are decoys. Read the letters from left to right.'),
          const SizedBox(height: 14),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            for (final l in s.slots)
              Container(
                width: 38,
                height: 46,
                margin: const EdgeInsets.symmetric(horizontal: 3),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: l == null ? HuntColors.panelHi : HuntColors.gold.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(3),
                  border: Border.all(color: l == null ? HuntColors.line : HuntColors.gold),
                ),
                child: Text(l ?? '·',
                    style: HuntFonts.display(
                        fontSize: 22, fontWeight: FontWeight.w800, color: l == null ? HuntColors.muted : HuntColors.parchment)),
              ),
          ]),
          const SizedBox(height: 8),
          Center(
              child: Text('${s.found.length} of ${s.totalDiffs} differences found',
                  style: const TextStyle(color: HuntColors.muted, fontSize: 14))),
          const SizedBox(height: 14),
          const Text('Photo A: the original', style: TextStyle(color: HuntColors.muted, fontSize: 14)),
          const SizedBox(height: 6),
          _PlateImage(url: widget.api.spotImageUrl('p1a'), aspect: 640 / 1000, found: s.found, onTap: null),
          const SizedBox(height: 12),
          const Text('Photo B: tap the differences here', style: TextStyle(color: HuntColors.seal, fontSize: 14, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          _PlateImage(url: widget.api.spotImageUrl('p1b'), aspect: 640 / 1000, found: s.found, onTap: _tap),
          const SizedBox(height: 18),
          _answerRow('The word spelled by the letters', 'WORD'),
        ]),
      ),
    ];
  }

  // Plate 2 -----------------------------------------------------------
  List<Widget> _plate2(SpotState s) {
    return [
      Container(
        padding: const EdgeInsets.all(18),
        decoration: _card(),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _title('Plate 2  ·  The buried message',
              'Something is written in this picture, but you cannot see it yet. Use the lens. What it says is not the answer: it is a message in code, and you already hold what opens it.'),
          const SizedBox(height: 14),
          _PlateImage(
              url: widget.api.spotImageUrl('p2'), aspect: 560 / 1000, found: const [], onTap: null,
              contrast: _contrast, level: _level),
          const SizedBox(height: 10),
          _lensRow(Icons.contrast_rounded, 'Contrast', _contrast, 1, 16, (v) => setState(() => _contrast = v)),
          _lensRow(Icons.brightness_6_rounded, 'Level', _level, -14, 14, (v) => setState(() => _level = v)),
          const SizedBox(height: 14),
          _answerRow('The decoded word', 'ANSWER'),
        ]),
      ),
    ];
  }

  Widget _lensRow(IconData icon, String label, double v, double lo, double hi, ValueChanged<double> on) {
    return Row(children: [
      Icon(icon, size: 18, color: HuntColors.gold),
      const SizedBox(width: 8),
      SizedBox(width: 74, child: Text(label, style: const TextStyle(color: HuntColors.parchment, fontSize: 14))),
      Expanded(child: Slider(
          value: v,
          min: lo,
          max: hi,
          activeColor: HuntColors.seal,
          inactiveColor: HuntColors.line,
          onChanged: on)),
    ]);
  }

  // Plate 3 -----------------------------------------------------------
  List<Widget> _plate3(SpotState s) {
    return [
      Container(
        padding: const EdgeInsets.all(18),
        decoration: _card(),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _title('Plate 3  ·  The vault code',
              'For each coloured disc in the top strip, count the triangles of that colour. Not the circles. Not the squares. Write the four counts in the strip order, 1 to 4.'),
          const SizedBox(height: 14),
          _PlateImage(url: widget.api.spotImageUrl('p3'), aspect: 700 / 1000, found: const [], onTap: null),
          const SizedBox(height: 14),
          _answerRow('Four digits, in strip order', 'CODE', digits: true),
        ]),
      ),
    ];
  }

  Widget _answerRow(String label, String hint, {bool digits = false}) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: const TextStyle(color: HuntColors.parchment, fontWeight: FontWeight.w600, fontSize: 15.5)),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(
          child: TextField(
            controller: _answer,
            textCapitalization: TextCapitalization.characters,
            keyboardType: digits ? TextInputType.number : TextInputType.text,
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

  Widget _hints(SpotState s) {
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

  Widget _solvedList(SpotState s) {
    const names = {'1': 'Plate 1 word', '2': 'Plate 2 answer', '3': 'Plate 3 code'};
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: _card(),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Eyebrow('Your solved plates'),
        const SizedBox(height: 10),
        for (final e in s.answers.entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(children: [
              const Icon(Icons.check_circle_rounded, color: HuntColors.forest, size: 18),
              const SizedBox(width: 10),
              Text('${names[e.key]}:  ', style: const TextStyle(color: HuntColors.muted)),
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
  Widget _result(SpotState s) {
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(26),
      decoration: _card(gold: true),
      child: Column(children: [
        const Icon(Icons.emoji_events_rounded, color: HuntColors.gold, size: 52),
        const SizedBox(height: 10),
        Text('Round 2 complete',
            style: HuntFonts.display(fontSize: 26, fontWeight: FontWeight.w800, color: HuntColors.parchment)),
        const SizedBox(height: 6),
        Text('${s.score} of ${s.maxScore} points  ·  ${_mmss(s.elapsedSeconds)}',
            style: const TextStyle(color: HuntColors.parchment, fontSize: 17, fontWeight: FontWeight.w700)),
        const SizedBox(height: 18),
        for (final p in s.plates)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Text('Plate ${p.k}:  ${p.points} pts', style: const TextStyle(color: HuntColors.muted)),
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

/// A zoomable picture from the server. Tapping reports where, as 0..1 fractions.
/// With `contrast` set it becomes the lens for the buried message of plate 2.
class _PlateImage extends StatelessWidget {
  const _PlateImage({
    required this.url,
    required this.aspect,
    required this.found,
    required this.onTap,
    this.contrast,
    this.level = 0,
  });
  final String url;
  final double aspect; // height / width
  final List<SpotFound> found;
  final void Function(double x, double y)? onTap;
  final double? contrast;
  final double level;

  static const _mat = Color(0xFF241A10); // dark mount, keeps faint clues visible
  static const double _pivot = 84; // grey level of the plate-2 background

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth;
      final h = w * aspect;
      Widget img = Image.network(
        url,
        width: w,
        height: h,
        fit: BoxFit.fill,
        filterQuality: FilterQuality.medium,
        gaplessPlayback: true,
        loadingBuilder: (ctx, child, p) => p == null
            ? child
            : SizedBox(
                width: w,
                height: h,
                child: const Center(child: CircularProgressIndicator(color: HuntColors.cream))),
        errorBuilder: (ctx, e, st) => SizedBox(
            width: w,
            height: h,
            child: const Center(
                child: Text('The picture could not load. Go back and open the round again.',
                    textAlign: TextAlign.center, style: TextStyle(color: HuntColors.cream, fontSize: 16)))),
      );
      final k = contrast;
      if (k != null && (k > 1.01 || level != 0)) {
        final b = 127.5 - (_pivot + level) * k;
        img = ColorFiltered(
          colorFilter: ColorFilter.matrix(<double>[
            k, 0, 0, 0, b, //
            0, k, 0, 0, b, //
            0, 0, k, 0, b, //
            0, 0, 0, 1, 0,
          ]),
          child: img,
        );
      }
      return ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: Container(
          width: w,
          height: h,
          color: _mat,
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(3),
            border: Border.all(color: HuntColors.muted, width: 1.4),
          ),
          child: InteractiveViewer(
            minScale: 1,
            maxScale: 6,
            child: SizedBox(
              width: w,
              height: h,
              child: Stack(children: [
                img,
                if (found.isNotEmpty)
                  Positioned.fill(child: CustomPaint(painter: _RingPainter(found))),
                if (onTap != null)
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapUp: (d) => onTap!(
                        (d.localPosition.dx / w).clamp(0.0, 1.0),
                        (d.localPosition.dy / h).clamp(0.0, 1.0),
                      ),
                    ),
                  ),
              ]),
            ),
          ),
        ),
      );
    });
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.found);

  // Drawn over a photo, so bright marks with a dark edge rather than plain ink.
  static const _edge = Color(0xFF241A10);
  static const _bright = Color(0xFFFFC94D);

  final List<SpotFound> found;

  @override
  void paint(Canvas canvas, Size size) {
    for (final f in found) {
      final c = Offset(f.cx * size.width, f.cy * size.height);
      final r = f.r / 1000 * size.width + 5;
      final col = f.letter != null ? _bright : HuntColors.cream;
      canvas.drawCircle(
          c,
          r,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 6
            ..color = _edge.withValues(alpha: 0.75));
      canvas.drawCircle(
          c,
          r,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3
            ..color = col);
      final tp = TextPainter(
        text: TextSpan(
            text: f.letter ?? '×',
            style: HuntFonts.display(color: col, fontSize: 21, shadows: const [
              Shadow(color: _edge, blurRadius: 3),
              Shadow(color: _edge, blurRadius: 6),
            ])),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(c.dx - tp.width / 2, c.dy - r - tp.height - 1));
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.found.length != found.length;
}
