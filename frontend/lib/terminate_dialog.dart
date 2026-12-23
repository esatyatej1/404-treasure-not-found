import 'package:flutter/material.dart';

import 'theme.dart';

/// Asks the organiser before a team is thrown out. Returns the reason
/// ('' if none was given), or null when cancelled.
Future<String?> askTermination(BuildContext context, String team) =>
    showDialog<String>(context: context, builder: (_) => _TerminateDialog(team: team));

class _TerminateDialog extends StatefulWidget {
  const _TerminateDialog({required this.team});
  final String team;

  @override
  State<_TerminateDialog> createState() => _TerminateDialogState();
}

class _TerminateDialogState extends State<_TerminateDialog> {
  // The two rules on the rules page that lead to termination.
  static const _reasons = ['Used AI', 'Removed a QR code'];
  final _c = TextEditingController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        scrollable: true,
        title: Text('Terminate ${widget.team}?', style: HuntFonts.display(fontSize: 20, color: HuntColors.danger)),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text(
              'The team is stopped at once, whatever round it is in. It leaves the TV board and cannot win. '
              'Nothing is deleted, so you can bring it back.',
              style: TextStyle(color: HuntColors.parchment, fontSize: 15.5, height: 1.4),
            ),
            const SizedBox(height: 14),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final r in _reasons)
                ChoiceChip(
                  label: Text(r),
                  selected: _c.text == r,
                  onSelected: (on) => setState(() => _c.text = on ? r : ''),
                ),
            ]),
            const SizedBox(height: 14),
            TextField(
              controller: _c,
              maxLength: 200,
              onChanged: (_) => setState(() {}),
              style: const TextStyle(color: HuntColors.parchment),
              decoration: const InputDecoration(labelText: 'Reason, shown to the team (optional)'),
            ),
          ]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            style: TextButton.styleFrom(foregroundColor: HuntColors.muted),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, _c.text.trim()),
            style: FilledButton.styleFrom(backgroundColor: HuntColors.danger, foregroundColor: HuntColors.cream),
            child: const Text('Terminate'),
          ),
        ],
      );
}
