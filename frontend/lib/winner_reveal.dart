import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'admin_screen.dart' show roundIcon;
import 'api.dart';
import 'sabotage_layer.dart';
import 'store.dart';
import 'theme.dart';
import 'widgets.dart' show GoldCoin;

const _leaf = Color(0xFFE8B84A);
const _leafHi = Color(0xFFFFEDB3);
const _leafDeep = Color(0xFFB57A17);

/// What finishing each round proves about a team: the medal it earns, and why.
const roundHonours = <int, (String, String)>{
  1: ('Golden ears', 'Heard the words hidden in Morse code'),
  2: ('Eagle eyes', 'Saw what the pictures were hiding'),
  3: ('Master codebreaker', 'Broke five ciphers and cracked the vault'),
  4: ('Maze runner', 'Escaped three mazes that kept moving'),
  5: ('Lightning mind', 'Faced 20 questions at 6 seconds each'),
  6: ('Mind\'s eye', 'Read solid shapes from their shadows'),
  7: ('Market shark', 'Traded and survived the Black Market'),
  8: ('Ghost hunter', 'Tracked the beacons to the Ghost Room'),
  9: ('One crew', 'Solved together what no one could alone'),
  10: ('Silver tongue', 'Talked five AI guards out of their passwords'),
};

/// Icons of the awards every team gets (backend awards.py).
const _awardIcons = <String, IconData>{
  'decoder': Icons.lock_open_rounded,
  'saboteur': Icons.local_fire_department_rounded,
  'funniest': Icons.sentiment_very_satisfied_rounded,
  'ghost': Icons.directions_run_rounded,
  'keys': Icons.groups_rounded,
  'rapid': Icons.bolt_rounded,
  'maze': Icons.explore_rounded,
  'shadow': Icons.psychology_rounded,
  'talker': Icons.record_voice_over_rounded,
  'hints': Icons.map_rounded,
  'jobs': Icons.construction_rounded,
  'lookout': Icons.visibility_rounded,
  'storm': Icons.thunderstorm_rounded,
  'chatty': Icons.forum_rounded,
  'grit': Icons.fitness_center_rounded,
  'finest': Icons.star_rounded,
  'brave': Icons.sailing_rounded,
};

/// Wraps the whole app (MaterialApp.builder) and plays the end of the hunt over
/// whatever screen is open:
///  * a team that finishes its last round is told, on its own screens, only the
///    place it finished in and its gold: never who is winning or who won;
///  * the TV plays that team's finale, chest still shut, and moves on by itself;
///  * once the winner is decided, the TV alone sees the chest open.
/// The TV goes on to the medals: what that team achieved in each round. The
/// winner's show ends on the awards, where every team is honoured for something.
/// It only reads the standings those screens already fetch.
class WinnerLayer extends StatefulWidget {
  const WinnerLayer({super.key, required this.child});
  final Widget child;

  static final _replay = ValueNotifier<int>(0);

  /// Plays the winner reveal again, on the TV.
  static void replay() => _replay.value++;

  @override
  State<WinnerLayer> createState() => _WinnerLayerState();
}

class _WinnerLayerState extends State<WinnerLayer> {
  RevealData? _show;
  String? _seenOnTv;
  final _finalesOnTv = <String>{}; // also kept in the browser, so a reload does not repeat them

  @override
  void initState() {
    super.initState();
    HuntApi.latest.addListener(_check);
    SabotageLayer.suspended.addListener(_screenChanged);
    WinnerLayer._replay.addListener(_again);
  }

  @override
  void dispose() {
    HuntApi.latest.removeListener(_check);
    SabotageLayer.suspended.removeListener(_screenChanged);
    WinnerLayer._replay.removeListener(_again);
    super.dispose();
  }

  bool get _tv => SabotageLayer.suspended.value;

  /// The TV board opened or closed. That happens mid-build, so wait a frame.
  void _screenChanged() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _show != null && _show!.tv != _tv) setState(() => _show = null);
      });

  void _check() {
    final d = HuntApi.latest.value;
    if (!mounted || d == null) return;
    // The winner was taken back (hunt reopened or reset) while on show.
    if (_show != null && !_show!.finale && _show!.id != d.result.id) setState(() => _show = null);

    final me = HuntApi.me?.code;
    if (_tv) {
      if (!d.result.decided) return _finaleOnTv(d);
      if (_seenOnTv == d.result.id) return;
      _seenOnTv = d.result.id;
      setState(() => _show = RevealData.result(d));
      return;
    }
    if (HuntApi.token == null || me == null || HuntApi.isAdmin) return;
    final mine = d.teams.where((t) => t.code == me).firstOrNull;
    if (mine == null || !mine.finished) return;
    final id = '${mine.clock.seconds}';
    if (storeGet('hunt_finale_$me') == id) return;
    storeSet('hunt_finale_$me', id);
    setState(() => _show = RevealData.finished(mine));
  }

  /// The TV celebrates each team that finishes its last round, one at a time:
  /// the next one waits for a later refresh while a show is on.
  void _finaleOnTv(Dashboard d) {
    if (_show != null) return;
    for (final t in d.teams.where((t) => t.finished && !t.isTest)) {
      final key = 'hunt_tv_finale_${t.code}', id = '${t.clock.seconds}';
      if (!_finalesOnTv.add('$key $id') || storeGet(key) == id) continue;
      storeSet(key, id);
      setState(() => _show = RevealData.finale(d, t));
      return;
    }
  }

  void _again() {
    final d = HuntApi.latest.value;
    if (d == null || !d.result.decided || !_tv) return;
    setState(() => _show = RevealData.result(d));
  }

  @override
  Widget build(BuildContext context) => Stack(textDirection: TextDirection.ltr, children: [
        Positioned.fill(child: widget.child),
        if (_show != null)
          Positioned.fill(
            child: WinnerReveal(
              key: ObjectKey(_show),
              data: _show!,
              onClose: () => setState(() => _show = null),
            ),
          ),
      ]);
}

