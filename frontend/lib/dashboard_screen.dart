import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show PointMode;

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'commentary_strip.dart';
import 'final_call.dart';
import 'sabotage_layer.dart';
import 'santa_flight.dart';
import 'theme.dart';
import 'widgets.dart';
import 'winner_reveal.dart';

part 'christmas_board.dart';
part 'sea_board.dart';

/// TV leaderboard: every team's position, live progress through the rounds and
/// score, with motion graphics. Nothing to click; it refreshes itself, animates
/// every change (overtakes, cleared rounds, new points) and fills the screen.
class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key, required this.api});
  final HuntApi api;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> with TickerProviderStateMixin {
  Dashboard? _dash;
  bool _offline = false;
  Timer? _poll;

  // Shared clocks for all the looping effects (one ticker each, not one per row).
  late final AnimationController _loop =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 3000))..repeat();
  late final AnimationController _ambient =
      AnimationController(vsync: this, duration: const Duration(seconds: 40))..repeat();

  // Big centre-screen celebration for cleared rounds and top-3 overtakes.
  late final AnimationController _bannerCtl =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 3800))
        ..addStatusListener((s) {
          if (s == AnimationStatus.completed) _nextBanner();
        });
  final List<_Event> _bannerQueue = [];
  _Event? _banner;

  final List<_Event> _feed = [];
  final Map<String, DateTime> _climbedAt = {};
  final Map<String, Color> _colors = {}; // team code to sail colour
  int _lastAttack = -1; // newest Round 7 attack already shown

  @override
  void initState() {
    super.initState();
    SabotageLayer.suspended.value = true; // the TV never gets sabotaged
    _load();
    _poll = Timer.periodic(const Duration(seconds: 4), (_) => _load());
  }

  @override
  void dispose() {
    SabotageLayer.suspended.value = false;
    _poll?.cancel();
    _loop.dispose();
    _ambient.dispose();
    _bannerCtl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final d = await widget.api.dashboard();
      if (!mounted) return;
      final old = _dash;
      setState(() {
        final fresh = [for (final (t, _) in d.standings()) if (!_colors.containsKey(t.code)) t.code]..sort();
        for (final code in fresh) {
          _colors[code] = _sails[_colors.length % _sails.length];
        }
        if (old != null) _diff(old, d);
        _attacks(d);
        _breaches(d);
        _dash = d;
        _offline = false;
      });
      if (_banner == null && _bannerQueue.isNotEmpty) _nextBanner();
    } catch (_) {
      if (!mounted) return;
      setState(() => _offline = true);
    }
  }

  void _nextBanner() {
    if (!mounted) return;
    setState(() => _banner = _bannerQueue.isEmpty ? null : _bannerQueue.removeAt(0));
    if (_banner != null) _bannerCtl.forward(from: 0);
  }

  void _addFeed(_Event e) {
    _feed.insert(0, e);
    if (_feed.length > 12) _feed.removeLast();
  }

  /// Works out what happened since the last refresh: rounds started and
  /// cleared, overtakes and new teams.
  void _diff(Dashboard old, Dashboard now) {
    final before = {for (final r in _standings(old)) r.team.code: r};
    final names = {for (final r in now.rounds) r.number: r.name};
    for (final r in _standings(now)) {
      final t = r.team;
      final o = before[t.code];
      if (o == null) {
        _addFeed(_Event(_Kind.join, t.teamName, '${t.teamName} joined the hunt'));
        continue;
      }
      final cleared = <RoundProgress>[];
      for (final p in t.rounds) {
        final op = o.team.rounds.firstWhere((x) => x.round == p.round,
            orElse: () => RoundProgress(p.round, 'pending', 0));
        final rn = names[p.round] ?? 'Round ${p.round}';
        if (p.status == 'completed' && op.status != 'completed') {
          cleared.add(p);
          _addFeed(_Event(_Kind.clear, t.teamName, '${t.teamName} cleared $rn  +${p.score}'));
        } else if (p.status == 'in_progress' && op.status == 'pending') {
          _addFeed(_Event(_Kind.start, t.teamName, '${t.teamName} entered $rn'));
        }
      }
      final climbed = r.position < o.position;
      if (climbed) {
        _climbedAt[t.code] = DateTime.now();
        _addFeed(_Event(_Kind.climb, t.teamName, '${t.teamName} climbs to #${r.position}'));
      }
      // One celebration per team per refresh, however much happened at once.
      final gained = cleared.fold<int>(0, (a, p) => a + p.score);
      final moment = (color: _colors[t.code] ?? _sails.first, place: r.position, gold: gained);
      final place = !climbed
          ? ''
          : r.position == 1
              ? 'Takes the lead'
              : 'Up to ${_ordinal(r.position)} place';
      if (t.finished && !o.team.finished) {
        _addFeed(_Event(_Kind.clear, t.teamName, '${t.teamName} finished every round'));
        _bannerQueue.add(_Event(_Kind.clear, t.teamName, '',
            title: 'Finished the hunt', detail: '${t.totalScore} gold coins  ·  #${r.position} so far'));
      } else if (cleared.isNotEmpty) {
        final one = cleared.length == 1;
        final rn = cleared.first.round;
        _bannerQueue.add(_Event(_Kind.clear, t.teamName, '',
            title: 'finished ${one ? names[rn] ?? 'Round $rn' : '${cleared.length} rounds'}',
            detail: place,
            moment: moment));
      } else if (climbed && r.position <= 3) {
        _bannerQueue.add(_Event(_Kind.climb, t.teamName, '', detail: place, moment: moment));
      }
    }
    while (_bannerQueue.length > 4) {
      _bannerQueue.removeAt(0);
    }
  }

  /// Round 7 sabotage: every new attack goes on the ticker; hits and
  /// mirror bounce-backs also get the big banner.
  void _attacks(Dashboard d) {
    if (d.marketFeed.isEmpty) return;
    final newest = d.marketFeed.map((e) => e.id).reduce(math.max);
    if (_lastAttack < 0) {
      _lastAttack = newest; // first look: don't replay old attacks
      return;
    }
    const verbs = {
      'freeze': 'froze', 'flip': 'flipped', 'reverse': 'reversed', 'blackout': 'blacked out', 'steal': 'robbed',
    };
    final fresh = d.marketFeed.where((e) => e.id > _lastAttack).toList()..sort((a, b) => a.id.compareTo(b.id));
    for (final e in fresh) {
      final verb = verbs[e.item] ?? e.item;
      final robbed = e.item == 'steal' ? ' of ${e.amount} gold' : '';
      switch (e.result) {
        case 'blocked':
          _addFeed(_Event(_Kind.attack, e.targetName,
              "${e.targetName}'s shield blocked ${e.attackerName}'s ${e.item}"));
        case 'reflected':
          _addFeed(_Event(_Kind.attack, e.attackerName,
              "${e.targetName}'s mirror bounced ${e.attackerName}'s ${e.item} back!"));
          _bannerQueue.add(_Event(_Kind.attack, e.attackerName, '',
              title: 'Backfire!', detail: "${e.targetName}'s mirror bounced the ${e.item}"));
        default:
          _addFeed(_Event(_Kind.attack, e.targetName, '${e.attackerName} $verb ${e.targetName}$robbed'));
          _bannerQueue.add(_Event(_Kind.attack, e.targetName, '',
              title: 'Sabotage!', detail: '${e.attackerName} $verb them$robbed'));
      }
    }
    _lastAttack = newest;
    while (_bannerQueue.length > 4) {
      _bannerQueue.removeAt(0);
    }
  }

  /// Round 10: every vault opened goes on the ticker; the fifth one gets the banner.
  final Set<String> _seenBreaches = {};
  bool _breachesPrimed = false;

  void _breaches(Dashboard d) {
    final fresh = d.guardFeed.where((b) => !_seenBreaches.contains(b.id)).toList().reversed;
    for (final b in fresh) {
      _seenBreaches.add(b.id);
      if (!_breachesPrimed) continue; // first look: don't replay old ones
      final msgs = b.msgs == 1 ? '1 message' : '${b.msgs} messages';
      _addFeed(_Event(_Kind.clear, b.team, '${b.team} talked ${b.name} out of vault ${b.guard} in $msgs'));
      if (b.guard == 5) {
        _bannerQueue.add(_Event(_Kind.clear, b.team, '',
            title: 'Every guard beaten!', detail: 'Pasupathi fell in $msgs'));
      }
    }
    _breachesPrimed = true;
  }

  /// Real teams only (the organisers' test account is hidden), as the server
  /// ranks them: finishers first, then gold; ties share a position.
  static List<_Row> _standings(Dashboard d) =>
      [for (final (i, (team, place)) in d.standings().indexed) _Row(team, place, i)];

  /// Ticker lines: recent events first, then a live summary so it never runs dry.
  List<_Event> _tickerItems() {
    final d = _dash;
    final items = <_Event>[..._feed.take(8)];
    if (d != null) {
      final rows = _standings(d);
      if (rows.isNotEmpty && rows.first.team.totalScore > 0) {
        items.add(_Event(_Kind.info, '',
            '${rows.first.team.teamName} leads with ${rows.first.team.totalScore} gold'));
      }
      for (final r in d.rounds.where((r) => r.status == 'live' && r.revealed)) {
        final playing = rows
            .where((x) =>
                x.team.rounds.any((p) => p.round == r.number && p.status == 'in_progress'))
            .length;
        if (playing == 0) continue;
        items.add(_Event(_Kind.start, '',
            'Round ${r.number} · ${r.name}: $playing ${playing == 1 ? 'team' : 'teams'} playing'));
      }
      items.add(_Event(_Kind.join, '', '${rows.length} teams in the hunt'));
      items.add(_Event(_Kind.info, '', 'Finish every round to rank first, then most gold wins'));
    }
    return items;
  }

  @override
  Widget build(BuildContext context) {
    // Type is sized from the screen below, so the app-wide text scale is off here.
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.noScaling),
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).maybePop(),
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            body: LayoutBuilder(builder: (context, screen) {
              // Everything scales with the screen so it reads from across a room.
              final u = (screen.maxWidth / 1600).clamp(0.55, 2.2);
              final pad = 34.0 * u;
              return Stack(
                children: [
                  const Positioned.fill(child: HuntBackdrop()),
                  SafeArea(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(pad, pad * 0.7, pad, pad * 0.5),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _Header(dash: _dash, offline: _offline, u: u),
                          SizedBox(height: 16 * u),
                          if (_dash?.finalCall case final c?) ...[
                            FinalCallBar(c, watching: true, scale: 1.7 * u),
                            SizedBox(height: 14 * u),
                          ],
                          Expanded(child: _body(u)),
                          SizedBox(height: 14 * u),
                          CommentaryStrip(
                            lines: _dash?.commentary ?? const [],
                            u: u,
                            child: _FeedTicker(items: _tickerItems(), u: u),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (kChristmas) ...[
                    Positioned(
                      left: 0,
                      right: 0,
                      top: 0,
                      height: 34 * u,
                      child: IgnorePointer(
                          child: RepaintBoundary(child: CustomPaint(painter: _LightsPainter(_ambient, u)))),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: 13 * u,
                      child: IgnorePointer(child: RepaintBoundary(child: CustomPaint(painter: _LedgePainter(u, 5)))),
                    ),
                    Positioned.fill(
                      child: IgnorePointer(
                          child: RepaintBoundary(child: CustomPaint(painter: _SnowPainter(_ambient, u)))),
                    ),
                  ],
                  const Positioned.fill(child: SantaFlight(rest: Duration(seconds: 30))),
                  if (_banner != null)
                    Positioned.fill(
                      child: _banner!.moment != null
                          ? _Ribbon(key: ValueKey(_banner), event: _banner!, anim: _bannerCtl, u: u)
                          : _Banner(
                              key: ValueKey(_banner),
                              event: _banner!,
                              anim: _bannerCtl,
                              spin: _ambient,
                              u: u,
                            ),
                    ),
                ],
              );
            }),
          ),
        ),
      ),
    );
  }

  Widget _body(double u) {
    final d = _dash;
    if (d == null) {
      return Center(
        child: _offline
            ? Text('Connecting to the hunt server…',
                style: _text(30 * u))
            : const CircularProgressIndicator(color: HuntColors.gold),
      );
    }
    final rows = _standings(d);
    if (rows.isEmpty) {
      return Center(
        child: AnimatedBuilder(
          animation: _loop,
          builder: (_, _) => Opacity(
            opacity: 0.55 + 0.45 * math.sin(_loop.value * 2 * math.pi).abs(),
            child: Text('Waiting for teams to register…',
                style: _title(42 * u)),
          ),
        ),
      );
    }
    // Teams that just climbed are drawn last, so they slide over the others.
    final now = DateTime.now();
    bool climbing(_Row r) {
      final at = _climbedAt[r.team.code];
      return at != null && now.difference(at) < const Duration(seconds: 3);
    }

    final ordered = [...rows.where((r) => !climbing(r)), ...rows.where(climbing)];
    // The border is painted, not laid out, so the board keeps the full width.
    final board = DecoratedBox(
      decoration: BoxDecoration(
        color: HuntColors.panel,
        boxShadow: [
          BoxShadow(color: _shade.withValues(alpha: 0.28), blurRadius: 26 * u, offset: Offset(0, 10 * u)),
        ],
      ),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(border: Border.all(color: HuntColors.muted, width: 2)),
        child: _SeaBoard(
          rows: rows,
          ordered: ordered,
          rounds: d.rounds,
          colors: _colors,
          u: u,
          loop: _loop,
          ambient: _ambient,
        ),
      ),
    );
    if (!kChristmas) return board;
    return Stack(clipBehavior: Clip.none, fit: StackFit.expand, children: [
      board,
      Positioned(
        left: 0,
        right: 0,
        top: -11 * u,
        height: 12 * u,
        child: IgnorePointer(child: RepaintBoundary(child: CustomPaint(painter: _LedgePainter(u, 2)))),
      ),
    ]);
  }
}

