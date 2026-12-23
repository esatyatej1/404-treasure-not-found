import 'package:flutter/material.dart';

import 'api.dart';
import 'pause.dart';
import 'theme.dart';
import 'widgets.dart';

const _maxTitle = 80;
const _maxMessage = 500;

String _errorText(Object e) => e is ApiException ? e.message : 'Cannot reach the hunt server. Is the backend running?';

/// Pauses the game for everyone, with an optional message.
Future<void> showPauseDialog(BuildContext context, HuntApi api) => showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _BroadcastDialog(api: api, announce: false),
    );

/// Sends an announcement (which also pauses the game). If one is already on
/// screen, it starts from that text.
Future<void> showAnnounceDialog(BuildContext context, HuntApi api) => showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _BroadcastDialog(api: api, announce: true),
    );

/// Pause, resume and announce, shared by the console card and the home screen.
/// [compact] is the pair of small buttons beside the Organiser button.
class PauseControls extends StatefulWidget {
  const PauseControls({super.key, required this.api, this.compact = false});
  final HuntApi api;
  final bool compact;

  @override
  State<PauseControls> createState() => _PauseControlsState();
}

class _PauseControlsState extends State<PauseControls> {
  bool _resuming = false;

  Future<void> _resume() async {
    if (_resuming) return;
    setState(() => _resuming = true);
    try {
      await widget.api.adminResume();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_errorText(e))));
    } finally {
      if (mounted) setState(() => _resuming = false);
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Broadcast>(
        valueListenable: HuntPause.state,
        builder: (context, b, _) => LayoutBuilder(builder: (context, box) {
          final compact = widget.compact;
          final main = GoldButton(
            label: b.paused
                ? (compact ? 'Resume' : 'Resume the game')
                : (compact ? 'Pause' : 'Pause the game'),
            icon: b.paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
            height: compact ? 38 : 58,
            loading: _resuming,
            onTap: _resuming ? null : (b.paused ? _resume : () => showPauseDialog(context, widget.api)),
          );
          final announce = GhostButton(
            icon: Icons.campaign_rounded,
            label: compact ? 'Announce' : (b.isAnnouncement ? 'Change announcement' : 'Send announcement'),
            color: HuntColors.seal,
            height: compact ? 38 : 58,
            onTap: _resuming ? null : () => showAnnounceDialog(context, widget.api),
          );
          if (compact || box.maxWidth >= 560) {
            return Row(children: [
              Expanded(child: main),
              SizedBox(width: compact ? 8 : 12),
              Expanded(child: announce),
            ]);
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [main, const SizedBox(height: 10), announce],
          );
        }),
      );
}

/// Top of the organiser console: is the game running, and what is on
/// everyone's screen.
class PauseCard extends StatelessWidget {
  const PauseCard({super.key, required this.api});
  final HuntApi api;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Broadcast>(
        valueListenable: HuntPause.state,
        builder: (context, b, _) {
          final color = b.paused ? HuntColors.seal : HuntColors.forest;
          return Container(
            clipBehavior: Clip.antiAlias,
            decoration: HuntStyle.card(accent: color, radius: 18),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Container(
                color: b.paused ? HuntColors.seal : null,
                padding: EdgeInsets.fromLTRB(18, b.paused ? 14 : 18, 18, b.paused ? 14 : 0),
                child: Row(children: [
                  Icon(b.paused ? Icons.pause_circle_filled_rounded : Icons.play_circle_fill_rounded,
                      size: 30, color: b.paused ? HuntColors.cream : color),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(b.paused ? 'Game is paused for everyone' : 'Game is running',
                        style: HuntFonts.display(fontSize: 22, color: b.paused ? HuntColors.cream : color)),
                  ),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  if (b.paused) ...[_OnScreen(b), const SizedBox(height: 14)],
                  PauseControls(api: api),
                  const SizedBox(height: 12),
                  const Text(
                    'Pausing and announcements both stop every clock and cover every screen until you resume.',
                    style: TextStyle(color: HuntColors.muted, fontSize: 15.5, height: 1.35),
                  ),
                ]),
              ),
            ]),
          );
        },
      );
}

