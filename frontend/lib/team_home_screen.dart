import 'dart:async';

import 'package:flutter/material.dart';

import 'admin_screen.dart';
import 'answer_book_screen.dart';
import 'api.dart';
import 'ghost_screen.dart';
import 'guardian_screen.dart';
import 'instructions_screen.dart';
import 'keys_screen.dart';
import 'market_screen.dart';
import 'maze_screen.dart';
import 'pause_controls.dart';
import 'rapid_screen.dart';
import 'round_console_screen.dart';
import 'shadow_screen.dart';
import 'spot_screen.dart';
import 'rules_screen.dart';
import 'santa_flight.dart';
import 'theme.dart';
import 'vault_screen.dart';
import 'whisper_screen.dart';
import 'widgets.dart';
import 'winner_reveal.dart';

/// The logged-in team's own page: their rank and score, and the way into each
/// round. (The public TV dashboard shows standings only.)
class TeamHomeScreen extends StatefulWidget {
  const TeamHomeScreen({super.key, required this.api});
  final HuntApi api;

  @override
  State<TeamHomeScreen> createState() => _TeamHomeScreenState();
}

class _TeamHomeScreenState extends State<TeamHomeScreen> {
  Dashboard? _dash;
  String? _error;
  Timer? _poll;
  int? _shownNext; // the trial already announced to this team
  bool _announcing = false;