// ------------------------------------------------------------------ model
class _Row {
  _Row(this.team, this.position, this.index);
  final TeamStanding team;
  final int position;
  final int index;
}

enum _Kind { clear, start, climb, join, info, attack }

class _Event {
  _Event(this.kind, this.team, this.text, {this.title = '', this.detail = '', this.moment});
  final _Kind kind;
  final String team;
  final String text;
  final String title;
  final String detail;

  /// Set for a finished round or an overtake: shown on the ribbon, not full screen.
  final ({Color color, int place, int gold})? moment;
}

/// Bright leaf gold: only for coins, confetti and washes, never for text.
const _leaf = Color(0xFFC8952B);
const _shade = Color(0xFF3C230A);

/// Struck coins for the top three: gold, silver, bronze.
const _medals = [Color(0xFF96660A), Color(0xFF666C72), Color(0xFF8C4520)];

(Color, IconData) _kindStyle(_Kind k) => switch (k) {
      _Kind.clear => (HuntColors.forest, Icons.verified_rounded),
      _Kind.start => (HuntColors.teal, Icons.sailing_rounded),
      _Kind.climb => (HuntColors.gold, Icons.trending_up_rounded),
      _Kind.join => (HuntColors.cyan, Icons.groups_rounded),
      _Kind.info => (HuntColors.gold, Icons.emoji_events_rounded),
      _Kind.attack => (HuntColors.danger, Icons.local_fire_department_rounded),
    };

