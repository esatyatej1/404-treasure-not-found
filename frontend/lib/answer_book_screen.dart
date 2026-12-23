import 'dart:async';

import 'package:flutter/material.dart';

import 'admin_screen.dart';
import 'api.dart';
import 'theme.dart';
import 'widgets.dart';

/// Organisers only: the answers of Round 1 to Round 10 on one page, start to
/// finish. Follow a team and every round shows the set that team was given,
/// with the step it is on marked; or read any set from top to bottom.
class AnswerBookScreen extends StatefulWidget {
  const AnswerBookScreen({super.key, required this.api, this.team});
  final HuntApi api;

  /// Code of the team to follow from the start.
  final String? team;

  @override
  State<AnswerBookScreen> createState() => _AnswerBookScreenState();
}

/// Test accounts only show while they are playing, or while there is no real team.
List<Map<String, dynamic>> shownTeams(List<Map<String, dynamic>> teams, {String? keep}) {
  final noReal = teams.every((t) => t['is_test'] == true);
  return [
    for (final t in teams)
      if (t['is_test'] != true || t['now'] != null || t['terminated'] == true || t['code'] == keep || (noReal && t['username'] != 'admin')) t,
  ];
}

/// This team's entry for round [n].
Map<String, dynamic>? teamRound(Map<String, dynamic>? team, int? n) =>
    (team?['rounds'] as List?)?.cast<Map<String, dynamic>>().where((r) => r['round'] == n).firstOrNull;

/// "Round 3, set 4", "Round 4 is next", "Finished", "Terminated".
String whereNow(Map<String, dynamic> t) {
  if (t['terminated'] == true) return 'Terminated';
  final now = t['now'] as int?;
  if (now != null) {
    final set = teamRound(t, now)?['set'];
    return set == null ? 'Round $now' : 'Round $now, set $set';
  }
  if (t['finished'] == true) return 'Finished';
  final next = t['next'] as int?;
  return next == null ? 'Not playing' : 'Round $next is next';
}

class _AnswerBookScreenState extends State<AnswerBookScreen> {
  List<Map<String, dynamic>>? _book;
  List<Map<String, dynamic>> _teams = const [];
  String? _error;
  Timer? _timer;

  String? _team; // following this team ...
  int _set = 1; // ... or reading this set
  final Map<int, int> _peek = {}; // rounds where another set was picked by hand
  final _anchors = {for (var n = 1; n <= 10; n++) n: GlobalKey()};
  bool _placed = false;

