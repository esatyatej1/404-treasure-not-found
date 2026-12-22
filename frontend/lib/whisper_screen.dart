import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'api.dart';
import 'audio_player.dart';
import 'theme.dart';
import 'widgets.dart';

/// Round 1 - Whisper Chain. Five audio transmissions; each hides an answer.
/// Every team is served its own clue set by the backend.
class WhisperScreen extends StatefulWidget {
  const WhisperScreen({super.key, required this.api});
  final HuntApi api;

  @override
  State<WhisperScreen> createState() => _WhisperScreenState();
}

class _WhisperScreenState extends State<WhisperScreen> with SingleTickerProviderStateMixin {
  WhisperState? _s;
  DateTime _fetchedAt = DateTime.now();
  String? _loadError;
  String? _message;
  bool _messageGood = false;
  String? _answerError;
  bool _busy = false;

  final _answer = TextEditingController();
  final HuntAudio _audio = HuntAudio();
  int? _loadedClue;
  double _speed = 1;

  Timer? _tick;
  Timer? _poll;
  late final AnimationController _wave =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat();

  @override
  void initState() {
    super.initState();
    _load();
    _tick = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (mounted) setState(() {});
    });
    _poll = Timer.periodic(const Duration(seconds: 5), (_) {
      final s = _s;
      // While waiting for the organisers to open the round, keep checking.
      if (s != null && !s.started && s.roundStatus != 'live') _load();
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _poll?.cancel();
    _wave.dispose();
    _audio.dispose();
    _answer.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------- data
  Future<void> _load() async {
    try {
      _apply(await widget.api.whisperState());
      if (mounted) setState(() => _loadError = null);
    } catch (e) {
      if (mounted) setState(() => _loadError = e.toString());
    }
  }

  void _apply(WhisperState s) {
    if (!mounted) return;
    setState(() {
      _s = s;
      _fetchedAt = DateTime.now();
    });
    final cur = s.current;
    if (cur != null && cur != _loadedClue) {
      _loadedClue = cur;
      _audio.load(widget.api.whisperAudioUrl(cur));
      _audio.speed = _speed;
      _answer.clear();
    }
    if (cur == null) _audio.pause();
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
        _apply(await widget.api.whisperStart());
      });

  Future<void> _hint() => _run(() async {
        _apply(await widget.api.whisperHint());
      });

  Future<void> _submit() async {
    final text = _answer.text.trim();
    if (text.isEmpty && !(_s?.isAdmin ?? false)) {
      setState(() => _answerError = 'Enter an answer first');
      return;
    }
    await _run(() async {
      final r = await widget.api.whisperAnswer(text.isEmpty ? 'skip' : text);
      _message = r.correct ? '${r.message}  +${r.points} pts' : r.message;
      _messageGood = r.correct;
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
                      constraints: const BoxConstraints(maxWidth: 720),
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                        children: [
                          if (s != null && s.isAdmin) _adminBar(s),
                          if (s != null && s.isAdmin && s.started && !s.finished)
                            AdminSkipBar(round: 1, onSkip: _busy ? null : () { _answer.clear(); _submit(); }),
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

  Widget _header(WhisperState? s) => RoundTopBar(
        round: 1,
        title: 'Whisper Chain',
        icon: Icons.headphones_rounded,
        trailing: [
          if (s != null && s.started)
            _pill(Icons.timer_outlined, _mmss(_elapsed), HuntColors.parchment),
          if (s != null && s.started) const SizedBox(width: 8),
          if (s != null && s.started)
            _pill(Icons.stars_rounded, '${s.score} pts', HuntColors.gold),
        ],
      );

  Widget _pill(IconData icon, String text, Color c) =>
      HuntPill(icon: icon, text: text, color: c);

  List<Widget> _body(WhisperState? s) {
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
  Widget _adminBar(WhisperState s) => Container(
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.all(14),
        decoration: _card(gold: true),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              s.setNo == null
                  ? 'Admin test mode: pick any clue set (restarts Round 1)'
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
                          _loadedClue = null;
                          _apply(await widget.api.whisperAdminSet(n));
                        }),
              ),
          ]),
        ]),
      );

  // -------------------------------------------------------------- intro
  Widget _intro(WhisperState s) {
    final live = s.roundStatus == 'live';
    final closed = s.roundStatus == 'closed';
    Widget rule(IconData i, String t) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(i, size: 20, color: HuntColors.seal),
            const SizedBox(width: 12),
            Expanded(
                child: Text(t,
                    style: const TextStyle(color: HuntColors.parchment, fontSize: 16, height: 1.35))),
          ]),
        );
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(24),
      decoration: _card(gold: true),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Whisper Chain',
              style: HuntFonts.display(
                  fontSize: 30, fontWeight: FontWeight.w800, color: HuntColors.parchment)),
          const SizedBox(height: 6),
          const Text('Five secret Morse transmissions. Listen, decode, and type the word each one spells.',
              style: TextStyle(color: HuntColors.muted, fontSize: 15)),
          const SizedBox(height: 20),
          rule(Icons.headphones_rounded, 'Put your headphones on. Every transmission is Morse code spelling one word.'),
          rule(Icons.lock_open_rounded, 'Solve one to unlock the next. Replay as often as you like, and slow it down with the speed buttons.'),
          rule(Icons.group_off_rounded, 'Your team has its own set. No other team hears your clues.'),
          rule(Icons.stars_rounded,
              '100 points per clue. Hints cost 10 then 20 points. Each wrong answer costs 2.'),
          rule(Icons.bolt_rounded,
              'Finish within 10 minutes for +100 bonus points. The bonus fades to 0 at 30 minutes.'),
          rule(Icons.timer_off_outlined, '5 wrong answers in a row lock answering for 20 seconds.'),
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
                Icon(closed ? Icons.lock_outline : Icons.hourglass_top_rounded,
                    color: HuntColors.gold, size: 20),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                      closed
                          ? 'Round 1 is closed.'
                          : 'Round 1 is still sealed. It opens once your earlier trials are done and the organisers have started the hunt.',
                      style: const TextStyle(color: HuntColors.parchment, fontSize: 14.5)),
                ),
              ]),
            )
          else
            GoldButton(
                label: 'Start round 1',
                icon: Icons.play_arrow_rounded,
                loading: _busy,
                onTap: _start),
          if (_message != null && !_messageGood)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_message!, style: const TextStyle(color: HuntColors.danger)),
            ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------ playing
  List<Widget> _playing(WhisperState s) {
    final cur = s.current ?? 1;
    final lock = _lockLeft;
    return [
      const SizedBox(height: 8),
      _steps(s),
      const SizedBox(height: 18),
      Container(
        padding: const EdgeInsets.all(20),
        decoration: _card(gold: true),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Eyebrow('Transmission $cur of ${s.total}', color: HuntColors.seal),
            const SizedBox(height: 6),
            const Text('Decode the Morse signal. What word is it spelling?',
                style: TextStyle(color: HuntColors.parchment, fontSize: 16)),
            const SizedBox(height: 16),
            _player(),
          ],
        ),
      ),
      const SizedBox(height: 16),
      Container(
        padding: const EdgeInsets.all(20),
        decoration: _card(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Eyebrow('Your answer'),
            const SizedBox(height: 10),
            TextField(
              controller: _answer,
              enabled: lock == 0,
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submit(),
              onChanged: (_) {
                if (_answerError != null) setState(() => _answerError = null);
              },
              style: HuntFonts.code(color: HuntColors.parchment, fontSize: 20, letterSpacing: 1.5),
              decoration: InputDecoration(
                hintText: 'Type the word you decoded',
                hintStyle: HuntFonts.body(color: HuntColors.muted, fontSize: 15.5),
                filled: true,
                fillColor: HuntColors.panelHi,
                errorText: _answerError,
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(3),
                    borderSide: const BorderSide(color: HuntColors.line)),
                enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(3),
                    borderSide: const BorderSide(color: HuntColors.line)),
                focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(3),
                    borderSide: const BorderSide(color: HuntColors.gold, width: 1.5)),
              ),
            ),
            const SizedBox(height: 14),
            GoldButton(
              label: lock > 0 ? 'Locked for ${lock}s' : 'Submit answer',
              icon: lock > 0 ? Icons.lock_clock_outlined : Icons.send_rounded,
              loading: _busy,
              onTap: lock > 0 ? null : _submit,
            ),
            if (_message != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Row(children: [
                  Icon(_messageGood ? Icons.check_circle_outline : Icons.error_outline,
                      size: 18, color: _messageGood ? HuntColors.forest : HuntColors.danger),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(_message!,
                        style: TextStyle(
                            color: _messageGood ? HuntColors.forest : HuntColors.danger,
                            fontSize: 14.5)),
                  ),
                ]),
              ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      _hints(s),
      if (s.clues.any((c) => c.status == 'solved')) ...[
        const SizedBox(height: 16),
        _solvedList(s),
      ],
    ];
  }

  Widget _steps(WhisperState s) {
    final items = <Widget>[];
    for (var i = 0; i < s.clues.length; i++) {
      final c = s.clues[i];
      final solved = c.status == 'solved';
      final current = c.status == 'current';
      items.add(Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: solved ? HuntColors.forest.withValues(alpha: 0.2) : HuntColors.panel,
          border: Border.all(
              color: solved
                  ? HuntColors.forest
                  : current
                      ? HuntColors.gold
                      : HuntColors.line,
              width: current ? 2 : 1),
        ),
        alignment: Alignment.center,
        child: solved
            ? const Icon(Icons.check_rounded, color: HuntColors.forest, size: 20)
            : Text('${c.k}',
                style: TextStyle(
                    color: current ? HuntColors.gold : HuntColors.muted,
                    fontWeight: FontWeight.w800)),
      ));
      if (i < s.clues.length - 1) {
        items.add(Expanded(
            child: Container(
                height: 2, color: solved ? HuntColors.forest.withValues(alpha: 0.6) : HuntColors.line)));
      }
    }
    return Row(children: items);
  }

  Widget _player() {
    final playing = _audio.playing;
    final dur = _audio.duration;
    final pos = math.min(_audio.position, dur == 0 ? 0.0 : dur);
    final frac = dur > 0 ? (pos / dur).clamp(0.0, 1.0) : 0.0;
    if (!_audio.supported) {
      return const Text('Audio is only available in the web app.',
          style: TextStyle(color: HuntColors.danger));
    }
    return Column(
      children: [
        Container(
          height: 74,
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: HuntColors.panelHi,
            borderRadius: BorderRadius.circular(3),
            border: Border.all(color: HuntColors.line),
          ),
          child: AnimatedBuilder(
            animation: _wave,
            builder: (context, child) => CustomPaint(
              painter: _WavePainter(t: _wave.value, playing: playing, progress: frac),
            ),
          ),
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            activeTrackColor: HuntColors.seal,
            inactiveTrackColor: HuntColors.line,
            thumbColor: HuntColors.seal,
            overlayColor: HuntColors.seal.withValues(alpha: 0.15),
            trackHeight: 3,
          ),
          child: Slider(
            value: frac,
            onChanged: dur > 0 ? (v) => setState(() => _audio.seek(v * dur)) : null,
          ),
        ),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 18,
          runSpacing: 12,
          children: [
            Row(mainAxisSize: MainAxisSize.min, children: [
              InkWell(
                onTap: () async {
                  if (playing) {
                    _audio.pause();
                  } else {
                    if (dur > 0 && pos >= dur - 0.2) _audio.seek(0);
                    await _audio.play();
                  }
                  if (mounted) setState(() {});
                },
                customBorder: const CircleBorder(),
                child: Container(
                  width: 54,
                  height: 54,
                  decoration: const BoxDecoration(shape: BoxShape.circle, color: HuntColors.seal),
                  child: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      color: HuntColors.cream, size: 32),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                tooltip: 'Replay from the start',
                onPressed: () async {
                  _audio.seek(0);
                  await _audio.play();
                  if (mounted) setState(() {});
                },
                icon: const Icon(Icons.replay_rounded, color: HuntColors.parchment),
              ),
              const SizedBox(width: 6),
              Text('${_mmss(pos)} / ${_mmss(dur)}',
                  style: const TextStyle(color: HuntColors.muted, fontSize: 14)),
            ]),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final v in const [0.5, 0.75, 1.0, 1.5, 2.0])
                ChoiceChip(
                  label: Text('${v == v.roundToDouble() ? v.toInt() : v}×'),
                  selected: _speed == v,
                  onSelected: (_) => setState(() {
                    _speed = v;
                    _audio.speed = v;
                  }),
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  labelStyle: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: _speed == v ? HuntColors.cream : HuntColors.parchment),
                  selectedColor: HuntColors.seal,
                  backgroundColor: HuntColors.panel,
                  side: const BorderSide(color: HuntColors.line),
                ),
            ]),
          ],
        ),
        if (_audio.failed)
          const Padding(
            padding: EdgeInsets.only(top: 10),
            child: Text('The audio could not play. Check your volume, then press play again.',
                style: TextStyle(color: HuntColors.danger, fontSize: 14)),
          ),
      ],
    );
  }

  Widget _hints(WhisperState s) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: _card(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            const Icon(Icons.lightbulb_outline_rounded, color: HuntColors.gold, size: 20),
            const SizedBox(width: 10),
            const Expanded(
              child: Text('Stuck?',
                  style: TextStyle(
                      color: HuntColors.parchment, fontWeight: FontWeight.w700, fontSize: 15)),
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
              const Text('No hints left',
                  style: TextStyle(color: HuntColors.muted, fontSize: 14)),
          ]),
          for (var i = 0; i < s.hints.length; i++)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Hint ${i + 1}  ',
                    style: const TextStyle(
                        color: HuntColors.seal, fontWeight: FontWeight.w700, fontSize: 15)),
                Expanded(
                    child: Text(s.hints[i],
                        style: const TextStyle(color: HuntColors.parchment, fontSize: 15.5, height: 1.35))),
              ]),
            ),
        ],
      ),
    );
  }

  Widget _solvedList(WhisperState s) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: _card(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Eyebrow('Solved'),
          const SizedBox(height: 10),
          for (final c in s.clues.where((c) => c.status == 'solved'))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                const Icon(Icons.check_circle_rounded, color: HuntColors.forest, size: 18),
                const SizedBox(width: 10),
                Text('#${c.k}', style: const TextStyle(color: HuntColors.muted)),
                const SizedBox(width: 12),
                Expanded(
                    child: Text(c.answer ?? '',
                        style: HuntFonts.code(color: HuntColors.parchment, fontSize: 17, letterSpacing: 1))),
                Text('+${c.points}', style: const TextStyle(color: HuntColors.gold, fontSize: 15, fontWeight: FontWeight.w700)),
              ]),
            ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------- result
  Widget _result(WhisperState s) {
    final base = s.score - s.bonus;
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(26),
      decoration: _card(gold: true),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Eyebrow('Round 1 complete', color: HuntColors.forest),
          const SizedBox(height: 8),
          Text('${s.score} points',
              style: HuntFonts.display(
                  fontSize: 40, fontWeight: FontWeight.w800, color: HuntColors.gold)),
          const SizedBox(height: 4),
          Text(
              'Chain solved in ${_mmss(s.elapsedSeconds)}  ·  Clues $base pts  ·  Speed bonus ${s.bonus} pts',
              style: const TextStyle(color: HuntColors.parchment, fontSize: 14.5)),
          const SizedBox(height: 20),
          for (final c in s.clues)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(children: [
                const Icon(Icons.check_circle_rounded, color: HuntColors.forest, size: 18),
                const SizedBox(width: 10),
                Text('Transmission ${c.k}', style: const TextStyle(color: HuntColors.muted)),
                const SizedBox(width: 14),
                Expanded(
                    child: Text(c.answer ?? '',
                        style: HuntFonts.code(color: HuntColors.parchment, fontSize: 17, letterSpacing: 1))),
                Text('+${c.points}', style: const TextStyle(color: HuntColors.gold, fontSize: 15, fontWeight: FontWeight.w700)),
              ]),
            ),
          const SizedBox(height: 20),
          const Text('Your score is on the leaderboard. Go back to the map to reveal the next trial.',
              style: TextStyle(color: HuntColors.muted, fontSize: 14)),
          const SizedBox(height: 18),
          GoldButton(
              label: 'Back to leaderboard',
              icon: Icons.leaderboard_rounded,
              onTap: () => Navigator.of(context).maybePop()),
        ],
      ),
    );
  }
}