// This screen turns the app-wide text scale off and sizes type from the screen
// itself, so both helpers put HuntFonts.bodyScale back.
TextStyle _title(double size, {Color color = HuntColors.parchment, FontWeight weight = FontWeight.w800, double? height}) =>
    HuntFonts.display(fontSize: size * HuntFonts.bodyScale, fontWeight: weight, color: color, height: height);

TextStyle _text(double size,
        {Color color = HuntColors.parchment, FontWeight weight = FontWeight.w700, FontStyle? style, double? height}) =>
    HuntFonts.body(
            fontSize: size * HuntFonts.bodyScale, fontWeight: weight, fontStyle: style, color: color, height: height)
        .copyWith(fontFeatures: const [FontFeature.liningFigures(), FontFeature.tabularFigures()]);

/// "CLUE 3/5" to "Clue 3/5".
String _sentence(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1).toLowerCase();

/// "Hidden Clue Images" on two lines, broken at the space nearest the middle.
String _twoLines(String s) {
  var at = -1;
  for (var i = 0; i < s.length; i++) {
    if (s[i] == ' ' && (at < 0 || (i - s.length / 2).abs() < (at - s.length / 2).abs())) at = i;
  }
  return at < 0 ? s : '${s.substring(0, at)}\n${s.substring(at + 1)}';
}

