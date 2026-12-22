import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'api.dart';
import 'sabotage_layer.dart';
import 'theme.dart';
import 'widgets.dart';

/// Round 7 - The Black Market. Ten minutes, every team at once: take jobs
/// (quick puzzles) for points and coins, then spend the coins to sabotage
/// rivals (freeze, flip, reverse, blackout, steal) or guard yourself
/// (shield, mirror). The server keeps every clock and every rule.
class MarketScreen extends StatefulWidget {
  const MarketScreen({super.key, required this.api});
  final HuntApi api;

  @override
  State<MarketScreen> createState() => _MarketScreenState();
}

// Freeze, flip, reverse (mirrored) and blackout on THIS team, plus the "X FROZE
// YOU!" banner, are drawn app-wide by SabotageLayer (sabotage_layer.dart), so
// they land whatever round a team is playing.
const _looks = sabotageLooks;

/// An item's colour as ink: anything too light for paper is darkened.
Color _ink(String id) {
  final c = _looks[id]!.color;
  return c.computeLuminance() > 0.16 ? Color.lerp(c, HuntColors.parchment, 0.6)! : c;
}

/// Dark walnut behind puzzles whose colours are the question, so every ink
/// colour the server sends stays easy to tell apart.
const _walnut = Color(0xFF2A1B0D);

const _tierColors = {'small': HuntColors.teal, 'medium': HuntColors.gold, 'big': HuntColors.magenta};

const _shapes = {
  'triangle': Icons.change_history_rounded,
  'circle': Icons.circle_outlined,
  'square': Icons.crop_square_rounded,
  'star': Icons.star_border_rounded,
};

class _Toast {
  _Toast(this.text, this.color, this.icon) : until = DateTime.now().add(const Duration(milliseconds: 2800));
  final String text;
  final Color color;
  final IconData icon;
  final DateTime until;
}

class _MarketScreenState extends State<MarketScreen> {
  MarketState? _s;
  DateTime _fetchedAt = DateTime.now();
  String? _loadError;
  String? _error;
  bool _busy = false;

  String? _selItem; // attack picked in the shop, waiting for a target
  String? _chosen; // answer just sent
  MarketVerdict? _verdict;
  _Toast? _toast; // result of our own purchase
  bool _expiring = false;

