import 'dart:async';

import 'package:flutter/material.dart';

import 'answer_book_screen.dart';
import 'api.dart';
import 'final_call.dart';
import 'instructions_screen.dart';
import 'pause_controls.dart';
import 'round_console_screen.dart';
import 'terminate_dialog.dart';
import 'test_jump_card.dart';
import 'theme.dart';
import 'widgets.dart';

/// Organiser console. Opened from the team home screen by the admin account
/// (admin login = organiser access, no second key). Lists the 8 rounds, each
/// with its own console, plus the reset-everything actions.
class AdminScreen extends StatefulWidget {
  const AdminScreen({super.key, required this.api});
  final HuntApi api;

  @override
  State<AdminScreen> createState() => _AdminScreenState();
}

class _AdminScreenState extends State<AdminScreen> {
  bool _busy = false;
  String? _error;
  Map<String, dynamic>? _overview;
  List<Map<String, dynamic>> _playing = const [];
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _loadPlaying());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// Where the teams are. The rest of the page works without it.
  Future<void> _loadPlaying() async {
    try {
      final p = await widget.api.adminPlaying();
      final o = await widget.api.adminOverview(); // the final call can end the hunt by itself
      if (mounted) {
        setState(() {
          _playing = p;
          _overview = o;
        });
      }
    } catch (_) {}
  }

  void _openBook([String? team]) => Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => AnswerBookScreen(api: widget.api, team: team)));

  String _msg(Object e) => e is ApiException ? e.message : 'Cannot reach the hunt server. Is the backend running?';

  Future<void> _load() async {
    _loadPlaying();
    try {
      final o = await widget.api.adminOverview();
      if (mounted) {
        setState(() {
          _overview = o;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = _msg(e));
    }
  }

  Future<void> _openRound(int n) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => RoundConsoleScreen(api: widget.api, round: n)),
    );
    if (mounted) _load();
  }

  Future<void> _reset(String scope, {required String title, required String detail}) async {
    final ok = await confirmReset(context, title: title, detail: detail);
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      final r = await widget.api.adminReset(scope);
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$title: done. Backup saved as ${r['backup']}')),
      );
      if (scope == 'everything') {
        // The admin session was deleted with every other login.
        await widget.api.logout();
        if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_msg(e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final o = _overview;
    return Scaffold(
      body: Stack(
        children: [
          const Positioned.fill(child: HuntBackdrop(calm: true)),
          SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                  child: Row(children: [
                    const HuntBackButton(),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text('Organiser console',
                          style: HuntFonts.display(fontSize: 24, color: HuntColors.parchment)),
                    ),
                    IconButton(
                      tooltip: 'Instructions',
                      icon: const Icon(Icons.menu_book_rounded, color: HuntColors.seal),
                      onPressed: () => InstructionsScreen.open(context),
                    ),
                    IconButton(
                      tooltip: 'Refresh',
                      icon: const Icon(Icons.refresh_rounded, color: HuntColors.muted),
                      onPressed: _load,
                    ),
                  ]),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
                    children: [
                      Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 860),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            // Always there, even while the rest loads or fails.
                            PauseCard(api: widget.api),
                            const SizedBox(height: 18),
                            if (o != null)
                              _body(o)
                            else
                              Padding(
                                padding: const EdgeInsets.all(24),
                                child: Center(
                                  child: _error != null
                                      ? Text(_error!,
                                          textAlign: TextAlign.center,
                                          style: const TextStyle(color: HuntColors.danger))
                                      : const CircularProgressIndicator(color: HuntColors.gold),
                                ),
                              ),
                          ]),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _body(Map<String, dynamic> o) {
    final rounds = (o['rounds'] as List).cast<Map<String, dynamic>>();
    final backups = (o['backups'] as List).cast<String>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '${o['teams']} of ${o['max_teams']} teams registered. Tap a round to open its console: '
          'teams, progress, answer key, open or close, and resets.',
          style: const TextStyle(color: HuntColors.muted, fontSize: 15.5, height: 1.35),
        ),
        const SizedBox(height: 16),
        _huntCard(o),
        const SizedBox(height: 22),
        const Row(children: [Eyebrow('Teams and answers'), SizedBox(width: 14), Expanded(child: Divider())]),
        const SizedBox(height: 12),
        _bigAction(
          icon: Icons.menu_book_rounded,
          color: HuntColors.seal,
          title: 'Answer book, Round 1 to Round 10',
          detail: 'Every answer on one page, start to finish. Follow a team or read any set.',
          onTap: _openBook,
        ),
        const SizedBox(height: 10),
        _teamsNow(rounds),
        const SizedBox(height: 22),
        const Row(children: [Eyebrow('Test a round'), SizedBox(width: 14), Expanded(child: Divider())]),
        const SizedBox(height: 12),
        TestJumpCard(api: widget.api, rounds: rounds, onDone: _load),
        const SizedBox(height: 22),
        const Row(children: [Eyebrow('Rounds'), SizedBox(width: 14), Expanded(child: Divider())]),
        const SizedBox(height: 12),
        for (final r in rounds) ...[_roundCard(r), const SizedBox(height: 10)],
        const SizedBox(height: 22),
        const Row(children: [
          Eyebrow('Reset everything', color: HuntColors.danger),
          SizedBox(width: 14),
          Expanded(child: Divider()),
        ]),
        const SizedBox(height: 12),
        _bigAction(
          icon: Icons.restart_alt_rounded,
          color: HuntColors.gold,
          title: 'Reset all progress',
          detail: 'Every round, gold total and set assignment is cleared. Teams and their logins are kept.',
          onTap: () => _reset('progress',
              title: 'Reset all progress',
              detail: 'All ${rounds.length} rounds go back to the start for every team: answers, gold and '
                  'assigned sets are deleted. Teams and logins stay, and terminated teams are back in.'),
        ),
        const SizedBox(height: 10),
        _bigAction(
          icon: Icons.delete_forever_rounded,
          color: HuntColors.danger,
          title: 'Factory reset',
          detail: 'Deletes every team, member, login and all progress. Rounds go back to "upcoming".',
          onTap: () => _reset('everything',
              title: 'Factory reset',
              detail: 'Every registered team, its members, logins and all round data are deleted. '
                  'Teams must register again. The test accounts (admin, test1, test2, test3, test4) are re-created '
                  'and you are logged out.'),
        ),
        const SizedBox(height: 14),
        Text(
          backups.isEmpty
              ? 'A backup of the database is saved on the server before every reset.'
              : 'A backup is saved before every reset (server data/backups). Latest: ${backups.first}',
          style: const TextStyle(color: HuntColors.muted, fontSize: 14, height: 1.35),
        ),
        if (_busy) const Padding(padding: EdgeInsets.only(top: 10), child: LinearProgressIndicator()),
      ],
    );
  }

  Future<void> _hunt({required bool start}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(start ? 'Start the hunt?' : 'End the hunt?',
            style: HuntFonts.display(fontSize: 20, color: HuntColors.parchment)),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Text(
            start
                ? 'Every round opens and the game clock runs. Teams still play in order: finishing a round reveals the next.'
                : 'Every round closes for every team and all game clocks stop. Gold is kept.',
            style: const TextStyle(color: HuntColors.parchment, fontSize: 15.5, height: 1.4),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            style: TextButton.styleFrom(foregroundColor: HuntColors.muted),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            style: FilledButton.styleFrom(backgroundColor: HuntColors.seal, foregroundColor: HuntColors.cream),
            child: Text(start ? 'Start' : 'End'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.api.adminHunt(start: start);
      await _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_msg(e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancelFinalCall() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Cancel the countdown?', style: HuntFonts.display(fontSize: 20, color: HuntColors.parchment)),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: const Text(
            'The hunt will not end by itself. The winner is decided once every team finishes, or when you end the hunt. '
            'The countdown cannot be started again.',
            style: TextStyle(color: HuntColors.parchment, fontSize: 15.5, height: 1.4),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            style: TextButton.styleFrom(foregroundColor: HuntColors.muted),
            child: const Text('Keep it running'),
          ),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Cancel countdown')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.api.adminCancelFinalCall();
      await _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_msg(e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// One switch for the whole game, with its clock.
  Widget _huntCard(Map<String, dynamic> o) {
    final clock = GameClock.fromJson(o['hunt'] as Map<String, dynamic>?);
    final call = FinalCall.fromJson(o['final_call'] as Map<String, dynamic>?);
    final allOpen = (o['rounds'] as List).every((r) => (r as Map)['status'] == 'live');
    final String line;
    if (clock.running) {
      line = allOpen
          ? 'The hunt is running. Each team unlocks the next round by finishing the one before.'
          : 'The clock is running, but some rounds are held back. Open the rest to let teams play straight through.';
    } else if (clock.ended) {
      line = 'The hunt is over. Starting again reopens the rounds and the clock carries on.';
    } else {
      line = 'Not started. Starting opens the rounds in order: finishing one reveals the next.';
    }
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: HuntStyle.card(accent: clock.running ? HuntColors.forest : HuntColors.seal, radius: 18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text('The hunt', style: HuntFonts.display(fontSize: 20, color: HuntColors.parchment))),
          GameClockText(clock,
              prefix: 'Game time ',
              style: HuntFonts.body(fontSize: 18, fontWeight: FontWeight.w700, color: HuntColors.gold)),
        ]),
        const SizedBox(height: 6),
        Text(line, style: const TextStyle(color: HuntColors.muted, fontSize: 15.5, height: 1.35)),
        const SizedBox(height: 14),
        Wrap(spacing: 10, runSpacing: 8, children: [
          if (!clock.running || !allOpen)
            FilledButton.icon(
              onPressed: _busy ? null : () => _hunt(start: true),
              style: FilledButton.styleFrom(backgroundColor: HuntColors.seal, foregroundColor: HuntColors.cream),
              icon: const Icon(Icons.play_arrow_rounded),
              label: Text(clock.running ? 'Open all rounds' : (clock.ended ? 'Start again' : 'Start the hunt')),
            ),
          if (clock.running)
            OutlinedButton.icon(
              onPressed: _busy ? null : () => _hunt(start: false),
              style: OutlinedButton.styleFrom(
                  foregroundColor: HuntColors.danger, side: BorderSide(color: HuntColors.danger.withValues(alpha: 0.6))),
              icon: const Icon(Icons.stop_rounded),
              label: const Text('End the hunt'),
            ),
          if (call != null && call.running)
            OutlinedButton.icon(
              onPressed: _busy ? null : _cancelFinalCall,
              icon: const Icon(Icons.timer_off_outlined),
              label: const Text('Cancel the countdown'),
            ),
        ]),
      ]),
    );
  }

  Future<void> _terminate(Map<String, dynamic> t) async {
    final code = t['code'] as String, name = t['team_name'] as String;
    final back = t['terminated'] == true;
    final String? reason;
    if (back) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('Bring $name back?', style: HuntFonts.display(fontSize: 20, color: HuntColors.parchment)),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: const Text(
              'The team carries on where it was stopped, with its gold, and returns to the TV board. '
              'Its clocks kept running while it was out.',
              style: TextStyle(color: HuntColors.parchment, fontSize: 15.5, height: 1.4),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              style: TextButton.styleFrom(foregroundColor: HuntColors.muted),
              child: const Text('Cancel'),
            ),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Bring back')),
          ],
        ),
      );
      reason = ok == true ? '' : null;
    } else {
      reason = await askTermination(context, name);
    }
    if (reason == null || !mounted) return;
    setState(() => _busy = true);
    String text;
    try {
      await widget.api.adminTerminate(code, terminated: !back, reason: reason);
      await _loadPlaying();
      text = back ? '$name is back in the hunt' : '$name has been terminated';
    } catch (e) {
      text = _msg(e);
    }
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  /// Each team, the round it is in and the set it is playing. Tap for its answers.
  Widget _teamsNow(List<Map<String, dynamic>> rounds) {
    final teams = shownTeams(_playing);
    if (teams.isEmpty) return const SizedBox.shrink();
    final narrow = MediaQuery.sizeOf(context).width < 620;
    Widget row(Map<String, dynamic> t) {
      final out = t['terminated'] == true;
      final reason = t['reason'] as String? ?? '';
      final now = out ? null : t['now'] as int?;
      final mine = teamRound(t, now);
      final set = mine?['set'] as int?;
      final name = rounds.where((r) => r['number'] == now).firstOrNull?['name'];
      final total = mine?['total'] as int? ?? 0;
      final done = mine?['done'] as int? ?? 0;
      return InkWell(
        onTap: () => _openBook(t['code'] as String),
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: HuntColors.line))),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${t['team_name']}${t['is_test'] == true ? ' (test)' : ''}',
                    style: HuntFonts.display(fontSize: 17, fontWeight: FontWeight.w800, color: HuntColors.parchment)),
                Text(
                    out
                        ? [whereNow(t), if (reason.isNotEmpty) reason].join('  ·  ')
                        : now == null
                        ? whereNow(t)
                        : ['Round $now: $name', if (total > 0) now == 7 ? 'minute $done of $total' : '$done of $total done'].join('  ·  '),
                    style: TextStyle(
                        color: out ? HuntColors.danger : HuntColors.muted,
                        fontWeight: out ? FontWeight.w700 : null,
                        fontSize: 15)),
              ]),
            ),
            if (now != null)
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 12),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                decoration: HuntStyle.pill(set == null ? HuntColors.muted : HuntColors.teal),
                child: Text(set == null ? 'No set' : 'Set $set',
                    style: HuntFonts.body(
                        fontSize: 18, fontWeight: FontWeight.w800, color: set == null ? HuntColors.muted : HuntColors.teal)),
              ),
            if (!narrow)
              const Text('Answers', style: TextStyle(color: HuntColors.seal, fontWeight: FontWeight.w700, fontSize: 16)),
            const Icon(Icons.chevron_right_rounded, color: HuntColors.seal),
            const SizedBox(width: 6),
            if (narrow)
              IconButton(
                tooltip: out ? 'Bring back' : 'Terminate',
                onPressed: _busy ? null : () => _terminate(t),
                icon: Icon(out ? Icons.undo_rounded : Icons.block_rounded, color: out ? HuntColors.forest : HuntColors.danger),
              )
            else
              SizedBox(
                width: 150,
                child: OutlinedButton(
                  onPressed: _busy ? null : () => _terminate(t),
                  style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      foregroundColor: out ? HuntColors.forest : HuntColors.danger,
                      side: BorderSide(color: (out ? HuntColors.forest : HuntColors.danger).withValues(alpha: 0.6))),
                  child: Text(out ? 'Bring back' : 'Terminate'),
                ),
              ),
          ]),
        ),
      );
    }

    return Container(
      decoration: HuntStyle.card(),
      child: Material(
        color: Colors.transparent,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final t in teams) row(t)]),
      ),
    );
  }

  Widget _roundCard(Map<String, dynamic> r) {
    final n = r['number'] as int;
    final status = r['status'] as String;
    final c = statusColor(status);
    final narrow = MediaQuery.sizeOf(context).width < 520;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(3),
        onTap: () => _openRound(n),
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
          decoration: HuntStyle.card(accent: status == 'live' ? c : null, radius: 18),
          child: Row(children: [
            RoundBadge(number: n, icon: roundIcon(n), size: 48, lit: status == 'live'),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Round $n', style: const TextStyle(fontSize: 14, color: HuntColors.muted)),
                const SizedBox(height: 2),
                Text(r['name'] as String,
                    style: HuntFonts.display(fontSize: 18, fontWeight: FontWeight.w800, color: HuntColors.parchment)),
                const SizedBox(height: 2),
                Text('${r['sets_in_use']} teams started  ·  ${r['completed']} finished',
                    style: const TextStyle(color: HuntColors.muted, fontSize: 14.5)),
                if (narrow) ...[const SizedBox(height: 6), StatusPill(status: status)],
              ]),
            ),
            if (!narrow) StatusPill(status: status),
            const SizedBox(width: 10),
            const Icon(Icons.chevron_right_rounded, color: HuntColors.muted),
          ]),
        ),
      ),
    );
  }

  Widget _bigAction({
    required IconData icon,
    required Color color,
    required String title,
    required String detail,
    required VoidCallback onTap,
  }) =>
      Material(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(3),
        child: InkWell(
          borderRadius: BorderRadius.circular(3),
          onTap: _busy ? null : onTap,
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(3),
              border: Border.all(color: color.withValues(alpha: 0.45)),
            ),
            child: Row(children: [
              Icon(icon, color: color),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 17)),
                  const SizedBox(height: 2),
                  Text(detail, style: const TextStyle(color: HuntColors.muted, fontSize: 15, height: 1.3)),
                ]),
              ),
            ]),
          ),
        ),
      );
}