/// Draws [path] as a dashed ink line.
void _dashed(Canvas canvas, Path path, Paint paint, {double on = 7, double off = 5, double phase = 0}) {
  for (final m in path.computeMetrics()) {
    for (var d = -phase * (on + off); d < m.length; d += on + off) {
      if (d + on > 0) canvas.drawPath(m.extractPath(math.max(0, d), math.min(m.length, d + on)), paint);
    }
  }
}

double _bump(double t) => t <= 0 || t >= 1 ? 0 : math.sin(math.pi * t);

// ------------------------------------------------------------------ header
class _Header extends StatelessWidget {
  const _Header({required this.dash, required this.offline, required this.u});
  final Dashboard? dash;
  final bool offline;
  final double u;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 1100),
      curve: Curves.easeOutCubic,
      builder: (_, v, child) => Opacity(
        opacity: v,
        child: Transform.translate(offset: Offset(0, -30 * u * (1 - v)), child: child),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Row(
              children: [
                Flexible(child: BrandTitle(style: _title(46 * u, height: 1.1))),
                SizedBox(width: 20 * u),
                Container(width: 2 * u, height: 44 * u, color: HuntColors.muted.withValues(alpha: 0.6)),
                SizedBox(width: 20 * u),
                Text('Live leaderboard', style: _text(27 * u, style: FontStyle.italic, weight: FontWeight.w600)),
              ],
            ),
          ),
          SizedBox(width: 24 * u),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 600),
            transitionBuilder: (c, a) => FadeTransition(
              opacity: a,
              child: ScaleTransition(scale: a, child: c),
            ),
            child: offline
                ? _Pill(
                    key: const ValueKey('off'),
                    u: u,
                    color: HuntColors.danger,
                    text: 'Reconnecting',
                    icon: Icons.wifi_off_rounded)
                : dash != null && dash!.result.decided
                    ? MouseRegion(
                        key: ValueKey('won${dash!.result.id}'),
                        cursor: SystemMouseCursors.click,
                        child: GestureDetector(
                          onTap: WinnerLayer.replay,
                          child: _Pill(
                            u: u,
                            color: HuntColors.forest,
                            text: 'Winner revealed · play again',
                            icon: Icons.emoji_events_rounded,
                          ),
                        ),
                      )
                : dash != null && dash!.hunt.started
                    ? _Pill(
                        key: ValueKey('hunt${dash!.hunt.running}'),
                        u: u,
                        color: dash!.hunt.running ? HuntColors.seal : HuntColors.forest,
                        text: '',
                        label: GameClockText(dash!.hunt,
                            prefix: dash!.hunt.running ? 'Game time  ' : 'Hunt complete  ',
                            style: _text(21 * u, color: dash!.hunt.running ? HuntColors.cream : HuntColors.forest)),
                        icon: Icons.flag_rounded,
                        pulse: dash!.hunt.running,
                      )
                : const SizedBox.shrink(),
          ),
          SizedBox(width: 24 * u),
          if (dash != null) _GoldFound(gold: _goldFound(dash!), u: u),
        ],
      ),
    );
  }
}

/// Status tag: a strip of wax while a round is live, an ink stamp otherwise.
class _Pill extends StatelessWidget {
  const _Pill(
      {super.key,
      required this.u,
      required this.color,
      required this.text,
      this.icon,
      this.label,
      this.pulse = false});
  final double u;
  final Color color;
  final String text;
  final IconData? icon;
  final Widget? label; // instead of [text]
  final bool pulse;

  @override
  Widget build(BuildContext context) {
    final ink = pulse ? HuntColors.cream : color;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 20 * u, vertical: 8 * u),
      decoration: BoxDecoration(
        color: pulse ? color : HuntColors.panelHi,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: pulse ? HuntColors.sealDark : color, width: 1.6 * u),
        boxShadow: [
          BoxShadow(color: _shade.withValues(alpha: 0.22), blurRadius: 10 * u, offset: Offset(0, 4 * u)),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (pulse)
            _PulseDot(color: ink, size: 12 * u)
          else if (icon != null)
            Icon(icon, color: ink, size: 22 * u),
          SizedBox(width: 12 * u),
          label ?? Text(text, style: _text(21 * u, color: ink)),
        ],
      ),
    );
  }
}

class _PulseDot extends StatefulWidget {
  const _PulseDot({required this.color, required this.size});
  final Color color;
  final double size;

  @override
  State<_PulseDot> createState() => _PulseDotState();
}