/// Everything one reveal shows.
class RevealData {
  RevealData._({
    required this.id,
    required this.tv,
    required this.finale,
    required this.eyebrow,
    required this.names,
    required this.stats,
    required this.footer,
    required this.runnersUp,
    required this.medals,
    this.awards = const [],
    this.headline = 'Every trial is done',
  });

  final String id;
  final bool tv;
  final bool finale; // the team is done but the winner is not decided yet
  final String eyebrow;
  final List<String> names;
  final String stats;
  final String footer;
  final List<(int, String, int, bool)> runnersUp; // place, team, gold, stopped short of a winner that finished
  final List<Medal> medals; // one per round, in order
  final List<Award> awards; // may still be on their way when the show starts
  final String headline; // over the shut chest

  /// A round counts once any of [teams] finished it. Level winners scored
  /// differently round by round, so points are shown for a single team only.
  static List<Medal> _medals(List<TeamStanding> teams) => [
        for (final n in roundHonours.keys)
          if ([for (final t in teams) ...t.rounds.where((p) => p.round == n)] case final played when played.isNotEmpty)
            Medal(n, played.any((p) => p.status == 'completed'), teams.length == 1 ? played.first.score : null),
      ];

  static String _stats(TeamStanding t) =>
      '${t.totalScore} gold coins${t.clock.started ? '   ·   ${clockLabel(t.clock.seconds)}' : ''}';

  /// On the team's own screens. Everything else about the outcome is the TV's.
  factory RevealData.finished(TeamStanding me) => RevealData._(
        id: 'finale',
        tv: false,
        finale: true,
        eyebrow: 'Your hunt is complete',
        headline: finishLine(me),
        names: [me.teamName],
        stats: 'with ${me.totalScore} gold coins',
        footer: '',
        runnersUp: const [],
        medals: const [],
      );

  /// On the TV, when one team is done and others are still playing.
  factory RevealData.finale(Dashboard d, TeamStanding me) => RevealData._(
        id: 'finale',
        tv: true,
        finale: true,
        eyebrow: 'A crew has reached the treasure',
        names: [me.teamName],
        stats: _stats(me),
        footer: switch (d.result.waiting) {
          _ when d.finalCall?.code == me.code && d.finalCall!.running =>
            'If no other crew reaches Round 10 within ${(d.finalCall!.left / 60).ceil()} minutes, this crew wins.',
          0 => 'The winner is about to be revealed.',
          1 => 'One crew is still at sea. If it finishes, most gold wins.',
          final n => '$n crews are still at sea. Among those that finish, most gold wins.',
        },
        runnersUp: const [],
        medals: _medals([me]),
      );

  /// On the TV, once the winner is decided.
  factory RevealData.result(Dashboard d) {
    final byCode = {for (final t in d.teams) t.code: t};
    final placed = [
      for (final (code, place) in d.result.places)
        if (byCode[code] case final t?) (place, t),
    ];
    final winners = [for (final (p, t) in placed) if (p == 1) t];
    // Finishers rank first, so a team that did not finish may hold more gold.
    bool short(TeamStanding t) => !t.finished && winners.any((w) => w.finished);
    return RevealData._(
      id: d.result.id,
      tv: true,
      finale: false,
      eyebrow: 'The treasure goes to',
      names: [for (final t in winners) t.teamName],
      stats: winners.length == 1 ? _stats(winners.first) : '${winners.first.totalScore} gold coins each',
      footer: '',
      runnersUp: [for (final (p, t) in placed) if (p > 1) (p, t.teamName, t.totalScore, short(t))].take(2).toList(),
      medals: _medals(winners),
      awards: d.result.awards,
    );
  }
}

/// One round on the medals page.
class Medal {
  const Medal(this.round, this.earned, this.score);
  final int round;
  final bool earned;
  final int? score;
}

/// "You finished 1st": the order teams crossed the line in, not who is winning.
String finishLine(TeamStanding t) =>
    t.finishPlace == null ? 'You finished' : 'You finished ${ordinal(t.finishPlace!)}';

String ordinal(int n) {
  if (n % 100 >= 11 && n % 100 <= 13) return '${n}th';
  return switch (n % 10) { 1 => '${n}st', 2 => '${n}nd', 3 => '${n}rd', _ => '${n}th' };
}

/// The full-screen show: on the TV third and second place come first; then the
/// chest shakes, bursts open, and WINNER is struck letter by letter in gold.
/// Then the medals: what the team achieved in each round, one after another.
/// Last, after the winner's medals, an award for every team.
class WinnerReveal extends StatefulWidget {
  const WinnerReveal({super.key, required this.data, required this.onClose});
  final RevealData data;
  final VoidCallback onClose;

  @override
  State<WinnerReveal> createState() => _WinnerRevealState();
}

class _WinnerRevealState extends State<WinnerReveal> with SingleTickerProviderStateMixin {
  final _t = ValueNotifier<double>(0); // seconds since the show began
  late final Ticker _ticker;

  RevealData get d => widget.data;

  /// Third then second place, each on stage for [_placeFor] seconds (TV only).
  late final _places = d.tv ? d.runnersUp.reversed.toList() : const <(int, String, int, bool)>[];
  static const _placeFor = 2.6;
  static const _introFor = 2.4;
  late final double _chestAt = _introFor + _places.length * _placeFor;
  late final double _openAt = _chestAt + 2.6;

  /// When the medals take over the stage, on their own or by a tap.
  late double _medalsAt = d.finale ? _chestAt + 8 : _openAt + 9;
  static const _medalEvery = 0.55;
  double get _allMedalsIn => _medalsAt + 1.2 + d.medals.length * _medalEvery;