  @override
  void initState() {
    super.initState();
    _team = widget.team;
    _load();
    _timer = Timer.periodic(const Duration(seconds: 4), (_) => _loadTeams());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  String _msg(Object e) => e is ApiException ? e.message : 'Cannot reach the hunt server.';

  Future<void> _load() async {
    try {
      final book = await widget.api.adminAnswerBook();
      if (!mounted) return;
      setState(() {
        _book = book;
        _error = null;
      });
      await _loadTeams();
    } catch (e) {
      if (mounted) setState(() => _error = _msg(e));
    }
  }

  Future<void> _loadTeams() async {
    if (_book == null) return;
    try {
      final teams = await widget.api.adminPlaying();
      if (!mounted) return;
      setState(() {
        _teams = teams;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = _msg(e));
    }
    if (!_placed && mounted) {
      _placed = true;
      final now = _following?['now'] as int?;
      if (now != null) _jump(now);
    }
  }

  Map<String, dynamic>? get _following => _teams.where((t) => t['code'] == _team).firstOrNull;

  void _jump(int n) => WidgetsBinding.instance.addPostFrameCallback((_) {
    final c = _anchors[n]?.currentContext;
    if (c != null) {
      Scrollable.ensureVisible(c, duration: const Duration(milliseconds: 350), curve: Curves.easeOutCubic);
    }
  });

  void _follow(Map<String, dynamic> t) {
    setState(() {
      _team = t['code'] as String;
      _peek.clear();
    });
    _jump((t['now'] as int?) ?? (t['next'] as int?) ?? 1);
  }

  void _readSet(int s) => setState(() {
    _team = null;
    _set = s;
    _peek.clear();
  });

  // ------------------------------------------------------------------ build
  @override
  Widget build(BuildContext context) {
    final book = _book;
    return Scaffold(
      body: Stack(
        children: [
          const Positioned.fill(child: HuntBackdrop(calm: true)),
          SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                  child: Row(
                    children: [
                      const HuntBackButton(),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text('Answer book', style: HuntFonts.display(fontSize: 24, color: HuntColors.parchment)),
                      ),
                      IconButton(
                        tooltip: 'Refresh',
                        icon: const Icon(Icons.refresh_rounded, color: HuntColors.muted),
                        onPressed: _load,
                      ),
                    ],
                  ),
                ),
                if (book == null)
                  Expanded(
                    child: Center(
                      child: _error != null
                          ? Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                _error!,
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: HuntColors.danger),
                              ),
                            )
                          : const CircularProgressIndicator(color: HuntColors.gold),
                    ),
                  )
                else ...[
                  _controls(book),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 60),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1060),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (final r in book)
                                Padding(
                                  key: _anchors[r['number']],
                                  padding: const EdgeInsets.only(bottom: 22),
                                  child: _round(r),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Always in view: whose answers, and a jump to each round.
  Widget _controls(List<Map<String, dynamic>> book) {
    final teams = shownTeams(_teams, keep: _team);
    final now = _following?['now'];
    Widget strip(String label, List<Widget> kids) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          SizedBox(
            width: 58,
            child: Text(
              label,
              style: const TextStyle(color: HuntColors.muted, fontWeight: FontWeight.w700, fontSize: 15),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [for (final k in kids) Padding(padding: const EdgeInsets.only(right: 8), child: k)],
              ),
            ),
          ),
        ],
      ),
    );
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 10, 0, 4),
      decoration: const BoxDecoration(
        color: HuntColors.panel,
        border: Border.symmetric(horizontal: BorderSide(color: HuntColors.line)),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1060),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (teams.isNotEmpty)
                strip('Team', [
                  for (final t in teams)
                    _Choice(
                      title: t['team_name'] as String,
                      note: whereNow(t),
                      on: _team == t['code'],
                      onTap: () => _follow(t),
                    ),
                ]),
              strip('Set', [
                for (var s = 1; s <= 10; s++)
                  _Choice(title: '$s', on: _team == null && _set == s, onTap: () => _readSet(s)),
              ]),
              strip('Go to', [
                for (final r in book)
                  _Choice(
                    title: 'R${r['number']}',
                    color: now == r['number'] ? HuntColors.forest : HuntColors.gold,
                    on: now == r['number'],
                    onTap: () => _jump(r['number'] as int),
                  ),
              ]),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    '$_error Team positions may be out of date.',
                    style: const TextStyle(color: HuntColors.danger, fontSize: 14.5),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _round(Map<String, dynamic> r) {
    final n = r['number'] as int;
    final team = _following;
    final mine = teamRound(team, n);
    final sets = r['sets'] as Map<String, dynamic>;
    final given = team == null ? _set : mine?['set'] as int?;
    final set = _peek[n] ?? given;
    final items = ((sets['$set'] as List?) ?? const []).cast<Map<String, dynamic>>();
    final playing = mine?['access'] == 'playing';
    // Ticks and the "now" mark only make sense on the team's own set.
    final own = team != null && set == given;
    final done = !own
        ? 0
        : mine?['access'] == 'done'
        ? items.length
        : mine?['done'] as int? ?? 0;

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: HuntStyle.card(accent: playing ? HuntColors.forest : null),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
            color: (playing ? HuntColors.forest : HuntColors.gold).withValues(alpha: 0.10),
            child: Wrap(
              spacing: 14,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    RoundBadge(number: n, icon: roundIcon(n), size: 40),
                    const SizedBox(width: 12),
                    Flexible(
                      child: Text(
                        'Round $n: ${r['name']}',
                        style: HuntFonts.display(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          color: HuntColors.parchment,
                        ),
                      ),
                    ),
                  ],
                ),
                if (sets.isNotEmpty) _setMenu(n, set, sets.length, given),
              ],
            ),
          ),
          if (r['error'] != null)
            _note('${r['error']}', color: HuntColors.danger)
          else if (n == 7)
            ..._market(team)
          else if (set == null)
            _note('${team?['team_name']} gets a set when they start this round. To look ahead, pick a set.')
          else ...[
            if (n == 4 && own && (team['live'] as Map?)?['4'] != null)
              _AnswerRow(item: ((team['live'] as Map)['4'] as Map).cast<String, dynamic>(), state: _Step.now),
            for (final (i, item) in items.indexed)
              // The live route above replaces the one from the start square.
              if (!(n == 4 && own && i == done && (team['live'] as Map?)?['4'] != null))
                _AnswerRow(
                  item: item,
                  state: i < done
                      ? _Step.done
                      : own && playing && i == done
                      ? _Step.now
                      : _Step.plain,
                ),
          ],
        ],
      ),
    );
  }

  /// Black Market has no sets: every job is random, so show what is on screen now.
  List<Widget> _market(Map<String, dynamic>? team) {
    final from = team != null ? [team] : _teams;
    final jobs = [
      for (final t in from)
        if ((t['live'] as Map?)?['7'] case final Map job) (t['team_name'] as String, job.cast<String, dynamic>()),
    ];
    return [
      _note('No sets here: every job is random. The answer appears below as soon as a team takes a job.'),
      for (final (name, job) in jobs)
        _AnswerRow(
          item: {...job, 'label': '$name  ·  ${'${job['label']}'.replaceAll('  ·  ', ', ')}'},
          state: _Step.now,
        ),
    ];
  }

  Widget _note(String s, {Color color = HuntColors.muted}) => Padding(
    padding: const EdgeInsets.all(16),
    child: Text(s, style: TextStyle(color: color, fontSize: 16, height: 1.35)),
  );

  Widget _setMenu(int n, int? set, int total, int? given) => PopupMenuButton<int>(
    tooltip: 'Show another set of Round $n',
    initialValue: set,
    color: HuntColors.panelHi,
    onSelected: (s) => setState(() => s == given ? _peek.remove(n) : _peek[n] = s),
    itemBuilder: (_) => [
      for (var s = 1; s <= total; s++)
        PopupMenuItem(
          value: s,
          child: Text(
            s == given && _team != null ? 'Set $s (theirs)' : 'Set $s',
            style: HuntFonts.body(fontSize: 17, fontWeight: FontWeight.w700, color: HuntColors.parchment),
          ),
        ),
    ],
    child: Container(
      padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
      decoration: BoxDecoration(
        color: set == null ? HuntColors.panelHi : HuntColors.seal,
        border: Border.all(color: HuntColors.seal),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            set == null ? 'Pick a set' : 'Set $set${_peek.containsKey(n) && _team != null ? ' (not theirs)' : ''}',
            style: HuntFonts.body(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: set == null ? HuntColors.seal : HuntColors.cream,
            ),
          ),
          Icon(Icons.arrow_drop_down_rounded, color: set == null ? HuntColors.seal : HuntColors.cream),
        ],
      ),
    ),
  );
}