class _PulseDotState extends State<_PulseDot> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1300))
        ..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (_, _) => Container(
        width: widget.size,
        height: widget.size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: widget.color.withValues(alpha: 0.4 + 0.6 * _c.value),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ team row
class _TeamRow extends StatefulWidget {
  const _TeamRow({
    required this.row,
    required this.rounds,
    required this.best,
    required this.gap,
    required this.color,
    required this.plan,
    required this.h,
    required this.loop,
  });
  final _Row row;
  final List<RoundInfo> rounds;
  final Map<int, int> best; // most gold in each round
  final String gap; // "560 behind"
  final Color color;
  final _SeaPlan plan;
  final double h;
  final Animation<double> loop;

  @override
  State<_TeamRow> createState() => _TeamRowState();
}

class _TeamRowState extends State<_TeamRow> with TickerProviderStateMixin {
  late final AnimationController _intro =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));
  late final AnimationController _flash =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1800));
  late final AnimationController _pop =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 2400));
  late final AnimationController _coins =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 2400));
  Timer? _introTimer;
  Timer? _rankTimer;
  int _delta = 0;
  int _rankDelta = 0;

  @override
  void initState() {
    super.initState();
    // Rows fly in one after another when the board first appears.
    _introTimer = Timer(Duration(milliseconds: 300 + widget.row.index * 120), () {
      if (mounted) _intro.forward();
    });
  }

  @override
  void didUpdateWidget(covariant _TeamRow old) {
    super.didUpdateWidget(old);
    final o = old.row, n = widget.row;
    if (n.team.totalScore > o.team.totalScore) {
      _delta = n.team.totalScore - o.team.totalScore;
      _pop.forward(from: 0);
      _flash.forward(from: 0);
    }
    if (n.team.completed > o.team.completed) _coins.forward(from: 0);
    if (n.position != o.position) {
      _rankDelta = o.position - n.position;
      if (_rankDelta > 0) _flash.forward(from: 0);
      _rankTimer?.cancel();
      _rankTimer = Timer(const Duration(seconds: 12), () {
        if (mounted) setState(() => _rankDelta = 0);
      });
    }
  }

  @override
  void dispose() {
    _introTimer?.cancel();
    _rankTimer?.cancel();
    _intro.dispose();
    _flash.dispose();
    _pop.dispose();
    _coins.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.row.team;
    final pos = widget.row.position;
    final plan = widget.plan;
    final u = plan.u;
    final scored = t.totalScore > 0;
    final medal = scored && pos <= 3 ? _medals[pos - 1] : null;
    final accent = medal ?? HuntColors.muted;
    final leader = scored && pos == 1;
    // Text sizes follow the row height so 3 teams or 10 teams both look right.
    final f = (widget.h / 100).clamp(0.4, 0.95 * u);
    final small = _text(21 * f, color: HuntColors.muted, weight: FontWeight.w600, height: 1.15);

    final content = Row(
      children: [
        SizedBox(
          width: _wLeft * u,
          child: Padding(
            padding: EdgeInsets.only(left: 16 * u, right: 12 * u),
            child: Row(children: [
              _PositionBadge(position: pos, medal: medal, f: f, rankDelta: _rankDelta),
              SizedBox(width: 20 * f),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      // Long names shrink to fit rather than being cut off.
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(t.teamName, maxLines: 1, style: _title(31 * f, height: 1.2)),
                        ),
                      ),
                    ]),
                    SizedBox(height: 2 * f),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(_whereabouts(t, widget.rounds), maxLines: 1, style: small),
                    ),
                  ],
                ),
              ),
            ]),
          ),
        ),
        SizedBox(
          width: plan.width,
          height: widget.h,
          child: _Lane(
            team: t,
            position: pos,
            rounds: widget.rounds,
            best: widget.best,
            color: widget.color,
            plan: plan,
            h: widget.h,
            loop: widget.loop,
          ),
        ),
        SizedBox(
          width: _wRight * u,
          child: Padding(
            padding: EdgeInsets.only(left: 12 * u, right: 18 * u),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                _Score(score: t.totalScore, f: f * 0.88, flash: _flash),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(children: [
                    GameClockText(t.clock,
                        style: t.clock.started && !t.clock.running
                            ? small.copyWith(color: HuntColors.forest, fontWeight: FontWeight.w800)
                            : small),
                    if (widget.gap.isNotEmpty) Text(', ${widget.gap}', maxLines: 1, style: small),
                  ]),
                ),
              ],
            ),
          ),
        ),
      ],
    );

    final body = Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: CustomPaint(
            painter: _RowFx(
              left: _wLeft * u,
              right: _wRight * u,
              flash: _flash,
              accent: accent,
              medal: medal != null,
              leader: leader,
            ),
          ),
        ),
        Positioned.fill(child: content),
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: _CoinsPainter(_coins, _wLeft * u + plan.x(_sailed(t, widget.rounds)), u),
            ),
          ),
        ),
        Positioned(
          // Over the shore, clear of the gold totals.
          right: (_wRight + 6) * u,
          top: 34 * f,
          child: _DeltaPopup(anim: _pop, delta: _delta, f: f),
        ),
      ],
    );

    return AnimatedBuilder(
      animation: _intro,
      child: body,
      builder: (_, child) {
        final v = Curves.easeOutCubic.transform(_intro.value);
        return Opacity(
          opacity: _intro.value.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(-160 * u * (1 - v), 0),
            child: Transform.scale(
              scale: 0.92 + 0.08 * v,
              alignment: Alignment.centerLeft,
              child: child,
            ),
          ),
        );
      },
    );
  }
}