  void _tap() {
    final t = _t.value;
    if (d.medals.isNotEmpty && t < _medalsAt) {
      if (t > (d.finale ? _chestAt : _openAt) + 2) _medalsAt = t;
    } else if (t > (d.medals.isEmpty ? _openAt + 2 : _allMedalsIn)) {
      if (_awards.isEmpty) return widget.onClose();
      final at = _awardsAt;
      if (at == null) {
        _awardsAt = t;
      } else if (t > at + 1.2 + _awards.length * _awardEvery) {
        widget.onClose();
      }
    }
  }

  /// The awards take the stage last, once the medals have been up for a while.
  late List<Award> _awards = d.awards;
  double? _awardsAt;
  static const _awardEvery = 0.9;

  /// The server may need some seconds to work out the awards.
  void _fetchAwards() {
    final r = HuntApi.latest.value?.result;
    if (_awards.isEmpty && !d.finale && r != null && r.id == d.id) _awards = r.awards;
  }

  @override
  void initState() {
    super.initState();
    HuntApi.latest.addListener(_fetchAwards);
    _ticker = createTicker((e) {
      _t.value = e.inMicroseconds / 1e6;
      if (_awardsAt == null && _awards.isNotEmpty && _t.value > _allMedalsIn + 7) _awardsAt = _t.value;
      // Nobody taps the TV: a team's finale gives the standings back by itself.
      if (d.tv && d.finale && _t.value > _allMedalsIn + 6) {
        _ticker.stop();
        widget.onClose();
      }
    })..start();
  }

  @override
  void dispose() {
    HuntApi.latest.removeListener(_fetchAwards);
    _ticker.dispose();
    _t.dispose();
    super.dispose();
  }

  /// 0 to 1 while time runs from [from] for [secs].
  static double _p(double t, double from, double secs, [Curve c = Curves.easeOutCubic]) =>
      c.transform(((t - from) / secs).clamp(0.0, 1.0));