// ------------------------------------------------------------ shared bits
IconData roundIcon(int n) => const {
      1: Icons.headphones_rounded,
      2: Icons.image_search_rounded,
      3: Icons.lock_open_rounded,
      4: Icons.grid_4x4_rounded,
      5: Icons.bolt_rounded,
      6: Icons.view_in_ar_rounded,
      7: Icons.storefront_rounded,
      8: Icons.qr_code_2_rounded,
      9: Icons.key_rounded,
      10: Icons.shield_rounded,
    }[n] ??
    Icons.flag_rounded;

Color statusColor(String s) => switch (s) {
      'live' => HuntColors.forest,
      'closed' => HuntColors.muted,
      _ => HuntColors.gold,
    };

class StatusPill extends StatelessWidget {
  const StatusPill({super.key, required this.status});
  final String status;

  @override
  Widget build(BuildContext context) {
    final c = statusColor(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: HuntStyle.pill(c),
      child: Text(status.isEmpty ? status : status[0].toUpperCase() + status.substring(1),
          style: HuntFonts.body(fontSize: 14, fontWeight: FontWeight.w700, color: c)),
    );
  }
}

/// Asks the organiser to type RESET before anything is deleted.
Future<bool> confirmReset(BuildContext context, {required String title, required String detail}) async =>
    (await showDialog<bool>(context: context, builder: (_) => _ConfirmDialog(title: title, detail: detail))) ?? false;

class _ConfirmDialog extends StatefulWidget {
  const _ConfirmDialog({required this.title, required this.detail});
  final String title;
  final String detail;

  @override
  State<_ConfirmDialog> createState() => _ConfirmDialogState();
}

class _ConfirmDialogState extends State<_ConfirmDialog> {
  final _c = TextEditingController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  bool get _ok => _c.text.trim().toUpperCase() == 'RESET';

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title, style: HuntFonts.display(fontSize: 20, color: HuntColors.danger)),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(widget.detail, style: const TextStyle(color: HuntColors.parchment, fontSize: 15.5, height: 1.4)),
              const SizedBox(height: 16),
              TextField(
                controller: _c,
                autofocus: true,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) {
                  if (_ok) Navigator.pop(context, true);
                },
                style: const TextStyle(color: HuntColors.parchment),
                decoration: const InputDecoration(labelText: 'Type RESET to confirm'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            style: TextButton.styleFrom(foregroundColor: HuntColors.muted),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: _ok ? () => Navigator.pop(context, true) : null,
            style: FilledButton.styleFrom(backgroundColor: HuntColors.danger, foregroundColor: HuntColors.cream),
            child: const Text('Reset'),
          ),
        ],
      );
}
