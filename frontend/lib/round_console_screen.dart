import 'dart:async';

import 'package:flutter/material.dart';

import 'admin_screen.dart';
import 'api.dart';
import 'instructions_screen.dart';
import 'store.dart';
import 'theme.dart';
import 'widgets.dart';

/// One round's organiser console, inside the app: open/close the round, see
/// every team's set, progress and score, reset a team, and read the full
/// answer key of any set. Same layout for all 8 rounds.
class RoundConsoleScreen extends StatefulWidget {
  const RoundConsoleScreen({super.key, required this.api, required this.round});
  final HuntApi api;
  final int round;

  @override
  State<RoundConsoleScreen> createState() => _RoundConsoleScreenState();
}

class _RoundConsoleScreenState extends State<RoundConsoleScreen> {
  Map<String, dynamic>? _data;
  String? _error;
  bool _busy = false;
  Timer? _timer;

  int? _set; // answer key being shown
  List<Map<String, dynamic>>? _answers;
  String? _answersError;
  final _keyAnchor = GlobalKey();

  static const publicAddress = 'https://treasurehunt.xarvis.online';
  // The address this page was opened with, unless that is one phones cannot open.
  final _stickerBase = TextEditingController(
      text: Uri.base.scheme.startsWith('http') && !const ['localhost', '127.0.0.1'].contains(Uri.base.host)
          ? Uri.base.origin
          : publicAddress);
  bool _showCode = false;