  @override
  Widget build(BuildContext context) {
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.noScaling),
      child: Material(
        type: MaterialType.transparency,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _tap,
          child: LayoutBuilder(builder: (context, box) {
            final size = box.biggest;
            final narrow = size.width < size.height;
            // Everything is laid out on one fixed stage, scaled to the screen.
            final stage = narrow ? const Size(620, 1060) : const Size(1280, 910);
            final s = math.min(size.width / stage.width, size.height / stage.height);
            final chest = narrow ? const Offset(310, 340) : const Offset(640, 280);
            final origin = Offset((size.width - stage.width * s) / 2, (size.height - stage.height * s) / 2);
            final light = origin + chest * s;
            return AnimatedBuilder(
              animation: _t,
              builder: (_, _) {
                final t = _t.value;
                final since = d.finale ? -1.0 : t - _openAt;
                final medals = d.medals.isEmpty ? -1.0 : t - _medalsAt; // seconds into the medals
                final awards = _awardsAt == null ? -1.0 : t - _awardsAt!;
                final rain = Positioned.fill(
                  child: IgnorePointer(child: CustomPaint(painter: _CoinRain(since: since, from: light, s: s))),
                );
                return Opacity(
                  opacity: _p(t, 0, 0.7),
                  child: Stack(clipBehavior: Clip.hardEdge, children: [
                    Positioned.fill(child: CustomPaint(painter: _NightPainter(t: t, since: since, light: light, s: s))),
                    if (medals > 0) rain, // behind the medals, so they stay readable
                    Positioned(
                      left: origin.dx,
                      top: origin.dy,
                      width: stage.width * s,
                      height: stage.height * s,
                      child: FittedBox(
                        child: SizedBox.fromSize(size: stage, child: Stack(clipBehavior: Clip.none, children: [
                          if (medals < 0.6)
                            Positioned.fill(
                              child: Opacity(
                                opacity: 1 - _p(medals, 0, 0.6),
                                child: _stage(t, since, stage, chest, narrow),
                              ),
                            ),
                          if (medals > 0 && awards < 0.6)
                            Positioned.fill(
                              child: Opacity(opacity: 1 - _p(awards, 0, 0.6), child: _medalStage(medals, narrow)),
                            ),
                          if (awards > 0) Positioned.fill(child: _awardStage(awards, narrow)),
                          if (t > (d.finale ? _chestAt : _openAt) + 4)
                            Positioned(
                              right: 0,
                              top: 0,
                              child: IconButton(
                                onPressed: widget.onClose,
                                iconSize: 38,
                                color: HuntColors.cream.withValues(alpha: 0.75),
                                icon: const Icon(Icons.close_rounded, semanticLabel: 'Close'),
                              ),
                            ),
                        ])),
                      ),
                    ),
                    if (medals <= 0) rain,
                    if (since > 0 && since < 0.8)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: ColoredBox(color: _leafHi.withValues(alpha: 0.85 * (1 - _p(since, 0, 0.8)))),
                        ),
                      ),
                  ]),
                );
              },
            );
          }),
        ),
      ),
    );
  }

  Widget _stage(double t, double since, Size stage, Offset chest, bool narrow) {
    final children = <Widget>[];
    void line(double y, double h, Widget child, {double opacity = 1, double dy = 0, double scale = 1}) {
      if (opacity <= 0) return;
      children.add(Positioned(
        left: 24,
        right: 24,
        top: y + dy,
        height: h,
        child: Opacity(
          opacity: opacity.clamp(0.0, 1.0),
          child: Transform.scale(scale: scale, child: Center(child: FittedBox(fit: BoxFit.scaleDown, child: child))),
        ),
      ));
    }

    // Opening line.
    final introOut = 1 - _p(t, _introFor - 0.4, 0.4);
    line(
      stage.height * 0.40,
      130,
      Text(d.finale ? 'Final trial complete' : 'The hunt is over',
          style: HuntFonts.display(fontSize: narrow ? 50 : 84, fontWeight: FontWeight.w800, color: HuntColors.cream)),
      opacity: _p(t, 0.5, 0.8) * introOut,
      scale: 0.9 + 0.1 * _p(t, 0.5, 2),
    );

    // Third and second place, one at a time.
    for (var i = 0; i < _places.length; i++) {
      final (place, name, score, short) = _places[i];
      final at = _introFor + i * _placeFor;
      final o = _p(t, at, 0.45) * (1 - _p(t, at + _placeFor - 0.4, 0.4));
      final rise = 40 * (1 - _p(t, at, 0.6));
      line(
          stage.height * 0.26,
          76,
          Text('${ordinal(place)} place',
              style: HuntFonts.body(fontSize: 52, fontStyle: FontStyle.italic, color: _leaf)),
          opacity: o,
          dy: rise);
      line(stage.height * 0.36, 150,
          Text(name, style: HuntFonts.display(fontSize: 104, fontWeight: FontWeight.w800, color: HuntColors.cream)),
          opacity: o, dy: rise, scale: 0.85 + 0.15 * _p(t, at, 0.6, Curves.easeOutBack));
      line(stage.height * 0.55, 60,
          Row(mainAxisSize: MainAxisSize.min, children: [
            const GoldCoin(size: 48),
            const SizedBox(width: 14),
            Text('$score gold coins${short ? '  ·  did not finish' : ''}', style: HuntFonts.body(fontSize: 42, fontWeight: FontWeight.w600, color: HuntColors.cream)),
          ]),
          opacity: o, dy: rise);
    }

    // The chest: drops in, rattles harder and harder, then flies open.
    final arrive = _p(t, _chestAt, 0.7, Curves.easeOutBack);
    if (t > _chestAt) {
      final wait = t - _chestAt - 0.7;
      var force = 0.0;
      if (d.finale) {
        final beat = wait % 3.2; // locked: a short rattle now and then
        if (wait > 0 && beat < 0.7) force = 0.5 * math.sin(beat / 0.7 * math.pi);
      } else if (since < 0 && wait > 0) {
        force = 0.25 + 0.75 * (wait / (_openAt - _chestAt - 0.7)).clamp(0.0, 1.0);
      }
      final open = since <= 0 ? 0.0 : _p(since, 0, 0.55, Curves.easeOutBack);
      const w = 330.0, h = 270.0;
      children.add(Positioned(
        left: chest.dx - w / 2 + math.sin(t * 61) * 7 * force,
        top: chest.dy - h / 2 - 60 * (1 - arrive),
        width: w,
        height: h,
        child: Opacity(
          opacity: _p(t, _chestAt, 0.4),
          child: Transform.rotate(
            angle: math.sin(t * 47) * 0.045 * force,
            child: Transform.scale(
              scale: (0.6 + 0.4 * arrive) * (1 + 0.12 * (since > 0 ? math.exp(-since * 5) : 0)),
              child: CustomPaint(painter: _ChestPainter(open: open, strain: d.finale ? 0 : force)),
            ),
          ),
        ),
      ));
    }

    // From here on everything counts from the chest: open, or just arrived.
    final a = d.finale ? t - _chestAt - 0.6 : since;
    final y = narrow ? 500.0 : 425.0;
    line(narrow ? 70 : 30, 58,
        Text(d.eyebrow, style: HuntFonts.body(fontSize: narrow ? 36 : 42, fontStyle: FontStyle.italic, color: HuntColors.cream)),
        opacity: _p(a, 0.2, 0.6));
    if (d.finale) {
      line(y + 20, 90,
          Text(d.headline,
              style: HuntFonts.display(fontSize: narrow ? 46 : 70, fontWeight: FontWeight.w800, color: _leaf)),
          opacity: _p(a, 0.4, 0.6));
    } else {
      line(y, narrow ? 130 : 160, _winnerWord(since, narrow), opacity: since > 0 ? 1 : 0);
    }
    final base = narrow ? y + 140 : y + 160;
    line(base, 100,
        Text(d.names.join('  &  '),
            style: HuntFonts.display(fontSize: narrow ? 62 : 76, fontWeight: FontWeight.w800, color: HuntColors.cream, height: 1.2)),
        opacity: _p(a, d.finale ? 0.8 : 1.5, 0.6), dy: 26 * (1 - _p(a, d.finale ? 0.8 : 1.5, 0.7)));
    line(base + 104, 52,
        Text(d.stats, style: HuntFonts.body(fontSize: 36, fontWeight: FontWeight.w700, color: _leaf)
            .copyWith(fontFeatures: const [FontFeature.liningFigures()])),
        opacity: _p(a, d.finale ? 1.2 : 2.1, 0.6));

    var foot = base + 176;
    if (d.runnersUp.isNotEmpty) {
      final cards = [for (final r in d.runnersUp) _runnerUp(r)];
      line(
        foot,
        narrow ? 150 : 72,
        narrow
            ? Column(mainAxisSize: MainAxisSize.min, children: [
                for (final c in cards) Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: c),
              ])
            : Row(mainAxisSize: MainAxisSize.min, children: [
                for (final c in cards) Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: c),
              ]),
        opacity: _p(a, 2.8, 0.6),
        dy: 20 * (1 - _p(a, 2.8, 0.7)),
      );
      foot += narrow ? 156 : 0;
    }
    if (d.footer.isNotEmpty) {
      final under = d.runnersUp.isNotEmpty && !narrow;
      children.add(Positioned(
        left: 24,
        right: 24,
        top: under ? null : foot,
        bottom: under ? 22 : null,
        child: Opacity(
          opacity: _p(a, d.finale ? 1.6 : 3.3, 0.6),
          child: Text(d.footer,
              textAlign: TextAlign.center,
              style: HuntFonts.body(fontSize: narrow ? 27 : 28, fontStyle: FontStyle.italic, color: HuntColors.cream, height: 1.25)),
        ),
      ));
    }
    return Stack(clipBehavior: Clip.none, children: children);
  }

  /// The second act: a medal for every round, pinned up one at a time.
  Widget _medalStage(double m, bool narrow) {
    final cols = narrow ? 2 : 5;
    final gap = narrow ? 10.0 : 16.0;
    final cards = [
      for (var i = 0; i < d.medals.length; i++)
        Expanded(child: _medalCard(d.medals[i], m - 0.9 - i * _medalEvery, narrow)),
    ];
    Widget head(double h, Widget child) => SizedBox(height: h, child: FittedBox(fit: BoxFit.scaleDown, child: child));
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: narrow ? 10 : 24),
      child: Column(children: [
        Opacity(
          opacity: _p(m, 0.4, 0.6),
          child: Column(children: [
            const SizedBox(height: 6),
            head(narrow ? 44 : 50,
                Text(d.finale ? 'Every trial is done' : (d.names.length > 1 ? 'Winners' : 'Winner'),
                    style: HuntFonts.display(fontSize: narrow ? 40 : 48, fontWeight: FontWeight.w900, color: _leaf))),
            head(narrow ? 62 : 80,
                Text(d.names.join('  &  '),
                    style: HuntFonts.display(
                        fontSize: narrow ? 52 : 68, fontWeight: FontWeight.w800, color: HuntColors.cream, height: 1.2))),
            head(narrow ? 36 : 42,
                Text('What this crew proved, trial by trial',
                    style: HuntFonts.body(fontSize: narrow ? 27 : 32, fontStyle: FontStyle.italic, color: HuntColors.cream))),
          ]),
        ),
        SizedBox(height: narrow ? 12 : 20),
        for (var i = 0; i < cards.length; i += cols)
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: gap),
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (var k = i; k < i + cols; k++) ...[
                  if (k > i) SizedBox(width: gap),
                  if (k < cards.length) cards[k] else const Spacer(),
                ],
              ]),
            ),
          ),
      ]),
    );
  }

  Widget _medalCard(Medal medal, double since, bool narrow) {
    final (title, line) = roundHonours[medal.round]!;
    final on = medal.earned;
    final ink = on ? HuntColors.parchment : HuntColors.muted;
    final size = narrow ? 62.0 : 104.0;
    final coin = Transform.scale(
      scale: 0.3 + 0.7 * _p(since, 0.1, 0.6, Curves.elasticOut),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: on ? const RadialGradient(center: Alignment(-0.4, -0.5), colors: [_leafHi, _leaf, _leafDeep]) : null,
          color: on ? null : HuntColors.line,
          border: Border.all(color: on ? _leafDeep : HuntColors.muted, width: narrow ? 3 : 4),
        ),
        child: Icon(on ? roundIcon(medal.round) : Icons.lock_outline_rounded,
            size: size * 0.54, color: on ? HuntColors.sealDark : HuntColors.muted),
      ),
    );
    final align = narrow ? TextAlign.left : TextAlign.center;
    final words = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: narrow ? CrossAxisAlignment.start : CrossAxisAlignment.center,
      children: [
        Text('Round ${medal.round}',
            style: HuntFonts.body(fontSize: narrow ? 19 : 22, fontStyle: FontStyle.italic, color: HuntColors.muted, height: 1.1)),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(title,
              style: HuntFonts.display(fontSize: narrow ? 23 : 27, fontWeight: FontWeight.w800, color: ink, height: 1.25)),
        ),
        const SizedBox(height: 3),
        Text(on ? line : 'Not finished',
            textAlign: align,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: HuntFonts.body(fontSize: narrow ? 20 : 23, color: ink, height: 1.12)),
        if (on && medal.score != null) ...[
          const SizedBox(height: 4),
          Text('${medal.score} gold coins',
              style: HuntFonts.body(fontSize: narrow ? 21 : 25, fontWeight: FontWeight.w800, color: HuntColors.gold, height: 1.1)),
        ],
      ],
    );
    return Opacity(
      opacity: _p(since, 0, 0.35),
      child: Transform.translate(
        offset: Offset(0, 30 * (1 - _p(since, 0, 0.5))),
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: narrow ? 10 : 14, vertical: narrow ? 6 : 14),
          decoration: BoxDecoration(
            color: on ? HuntColors.panel : HuntColors.deep,
            borderRadius: BorderRadius.circular(3),
            border: Border.all(color: on ? _leafDeep : HuntColors.muted, width: 2),
          ),
          child: narrow
              ? Row(children: [
                  coin,
                  const SizedBox(width: 10),
                  Expanded(
                    // Shrinks rather than overflows when a line wraps more than planned.
                    child: LayoutBuilder(
                      builder: (_, box) => FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: SizedBox(width: box.maxWidth, child: words),
                      ),
                    ),
                  ),
                ])
              : Column(mainAxisAlignment: MainAxisAlignment.center, children: [coin, const SizedBox(height: 12), words]),
        ),
      ),
    );
  }

  /// The last page: an award for every team, read out one at a time.
  Widget _awardStage(double a, bool narrow) {
    final n = _awards.length;
    final cols = narrow ? (n <= 6 ? 1 : 2) : (n <= 4 ? 2 : 3);
    final gap = narrow ? 10.0 : 16.0;
    Widget head(double h, Widget child) => SizedBox(height: h, child: FittedBox(fit: BoxFit.scaleDown, child: child));
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: narrow ? 10 : 24),
      child: Column(children: [
        Opacity(
          opacity: _p(a, 0.4, 0.6),
          child: Column(children: [
            const SizedBox(height: 6),
            head(narrow ? 68 : 84,
                Text('Awards for everyone',
                    style: HuntFonts.display(
                        fontSize: narrow ? 50 : 66, fontWeight: FontWeight.w900, color: _leaf, height: 1.2))),
            head(narrow ? 36 : 42,
                Text('Every crew brought something home',
                    style: HuntFonts.body(fontSize: narrow ? 27 : 32, fontStyle: FontStyle.italic, color: HuntColors.cream))),
          ]),
        ),
        SizedBox(height: narrow ? 14 : 24),
        Expanded(
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            for (var i = 0; i < n; i += cols)
              Flexible(
                child: Container(
                  constraints: const BoxConstraints(maxHeight: 210),
                  padding: EdgeInsets.only(bottom: gap),
                  // A last row that is not full sits in the middle.
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var k = i; k < math.min(i + cols, n); k++) ...[
                        if (k > i) SizedBox(width: gap),
                        SizedBox(
                          width: ((narrow ? 600 : 1232) - gap * (cols - 1)) / cols,
                          child: _awardCard(_awards[k], a - 0.9 - k * _awardEvery, narrow && cols > 1),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
          ]),
        ),
      ]),
    );
  }

  Widget _awardCard(Award award, double since, bool small) {
    final size = small ? 56.0 : 88.0;
    Widget fit(Widget child) => FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: child);
    final words = Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      fit(Text(award.title,
          style: HuntFonts.body(
              fontSize: small ? 21 : 25, fontStyle: FontStyle.italic, fontWeight: FontWeight.w600, color: HuntColors.seal, height: 1.15))),
      fit(Text(award.teamName,
          style: HuntFonts.display(
              fontSize: small ? 25 : 32, fontWeight: FontWeight.w800, color: HuntColors.parchment, height: 1.25))),
      const SizedBox(height: 2),
      Text(award.quote.isEmpty ? award.line : '\u201C${award.quote}\u201D',
          style: HuntFonts.body(fontSize: small ? 20 : 24, color: HuntColors.parchment, height: 1.12)),
    ]);
    return Opacity(
      opacity: _p(since, 0, 0.35),
      child: Transform.translate(
        offset: Offset(0, 30 * (1 - _p(since, 0, 0.5))),
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: small ? 10 : 18, vertical: small ? 6 : 10),
          decoration: BoxDecoration(
            color: HuntColors.panel,
            borderRadius: BorderRadius.circular(3),
            border: Border.all(color: _leafDeep, width: 2),
          ),
          child: Row(children: [
            Transform.scale(
              scale: 0.3 + 0.7 * _p(since, 0.1, 0.6, Curves.elasticOut),
              child: Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const RadialGradient(center: Alignment(-0.4, -0.5), colors: [_leafHi, _leaf, _leafDeep]),
                  border: Border.all(color: _leafDeep, width: small ? 3 : 4),
                ),
                child: Icon(_awardIcons[award.key] ?? Icons.star_rounded, size: size * 0.56, color: HuntColors.sealDark),
              ),
            ),
            SizedBox(width: small ? 10 : 16),
            Expanded(
              // Shrinks rather than overflows when a long quote needs more lines.
              child: LayoutBuilder(
                builder: (_, box) => FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: SizedBox(width: box.maxWidth, child: words),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  /// WINNER, each letter struck like a coin, with light running over the gold.
  Widget _winnerWord(double since, bool narrow) {
    final word = d.names.length > 1 ? 'WINNERS' : 'WINNER';
    final shine = (since * 0.45) % 1.8 - 0.4;
    return ShaderMask(
      blendMode: BlendMode.srcIn,
      shaderCallback: (r) => LinearGradient(
        begin: const Alignment(-1, -0.4),
        end: const Alignment(1, 0.4),
        colors: const [_leafDeep, _leaf, _leafHi, Colors.white, _leafHi, _leaf, _leafDeep],
        stops: [
          0,
          (shine - 0.22).clamp(0.0, 1.0),
          (shine - 0.07).clamp(0.0, 1.0),
          shine.clamp(0.0, 1.0),
          (shine + 0.07).clamp(0.0, 1.0),
          (shine + 0.22).clamp(0.0, 1.0),
          1,
        ],
      ).createShader(r),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        for (var i = 0; i < word.length; i++)
          Opacity(
            opacity: _p(since, 0.25 + i * 0.13, 0.15),
            child: Transform.scale(
              scale: 1 + 2.2 * (1 - _p(since, 0.25 + i * 0.13, 0.42, Curves.easeOutBack)),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 5),
                child: Text(word[i],
                    style: HuntFonts.display(
                        fontSize: narrow ? 118 : 150, fontWeight: FontWeight.w900, color: Colors.white, height: 1.1)),
              ),
            ),
          ),
      ]),
    );
  }

  Widget _runnerUp((int, String, int, bool) r) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
        decoration: BoxDecoration(
          color: HuntColors.panel,
          borderRadius: BorderRadius.circular(3),
          border: Border.all(color: _leafDeep, width: 2),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(ordinal(r.$1), style: HuntFonts.body(fontSize: 28, fontStyle: FontStyle.italic, color: HuntColors.seal)),
          const SizedBox(width: 14),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Text(r.$2,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: HuntFonts.display(fontSize: 27, fontWeight: FontWeight.w800, color: HuntColors.parchment)),
          ),
          const SizedBox(width: 16),
          Text('${r.$3}', style: HuntFonts.body(fontSize: 28, fontWeight: FontWeight.w800, color: HuntColors.gold)),
          if (r.$4) ...[
            const SizedBox(width: 12),
            Text('did not finish',
                style: HuntFonts.body(fontSize: 22, fontStyle: FontStyle.italic, color: HuntColors.muted)),
          ],
        ]),
      );
}