  @override
  void initState() {
    super.initState();
    _load();
    _poll = Timer.periodic(const Duration(seconds: 8), (_) => _load());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final d = await widget.api.dashboard();
      if (!mounted) return;
      setState(() {
        _dash = d;
        _error = null;
      });
      _announce(d);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'Cannot reach the hunt server. Retrying…');
    }
  }

  /// When a new trial opens for this team, unveil it. Waits while the team is
  /// still inside a round, and stays quiet on the first look after login.
  Future<void> _announce(Dashboard d) async {
    if (HuntApi.isAdmin || _announcing || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
    final mine = d.teams.where((t) => t.code == HuntApi.me?.code).firstOrNull;
    if (mine == null) return;
    final next = mine.rounds.where((p) => p.access == 'open').firstOrNull?.round;
    final before = _shownNext;
    _shownNext = next ?? mine.rounds.where((p) => p.reached).lastOrNull?.round ?? 0;
    if (next == null || before == null || next <= before) return;
    final spec = _rounds.where((s) => s.number == next).firstOrNull;
    if (spec == null) return;
    _announcing = true;
    final go = await showDialog<bool>(
      context: context,
      builder: (_) => _RevealDialog(spec: spec, clock: mine.clock),
    );
    _announcing = false;
    if (go == true && mounted) _open(spec.page(widget.api));
  }

  void _sealedNote(RoundProgress p) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(_sealedLine(p))));
  }

  Future<void> _logout() async {
    await widget.api.logout();
    if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
  }

  /// Opens a round, then refreshes scores when the team comes back.
  Future<void> _open(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final me = HuntApi.me;
    final dash = _dash;
    final mine = dash?.teams.where((t) => t.code == me?.code).toList() ?? const [];
    final narrow = MediaQuery.sizeOf(context).width < 640;
    final wide = MediaQuery.sizeOf(context).width >= 1100;
    return Scaffold(
      body: Stack(
        children: [
          const Positioned.fill(child: HuntBackdrop(calm: true)),
          Column(
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(8, 8, 10, 8),
                decoration: const BoxDecoration(
                  color: HuntColors.panel,
                  border: Border(bottom: BorderSide(color: HuntColors.muted, width: 1.4)),
                ),
                child: SafeArea(
                  bottom: false,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          const HuntBackButton(),
                          const SizedBox(width: 10),
                          Expanded(
                            child: narrow
                                ? Align(
                                    alignment: Alignment.centerLeft,
                                    child: Struck404(style: HuntFonts.display(fontSize: 21, letterSpacing: 1)),
                                  )
                                : BrandTitle(style: HuntFonts.display(fontSize: 18, letterSpacing: 1)),
                          ),
                          IconButton(
                            tooltip: 'Refresh',
                            icon: const Icon(Icons.refresh_rounded, color: HuntColors.parchment, size: 20),
                            onPressed: _load,
                          ),
                          if (!HuntApi.isAdmin) ...[
                            const SizedBox(width: 4),
                            if (narrow)
                              IconButton(
                                tooltip: 'Rules',
                                icon: const Icon(Icons.gavel_rounded, color: HuntColors.parchment, size: 22),
                                onPressed: () => _open(RulesScreen(api: widget.api, readOnly: true)),
                              )
                            else
                              GhostButton(
                                icon: Icons.gavel_rounded,
                                label: 'Rules',
                                color: HuntColors.parchment,
                                height: 38,
                                onTap: () => _open(RulesScreen(api: widget.api, readOnly: true)),
                              ),
                          ],
                          if (HuntApi.isAdmin) ...[
                            const SizedBox(width: 4),
                            if (narrow)
                              IconButton(
                                tooltip: 'Instructions',
                                icon: const Icon(Icons.menu_book_rounded, color: HuntColors.amber, size: 22),
                                onPressed: () => InstructionsScreen.open(context),
                              )
                            else
                              GhostButton(
                                icon: Icons.menu_book_rounded,
                                label: 'Instructions',
                                color: HuntColors.amber,
                                height: 38,
                                onTap: () => InstructionsScreen.open(context),
                              ),
                            const SizedBox(width: 6),
                            if (narrow)
                              IconButton(
                                tooltip: 'Organiser',
                                icon: const Icon(Icons.admin_panel_settings_rounded, color: HuntColors.amber, size: 22),
                                onPressed: () => _open(AdminScreen(api: widget.api)),
                              )
                            else
                              GhostButton(
                                icon: Icons.admin_panel_settings_rounded,
                                label: 'Organiser',
                                color: HuntColors.amber,
                                height: 38,
                                onTap: () => _open(AdminScreen(api: widget.api)),
                              ),
                            if (wide) ...[
                              const SizedBox(width: 6),
                              SizedBox(width: 330, child: PauseControls(api: widget.api, compact: true)),
                            ],
                          ],
                          const SizedBox(width: 6),
                          if (HuntApi.isAdmin && narrow)
                            IconButton(
                              tooltip: 'Log out',
                              icon: const Icon(Icons.logout_rounded, color: HuntColors.seal, size: 22),
                              onPressed: _logout,
                            )
                          else
                            GhostButton(icon: Icons.logout_rounded, label: 'Log out', color: HuntColors.seal, height: 38, onTap: _logout),
                        ],
                      ),
                      // No room beside the Organiser button: a row of their own.
                      if (HuntApi.isAdmin && !wide)
                        Padding(
                          padding: const EdgeInsets.only(top: 8, left: 2),
                          child: PauseControls(api: widget.api, compact: true),
                        ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: dash == null
                    ? Center(
                        child: _error != null
                            ? Padding(
                                padding: const EdgeInsets.all(20),
                                child: Text(_error!,
                                    textAlign: TextAlign.center,
                                    style: HuntFonts.body(color: HuntColors.danger, fontSize: 17, fontWeight: FontWeight.w600)),
                              )
                            : const _Unrolling(),
                      )
                    : ListView(
                        padding: EdgeInsets.fromLTRB(narrow ? 12 : 24, 20, narrow ? 12 : 24, 40),
                        children: [
                          Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 980),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (_error != null)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 12),
                                      child: Text(_error!, style: HuntFonts.body(color: HuntColors.danger, fontSize: 16, fontWeight: FontWeight.w600)),
                                    ),
                                  if (mine.isEmpty)
                                    Text('Your team was not found on the server. Please ask an organiser.',
                                        style: HuntFonts.body(color: HuntColors.danger, fontSize: 16, fontWeight: FontWeight.w600))
                                  else ...[
                                    FadeSlideIn(child: _MyTeamCard(team: mine.first, dash: dash)),
                                    if (HuntApi.isAdmin) ...[
                                      const SizedBox(height: 16),
                                      GhostButton(
                                        icon: Icons.key_rounded,
                                        label: narrow ? 'Answer book' : 'Answer book: all teams, Round 1 to 10',
                                        color: HuntColors.seal,
                                        height: 50,
                                        onTap: () => _open(AnswerBookScreen(api: widget.api)),
                                      ),
                                    ],
                                    if (dash.result.decided || mine.first.finished) ...[
                                      const SizedBox(height: 16),
                                      _EndNote(team: mine.first),
                                    ],
                                    const SizedBox(height: 26),
                                    FadeSlideIn(
                                      delay: const Duration(milliseconds: 100),
                                      child: Container(
                                        decoration: HuntStyle.card(),
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.stretch,
                                          children: [
                                            PanelTitleBar(
                                              title: 'The trials',
                                              trailing: Text('${_rounds.length} in all, one after another',
                                                  style: HuntFonts.body(
                                                      fontSize: 15, fontStyle: FontStyle.italic, color: HuntColors.muted)),
                                            ),
                                            for (var k = 0; k < _rounds.length; k++)
                                              FadeSlideIn(
                                                delay: Duration(milliseconds: 160 + 60 * k),
                                                dy: 6,
                                                child: _RoundEntry(
                                                  spec: _rounds[k],
                                                  team: mine.first,
                                                  dash: dash,
                                                  last: k == _rounds.length - 1,
                                                  onOpen: () {
                                                    final p = mine.first.rounds
                                                        .where((p) => p.round == _rounds[k].number)
                                                        .firstOrNull;
                                                    if (p != null && !p.reached) {
                                                      _sealedNote(p);
                                                    } else {
                                                      _open(_rounds[k].page(widget.api));
                                                    }
                                                  },
                                                  onConsole: HuntApi.isAdmin
                                                      ? () => _open(RoundConsoleScreen(api: widget.api, round: _rounds[k].number))
                                                      : null,
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
            ],
          ),
          const Positioned.fill(child: SantaFlight()),
        ],
      ),
    );
  }
}

// ----------------------------------------------------------------- rounds
class _RoundSpec {
  const _RoundSpec(this.number, this.title, this.icon, this.liveLine, this.page);
  final int number;
  final String title;
  final IconData icon;
  final String liveLine;
  final Widget Function(HuntApi api) page;
}

final _rounds = <_RoundSpec>[
  _RoundSpec(
    1,
    'Whisper chain',
    Icons.headphones_rounded,
    'Open now. Put your headphones on.',
    (api) => WhisperScreen(api: api),
  ),
  _RoundSpec(
    2,
    'Hidden clue images',
    Icons.image_search_rounded,
    'Open now. Sharp eyes, and zoom in.',
    (api) => SpotScreen(api: api),
  ),
  _RoundSpec(
    3,
    'Code breaker',
    Icons.vpn_key_rounded,
    'Open now. Pens ready, break the codes.',
    (api) => VaultScreen(api: api),
  ),
  _RoundSpec(
    4,
    'Shifting maze',
    Icons.grid_view_rounded,
    'Open now. The walls are already turning.',
    (api) => MazeScreen(api: api),
  ),
  _RoundSpec(
    5,
    'Rapid fire gauntlet',
    Icons.bolt_rounded,
    'Open now. Six seconds a question. Think fast.',
    (api) => RapidScreen(api: api),
  ),
  _RoundSpec(
    6,
    'Shadow lab',
    Icons.view_in_ar_rounded,
    'Open now. Turn the solids, read the shadows.',
    (api) => ShadowScreen(api: api),
  ),
  _RoundSpec(
    7,
    'Black market',
    Icons.storefront_rounded,
    'Open now. Earn silver, then sabotage your rivals.',
    (api) => MarketScreen(api: api),
  ),
  _RoundSpec(
    8,
    'Ghost signal',
    Icons.sensors_rounded,
    'Open now. Decode the riddle, find the sticker, type its code.',
    (api) => GhostScreen(api: api),
  ),
  _RoundSpec(
    9,
    'Five keys',
    Icons.key_rounded,
    'Open now. Start on your laptop, then scan the QR codes with 4 phones.',
    (api) => KeysScreen(api: api),
  ),
  _RoundSpec(
    10,
    'The guardian',
    Icons.shield_rounded,
    'Open now. Five AI guards. Talk each one out of its password.',
    (api) => GuardianScreen(api: api),
  ),
];

String _sealedLine(RoundProgress p) => p.access == 'waiting'
    ? 'Next up. Sealed until the organisers open it.'
    : 'Sealed. Finish trial ${roman(p.round - 1)} to reveal it.';

/// The seal breaks: shown when the next trial opens for this team.
class _RevealDialog extends StatelessWidget {
  const _RevealDialog({required this.spec, required this.clock});
  final _RoundSpec spec;
  final GameClock clock;

  @override
  Widget build(BuildContext context) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(26, 28, 26, 22),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: const Duration(milliseconds: 900),
                curve: Curves.easeOutBack,
                builder: (_, v, child) => Transform.scale(scale: 0.4 + 0.6 * v, child: child),
                child: RoundBadge(number: spec.number, icon: spec.icon, size: 84, lit: true),
              ),
              const SizedBox(height: 18),
              Text('The seal is broken',
                  style: HuntFonts.body(fontSize: 17, fontStyle: FontStyle.italic, color: HuntColors.muted)),
              const SizedBox(height: 4),
              Text('Trial ${roman(spec.number)}: ${spec.title}',
                  textAlign: TextAlign.center,
                  style: HuntFonts.display(fontSize: 25, color: HuntColors.parchment, height: 1.2)),
              const SizedBox(height: 8),
              Text(spec.liveLine.replaceFirst('Open now. ', ''),
                  textAlign: TextAlign.center, style: HuntFonts.body(fontSize: 17, color: HuntColors.parchment)),
              if (clock.started) ...[
                const SizedBox(height: 12),
                GameClockText(clock,
                    prefix: 'Game time ',
                    style: HuntFonts.body(fontSize: 17, fontWeight: FontWeight.w700, color: HuntColors.gold)),
              ],
              const SizedBox(height: 20),
              GoldButton(label: 'Enter the trial', height: 46, onTap: () => Navigator.pop(context, true)),
              const SizedBox(height: 6),
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                style: TextButton.styleFrom(foregroundColor: HuntColors.muted),
                child: const Text('Back to the map'),
              ),
            ]),
          ),
        ),
      );
}