  int get n => widget.round;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _stickerBase.dispose();
    super.dispose();
  }

  String _msg(Object e) => e is ApiException ? e.message : 'Cannot reach the hunt server.';

  void _snack(String s) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  }

  Future<void> _load() async {
    try {
      final d = await widget.api.adminConsole(n);
      if (!mounted) return;
      setState(() {
        _data = d;
        _error = null;
      });
      if (_set == null && (d['sets_total'] as int) > 0) {
        final teams = (d['teams'] as List).cast<Map<String, dynamic>>();
        final first = teams.map((t) => t['set']).whereType<int>().firstOrNull;
        _pickSet(first ?? 1, scroll: false);
      }
    } catch (e) {
      if (mounted) setState(() => _error = _msg(e));
    }
  }

  Future<void> _pickSet(int s, {bool scroll = true}) async {
    setState(() {
      _set = s;
      _answers = null;
      _answersError = null;
    });
    if (scroll) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final c = _keyAnchor.currentContext;
        if (c != null) Scrollable.ensureVisible(c, duration: const Duration(milliseconds: 400), curve: Curves.easeOutCubic);
      });
    }
    try {
      final a = await widget.api.adminAnswers(n, s);
      if (mounted && _set == s) setState(() => _answers = a);
    } catch (e) {
      if (mounted && _set == s) setState(() => _answersError = _msg(e));
    }
  }

  Future<void> _setStatus(String s) async {
    setState(() => _busy = true);
    try {
      await widget.api.adminSetRoundStatus(n, s);
      await _load();
      _snack('Round $n is now $s');
    } catch (e) {
      _snack(_msg(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resetTeam(Map<String, dynamic> t) async {
    final ok = await confirmReset(context,
        title: 'Reset ${t['team_name']} in Round $n',
        detail: 'Wipes this team\'s Round $n answers and gold and frees its set. Other rounds are not touched.');
    if (!ok) return;
    setState(() => _busy = true);
    try {
      await widget.api.adminResetTeam(_data!['slug'] as String, t['code'] as String);
      await _load();
      _snack('${t['team_name']} reset in Round $n');
    } catch (e) {
      _snack(_msg(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _skipTeam(Map<String, dynamic> t, bool skip) async {
    setState(() => _busy = true);
    try {
      await widget.api.adminSkipRound(t['code'] as String, n, skip);
      await _load();
      _snack(skip ? '${t['team_name']} may now move on from Round $n' : '${t['team_name']} is back in Round $n');
    } catch (e) {
      _snack(_msg(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resetRound() async {
    final name = _data?['name'] ?? '';
    final ok = await confirmReset(context,
        title: 'Reset Round $n',
        detail: 'Every team\'s answers, gold and assigned set for Round $n ($name) are deleted. '
            'Other rounds and teams are not touched.');
    if (!ok) return;
    setState(() => _busy = true);
    try {
      final r = await widget.api.adminReset('round', round: n);
      await _load();
      _snack('Round $n reset. Backup saved as ${r['backup']}');
    } catch (e) {
      _snack(_msg(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ------------------------------------------------------------------ build
  @override
  Widget build(BuildContext context) {
    final d = _data;
    return Scaffold(
      body: Stack(children: [
        const Positioned.fill(child: HuntBackdrop(calm: true)),
        SafeArea(
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
              child: Row(children: [
                const HuntBackButton(),
                const SizedBox(width: 12),
                RoundBadge(number: n, icon: roundIcon(n), size: 40),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Round $n console', style: const TextStyle(fontSize: 14, color: HuntColors.muted)),
                    Text(d?['name'] as String? ?? 'Round $n',
                        style: HuntFonts.display(fontSize: 22, color: HuntColors.parchment)),
                  ]),
                ),
                IconButton(
                  tooltip: 'Instructions',
                  icon: const Icon(Icons.menu_book_rounded, color: HuntColors.seal),
                  onPressed: () => InstructionsScreen.open(context, round: n),
                ),
                IconButton(
                  tooltip: 'Refresh',
                  icon: const Icon(Icons.refresh_rounded, color: HuntColors.muted),
                  onPressed: _load,
                ),
              ]),
            ),
            if (_busy) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: d == null
                  ? Center(
                      child: _error != null
                          ? Text(_error!, style: const TextStyle(color: HuntColors.danger))
                          : const CircularProgressIndicator(color: HuntColors.gold),
                    )
                  : SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 48),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 960),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            _statusCard(d),
                            const SizedBox(height: 26),
                            _section('Teams'),
                            ..._teams(d),
                            const SizedBox(height: 26),
                            KeyedSubtree(key: _keyAnchor, child: _section('Answer key')),
                            _answerKey(d),
                            if (n == 8) ...[const SizedBox(height: 26), _section('Stickers'), _ghostStickers()],
                            const SizedBox(height: 30),
                            _section('Danger zone', color: HuntColors.danger),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: OutlinedButton.icon(
                                onPressed: _busy ? null : _resetRound,
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: HuntColors.danger,
                                  side: BorderSide(color: HuntColors.danger.withValues(alpha: 0.6)),
                                ),
                                icon: const Icon(Icons.restart_alt_rounded),
                                label: Text('Reset round $n for every team'),
                              ),
                            ),
                          ]),
                        ),
                      ),
                    ),
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _section(String t, {Color color = HuntColors.parchment}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(children: [Eyebrow(t, color: color), const SizedBox(width: 14), const Expanded(child: Divider())]),
      );

  Widget _statusCard(Map<String, dynamic> d) {
    final status = d['status'] as String;
    final total = d['sets_total'] as int;
    Widget btn(String s, String label, IconData icon) {
      final on = status == s;
      final c = statusColor(s);
      return Padding(
        padding: const EdgeInsets.only(right: 8, bottom: 8),
        child: on
            ? FilledButton.icon(
                onPressed: null,
                style: FilledButton.styleFrom(
                    disabledBackgroundColor: c, disabledForegroundColor: HuntColors.cream),
                icon: Icon(icon, size: 18),
                label: Text(label),
              )
            : OutlinedButton.icon(
                onPressed: _busy ? null : () => _setStatus(s),
                style: OutlinedButton.styleFrom(foregroundColor: c, side: BorderSide(color: c.withValues(alpha: 0.5))),
                icon: Icon(icon, size: 18),
                label: Text(label),
              ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: HuntStyle.card(accent: status == 'live' ? statusColor(status) : null, radius: 18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          const Eyebrow('Round status'),
          StatusPill(status: status),
          if (total > 0)
            Text('${d['sets_free']} of $total sets free',
                style: const TextStyle(color: HuntColors.muted, fontSize: 15)),
        ]),
        const SizedBox(height: 14),
        Wrap(children: [
          btn('upcoming', 'Upcoming', Icons.schedule_rounded),
          btn('live', 'Open round', Icons.play_arrow_rounded),
          btn('closed', 'Close round', Icons.stop_rounded),
        ]),
        Text(d['kind'] as String? ?? '', style: const TextStyle(color: HuntColors.muted, fontSize: 14.5)),
      ]),
    );
  }

  List<Widget> _teams(Map<String, dynamic> d) {
    final teams = (d['teams'] as List).cast<Map<String, dynamic>>();
    if (teams.isEmpty) {
      return const [Text('No teams registered yet.', style: TextStyle(color: HuntColors.muted))];
    }
    return [for (final t in teams) Padding(padding: const EdgeInsets.only(bottom: 10), child: _teamCard(t))];
  }

  Widget _teamCard(Map<String, dynamic> t) {
    final status = t['status'] as String;
    final done = t['done'] as int, total = t['total'] as int;
    final set = t['set'] as int?;
    final finished = status == 'completed';
    final started = t['started'] as bool;
    final accent = finished ? HuntColors.forest : (started ? HuntColors.gold : HuntColors.muted);
    final job = t['job'] as Map<String, dynamic>?;
    final narrow = MediaQuery.sizeOf(context).width < 680;

    final name = Row(children: [
      Flexible(
        child: Text(t['team_name'] as String,
            overflow: TextOverflow.ellipsis,
            style: HuntFonts.display(fontSize: 16.5, fontWeight: FontWeight.w800, color: HuntColors.parchment)),
      ),
      if (t['is_test'] == true) ...[
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: HuntStyle.pill(HuntColors.violet),
          child: Text('Test: ${t['username']}',
              style: const TextStyle(color: HuntColors.violet, fontSize: 14, fontWeight: FontWeight.w700)),
        ),
      ],
    ]);
    final meta = Text(
      [
        t['code'],
        if (set != null) 'set $set',
        if (t['coins'] != null) '${t['coins']} silver',
        switch (t['access']) {
          'skipped' => 'moved on',
          'sealed' => 'still in an earlier round',
          _ => finished ? 'finished' : (started ? 'playing' : 'not started'),
        },
      ].join('  ·  '),
      style: const TextStyle(color: HuntColors.muted, fontSize: 15),
    );
    final progress = SizedBox(
      width: narrow ? double.infinity : 190,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(total > 0 ? '${t['unit']} $done of $total' : '-',
            style: HuntFonts.body(fontSize: 15, color: accent, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        StepMeter(done: done, total: total == 0 ? 1 : total, height: 8, color: accent),
      ]),
    );
    final score = SizedBox(
      width: 70,
      child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Text('${t['score']}',
            style: HuntFonts.body(fontSize: 24, fontWeight: FontWeight.w700, color: started ? HuntColors.gold : accent, height: 1)),
        const Text('gold', style: TextStyle(fontSize: 14, color: HuntColors.muted)),
      ]),
    );
    final actions = Wrap(spacing: 8, runSpacing: 8, children: [
      if (set != null)
        OutlinedButton.icon(
          onPressed: () => _pickSet(set),
          icon: const Icon(Icons.key_rounded, size: 16),
          label: Text('Answers, set $set'),
        ),
      if (t['username'] != 'admin' && (t['access'] == 'playing' || t['access'] == 'open'))
        TextButton.icon(
          onPressed: _busy ? null : () => _skipTeam(t, true),
          icon: const Icon(Icons.skip_next_rounded, size: 16),
          label: const Text('Let them move on'),
        ),
      if (t['access'] == 'skipped')
        TextButton.icon(
          onPressed: _busy ? null : () => _skipTeam(t, false),
          icon: const Icon(Icons.undo_rounded, size: 16),
          label: const Text('Bring them back'),
        ),
      if (started)
        TextButton.icon(
          onPressed: _busy ? null : () => _resetTeam(t),
          style: TextButton.styleFrom(foregroundColor: HuntColors.danger),
          icon: const Icon(Icons.restart_alt_rounded, size: 16),
          label: const Text('Reset team'),
        ),
    ]);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: HuntStyle.card(accent: started ? accent : null, radius: 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (narrow) ...[
          Row(children: [Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [name, meta])), score]),
          const SizedBox(height: 10),
          progress,
          const SizedBox(height: 10),
          actions,
        ] else
          Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                name,
                const SizedBox(height: 3),
                meta,
                const SizedBox(height: 8),
                actions,
              ]),
            ),
            const SizedBox(width: 16),
            progress,
            const SizedBox(width: 20),
            score,
          ]),
        if (job != null) ...[
          const SizedBox(height: 12),
          _answerTile({
            'label': 'Current job: ${job['tier']}, ${job['title']}',
            'answer': job['answer'],
            'detail': [job['prompt'], if ((job['show'] ?? '') != '') 'shown: ${job['show']}'].join('  ·  '),
          }),
        ],
      ]),
    );
  }

  Widget _answerKey(Map<String, dynamic> d) {
    final total = d['sets_total'] as int;
    if (total == 0) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: HuntStyle.card(radius: 16),
        child: const Text(
          'Black Market jobs are random for every team, so there is no fixed answer key. '
          'Each team\'s current job and its answer is shown live on its card above.',
          style: TextStyle(color: HuntColors.muted, fontSize: 15.5, height: 1.4),
        ),
      );
    }
    final teams = (d['teams'] as List).cast<Map<String, dynamic>>();
    final who = teams.where((t) => t['set'] == _set).map((t) => t['team_name']).join(', ');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (var s = 1; s <= total; s++)
          ChoiceChip(
            label: Text('Set $s'),
            selected: _set == s,
            onSelected: (_) => _pickSet(s, scroll: false),
            showCheckmark: false,
            selectedColor: HuntColors.seal,
            labelStyle: TextStyle(
                color: _set == s ? HuntColors.cream : HuntColors.parchment, fontWeight: FontWeight.w700),
          ),
      ]),
      const SizedBox(height: 10),
      Text(who.isEmpty ? 'No team has set $_set right now.' : 'Set $_set is played by: $who',
          style: const TextStyle(color: HuntColors.muted, fontSize: 15)),
      const SizedBox(height: 12),
      if (_answersError != null)
        Text(_answersError!, style: const TextStyle(color: HuntColors.danger))
      else if (_answers == null)
        const Padding(
            padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator(color: HuntColors.gold)))
      else
        for (final a in _answers!) Padding(padding: const EdgeInsets.only(bottom: 8), child: _answerTile(a)),
    ]);
  }

  Widget _answerTile(Map<String, dynamic> a) => Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        decoration: BoxDecoration(
          color: HuntColors.panelHi,
          borderRadius: BorderRadius.circular(3),
          border: Border.all(color: HuntColors.line),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(a['label'] as String,
              style: const TextStyle(color: HuntColors.muted, fontSize: 15, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          SelectableText('${a['answer']}',
              style: HuntFonts.code(fontSize: 20, color: HuntColors.parchment)),
          if ((a['detail'] as String? ?? '').isNotEmpty) ...[
            const SizedBox(height: 4),
            SelectableText(a['detail'] as String,
                style: const TextStyle(color: HuntColors.parchment, fontSize: 15, height: 1.4)),
          ],
        ]),
      );

  // ------------------------------------------- Round 8: Ghost Signal stickers
  bool get _localAddress {
    final h = Uri.tryParse(_stickerBase.text.trim())?.host ?? '';
    return h == 'localhost' || h == '127.0.0.1' || h.isEmpty;
  }

  Future<void> _downloadPdf(String name, Future<List<int>> Function(String address) fetch) async {
    final address = _stickerBase.text.trim().replaceAll(RegExp(r'/+$'), '');
    setState(() => _busy = true);
    try {
      downloadFile(name, await fetch(address), 'application/pdf');
      _snack('PDF downloaded. QR codes point to $address');
    } catch (e) {
      _snack(_msg(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _ghostStickers() => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: HuntColors.teal.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(3),
          border: Border.all(color: HuntColors.teal.withValues(alpha: 0.45)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text(
            'Three PDFs of the same 25 QR codes. Print at 100% / Actual size so each QR is 3 cm. '
            'The codes only work while the address below works, so check it before you print.',
            style: TextStyle(color: HuntColors.muted, fontSize: 15, height: 1.4),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _stickerBase,
            onChanged: (_) => setState(() {}),
            style: const TextStyle(color: HuntColors.parchment),
            decoration: const InputDecoration(
              labelText: 'Address inside the QR codes',
              prefixIcon: Icon(Icons.public_rounded, size: 20),
            ),
          ),
          if (_localAddress) ...[
            const SizedBox(height: 8),
            const Text('Phones cannot open "localhost". Use the public https address.',
                style: TextStyle(color: HuntColors.danger, fontSize: 15)),
          ],
          const SizedBox(height: 14),
          _pdfRow(
            title: 'QR and place, to print and stick',
            detail: 'One page to cut out. Each QR with only the name of its place under it.',
            onTap: () => _downloadPdf('round8-qr-and-place.pdf', widget.api.adminGhostPlaceStickersPdf),
          ),
          _pdfRow(
            title: 'Full QR list with answers',
            detail: 'Organisers only. Code, place, exact spot, riddle and which sets use it.',
            onTap: () => _downloadPdf('round8-qr-list.pdf', widget.api.adminGhostQrListPdf),
          ),
          _pdfRow(
            title: 'Plain stickers and placement list',
            detail: 'Page 1: QR codes without place names. Page 2: where each one goes.',
            onTap: () => _downloadPdf(
                'ghost-signal-stickers.pdf', (a) => widget.api.adminGhostStickersPdf(a, showCode: _showCode)),
          ),
          SwitchListTile(
            value: _showCode,
            onChanged: (v) => setState(() => _showCode = v),
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text('Plain stickers: print the code under each QR',
                style: TextStyle(color: HuntColors.parchment, fontSize: 15)),
            subtitle: const Text('Off: teams must scan to get the code. On: they can read it without a phone.',
                style: TextStyle(color: HuntColors.muted, fontSize: 14)),
          ),
        ]),
      );

  Widget _pdfRow({required String title, required String detail, required VoidCallback onTap}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title,
                  style: const TextStyle(color: HuntColors.parchment, fontSize: 16, fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(detail, style: const TextStyle(color: HuntColors.muted, fontSize: 14, height: 1.35)),
            ]),
          ),
          const SizedBox(width: 12),
          FilledButton.icon(
            onPressed: _busy || _localAddress ? null : onTap,
            style: FilledButton.styleFrom(backgroundColor: HuntColors.teal, foregroundColor: HuntColors.cream),
            icon: const Icon(Icons.picture_as_pdf_rounded),
            label: const Text('Download'),
          ),
        ]),
      );
}