/// Row background: paper at both ends with a wash for the top three, gold
/// water for the leader, and a flash of gold on new points.
class _RowFx extends CustomPainter {
  _RowFx({
    required this.left,
    required this.right,
    required this.flash,
    required this.accent,
    required this.medal,
    required this.leader,
  }) : super(repaint: flash);
  final double left;
  final double right;
  final Animation<double> flash;
  final Color accent;
  final bool medal;
  final bool leader;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final fl = _bump(flash.value);
    for (final side in [Rect.fromLTWH(0, 0, left, h), Rect.fromLTWH(w - right, 0, right, h)]) {
      canvas.drawRect(side, Paint()..color = HuntColors.panel);
      if (medal) {
        canvas.drawRect(side, Paint()..color = leader ? _prize.withValues(alpha: 0.42) : accent.withValues(alpha: 0.10));
      }
      canvas.drawLine(side.bottomLeft + const Offset(0, -0.5), side.bottomRight + const Offset(0, -0.5),
          Paint()..color = HuntColors.line.withValues(alpha: 0.7));
    }
    if (leader) {
      canvas.drawRect(Rect.fromLTWH(left, 0, w - left - right, h), Paint()..color = _prize.withValues(alpha: 0.24));
    }
    if (fl > 0) canvas.drawRect(Offset.zero & size, Paint()..color = _leaf.withValues(alpha: 0.35 * fl));
  }

  @override
  bool shouldRepaint(covariant _RowFx o) =>
      o.left != left || o.right != right || o.accent != accent || o.medal != medal || o.leader != leader || o.flash != flash;
}

class _PositionBadge extends StatelessWidget {
  const _PositionBadge({
    required this.position,
    required this.medal,
    required this.f,
    required this.rankDelta,
  });
  final int position;
  final Color? medal;
  final double f;
  final int rankDelta;

  @override
  Widget build(BuildContext context) {
    final d = 72 * f;
    final m = medal;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        SizedBox.square(
          dimension: d,
          child: CustomPaint(
            painter: _CoinPainter(m),
            child: Center(
              child: ClipRect(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 650),
                  transitionBuilder: (c, a) => SlideTransition(
                    position: Tween(begin: const Offset(0, 1), end: Offset.zero)
                        .animate(CurvedAnimation(parent: a, curve: Curves.easeOutBack)),
                    child: FadeTransition(opacity: a, child: c),
                  ),
                  child: Text('$position',
                      key: ValueKey(position),
                      style: _title(38 * f,
                          weight: FontWeight.w900,
                          height: 1.2,
                          color: m == null ? HuntColors.parchment : HuntColors.cream)),
                ),
              ),
            ),
          ),
        ),
        Positioned(
          right: -20 * f,
          top: -6 * f,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 500),
            transitionBuilder: (c, a) => ScaleTransition(
                scale: CurvedAnimation(parent: a, curve: Curves.easeOutBack), child: c),
            child: rankDelta == 0
                ? const SizedBox.shrink()
                : _RankChip(key: ValueKey(rankDelta), delta: rankDelta, f: f),
          ),
        ),
      ],
    );
  }
}

/// A struck coin with a milled rim; places below third get an ink ring.
class _CoinPainter extends CustomPainter {
  _CoinPainter(this.metal);
  final Color? metal;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2;
    final ring = Paint()..style = PaintingStyle.stroke;
    final m = metal;
    if (m == null) {
      canvas.drawCircle(c, r * 0.88, Paint()..color = HuntColors.panelHi);
      canvas.drawCircle(
          c,
          r * 0.88,
          ring
            ..strokeWidth = math.max(1.4, r * 0.06)
            ..color = HuntColors.muted);
      return;
    }
    canvas.drawCircle(
        c + Offset(0, r * 0.1),
        r,
        Paint()
          ..color = _shade.withValues(alpha: 0.4)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.1));
    canvas.drawCircle(c, r, Paint()..color = Color.lerp(m, Colors.black, 0.3)!);
    ring
      ..strokeWidth = math.max(1, r * 0.05)
      ..color = Color.lerp(m, HuntColors.cream, 0.55)!;
    for (var i = 0; i < 40; i++) {
      final a = i * math.pi / 20;
      final d = Offset(math.cos(a), math.sin(a));
      canvas.drawLine(c + d * r * 0.88, c + d * r * 0.97, ring);
    }
    final face = Rect.fromCircle(center: c, radius: r * 0.86);
    canvas.drawCircle(
        c,
        r * 0.86,
        Paint()
          ..shader = RadialGradient(
            center: const Alignment(-0.5, -0.6),
            radius: 1.1,
            colors: [Color.lerp(m, HuntColors.cream, 0.3)!, m, m],
            stops: const [0, 0.45, 1],
          ).createShader(face));
    canvas.drawCircle(c, r * 0.74, ring..color = HuntColors.cream.withValues(alpha: 0.5));
  }

  @override
  bool shouldRepaint(covariant _CoinPainter o) => o.metal != metal;
}

class _RankChip extends StatelessWidget {
  const _RankChip({super.key, required this.delta, required this.f});
  final int delta;
  final double f;

  @override
  Widget build(BuildContext context) {
    final up = delta > 0;
    return Container(
      padding: EdgeInsets.fromLTRB(1 * f, 0, 7 * f, 0),
      decoration: BoxDecoration(
        color: up ? HuntColors.forest : HuntColors.danger,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: HuntColors.cream, width: 1.2),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(up ? Icons.arrow_drop_up_rounded : Icons.arrow_drop_down_rounded,
            color: HuntColors.cream, size: 24 * f),
        Text('${delta.abs()}', style: _text(18 * f, color: HuntColors.cream, weight: FontWeight.w800)),
      ]),
    );
  }
}