  Timer? _tick;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _load();
    _tick = Timer.periodic(const Duration(milliseconds: 100), (_) => _onTick());
    _poll = Timer.periodic(const Duration(milliseconds: 1500), (_) => _load());
  }

  @override
  void dispose() {
    _tick?.cancel();
    _poll?.cancel();
    super.dispose();
  }

  // ------------------------------------------------------------------ data
  void _take(MarketState s) {
    _s = s;
    _fetchedAt = DateTime.now();
    _expiring = false;
    if (_selItem != null && s.coins < (s.shop.firstWhere((i) => i.id == _selItem).cost)) _selItem = null;
  }

  Future<void> _load() async {
    try {
      final s = await widget.api.marketState();
      if (!mounted) return;
      setState(() {
        _take(s);
        _loadError = null;
      });
    } catch (e) {
      if (mounted && _s == null) setState(() => _loadError = e.toString());
    }
  }

  Future<void> _run(Future<void> Function() f) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await f();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
      _load();
    } catch (_) {
      if (mounted) setState(() => _error = 'Cannot reach the hunt server. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _start() => _run(() async {
        final s = await widget.api.marketStart();
        if (mounted) setState(() => _take(s));
      });

  Future<void> _job(String tier) => _run(() async {
        final s = await widget.api.marketJob(tier);
        if (mounted) {
          setState(() {
            _verdict = null;
            _chosen = null;
            _take(s);
          });
        }
      });

  Future<void> _answer(String? choice) async {
    if (_busy || _chosen != null) return;
    setState(() => _chosen = choice ?? '');
    await _run(() async {
      final v = await widget.api.marketAnswer(choice);
      if (!mounted) return;
      setState(() {
        _verdict = v;
        _take(v.state);
      });
    });
    await Future<void>.delayed(const Duration(milliseconds: 1600));
    if (mounted) setState(() => _chosen = null);
  }

  Future<void> _buy(MarketItem item, {MarketTarget? target}) => _run(() async {
        final r = await widget.api.marketBuy(item.id, target: target?.code);
        if (!mounted) return;
        final look = _looks[item.id]!;
        setState(() {
          _take(r.state);
          _selItem = null;
          _toast = _Toast(
              r.message,
              r.result == 'reflected'
                  ? HuntColors.danger
                  : r.result == 'blocked'
                      ? HuntColors.muted
                      : _ink(item.id),
              r.result == 'reflected' ? Icons.flip_rounded : look.icon);
        });
      });

  Future<void> _admin(String what) => _run(() async {
        final s = await widget.api.marketAdmin(what);
        if (mounted) {
          setState(() {
            _verdict = null;
            _take(s);
          });
        }
      });

  // ---------------------------------------------------------------- clocks
  int get _since => DateTime.now().difference(_fetchedAt).inMilliseconds;
  int _left(int ms) => math.max(0, ms - _since);
  int _effect(String k) => _left(_s?.effects[k] ?? 0);

  void _onTick() {
    if (!mounted) return;
    final s = _s;
    if (s == null || !s.started || s.finished) {
      if (_toast != null && DateTime.now().isAfter(_toast!.until)) setState(() => _toast = null);
      return;
    }
    final job = s.job;
    final jobOver = job != null && _chosen == null && _left(job.remainingMs) <= 0;
    if ((jobOver || _left(s.remainingMs) <= 0) && !_expiring) {
      _expiring = true; // let the server time it out, once
      Future<void>.delayed(const Duration(milliseconds: 800), _load);
    }
    if (_toast != null && DateTime.now().isAfter(_toast!.until)) _toast = null;
    setState(() {});
  }

  static Color _hex(String h) => Color(int.parse('FF${h.substring(1)}', radix: 16));
  static String _mmss(int ms) {
    final s = (ms / 1000).ceil();
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  // ----------------------------------------------------------------- build
  @override
  Widget build(BuildContext context) {
    final s = _s;
    return Scaffold(
      body: Stack(children: [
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
            Expanded(child: _content(s)),
          ]),
        ),
        if (_toast != null) _toastView(_toast!),
      ]),
    );
  }

  bool get _narrow => MediaQuery.sizeOf(context).width < 560;

  /// Live numbers. On a phone the title needs the room, so they get a strip of
  /// their own under the top bar.
  List<Widget> _stats(MarketState s) => [
        if (s.started && !s.finished)
          HuntPill(
              icon: Icons.timer_outlined,
              text: _mmss(_left(s.remainingMs)),
              color: _left(s.remainingMs) < 60000 ? HuntColors.danger : HuntColors.parchment),
        if (s.started) ...[
          HuntPill(icon: Icons.toll_rounded, text: '${s.coins} coins', color: HuntColors.goldLight),
          HuntPill(icon: Icons.stars_rounded, text: '${s.points} pts', color: HuntColors.gold),
        ],
      ];

  Widget _header(MarketState? s) => RoundTopBar(
        round: 7,
        title: 'Black Market',
        icon: Icons.storefront_rounded,
        trailing: [
          if (s != null && !_narrow) Wrap(spacing: 8, children: _stats(s)),
        ],
      );

  Widget _content(MarketState? s) {
    if (s == null) {
      return Center(
        child: _loadError != null
            ? Column(mainAxisSize: MainAxisSize.min, children: [
                Text(_loadError!, style: const TextStyle(color: HuntColors.danger)),
                const SizedBox(height: 12),
                OutlinedButton(onPressed: _load, child: const Text('Try again')),
              ])
            : const CircularProgressIndicator(color: HuntColors.gold),
      );
    }
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 980;
      final List<Widget> kids;
      if (!s.started) {
        kids = [_intro(s)];
      } else if (s.finished) {
        kids = [_result(s), const SizedBox(height: 16), _feedPanel(s)];
      } else if (wide) {
        kids = [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(flex: 6, child: Column(children: [_effectsBar(s), _jobPanel(s)])),
            const SizedBox(width: 16),
            Expanded(
                flex: 5,
                child: Column(children: [
                  _shopPanel(s),
                  const SizedBox(height: 14),
                  _rivalsPanel(s),
                  const SizedBox(height: 14),
                  _feedPanel(s),
                ])),
          ])
        ];
      } else {
        kids = [
          _effectsBar(s),
          _jobPanel(s),
          const SizedBox(height: 14),
          _shopPanel(s),
          const SizedBox(height: 14),
          _rivalsPanel(s),
          const SizedBox(height: 14),
          _feedPanel(s),
        ];
      }
      return Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: wide ? 1240 : 760),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
            children: [
              if ((s.isAdmin || HuntApi.isTester) && s.started) _adminBar(s),
              if (s.isAdmin && s.job != null && _chosen == null && !s.finished)
                AdminSkipBar(round: 7, label: 'Skip job', onSkip: () => _answer('')),
              ...kids,
            ],
          ),
        ),
      );
    });
  }

  // ------------------------------------------------------------ admin bar
  Widget _adminBar(MarketState s) => Container(
        margin: const EdgeInsets.only(top: 8, bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: HuntStyle.card(gold: true),
        child: Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          const Text('Test mode',
              style: TextStyle(color: HuntColors.gold, fontWeight: FontWeight.w700, fontSize: 15)),
          if (s.isAdmin && s.started && !s.finished) ...[
            OutlinedButton.icon(
                onPressed: () => _admin('coins'), icon: const Icon(Icons.toll_rounded), label: const Text('+20 coins')),
            OutlinedButton.icon(
                onPressed: () => _admin('finish'),
                icon: const Icon(Icons.stop_circle_outlined),
                label: const Text('End my market')),
          ],
          if (s.started)
            OutlinedButton.icon(
                onPressed: () => _admin('restart'),
                icon: const Icon(Icons.restart_alt_rounded),
                label: const Text('Restart Round 7')),
        ]),
      );

  // ---------------------------------------------------------------- intro
  Widget _intro(MarketState s) {
    final live = s.roundStatus == 'live';
    Widget rule(IconData i, Color c, String t) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(i, size: 20, color: c),
            const SizedBox(width: 12),
            Expanded(child: Text(t, style: const TextStyle(color: HuntColors.parchment, fontSize: 15.5, height: 1.4))),
          ]),
        );
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(24),
      decoration: HuntStyle.card(accent: HuntColors.magenta),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('The Black Market',
            style: HuntFonts.display(fontSize: 30, fontWeight: FontWeight.w800, color: HuntColors.goldLight)),
        const SizedBox(height: 6),
        const Text('Earn it. Spend it. Ruin someone\'s day with it.',
            style: TextStyle(color: HuntColors.muted, fontSize: 15)),
        const SizedBox(height: 20),
        rule(Icons.timer_outlined, HuntColors.teal,
            'You get ${s.durationMs ~/ 60000} minutes. Every team plays at the same time.'),
        rule(Icons.work_outline_rounded, HuntColors.teal,
            'Take jobs (quick puzzles). ${s.tiers.map((t) => '${t.name}: ${t.secs} s, +${t.points} pts, +${t.coins} coins').join('. ')}. '
            'A wrong answer or running out of time costs 2 coins.'),
        rule(Icons.storefront_rounded, HuntColors.magenta,
            'Spend coins in the shop to attack any rival team, whatever round they are playing. The attack lands on their screen wherever they are:'),
        for (final it in s.shop)
          Padding(
            padding: const EdgeInsets.only(left: 32, bottom: 6),
            child: Row(children: [
              Icon(_looks[it.id]!.icon, size: 17, color: _ink(it.id)),
              const SizedBox(width: 10),
              Expanded(
                child: Text.rich(TextSpan(children: [
                  TextSpan(
                      text: '${it.name} (${it.cost} coins)  ',
                      style: TextStyle(color: _ink(it.id), fontWeight: FontWeight.w700)),
                  TextSpan(text: it.desc, style: const TextStyle(color: HuntColors.parchment)),
                ]), style: const TextStyle(fontSize: 15)),
              ),
            ]),
          ),
        const SizedBox(height: 6),
        rule(Icons.gavel_rounded, HuntColors.teal,
            'Fair play: a team that was just hit is immune for 8 s, and you can hit the same team only once every 25 s (45 s after a Freeze). Every attack shows up on the big screen.'),
        rule(Icons.stars_rounded, HuntColors.gold,
            'Your Round 7 score: job points, plus what you stole, minus what was stolen from you. A steal comes out of the victim\'s whole hunt total. Coins are not points.'),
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
              Icon(s.roundStatus == 'closed' ? Icons.lock_outline_rounded : Icons.hourglass_top_rounded,
                  color: HuntColors.gold),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                    s.roundStatus == 'closed'
                        ? 'Round 7 has closed.'
                        : 'The market is still sealed. It opens once your earlier trials are done and the organisers have started the hunt.',
                    style: const TextStyle(color: HuntColors.parchment, height: 1.4)),
              ),
            ]),
          )
        else
          GoldButton(label: 'Enter the market', icon: Icons.storefront_rounded, loading: _busy, onTap: _start),
        if (_error != null)
          Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!, style: const TextStyle(color: HuntColors.danger))),
      ]),
    );
  }

  // ------------------------------------------------------- active effects
  Widget _effectsBar(MarketState s) {
    final on = [
      for (final k in ['flip', 'reverse', 'blackout', 'shield', 'mirror'])
        if (_effect(k) > 0) k
    ];
    if (on.isEmpty) return const SizedBox(height: 4);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Wrap(spacing: 8, runSpacing: 8, children: [
        for (final k in on)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: Color.lerp(HuntColors.panel, _ink(k), 0.1),
              borderRadius: BorderRadius.circular(2),
              border: Border.all(color: _ink(k).withValues(alpha: 0.7)),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(_looks[k]!.icon, size: 16, color: _ink(k)),
              const SizedBox(width: 6),
              Text(
                  '${k == 'shield' || k == 'mirror' ? 'Your $k' : '${k[0].toUpperCase()}${k.substring(1)}'}: ${(_effect(k) / 1000).ceil()} s',
                  style: TextStyle(color: _ink(k), fontWeight: FontWeight.w800, fontSize: 14)),
            ]),
          ),
      ]),
    );
  }

  // ------------------------------------------------------------------ jobs
  Widget _jobPanel(MarketState s) {
    final job = s.job;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: HuntStyle.card(gold: true),
      child: job == null ? _tierPicker(s) : _jobView(s, job),
    );
  }

  Widget _resultLine(MarketState s) {
    final v = _verdict;
    final r = s.lastResult;
    if (v == null && r == null) return const SizedBox.shrink();
    final correct = v?.correct ?? (r!['correct'] as bool);
    final timeout = v?.timeout ?? ((r!['timeout'] as bool?) ?? false);
    final answer = v?.answer ?? (r!['answer'] as String? ?? '');
    final text = correct
        ? 'Job done! +${v?.points ?? r!['points']} pts, +${v?.coins ?? r!['coins']} coins'
        : timeout
            ? 'Too slow, the job expired (-2 coins). Answer: $answer'
            : 'Wrong (-2 coins). Answer: $answer';
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Text(text,
          textAlign: TextAlign.center,
          style: TextStyle(
              color: correct ? HuntColors.forest : HuntColors.danger, fontWeight: FontWeight.w800, fontSize: 16.5)),
    );
  }

  Widget _tierPicker(MarketState s) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _resultLine(s),
      Text('Take a job',
          style: HuntFonts.display(fontSize: 20, fontWeight: FontWeight.w800, color: HuntColors.goldLight)),
      const SizedBox(height: 4),
      Text('Solved ${s.solved}, failed ${s.wrong}',
          style: const TextStyle(color: HuntColors.muted, fontSize: 14)),
      const SizedBox(height: 14),
      LayoutBuilder(builder: (context, box) {
        final w = box.maxWidth >= 520 ? (box.maxWidth - 24) / 3 : box.maxWidth;
        return Wrap(spacing: 12, runSpacing: 12, children: [
          for (final t in s.tiers)
            SizedBox(
              width: w,
              child: _TierCard(
                tier: t,
                color: _tierColors[t.id] ?? HuntColors.gold,
                onTap: _busy ? null : () => _job(t.id),
              ),
            ),
        ]);
      }),
      if (_error != null)
        Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: HuntColors.danger))),
    ]);
  }

  Widget _jobView(MarketState s, MarketJob job) {
    final left = _left(job.remainingMs);
    final frac = (left / job.windowMs).clamp(0.0, 1.0);
    final tc = _tierColors[job.tier] ?? HuntColors.gold;
    final answered = _chosen != null;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
              color: tc.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(2),
              border: Border.all(color: tc.withValues(alpha: 0.7))),
          child: Text(s.tiers.firstWhere((t) => t.id == job.tier).name,
              style: TextStyle(color: tc, fontWeight: FontWeight.w800, fontSize: 14)),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(job.title,
              overflow: TextOverflow.ellipsis, style: HuntFonts.display(color: HuntColors.parchment, fontSize: 16)),
        ),
        Text('${(left / 1000).toStringAsFixed(1)} s',
            style: TextStyle(
                color: frac < 0.3 ? HuntColors.danger : HuntColors.parchment,
                fontWeight: FontWeight.w800,
                fontSize: 15,
                fontFeatures: const [FontFeature.tabularFigures()])),
      ]),
      const SizedBox(height: 8),
      ClipRRect(
        borderRadius: BorderRadius.circular(2),
        child: LinearProgressIndicator(
            value: frac, minHeight: 7, backgroundColor: HuntColors.line, color: frac < 0.3 ? HuntColors.danger : tc),
      ),
      const SizedBox(height: 16),
      Text(job.prompt,
          textAlign: TextAlign.center,
          style: const TextStyle(color: HuntColors.parchment, fontSize: 19, fontWeight: FontWeight.w700)),
      if (job.show.isNotEmpty) ...[
        const SizedBox(height: 14),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(job.show,
              textAlign: TextAlign.center,
              style: HuntFonts.code(
                  fontSize: 36, fontWeight: FontWeight.w700, color: HuntColors.goldLight, letterSpacing: 4)),
        ),
      ],
      const SizedBox(height: 16),
      _stage(job, answered),
      if (job.options.isNotEmpty) ...[
        const SizedBox(height: 16),
        _options(job, answered),
      ],
      if (_error != null)
        Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: HuntColors.danger))),
    ]);
  }

  Widget _stage(MarketJob q, bool answered) {
    switch (q.type) {
      case 'stroop':
        return Container(
          height: 110,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _walnut,
            borderRadius: BorderRadius.circular(3),
            border: Border.all(color: HuntColors.muted),
          ),
          child: Text(q.data['word'] as String,
              style: HuntFonts.code(
                  fontSize: 52, fontWeight: FontWeight.w700, letterSpacing: 6, color: _hex(q.data['ink'] as String))),
        );
      case 'count':
        final cells = (q.data['cells'] as List).cast<Map>();
        return _grid(q.data['cols'] as int, [
          for (final c in cells) Icon(_shapes[c['s']] ?? Icons.circle_outlined, color: _hex(c['c'] as String), size: 26),
        ], dark: true);
      case 'odd':
        final chars = (q.data['chars'] as List).cast<String>();
        return _grid(q.data['cols'] as int, [
          for (var i = 0; i < chars.length; i++)
            InkWell(
              onTap: answered ? null : () => _answer('$i'),
              borderRadius: BorderRadius.circular(3),
              child: Center(
                child: Text(chars[i],
                    style: HuntFonts.code(fontSize: 26, fontWeight: FontWeight.w700, color: HuntColors.parchment)),
              ),
            ),
        ]);
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _grid(int cols, List<Widget> kids, {bool dark = false}) => Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: dark ? _walnut : HuntColors.panelHi,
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

  Widget _options(MarketJob q, bool answered) {
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth >= 520 ? (box.maxWidth - 30) / 4 : (box.maxWidth - 10) / 2;
      return Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.center, children: [
        for (final o in q.options)
          SizedBox(
            width: w,
            height: 58,
            child: OutlinedButton(
              onPressed: answered ? null : () => _answer(o),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                foregroundColor: HuntColors.parchment,
                disabledForegroundColor: HuntColors.parchment,
                backgroundColor: _chosen == o
                    ? (_verdict?.correct ?? false ? HuntColors.forest : HuntColors.danger).withValues(alpha: 0.24)
                    : HuntColors.panelHi,
                side: const BorderSide(color: HuntColors.muted),
              ),
              child: Text(o,
                  overflow: TextOverflow.ellipsis,
                  style: HuntFonts.body(fontSize: 17, fontWeight: FontWeight.w700, letterSpacing: 0.5)),
            ),
          ),
      ]);
    });
  }

  // ------------------------------------------------------------------ shop
  Widget _shopPanel(MarketState s) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: HuntStyle.card(accent: HuntColors.magenta),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Icon(Icons.storefront_rounded, color: HuntColors.magenta, size: 20),
          const SizedBox(width: 8),
          Text('The shop',
              style: HuntFonts.display(fontSize: 18, fontWeight: FontWeight.w800, color: HuntColors.goldLight)),
          const Spacer(),
          HuntPill(icon: Icons.toll_rounded, text: '${s.coins} coins', color: HuntColors.goldLight),
        ]),
        const SizedBox(height: 12),
        LayoutBuilder(builder: (context, box) {
          final per = box.maxWidth >= 430 ? 4 : 3;
          final w = (box.maxWidth - 8 * (per - 1)) / per;
          return Wrap(spacing: 8, runSpacing: 8, children: [
            for (final it in s.shop) SizedBox(width: w, child: _itemTile(s, it)),
          ]);
        }),
        const SizedBox(height: 10),
        Text(
            _selItem == null
                ? 'Tap an attack, then pick a rival below. Shield and Mirror protect you straight away.'
                : '${s.shop.firstWhere((i) => i.id == _selItem).desc}  Now pick a rival below.',
            style: TextStyle(color: _selItem == null ? HuntColors.muted : HuntColors.parchment, fontSize: 14, height: 1.4)),
      ]),
    );
  }

  Widget _itemTile(MarketState s, MarketItem it) {
    final look = _looks[it.id]!;
    final color = _ink(it.id);
    final active = !it.isAttack && _effect(it.id) > 0;
    final afford = s.coins >= it.cost;
    final sel = _selItem == it.id;
    final usedUp = it.left == 0;
    final enabled = afford && !active && !usedUp && !_busy;
    return Tooltip(
      message: it.desc,
      child: InkWell(
        borderRadius: BorderRadius.circular(3),
        onTap: !enabled
            ? null
            : () {
                if (it.isAttack) {
                  setState(() => _selItem = sel ? null : it.id);
                } else {
                  _buy(it);
                }
              },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(3),
            color: sel ? Color.lerp(HuntColors.panelHi, color, 0.2) : HuntColors.panelHi,
            border: Border.all(
                color: sel ? color : color.withValues(alpha: enabled || active ? 0.7 : 0.25),
                width: sel ? 2 : 1),
            boxShadow: sel ? [BoxShadow(color: color.withValues(alpha: 0.35), blurRadius: 8, offset: const Offset(0, 3))] : null,
          ),
          child: Opacity(
            opacity: enabled || active ? 1 : 0.55,
            child: Column(children: [
              Icon(look.icon, color: color, size: 26),
              const SizedBox(height: 4),
              Text(it.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 15)),
              const SizedBox(height: 2),
              Text(
                  active
                      ? 'On, ${(_effect(it.id) / 1000).ceil()} s'
                      : usedUp
                          ? 'Used up'
                          : it.left != null
                              ? '${it.cost} coins, ${it.left} left'
                              : '${it.cost} coins',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: HuntColors.parchment, fontSize: 14)),
            ]),
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- rivals
  Widget _rivalsPanel(MarketState s) {
    final item = _selItem == null ? null : s.shop.firstWhere((i) => i.id == _selItem);
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: HuntStyle.card(),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Icon(Icons.gps_fixed_rounded, color: HuntColors.danger, size: 20),
          const SizedBox(width: 8),
          Text('Rivals', style: HuntFonts.display(fontSize: 18, fontWeight: FontWeight.w800, color: HuntColors.goldLight)),
        ]),
        const SizedBox(height: 10),
        if (s.targets.isEmpty)
          const Text('No other teams yet.', style: TextStyle(color: HuntColors.muted)),
        for (final t in s.targets) _rivalRow(t, item),
      ]),
    );
  }

  Widget _rivalRow(MarketTarget t, MarketItem? item) {
    final immune = _left(t.immuneMs);
    final cool = _left(t.cooldownMs);
    final blocked = immune > 0 || cool > 0;
    final look = item == null ? null : _looks[item.id]!;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
      decoration: BoxDecoration(
        color: HuntColors.panelHi,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: HuntColors.line),
      ),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(t.teamName,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: HuntColors.parchment, fontWeight: FontWeight.w800, fontSize: 15)),
            const SizedBox(height: 2),
            Text(
                [
                  t.round > 0 ? 'in Round ${t.round}' : 'between rounds',
                  '${t.points} pts total',
                  if (t.frozen) 'frozen',
                  if (immune > 0) 'immune ${(immune / 1000).ceil()} s',
                  if (cool > 0) 'you hit them: wait ${(cool / 1000).ceil()} s',
                ].join(', '),
                style: TextStyle(color: blocked ? HuntColors.muted : HuntColors.teal, fontSize: 14)),
          ]),
        ),
        const SizedBox(width: 8),
        FilledButton.icon(
          onPressed: item == null || blocked || _busy ? null : () => _buy(item, target: t),
          style: FilledButton.styleFrom(
            backgroundColor: item == null ? HuntColors.line : _ink(item.id),
            foregroundColor: HuntColors.cream,
            disabledBackgroundColor: HuntColors.deep,
            disabledForegroundColor: HuntColors.muted,
            padding: const EdgeInsets.symmetric(horizontal: 12),
          ),
          icon: Icon(look?.icon ?? Icons.gps_fixed_rounded, size: 18),
          label: Text(item == null ? 'Pick an attack' : item.name,
              style: HuntFonts.body(fontWeight: FontWeight.w700, fontSize: 14)),
        ),
      ]),
    );
  }

  // ------------------------------------------------------------------ feed
  Widget _feedPanel(MarketState s) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: HuntStyle.card(),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const PulseDot(),
          const SizedBox(width: 10),
          Text('Street talk', style: HuntFonts.display(fontSize: 16, fontWeight: FontWeight.w800, color: HuntColors.goldLight)),
        ]),
        const SizedBox(height: 10),
        if (s.feed.isEmpty) const Text('Quiet... for now.', style: TextStyle(color: HuntColors.muted)),
        for (final e in s.feed.take(8)) _feedLine(e, s.myCode),
      ]),
    );
  }

  Widget _feedLine(MarketEvent e, String me) {
    final look = _looks[e.item]!;
    final a = e.attacker == me ? 'You' : e.attackerName;
    final t = e.target == me ? 'you' : e.targetName;
    final text = switch (e.result) {
      'blocked' => '$a tried to ${e.item} $t: blocked by a shield',
      'reflected' => '$a tried to ${e.item} $t: the mirror bounced it back!',
      _ => e.item == 'steal' ? '$a robbed $t of ${e.amount} pts' : '$a ${look.verb.toLowerCase()} $t',
    };
    final mine = e.attacker == me || e.target == me;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(children: [
        Icon(e.result == 'blocked' ? Icons.shield_rounded : e.result == 'reflected' ? Icons.flip_rounded : look.icon,
            size: 16, color: _ink(e.item)),
        const SizedBox(width: 8),
        Expanded(
            child: Text(text,
                style: TextStyle(
                    color: mine ? HuntColors.parchment : HuntColors.muted,
                    fontWeight: mine ? FontWeight.w700 : FontWeight.w500,
                    fontSize: 15))),
      ]),
    );
  }

  // --------------------------------------------------------------- result
  Widget _result(MarketState s) {
    final hits = s.feed.where((e) => e.attacker == s.myCode && e.result == 'hit').length;
    final taken = s.feed.where((e) => e.target == s.myCode && e.result == 'hit').length;
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(26),
      decoration: HuntStyle.card(gold: true),
      child: Column(children: [
        const Icon(Icons.storefront_rounded, color: HuntColors.gold, size: 52),
        const SizedBox(height: 10),
        Text('The market has closed',
            style: HuntFonts.display(fontSize: 26, fontWeight: FontWeight.w800, color: HuntColors.goldLight)),
        const SizedBox(height: 6),
        Text('${s.points} points, ${s.solved} jobs done, ${s.coins} coins left over',
            textAlign: TextAlign.center,
            style: const TextStyle(color: HuntColors.parchment, fontSize: 17, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Text('Recent attacks: you landed $hits, you took $taken.',
            style: const TextStyle(color: HuntColors.muted, fontSize: 14)),
        const SizedBox(height: 14),
        const Text('Your score is on the leaderboard.', style: TextStyle(color: HuntColors.parchment)),
      ]),
    );
  }

  // ------------------------------------------------------------- overlays
  Widget _toastView(_Toast t) => Positioned(
        top: 90,
        left: 16,
        right: 16,
        child: IgnorePointer(
          child: Center(
            child: TweenAnimationBuilder<double>(
              key: ValueKey(t),
              tween: Tween(begin: 0.6, end: 1),
              duration: const Duration(milliseconds: 380),
              curve: Curves.elasticOut,
              builder: (_, v, child) => Transform.scale(scale: v, child: child),
              child: Container(
                constraints: const BoxConstraints(maxWidth: 640),
                padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
                decoration: BoxDecoration(
                  color: HuntColors.panelHi,
                  borderRadius: BorderRadius.circular(3),
                  border: Border.all(color: t.color, width: 2),
                  boxShadow: [BoxShadow(color: HuntColors.parchment.withValues(alpha: 0.35), blurRadius: 24, offset: const Offset(0, 8))],
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(t.icon, color: t.color, size: 34),
                  const SizedBox(width: 14),
                  Flexible(
                    child: Text(t.text,
                        style: TextStyle(color: t.color, fontWeight: FontWeight.w700, fontSize: 19)),
                  ),
                ]),
              ),
            ),
          ),
        ),
      );
}

class _TierCard extends StatelessWidget {
  const _TierCard({required this.tier, required this.color, required this.onTap});
  final MarketTier tier;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(3),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(3),
            color: Color.lerp(HuntColors.panelHi, color, 0.06),
            border: Border.all(color: color.withValues(alpha: 0.7), width: 1.4),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tier.name, style: HuntFonts.display(color: color, fontSize: 16)),
            const SizedBox(height: 8),
            Text('+${tier.points} pts', style: const TextStyle(color: HuntColors.parchment, fontSize: 20, fontWeight: FontWeight.w800)),
            Text('+${tier.coins} coins, ${tier.secs} s',
                style: const TextStyle(color: HuntColors.muted, fontSize: 14)),
          ]),
        ),
      );
}