class _Choice extends StatelessWidget {
  const _Choice({required this.title, required this.on, required this.onTap, this.note, this.color = HuntColors.seal});
  final String title;
  final String? note;
  final bool on;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: on,
    child: Material(
      color: on ? color : HuntColors.panelHi,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: on ? color : HuntColors.line),
        borderRadius: BorderRadius.circular(3),
      ),
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minWidth: 44, minHeight: 40),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: HuntFonts.body(
                  fontSize: 16.5,
                  fontWeight: FontWeight.w800,
                  height: 1.15,
                  color: on ? HuntColors.cream : HuntColors.parchment,
                ),
              ),
              if (note != null)
                Text(
                  note!,
                  style: HuntFonts.body(fontSize: 14, height: 1.15, color: on ? HuntColors.cream : HuntColors.muted),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

enum _Step { plain, now, done }

/// One line of the list: step, the answer in big letters, and how it works.
class _AnswerRow extends StatelessWidget {
  const _AnswerRow({required this.item, required this.state});
  final Map<String, dynamic> item;
  final _Step state;

  @override
  Widget build(BuildContext context) {
    final label = '${item['label']}'.split('  ·  ');
    final detail = '${item['detail'] ?? ''}';
    final now = state == _Step.now, done = state == _Step.done;
    final step = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (done) ...[
              const Icon(Icons.check_rounded, size: 17, color: HuntColors.forest, semanticLabel: 'Done'),
              const SizedBox(width: 4),
            ],
            Flexible(
              child: Text(
                label.first,
                style: HuntFonts.body(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  height: 1.2,
                  color: done ? HuntColors.forest : HuntColors.parchment,
                ),
              ),
            ),
            if (now) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                color: HuntColors.forest,
                child: Text(
                  'Now',
                  style: HuntFonts.body(fontSize: 14, fontWeight: FontWeight.w800, color: HuntColors.cream),
                ),
              ),
            ],
          ],
        ),
        if (label.length > 1)
          Text(label.skip(1).join(', '), style: HuntFonts.body(fontSize: 15, height: 1.2, color: HuntColors.muted)),
      ],
    );
    final answer = SelectableText(
      '${item['answer']}',
      style: HuntFonts.code(fontSize: 23, height: 1.15, color: done ? HuntColors.muted : HuntColors.seal),
    );
    final how = SelectableText(
      detail,
      style: HuntFonts.body(fontSize: 15.5, height: 1.35, color: done ? HuntColors.muted : HuntColors.parchment),
    );

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(
        color: now ? HuntColors.forest.withValues(alpha: 0.12) : null,
        border: const Border(top: BorderSide(color: HuntColors.line)),
      ),
      child: LayoutBuilder(
        builder: (_, box) => box.maxWidth < 700
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  step,
                  const SizedBox(height: 4),
                  answer,
                  if (detail.isNotEmpty) ...[const SizedBox(height: 3), how],
                ],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 190, child: step),
                  const SizedBox(width: 14),
                  SizedBox(width: 270, child: answer),
                  const SizedBox(width: 18),
                  Expanded(child: how),
                ],
              ),
      ),
    );
  }
}