/// "+120" and a coin that float up out of the gold total and fade away.
class _DeltaPopup extends StatelessWidget {
  const _DeltaPopup({required this.anim, required this.delta, required this.f});
  final Animation<double> anim;
  final int delta;
  final double f;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: anim,
        builder: (_, _) {
          final t = anim.value;
          if (t <= 0 || t >= 1) return const SizedBox.shrink();
          final rise = Curves.easeOutCubic.transform(t);
          final scale = Curves.elasticOut.transform((t / 0.35).clamp(0.0, 1.0));
          final fade = t < 0.7 ? 1.0 : 1 - (t - 0.7) / 0.3;
          return Opacity(
            opacity: fade.clamp(0.0, 1.0),
            child: Transform.translate(
              offset: Offset(0, -46 * f * rise),
              child: Transform.scale(
                scale: 0.4 + 0.6 * scale,
                child: Container(
                  padding: EdgeInsets.symmetric(horizontal: 12 * f),
                  decoration: BoxDecoration(
                    color: HuntColors.seal,
                    borderRadius: BorderRadius.circular(3),
                    boxShadow: [
                      BoxShadow(
                          color: _shade.withValues(alpha: 0.35), blurRadius: 10 * f, offset: Offset(0, 4 * f)),
                    ],
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Text('+$delta',
                        style: _text(38 * f, color: HuntColors.cream, weight: FontWeight.w800, height: 1.2)),
                    SizedBox(width: 8 * f),
                    GoldCoin(size: 32 * f),
                  ]),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _Score extends StatelessWidget {
  const _Score({required this.score, required this.f, required this.flash});
  final int score;
  final double f;
  final Animation<double> flash;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: flash,
      builder: (_, _) {
        final b = _bump(flash.value);
        return Transform.scale(
          scale: 1 + 0.28 * b,
          alignment: Alignment.centerRight,
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: score.toDouble()),
            duration: const Duration(milliseconds: 2000),
            curve: Curves.easeOutExpo,
            builder: (_, v, _) => FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                GoldCoin(size: 47 * f),
                SizedBox(width: 9 * f),
                Text('${v.round()}',
                    style: _text(54 * f,
                        weight: FontWeight.w800,
                        height: 1.1,
                        color: Color.lerp(HuntColors.gold, HuntColors.seal, b)!)),
              ]),
            ),
          ),
        );
      },
    );
  }
}

// ------------------------------------------------------------------ banner
/// Full-screen celebration: a sunburst, wax and gold confetti and a big notice.
class _Banner extends StatelessWidget {
  const _Banner(
      {super.key, required this.event, required this.anim, required this.spin, required this.u});
  final _Event event;
  final Animation<double> anim;
  final Animation<double> spin;
  final double u;