/// Lamp-lit dark behind the stage; rays of gold turn slowly once it is open.
class _NightPainter extends CustomPainter {
  _NightPainter({required this.t, required this.since, required this.light, required this.s});
  final double t;
  final double since;
  final Offset light;
  final double s;

  @override
  void paint(Canvas canvas, Size size) {
    final all = Offset.zero & size;
    final far = size.longestSide;
    canvas.drawRect(
      all,
      Paint()
        ..shader = const RadialGradient(colors: [Color(0xFF4A2D14), Color(0xFF26150A), Color(0xFF120A04)], stops: [0, 0.5, 1])
            .createShader(Rect.fromCircle(center: light, radius: far * 0.8)),
    );
    if (since <= 0) return;
    final on = (since / 0.6).clamp(0.0, 1.0);
    final ray = Paint()
      ..shader = RadialGradient(colors: [
        _leaf.withValues(alpha: 0.42 * on),
        _leaf.withValues(alpha: 0.13 * on),
        _leaf.withValues(alpha: 0),
      ], stops: const [0, 0.45, 1]).createShader(Rect.fromCircle(center: light, radius: far * 0.75));
    for (var i = 0; i < 16; i++) {
      final a = i * math.pi / 8 + since * 0.13;
      final w = i.isEven ? 0.1 : 0.055;
      canvas.drawPath(
        Path()
          ..moveTo(light.dx, light.dy)
          ..lineTo(light.dx + math.cos(a - w) * far, light.dy + math.sin(a - w) * far)
          ..lineTo(light.dx + math.cos(a + w) * far, light.dy + math.sin(a + w) * far)
          ..close(),
        ray,
      );
    }
    final glow = Rect.fromCircle(center: light, radius: (250 + 14 * math.sin(since * 2.4)) * s);
    canvas.drawOval(
      glow,
      Paint()
        ..shader = RadialGradient(colors: [_leafHi.withValues(alpha: 0.6 * on), _leaf.withValues(alpha: 0)]).createShader(glow),
    );
  }