class _RoundEntry extends StatefulWidget {
  const _RoundEntry({
    required this.spec,
    required this.team,
    required this.dash,
    required this.onOpen,
    this.last = false,
    this.onConsole,
  });
  final _RoundSpec spec;
  final TeamStanding team;
  final Dashboard dash;
  final VoidCallback onOpen;
  final bool last;
  /// Admin only: opens this round's organiser console (answers, teams).
  final VoidCallback? onConsole;

  @override
  State<_RoundEntry> createState() => _RoundEntryState();
}

class _RoundEntryState extends State<_RoundEntry> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final spec = widget.spec;
    final n = spec.number;
    final progress = widget.team.rounds.firstWhere((p) => p.round == n, orElse: () => RoundProgress(n, 'pending', 0));
    final live = progress.access == 'open';
    final done = progress.access == 'done';
    final started = progress.access == 'playing';
    final String label;
    final String line;
    final Color accent;
    if (done) {
      label = 'Result';
      line = 'Finished with ${progress.score} gold coins'
          '${progress.seconds == null ? '' : ' in ${clockLabel(progress.seconds!)}'}.';
      accent = HuntColors.forest;
    } else if (started) {
      label = 'Continue';
      line = 'Under way, ${progress.score} gold coins so far.';
      accent = HuntColors.seal;
    } else if (live) {
      label = 'Start';
      line = spec.liveLine;
      accent = HuntColors.seal;
    } else if (progress.access == 'skipped') {
      label = 'Passed';
      line = 'The organisers moved you past this trial.';
      accent = HuntColors.muted;
    } else if (progress.access == 'closed') {
      label = 'Closed';
      line = 'This trial has ended.';
      accent = HuntColors.muted;
    } else {
      label = 'Locked';
      line = _sealedLine(progress);
      accent = HuntColors.muted;
    }
    final hot = live || started || done;
    final narrow = MediaQuery.sizeOf(context).width < 640;

    final numeral = SizedBox(
      width: narrow ? 46 : 60,
      child: Text('${roman(n)}.', style: HuntFonts.display(fontSize: narrow ? 18 : 21, color: accent)),
    );

    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(children: [
          Flexible(
            child: Text(progress.reached ? spec.title : 'A sealed trial',
                overflow: TextOverflow.ellipsis,
                style: HuntFonts.body(
                    fontSize: narrow ? 18 : 20,
                    fontWeight: FontWeight.w600,
                    height: 1.2,
                    color: hot ? HuntColors.parchment : HuntColors.muted)),
          ),
          const SizedBox(width: 8),
          Icon(done ? Icons.check_rounded : (progress.reached ? spec.icon : Icons.lock_outline_rounded), size: 17, color: accent),
        ]),
        const SizedBox(height: 2),
        Text(line,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: HuntFonts.body(
                fontSize: 15,
                fontStyle: FontStyle.italic,
                color: done ? HuntColors.forest : HuntColors.muted,
                height: 1.25)),
      ],
    );

    final score = done || started
        ? Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.end, children: [
            const GoldCoin(size: 23),
            const SizedBox(width: 6),
            Text('${progress.score}',
                style: HuntFonts.body(fontSize: 21, fontWeight: FontWeight.w700, color: HuntColors.gold, height: 1.2)),
          ])
        : const SizedBox.shrink();

    final play = done
        ? GhostButton(icon: Icons.receipt_long_rounded, label: label, color: HuntColors.forest, height: 40, onTap: widget.onOpen)
        : hot
        ? GoldButton(label: label, height: 40, onTap: widget.onOpen)
        : GhostButton(icon: Icons.lock_outline_rounded, label: label, color: HuntColors.muted, height: 40, onTap: widget.onOpen);
    final buttons = Wrap(spacing: 8, runSpacing: 8, children: [
      SizedBox(width: 150, child: play),
      if (widget.onConsole != null)
        Tooltip(
          message: 'Console and answers',
          child: GhostButton(
              icon: Icons.key_rounded, label: 'Answers', color: HuntColors.amber, height: 40, onTap: widget.onConsole),
        ),
    ]);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onOpen,
        child: CustomPaint(
          foregroundPainter: widget.last ? null : const _DashedRule(),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            padding: EdgeInsets.symmetric(horizontal: narrow ? 14 : 22, vertical: 14),
            color: HuntColors.gold.withValues(alpha: _hover ? 0.09 : 0),
            child: narrow
                ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    numeral,
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Expanded(child: title),
                          const SizedBox(width: 10),
                          score,
                        ]),
                        const SizedBox(height: 10),
                        buttons,
                      ]),
                    ),
                  ])
                : Row(children: [
                    numeral,
                    Expanded(child: title),
                    const SizedBox(width: 12),
                    SizedBox(width: 70, child: score),
                    const SizedBox(width: 20),
                    buttons,
                  ]),
          ),
        ),
      ),
    );
  }
}