  @override
  Widget build(BuildContext context) {
    final (color, icon) = _kindStyle(event.kind);
    final card = Container(
      padding: EdgeInsets.all(9 * u),
      decoration: BoxDecoration(
        color: HuntColors.panelHi,
        border: Border.all(color: HuntColors.goldDark, width: 4 * u),
        boxShadow: [
          BoxShadow(color: _shade.withValues(alpha: 0.5), blurRadius: 50 * u, offset: Offset(0, 18 * u)),
        ],
      ),
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: 76 * u, vertical: 30 * u),
        decoration: BoxDecoration(
            border: Border.all(color: HuntColors.goldDark.withValues(alpha: 0.6), width: 1.4 * u)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            RoundBadge(number: event.title.length, icon: icon, size: 124 * u),
            SizedBox(height: 12 * u),
            Text(event.title, style: _title(74 * u, color: HuntColors.seal, weight: FontWeight.w900, height: 1.2)),
            SizedBox(height: 6 * u),
            Text(event.team, style: _title(50 * u, height: 1.25)),
            SizedBox(height: 18 * u),
            Container(
              padding: EdgeInsets.symmetric(horizontal: 28 * u, vertical: 8 * u),
              decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3)),
              child: Text(event.detail, style: _text(32 * u, color: HuntColors.cream)),
            ),
          ],
        ),
      ),
    );

    return IgnorePointer(
      child: AnimatedBuilder(
        animation: anim,
        // Long team names shrink the notice rather than running off the screen.
        child: Padding(padding: EdgeInsets.all(40 * u), child: FittedBox(fit: BoxFit.scaleDown, child: card)),
        builder: (_, child) {
          final t = anim.value;
          final enter = Curves.easeOutBack.transform((t / 0.14).clamp(0.0, 1.0));
          final exit = Curves.easeInCubic.transform(((t - 0.86) / 0.14).clamp(0.0, 1.0));
          final o = ((t / 0.08).clamp(0.0, 1.0) * (1 - exit)).clamp(0.0, 1.0);
          return Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: HuntColors.deep.withValues(alpha: 0.82 * o)),
              Opacity(
                opacity: o,
                child: AnimatedBuilder(
                  animation: spin,
                  builder: (_, _) => CustomPaint(painter: _RaysPainter(spin.value, _leaf, enter)),
                ),
              ),
              CustomPaint(painter: _ConfettiPainter(t)),
              Center(
                child: Opacity(
                  opacity: o,
                  child: Transform.scale(
                    scale: 0.3 + 0.7 * enter + 0.1 * exit,
                    child: Transform.rotate(angle: (1 - enter) * -0.08, child: child),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _RaysPainter extends CustomPainter {
  _RaysPainter(this.t, this.color, this.grow);
  final double t;
  final Color color;
  final double grow;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.longestSide * 0.8 * grow.clamp(0.0, 1.2);
    if (r <= 0) return;
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate(t * 2 * math.pi * 3);
    final paint = Paint()
      ..shader = RadialGradient(colors: [
        color.withValues(alpha: 0.38),
        color.withValues(alpha: 0),
      ]).createShader(Rect.fromCircle(center: Offset.zero, radius: r));
    const n = 18;
    for (var i = 0; i < n; i++) {
      final a = i * 2 * math.pi / n;
      final path = Path()
        ..moveTo(0, 0)
        ..lineTo(math.cos(a - 0.06) * r, math.sin(a - 0.06) * r)
        ..lineTo(math.cos(a + 0.06) * r, math.sin(a + 0.06) * r)
        ..close();
      canvas.drawPath(path, paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _RaysPainter o) => o.t != t || o.grow != grow || o.color != color;
}

class _ConfettiPainter extends CustomPainter {
  _ConfettiPainter(this.t);
  final double t;

  static final _bits = List.generate(140, (i) {
    final r = math.Random(i * 104729 + 11);
    return (
      angle: -math.pi / 2 + (r.nextDouble() - 0.5) * math.pi * 1.5,
      speed: 0.5 + r.nextDouble() * 0.9,
      spin: (r.nextDouble() - 0.5) * 20,
      w: 6 + r.nextDouble() * 8,
      h: 3 + r.nextDouble() * 5,
      tint: i % 5,
    );
  });

  static const _colors = [
    HuntColors.seal,
    _leaf,
    HuntColors.forest,
    HuntColors.sealHi,
    HuntColors.cyan,
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final p = (t / 0.85).clamp(0.0, 1.0);
    if (p <= 0 || p >= 1) return;
    final c = size.center(Offset.zero);
    final reach = size.shortestSide * 0.95;
    final scale = size.width / 1600;
    final paint = Paint();
    for (final b in _bits) {
      final d = reach * b.speed * Curves.easeOutCubic.transform(p);
      final pos = c +
          Offset(math.cos(b.angle) * d * 1.3, math.sin(b.angle) * d + size.height * 0.9 * p * p);
      final fadeIn = ((p - 0.02) / 0.06).clamp(0.0, 1.0);
      paint.color = _colors[b.tint].withValues(alpha: (fadeIn * (1 - p * p)).clamp(0.0, 1.0));
      canvas.save();
      canvas.translate(pos.dx, pos.dy);
      canvas.rotate(b.spin * p);
      canvas.drawRect(
          Rect.fromCenter(
              center: Offset.zero,
              width: b.w * scale * 1.5,
              height: b.h * scale * 1.5 * (0.4 + 0.6 * math.cos(b.spin * p * 2).abs())),
          paint);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _ConfettiPainter o) => o.t != t;
}

// ------------------------------------------------------------------ ticker
/// Bottom news ticker: recent events and live facts, scrolling forever.
class _FeedTicker extends StatefulWidget {
  const _FeedTicker({required this.items, required this.u});
  final List<_Event> items;
  final double u;

  @override
  State<_FeedTicker> createState() => _FeedTickerState();
}

class _FeedTickerState extends State<_FeedTicker> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final _offset = ValueNotifier<double>(0);
  Duration _last = Duration.zero;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((e) {
      final dt = (e - _last).inMicroseconds / 1e6;
      _last = e;
      _offset.value += dt * 110 * widget.u;
    })
      ..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _offset.dispose();
    super.dispose();
  }

  TextSpan _span() {
    final u = widget.u;
    final base = _text(23 * u, weight: FontWeight.w600);
    final children = <InlineSpan>[];
    for (final e in widget.items) {
      final (color, icon) = _kindStyle(e.kind);
      children.add(TextSpan(
        text: String.fromCharCode(icon.codePoint),
        style: TextStyle(
            fontFamily: icon.fontFamily, package: icon.fontPackage, fontSize: 25 * u, color: color),
      ));
      children.add(TextSpan(text: '  ${e.text}', style: base));
      children.add(TextSpan(text: '        ·        ', style: base.copyWith(color: HuntColors.muted)));
    }
    return TextSpan(children: children);
  }

  @override
  Widget build(BuildContext context) {
    final u = widget.u;
    return Container(
      height: 58 * u,
      decoration: BoxDecoration(
        color: HuntColors.panel,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: HuntColors.muted, width: 1.4),
        boxShadow: [
          BoxShadow(color: _shade.withValues(alpha: 0.2), blurRadius: 12 * u, offset: Offset(0, 4 * u)),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        children: [
          Container(
            padding: EdgeInsets.symmetric(horizontal: 22 * u),
            color: HuntColors.seal,
            alignment: Alignment.center,
            child: Row(children: [
              _PulseDot(color: HuntColors.cream, size: 11 * u),
              SizedBox(width: 10 * u),
              Text("Ship's log", style: _text(22 * u, color: HuntColors.cream)),
            ]),
          ),
          Expanded(
            child: ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (r) => const LinearGradient(
                colors: [Colors.transparent, Colors.white, Colors.white, Colors.transparent],
                stops: [0, 0.04, 0.96, 1],
              ).createShader(r),
              child: ClipRect(
                child: CustomPaint(
                  size: Size.infinite,
                  painter: _MarqueePainter(_offset, _span()),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MarqueePainter extends CustomPainter {
  _MarqueePainter(this.offset, this.span) : super(repaint: offset);
  final ValueNotifier<double> offset;
  final TextSpan span;
  TextPainter? _tp;

  @override
  void paint(Canvas canvas, Size size) {
    final tp = _tp ??= TextPainter(text: span, textDirection: TextDirection.ltr)..layout();
    if (tp.width <= 0) return;
    final cycle = tp.width;
    final o = offset.value % cycle;
    final y = (size.height - tp.height) / 2;
    for (var x = -o; x < size.width; x += cycle) {
      tp.paint(canvas, Offset(x, y));
    }
  }

  @override
  bool shouldRepaint(covariant _MarqueePainter o) => o.span != span;
}