/// Animated bars: they dance while audio plays and fill with red ink as it progresses.
class _WavePainter extends CustomPainter {
  _WavePainter({required this.t, required this.playing, required this.progress});
  final double t;
  final bool playing;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    const bars = 56;
    final gap = size.width / bars;
    final w = gap * 0.55;
    final p = Paint()..strokeCap = StrokeCap.round..strokeWidth = w;
    for (var i = 0; i < bars; i++) {
      final seed = math.sin(i * 12.9898) * 43758.5453;
      final rnd = seed - seed.floorToDouble();
      final base = 0.18 + 0.5 * rnd;
      final live = playing ? 0.35 * (0.5 + 0.5 * math.sin(i * 0.6 + t * 2 * math.pi * 2)) : 0.0;
      final h = (base + live).clamp(0.08, 1.0) * size.height * 0.85;
      final x = gap * i + gap / 2;
      p.color = (i / bars) <= progress && progress > 0
          ? HuntColors.seal
          : HuntColors.muted.withValues(alpha: 0.5);
      canvas.drawLine(Offset(x, size.height / 2 - h / 2), Offset(x, size.height / 2 + h / 2), p);
    }
  }

  @override
  bool shouldRepaint(covariant _WavePainter old) =>
      old.t != t || old.playing != playing || old.progress != progress;
}