class _OnScreen extends StatelessWidget {
  const _OnScreen(this.b);
  final Broadcast b;

  @override
  Widget build(BuildContext context) {
    final title = b.title.isNotEmpty ? b.title : (b.isAnnouncement ? 'Announcement' : 'Game paused');
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: HuntColors.panelHi,
        borderRadius: BorderRadius.circular(HuntStyle.r),
        border: Border.all(color: HuntColors.line),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Eyebrow('Everyone sees this now'),
        const SizedBox(height: 6),
        Text(title, style: HuntFonts.display(fontSize: 18, color: HuntColors.parchment)),
        const SizedBox(height: 4),
        Text(b.message.isNotEmpty ? b.message : 'No message added.',
            style: TextStyle(
                color: b.message.isNotEmpty ? HuntColors.parchment : HuntColors.muted, fontSize: 16, height: 1.4)),
      ]),
    );
  }
}

class _BroadcastDialog extends StatefulWidget {
  const _BroadcastDialog({required this.api, required this.announce});
  final HuntApi api;
  final bool announce;

  @override
  State<_BroadcastDialog> createState() => _BroadcastDialogState();
}

class _BroadcastDialogState extends State<_BroadcastDialog> {
  late final bool _changing = widget.announce && HuntPause.state.value.isAnnouncement;
  late final _title = TextEditingController(text: _changing ? HuntPause.state.value.title : '');
  late final _message = TextEditingController(text: _changing ? HuntPause.state.value.message : '');
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _message.dispose();
    super.dispose();
  }

  bool get _ready => !_busy && (!widget.announce || _message.text.trim().isNotEmpty);

  Future<void> _send() async {
    if (!_ready) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final message = _message.text.trim();
      if (widget.announce) {
        await widget.api.adminAnnounce(message, title: _title.text.trim());
      } else {
        await widget.api.adminPause(message: message);
      }
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _errorText(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final announce = widget.announce;
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        scrollable: true,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        title: Text(
          announce ? (_changing ? 'Change the announcement' : 'Send an announcement') : 'Pause the game?',
          style: HuntFonts.display(fontSize: 20, color: HuntColors.parchment),
        ),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                announce
                    ? 'It fills every screen and pauses the game for everyone until you resume.'
                    : 'Every clock stops and every screen is covered until you resume.',
                style: const TextStyle(color: HuntColors.parchment, fontSize: 15.5, height: 1.4),
              ),
              const SizedBox(height: 16),
              if (announce) ...[
                TextField(
                  controller: _title,
                  enabled: !_busy,
                  maxLength: _maxTitle,
                  textInputAction: TextInputAction.next,
                  style: const TextStyle(color: HuntColors.parchment),
                  decoration: const InputDecoration(labelText: 'Title (optional)'),
                ),
                const SizedBox(height: 8),
              ],
              TextField(
                controller: _message,
                enabled: !_busy,
                autofocus: true,
                maxLength: _maxMessage,
                minLines: announce ? 4 : 2,
                maxLines: announce ? 8 : 5,
                keyboardType: TextInputType.multiline,
                onChanged: (_) => setState(() {}),
                style: const TextStyle(color: HuntColors.parchment),
                decoration: InputDecoration(
                  labelText: announce ? 'Message' : 'Message (optional)',
                  alignLabelWithHint: true,
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!, style: const TextStyle(color: HuntColors.danger, fontSize: 15, height: 1.35)),
              ],
              if (_busy) const Padding(padding: EdgeInsets.only(top: 10), child: LinearProgressIndicator()),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(),
            style: TextButton.styleFrom(foregroundColor: HuntColors.muted),
            child: const Text('Cancel'),
          ),
          FilledButton.icon(
            onPressed: _ready ? _send : null,
            style: FilledButton.styleFrom(backgroundColor: HuntColors.seal, foregroundColor: HuntColors.cream),
            icon: Icon(announce ? Icons.campaign_rounded : Icons.pause_rounded),
            label: Text(announce ? 'Send and pause' : 'Pause for everyone'),
          ),
        ],
      ),
    );
  }
}