  @override
  bool shouldRepaint(_NightPainter o) => o.t != t;
}

/// An iron-bound chest closed with red wax. [open] lifts the lid off a heap of
/// gold; [strain] lets light leak out of the seam just before that.
class _ChestPainter extends CustomPainter {
  _ChestPainter({required this.open, required this.strain});
  final double open;
  final double strain;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 330, size.height / 270);
    const wood = Color(0xFF7A4A22), woodDark = Color(0xFF4B2A10), iron = Color(0xFF2B2320);
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..color = const Color(0xFF1C1008);
    const top = 130.0;
    final lift = 62 * open;

    canvas.drawOval(const Rect.fromLTWH(20, 236, 290, 26), Paint()..color = Colors.black.withValues(alpha: 0.4));

    // Inside of the lid, seen once it tips back.
    if (open > 0.02) {
      final inside = Path()
        ..moveTo(32, top)
        ..lineTo(44, top - lift)
        ..lineTo(286, top - lift)
        ..lineTo(298, top)
        ..close();
      canvas
        ..drawPath(inside, Paint()..color = const Color(0xFF2A1608))
        ..drawPath(
            inside,
            Paint()
              ..shader = LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [
                _leaf.withValues(alpha: 0.9 * open.clamp(0.0, 1.0)),
                _leaf.withValues(alpha: 0),
              ]).createShader(Rect.fromLTWH(32, top - lift, 266, lift + 1)))
        ..drawPath(inside, edge);
    }

    // Lid.
    canvas.save();
    canvas.translate(165, top - lift);
    canvas.scale(1 - 0.08 * open, 1 - 0.35 * open);
    canvas.translate(-165, 0);
    final lid = Path()
      ..moveTo(26, 0)
      ..lineTo(26, -34)
      ..quadraticBezierTo(30, -92, 96, -94)
      ..lineTo(234, -94)
      ..quadraticBezierTo(300, -92, 304, -34)
      ..lineTo(304, 0)
      ..close();
    canvas.drawPath(
        lid,
        Paint()
          ..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF9A6231), wood, woodDark])
              .createShader(const Rect.fromLTWH(26, -94, 278, 94)));
    canvas.save();
    canvas.clipPath(lid);
    final grain = Paint()
      ..strokeWidth = 2
      ..color = woodDark.withValues(alpha: 0.7);
    for (final gy in [-68.0, -42.0]) {
      canvas.drawLine(Offset(26, gy), Offset(304, gy), grain);
    }
    for (final x in [58.0, 238.0]) {
      canvas.drawRect(Rect.fromLTWH(x, -96, 34, 96), Paint()..color = iron);
    }
    canvas.drawRect(const Rect.fromLTWH(26, -14, 278, 14), Paint()..color = iron);
    canvas.restore();
    canvas.drawPath(lid, edge);
    canvas.restore();

    // Heap of gold above the rim.
    if (open > 0.05) {
      final r = math.Random(4);
      final o = open.clamp(0.0, 1.0);
      for (var i = 0; i < 46; i++) {
        final x = 48 + r.nextDouble() * 234;
        final heap = 34 * (1 - math.pow((x - 165) / 130, 2)) * o;
        final c = Offset(x, top + 4 - r.nextDouble() * heap);
        final oval = Rect.fromCenter(center: c, width: 28, height: 17);
        canvas
          ..drawOval(oval.shift(const Offset(0, 3)), Paint()..color = _leafDeep)
          ..drawOval(oval, Paint()..color = Color.lerp(_leaf, _leafHi, r.nextDouble() * 0.8)!);
      }
    }

    // Body.
    final body = RRect.fromRectAndRadius(const Rect.fromLTRB(26, top, 304, 248), const Radius.circular(8));
    canvas.drawRRect(
        body,
        Paint()
          ..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [wood, woodDark])
              .createShader(body.outerRect));
    canvas
      ..drawLine(const Offset(26, 170), const Offset(304, 170), grain)
      ..drawLine(const Offset(26, 209), const Offset(304, 209), grain);
    for (final x in [58.0, 238.0]) {
      canvas.drawRect(Rect.fromLTRB(x, top, x + 34, 248), Paint()..color = iron);
      for (final y in [146.0, 189.0, 232.0]) {
        canvas.drawCircle(Offset(x + 17, y), 4, Paint()..color = const Color(0xFF8D7F74));
      }
    }
    canvas
      ..drawRect(const Rect.fromLTRB(26, top, 304, top + 12), Paint()..color = iron)
      ..drawRRect(body, edge);

    // Light leaking from the seam while it strains.
    if (strain > 0 && open < 0.05) {
      canvas.drawRect(
        const Rect.fromLTRB(30, top - 5, 300, top + 5),
        Paint()
          ..color = _leafHi.withValues(alpha: strain.clamp(0.0, 1.0))
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 3 + 9 * strain),
      );
    }

    // Wax seal over the clasp: whole while shut, two halves once it breaks.
    void half(Rect clip, Offset by, double turn) {
      canvas
        ..save()
        ..translate(165 + by.dx, top + 10 + by.dy)
        ..rotate(turn)
        ..clipRect(clip);
      final blob = Path();
      for (var i = 0; i <= 48; i++) {
        final a = i * math.pi / 24;
        final rr = 33 + 2.6 * math.sin(a * 5) + 1.6 * math.sin(a * 9 + 1);
        final p = Offset(math.cos(a) * rr, math.sin(a) * rr);
        i == 0 ? blob.moveTo(p.dx, p.dy) : blob.lineTo(p.dx, p.dy);
      }
      canvas
        ..drawPath(blob, Paint()..color = HuntColors.seal)
        ..drawCircle(Offset.zero, 23, Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = HuntColors.sealDark);
      final x = Paint()
        ..strokeWidth = 6
        ..strokeCap = StrokeCap.round
        ..color = HuntColors.cream;
      canvas
        ..drawLine(const Offset(-9, -9), const Offset(9, 9), x)
        ..drawLine(const Offset(9, -9), const Offset(-9, 9), x)
        ..restore();
    }

    if (open < 0.02) {
      half(const Rect.fromLTRB(-50, -50, 50, 50), Offset.zero, 0);
    } else {
      half(const Rect.fromLTRB(-50, -50, 0, 50), Offset(-24 * open, 56 * open), -0.5 * open);
      half(const Rect.fromLTRB(0, -50, 50, 50), Offset(24 * open, 56 * open), 0.5 * open);
    }
  }

  @override
  bool shouldRepaint(_ChestPainter o) => o.open != open || o.strain != strain;
}

