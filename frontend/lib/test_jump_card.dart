import 'package:flutter/material.dart';

import 'api.dart';
import 'theme.dart';

/// Organisers: start the test accounts at any round. The rounds before it are
/// finished for them with random gold.
class TestJumpCard extends StatefulWidget {
  const TestJumpCard({super.key, required this.api, required this.rounds, required this.onDone});
  final HuntApi api;
  final List<Map<String, dynamic>> rounds;
  final VoidCallback onDone;

  @override
  State<TestJumpCard> createState() => _TestJumpCardState();
}

class _TestJumpCardState extends State<TestJumpCard> {
  static const _all = ['test1', 'test2', 'test3', 'test4'];
  final _users = {..._all};
  int _round = 1;
  bool _busy = false;
  String? _result;
  bool _failed = false;

  Future<void> _go() async {
    setState(() {
      _busy = true;
      _result = null;
    });
    String text;
    var failed = false;
    try {
      final r = await widget.api.adminJumpTesters(_round, [for (final u in _all) if (_users.contains(u)) u]);
      final teams = (r['teams'] as List).cast<Map<String, dynamic>>();
      text = 'Ready at Round $_round. ${[for (final t in teams) '${t['username']}: ${t['gold']} gold'].join('  ·  ')}';
      widget.onDone();
    } catch (e) {
      failed = true;
      text = e is ApiException ? e.message : 'Cannot reach the hunt server. Is the backend running?';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _result = text;
      _failed = failed;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: HuntStyle.card(accent: HuntColors.teal, radius: 18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Start test teams from any round',
            style: HuntFonts.display(fontSize: 20, color: HuntColors.parchment)),
        const SizedBox(height: 6),
        const Text(
          'Every round before it is marked finished with random gold. What these test teams played so far is '
          'replaced. Real teams are never touched.',
          style: TextStyle(color: HuntColors.muted, fontSize: 15.5, height: 1.35),
        ),
        const SizedBox(height: 14),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final u in _all)
            FilterChip(
              label: Text(u),
              selected: _users.contains(u),
              onSelected: _busy ? null : (on) => setState(() => on ? _users.add(u) : _users.remove(u)),
            ),
        ]),
        const SizedBox(height: 14),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: DropdownButtonFormField<int>(
            initialValue: _round,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Start from'),
            items: [
              for (final r in widget.rounds)
                DropdownMenuItem(
                  value: r['number'] as int,
                  child: Text('Round ${r['number']}: ${r['name']}', overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: _busy ? null : (n) => setState(() => _round = n ?? _round),
          ),
        ),
        const SizedBox(height: 14),
        FilledButton.icon(
          onPressed: _busy || _users.isEmpty ? null : _go,
          style: FilledButton.styleFrom(backgroundColor: HuntColors.seal, foregroundColor: HuntColors.cream),
          icon: const Icon(Icons.fast_forward_rounded),
          label: Text(_busy ? 'Setting up…' : 'Start from Round $_round'),
        ),
        if (_result != null) ...[
          const SizedBox(height: 12),
          Text(_result!,
              style: TextStyle(
                  color: _failed ? HuntColors.danger : HuntColors.forest, fontSize: 15.5, fontWeight: FontWeight.w600)),
        ],
      ]),
    );
  }
}
