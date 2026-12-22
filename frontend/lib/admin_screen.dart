import 'package:flutter/material.dart';

import 'api.dart';
import 'round_console_screen.dart';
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

  @override
  void initState() {
    super.initState();
    _load();
  }

  String _msg(Object e) => e is ApiException ? e.message : 'Cannot reach the hunt server. Is the backend running?';

  Future<void> _load() async {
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
                      tooltip: 'Refresh',
                      icon: const Icon(Icons.refresh_rounded, color: HuntColors.muted),
                      onPressed: _load,
                    ),
                  ]),
                ),
                Expanded(
                  child: o == null
                      ? Center(
                          child: _error != null
                              ? Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Text(_error!,
                                      textAlign: TextAlign.center, style: const TextStyle(color: HuntColors.danger)),
                                )
                              : const CircularProgressIndicator(color: HuntColors.gold),
                        )
                      : ListView(
                          padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
                          children: [
                            Center(
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 860),
                                child: _body(o),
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
          detail: 'Every round, score and set assignment is cleared. Teams and their logins are kept.',
          onTap: () => _reset('progress',
              title: 'Reset all progress',
              detail: 'All ${rounds.length} rounds go back to the start for every team: answers, scores and '
                  'assigned sets are deleted. Teams and logins stay.'),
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
                : 'Every round closes for every team and all game clocks stop. Scores are kept.',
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

  /// One switch for the whole game, with its clock.
  Widget _huntCard(Map<String, dynamic> o) {
    final clock = GameClock.fromJson(o['hunt'] as Map<String, dynamic>?);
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
        ]),
      ]),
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