/// Coins thrown out of the chest, then a steady fall of coins and paper.
class _CoinRain extends CustomPainter {
  _CoinRain({required this.since, required this.from, required this.s});
  final double since;
  final Offset from;
  final double s;

  static final _r = math.Random(11);
  static final _burst = List.generate(
      90, (_) => (vx: (_r.nextDouble() - 0.5) * 1150, vy: -520 - _r.nextDouble() * 720, spin: 4 + _r.nextDouble() * 9, size: 11 + _r.nextDouble() * 11));
  static final _rain = List.generate(
      64, (i) => (x: _r.nextDouble(), y: _r.nextDouble(), v: 0.10 + _r.nextDouble() * 0.12, spin: 2 + _r.nextDouble() * 5, size: 7 + _r.nextDouble() * 9, coin: i.isEven, tint: i % 3));
  static const _tints = [HuntColors.seal, HuntColors.cream, Color(0xFF6F9A4C)];

  void _coin(Canvas c, Offset at, double r, double turn) {
    final w = math.max(0.16, math.cos(turn).abs());
    final face = Rect.fromCenter(center: at, width: 2 * r * w, height: 2 * r);
    c
      ..drawOval(face.shift(Offset(r * 0.14, r * 0.1)), Paint()..color = _leafDeep)
      ..drawOval(face, Paint()..color = Color.lerp(_leaf, _leafHi, w * 0.55)!);
    if (w > 0.45) {
      c.drawOval(
          face.deflate(r * 0.24),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = math.max(1, r * 0.11)
            ..color = _leafDeep.withValues(alpha: 0.7));
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (since <= 0) return;
    for (final b in _burst) {
      final at = from + Offset(b.vx * since, b.vy * since + 0.5 * 1050 * since * since) * s;
      if (at.dy < size.height + 40) _coin(canvas, at, b.size * s, since * b.spin);
    }
    final fade = ((since - 1.2) / 1.5).clamp(0.0, 1.0);
    if (fade <= 0) return;
    for (final p in _rain) {
      final y = ((p.y + since * p.v) % 1.12 - 0.06) * size.height;
      final x = p.x * size.width + math.sin(since * 1.3 + p.y * 9) * 22 * s;
      final r = p.size * s * fade;
      if (p.coin) {
        _coin(canvas, Offset(x, y), r, since * p.spin);
      } else {
        canvas
          ..save()
          ..translate(x, y)
          ..rotate(since * p.spin * 0.5);
        canvas.drawRect(Rect.fromCenter(center: Offset.zero, width: r * 2 * math.cos(since * p.spin).abs(), height: r * 1.2),
            Paint()..color = _tints[p.tint]);
        canvas.restore();
      }
    }
  }

  @override
  bool shouldRepaint(_CoinRain o) => o.since != since;
}