/// Dashed ink rule along the bottom of a row.
class _DashedRule extends CustomPainter {
  const _DashedRule();

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = HuntColors.muted.withValues(alpha: 0.6)
      ..strokeWidth = 1;
    for (var x = 14.0; x < size.width - 14; x += 9) {
      canvas.drawLine(Offset(x, size.height - 0.5), Offset(x + 5, size.height - 0.5), p);
    }
  }

  @override
  bool shouldRepaint(covariant _DashedRule old) => false;
}

/// Shown while the first standings load.
class _Unrolling extends StatelessWidget {
  const _Unrolling();

  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, children: [
        const SizedBox.square(
            dimension: 26, child: CircularProgressIndicator(strokeWidth: 2.4, color: HuntColors.seal)),
        const SizedBox(height: 14),
        Text('Unrolling the map…',
            style: HuntFonts.body(fontSize: 18, fontStyle: FontStyle.italic, color: HuntColors.parchment)),
      ]);
}

/// Under the team card once this team is done or the hunt is over. It never says
/// who is winning or who won: that is for the TV.
class _EndNote extends StatelessWidget {
  const _EndNote({required this.team});
  final TeamStanding team;

  @override
  Widget build(BuildContext context) {
    final line = team.finished
        ? '${finishLine(team)} with ${team.totalScore} gold coins.'
        : 'The hunt is over. Your crew has ${team.totalScore} gold coins.';
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 14, 14, 14),
      decoration: HuntStyle.card(accent: HuntColors.seal),
      child: Text(line, style: HuntFonts.body(fontSize: 19, fontWeight: FontWeight.w600, color: HuntColors.parchment)),
    );
  }
}

// --------------------------------------------------------------- team card
class _MyTeamCard extends StatelessWidget {
  const _MyTeamCard({required this.team, required this.dash});
  final TeamStanding team;
  final Dashboard dash;

  @override
  Widget build(BuildContext context) {
    final total = dash.rounds.length;
    final narrow = MediaQuery.sizeOf(context).width < 640;
    TextStyle big(Color c) => HuntFonts.display(fontSize: narrow ? 24 : 30, color: c, height: 1.2);
    Widget stat(String l, String v, Color c, {Widget? value}) {
      final col = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        value ?? Text(v, style: big(c)),
        Text(l, style: HuntFonts.body(fontSize: 15, fontStyle: FontStyle.italic, color: HuntColors.muted, height: 1.2)),
      ]);
      return narrow ? Expanded(child: col) : Padding(padding: const EdgeInsets.only(left: 34), child: col);
    }

    final cells = [
      // Once the team is done its live rank would give the winner away.
      if (team.finished) ...[
        if (team.finishPlace case final p?) stat('Finished', ordinal(p), HuntColors.parchment),
      ] else if (!dash.result.decided)
        stat('Rank', team.isTest ? 'Test' : '#${team.rank}', HuntColors.parchment),
      stat('Gold coins', '', HuntColors.gold,
          value: Row(mainAxisSize: MainAxisSize.min, children: [
            GoldCoin(size: narrow ? 26 : 33),
            const SizedBox(width: 8),
            Text('${team.totalScore}', style: big(HuntColors.gold)),
          ])),
      stat('Trials finished', '${team.completed}/$total', HuntColors.forest),
      stat(team.clock.started && !team.clock.running ? 'Final game time' : 'Game time', '', HuntColors.seal,
          value: GameClockText(team.clock, style: big(HuntColors.seal))),
    ];
    final stats = narrow
        ? Column(children: [
            Row(children: cells.sublist(0, 2)),
            const SizedBox(height: 10),
            Row(children: cells.sublist(2)),
          ])
        : Row(mainAxisSize: MainAxisSize.min, children: cells);
    final name = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text('The crew of', style: HuntFonts.body(fontSize: 17, fontStyle: FontStyle.italic, color: HuntColors.muted)),
      Text(team.teamName,
          style: HuntFonts.display(
              fontSize: narrow ? 28 : 38, fontWeight: FontWeight.w800, color: HuntColors.parchment, height: 1.15)),
    ]);
    return GlassPanel(
      padding: EdgeInsets.fromLTRB(narrow ? 18 : 28, 20, narrow ? 18 : 28, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          narrow
              ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [name, const SizedBox(height: 14), stats])
              : Row(crossAxisAlignment: CrossAxisAlignment.end, children: [Expanded(child: name), stats]),
          const SizedBox(height: 18),
          Row(children: [
            for (var i = 0; i < total; i++)
              Expanded(
                child: _TrailStop(
                  round: dash.rounds[i].number,
                  first: i == 0,
                  last: i == total - 1,
                  progress: team.rounds.firstWhere((p) => p.round == dash.rounds[i].number,
                      orElse: () => RoundProgress(dash.rounds[i].number, 'pending', 0)),
                ),
              ),
          ]),
        ],
      ),
    );
  }
}

/// One stop on the dashed trail across the team card.
class _TrailStop extends StatelessWidget {
  const _TrailStop({required this.round, required this.progress, required this.first, required this.last});
  final int round;
  final RoundProgress progress;
  final bool first;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final (color, status) = switch (progress.status) {
      'completed' => (HuntColors.forest, 'finished'),
      'in_progress' => (HuntColors.seal, 'under way'),
      _ => (HuntColors.muted, 'not started'),
    };
    return Tooltip(
      message: 'Trial ${roman(round)}: $status${progress.score > 0 ? ', ${progress.score} gold coins' : ''}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 24,
            child: CustomPaint(painter: _TrailPainter(status: progress.status, color: color, first: first, last: last)),
          ),
          const SizedBox(height: 3),
          Text(roman(round),
              textAlign: TextAlign.center,
              softWrap: false,
              overflow: TextOverflow.visible,
              style: HuntFonts.display(fontSize: 12.5, letterSpacing: 0, color: color)),
        ],
      ),
    );
  }
}

/// Dashes leading in and out of a stop: a cross when finished, a filled dot
/// when under way, an empty ring otherwise.
class _TrailPainter extends CustomPainter {
  const _TrailPainter({required this.status, required this.color, required this.first, required this.last});
  final String status;
  final Color color;
  final bool first;
  final bool last;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final trail = Paint()
      ..color = HuntColors.muted.withValues(alpha: 0.75)
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    // Dashes run outwards from the stop so both sides stay symmetrical.
    for (var d = 11.0; d < size.width / 2; d += 8) {
      final e = (d + 4).clamp(0.0, size.width / 2);
      if (!first) canvas.drawLine(c - Offset(d, 0), c - Offset(e, 0), trail);
      if (!last) canvas.drawLine(c + Offset(d, 0), c + Offset(e, 0), trail);
    }
    final ink = Paint()
      ..color = color
      ..strokeCap = StrokeCap.round;
    switch (status) {
      case 'completed':
        ink.strokeWidth = 3.2;
        canvas
          ..drawLine(c + const Offset(-6, -6), c + const Offset(6, 6), ink)
          ..drawLine(c + const Offset(6, -6), c + const Offset(-6, 6), ink);
      case 'in_progress':
        canvas.drawCircle(c, 4, ink);
        canvas.drawCircle(
            c,
            7.5,
            ink
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.5);
      default:
        canvas.drawCircle(
            c,
            5,
            ink
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.5);
    }
  }

  @override
  bool shouldRepaint(covariant _TrailPainter old) =>
      old.status != status || old.first != first || old.last != last;
}
