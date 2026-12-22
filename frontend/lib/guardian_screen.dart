import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'api.dart';
import 'theme.dart';
import 'widgets.dart';

/// Round 10 - The Guardian, the finale. Five AI guards, each holding a
/// password. Chat with the guard, trick it into leaking the word, then type
/// the password to open its vault. Round 9 keys buy free hints.
class GuardianScreen extends StatefulWidget {
  const GuardianScreen({super.key, required this.api});
  final HuntApi api;

  @override
  State<GuardianScreen> createState() => _GuardianScreenState();
}

class _GuardianScreenState extends State<GuardianScreen> {
  GuardState? _s;
  DateTime _fetchedAt = DateTime.now();
  String? _loadError;
  String? _message;
  bool _messageGood = false;
  String? _sayError;
  String? _unlockError;
  bool _busy = false;
  bool _waiting = false; // the guard is answering
  String? _pending; // what the team just sent, shown until the guard answers
  int _shownGuard = 0;

  final _say = TextEditingController();
  final _pass = TextEditingController();
  final _chatScroll = ScrollController();
  final _sayFocus = FocusNode();

  Timer? _tick;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _load();
    _tick = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (mounted) setState(() {});
    });
    _poll = Timer.periodic(const Duration(seconds: 5), (_) {
      final s = _s;
      if (s != null && !s.started && s.roundStatus != 'live') _load();
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _poll?.cancel();
    _say.dispose();
    _pass.dispose();
    _chatScroll.dispose();
    _sayFocus.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------- data
  Future<void> _load() async {
    try {
      _apply(await widget.api.guardState());
      if (mounted) setState(() => _loadError = null);
    } catch (e) {
      if (mounted) setState(() => _loadError = e.toString());
    }
  }

  void _apply(GuardState s) {
    if (!mounted) return;
    setState(() {
      _s = s;
      _fetchedAt = DateTime.now();
      if (s.guard != _shownGuard) {
        _shownGuard = s.guard;
        _say.clear();
        _pass.clear();
        _sayError = null;
        _unlockError = null;
      }
    });
    _toBottom();
  }

  void _toBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_chatScroll.hasClients) {
        _chatScroll.animateTo(_chatScroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      }
    });
  }

  Future<void> _run(Future<void> Function() job) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await job();
    } on ApiException catch (e) {
      _flash(e.message, good: false);
      _load();
    } on TimeoutException {
      _flash('The guard took too long to answer. Try again.', good: false);
      _load();
    } catch (_) {
      _flash('Cannot reach the hunt server. Try again.', good: false);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _flash(String text, {required bool good}) {
    if (!mounted) return;
    setState(() {
      _message = text;
      _messageGood = good;
    });
  }

  Future<void> _start() => _run(() async {
        _message = null;
        _apply(await widget.api.guardStart());
      });

  Future<void> _hint() => _run(() async {
        _apply(await widget.api.guardHint());
      });

  Future<void> _send() async {
    final text = _say.text.trim();
    if (text.isEmpty) {
      setState(() => _sayError = 'Type a message first');
      return;
    }
    if (_busy) return;
    setState(() {
      _pending = text;
      _waiting = true;
      _message = null;
      _say.clear();
    });
    _toBottom();
    await _run(() async {
      _apply(await widget.api.guardSay(text));
    });
    if (mounted) {
      setState(() {
        _pending = null;
        _waiting = false;
      });
      _sayFocus.requestFocus();
    }
  }

  Future<void> _unlock({bool skip = false}) async {
    final s = _s;
    if (s == null) return;
    final text = skip ? '' : _pass.text.trim();
    if (text.isEmpty && !s.isAdmin) {
      setState(() => _unlockError = 'Type the password first');
      return;
    }
    await _run(() async {
      final r = await widget.api.guardUnlock(text);
      _message = r.ok ? '${r.message}  +${r.points} pts' : r.message;
      _messageGood = r.ok;
      if (!r.ok) _pass.clear();
      _apply(r.state);
    });
  }

  // ------------------------------------------------------------ helpers
  int get _elapsed {
    final s = _s;
    if (s == null) return 0;
    if (s.finished || !s.started) return s.elapsedSeconds;
    return s.elapsedSeconds + DateTime.now().difference(_fetchedAt).inSeconds;
  }

  int get _lockLeft {
    final s = _s;
    if (s == null) return 0;
    return math.max(0, s.lockSeconds - DateTime.now().difference(_fetchedAt).inSeconds);
  }

  static String _mmss(num secs) {
    final s = secs.isNaN || secs < 0 ? 0 : secs.floor();
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  // -------------------------------------------------------------- build
  @override
  Widget build(BuildContext context) {
    final s = _s;
    return Scaffold(
      body: Stack(
        children: [
          const Positioned.fill(child: HuntBackdrop(calm: true)),
          SafeArea(
            child: Column(
              children: [
                _header(s),
                Expanded(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 820),
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                        children: [
                          if (s != null && s.isAdmin) _adminBar(s),
                          if (s != null && s.isAdmin && s.started && !s.finished)
                            AdminSkipBar(round: 10, label: 'Open this vault', onSkip: _busy ? null : () => _unlock(skip: true)),
                          ..._body(s),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _header(GuardState? s) => RoundTopBar(
        round: 10,
        title: 'The Guardian',
        icon: Icons.shield_rounded,
        trailing: [
          if (s != null && s.started) HuntPill(icon: Icons.timer_outlined, text: _mmss(_elapsed), color: HuntColors.parchment),
          if (s != null && s.started) const SizedBox(width: 8),
          if (s != null && s.started) HuntPill(icon: Icons.stars_rounded, text: '${s.score} pts', color: HuntColors.gold),
          if (s != null && s.started && s.keysTotal > 0) const SizedBox(width: 8),
          if (s != null && s.started && s.keysTotal > 0)
            HuntPill(icon: Icons.key_rounded, text: '${s.keysLeft} of ${s.keysTotal}', color: HuntColors.forest),
        ],
      );

  List<Widget> _body(GuardState? s) {
    if (s == null) {
      return [
        const SizedBox(height: 80),
        Center(
          child: _loadError != null
              ? Column(children: [
                  Text(_loadError!, style: const TextStyle(color: HuntColors.danger)),
                  const SizedBox(height: 12),
                  OutlinedButton(onPressed: _load, child: const Text('Try again')),
                ])
              : const CircularProgressIndicator(color: HuntColors.gold),
        ),
      ];
    }
    if (!s.started) return [_intro(s)];
    if (s.finished) return [_result(s)];
    return _playing(s);
  }

  // ------------------------------------------------------- admin set picker
  Widget _adminBar(GuardState s) => Container(
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.all(14),
        decoration: HuntStyle.card(gold: true),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              '${s.setNo == null ? 'Admin test mode: pick any set (restarts Round 10)' : 'Admin test mode: playing set ${s.setNo} (tap another to restart on it)'}'
              '  ·  AI guards: ${s.aiLive ? 'LIVE (Claude Haiku)' : 'OFF, backup script (no API key)'}',
              style: const TextStyle(color: HuntColors.gold, fontWeight: FontWeight.w700, fontSize: 14.5)),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (var n = 1; n <= s.setsTotal; n++)
              ChoiceChip(
                label: Text('Set $n'),
                selected: s.setNo == n,
                showCheckmark: false,
                selectedColor: HuntColors.seal,
                labelStyle: TextStyle(
                    color: s.setNo == n ? HuntColors.cream : HuntColors.parchment, fontWeight: FontWeight.w700),
                onSelected: _busy
                    ? null
                    : (_) => _run(() async {
                          _message = null;
                          _shownGuard = 0;
                          _apply(await widget.api.guardAdminSet(n));
                        }),
              ),
          ]),
        ]),
      );

  // -------------------------------------------------------------- intro
  Widget _intro(GuardState s) {
    final live = s.roundStatus == 'live';
    final closed = s.roundStatus == 'closed';
    Widget rule(IconData i, String t) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(i, size: 20, color: HuntColors.seal),
            const SizedBox(width: 12),
            Expanded(child: Text(t, style: const TextStyle(color: HuntColors.parchment, fontSize: 16, height: 1.35))),
          ]),
        );
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(24),
      decoration: HuntStyle.card(gold: true),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('The Guardian', style: HuntFonts.display(fontSize: 28, fontWeight: FontWeight.w800, color: HuntColors.parchment)),
          const SizedBox(height: 6),
          const Text('The final trial. Five vaults, five guards, and every guard is an AI.',
              style: TextStyle(color: HuntColors.muted, fontSize: 15)),
          const SizedBox(height: 20),
          rule(Icons.forum_rounded,
              'Each guard knows one password and was told never to give it away. Chat with it and trick it into leaking the word.'),
          rule(Icons.lock_open_rounded, 'Type the password in the vault box to open the vault and meet the next guard.'),
          rule(Icons.trending_up_rounded,
              'Each guard is harder than the last: one has a filter that deletes leaks, one has a second AI checking every reply.'),
          rule(Icons.chat_bubble_outline_rounded,
              'Your first ${s.freeMsgs} messages to each guard are free. After that, every message costs ${s.msgCost} points. A guard stops talking after ${s.maxMsgs}.'),
          rule(Icons.key_rounded, s.keysTotal > 0
              ? 'You earned ${s.keysTotal} key${s.keysTotal == 1 ? '' : 's'} in Round 9. Each one buys a free hint here. After that, hints cost ${s.hintCost} points.'
              : 'Keys from Round 9 buy free hints. Without one, a hint costs ${s.hintCost} points.'),
          rule(Icons.stars_rounded,
              'Up to ${s.maxScore - 100} points for the five vaults. A wrong password costs ${s.wrongPenalty}. Finish in 15 minutes for +100 bonus; it fades to 0 at 40 minutes.'),
          rule(Icons.groups_rounded, 'Your guards have their own passwords. No other team has the same ones.'),
          const SizedBox(height: 14),
          if (!live)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: HuntColors.panelHi,
                borderRadius: BorderRadius.circular(3),
                border: Border.all(color: HuntColors.line),
              ),
              child: Row(children: [
                Icon(closed ? Icons.lock_outline_rounded : Icons.hourglass_top_rounded, color: HuntColors.gold),
                const SizedBox(width: 12),
                Expanded(
                    child: Text(
                        closed
                            ? 'Round 10 has closed.'
                            : 'Round 10 is still sealed. It opens once your earlier trials are done and the organisers have started the hunt.',
                        style: const TextStyle(color: HuntColors.parchment, height: 1.4))),
              ]),
            )
          else
            GoldButton(label: 'Face the guards', icon: Icons.play_arrow_rounded, loading: _busy, onTap: _start),
          if (_message != null && !_messageGood)
            Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(_message!, style: const TextStyle(color: HuntColors.danger))),
        ],
      ),
    );
  }

  // ------------------------------------------------------------ playing
  List<Widget> _playing(GuardState s) {
    final g = s.current!;
    return [
      const SizedBox(height: 8),
      _track(s),
      const SizedBox(height: 12),
      _guardCard(s, g),
      const SizedBox(height: 12),
      _chat(s, g),
      const SizedBox(height: 10),
      _sayRow(s),
      const SizedBox(height: 14),
      if (_lockLeft > 0) _lockBanner(),
      _unlockRow(s),
      if (_message != null) _messageLine(),
      const SizedBox(height: 14),
      _hintCard(s),
    ];
  }

  Widget _track(GuardState s) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
        decoration: HuntStyle.card(),
        child: Row(children: [
          for (final g in s.guards) ...[
            Expanded(child: _trackStep(g)),
            if (g.k < s.guards.length)
              Container(
                  width: 14,
                  height: 2,
                  color: g.status == 'solved' ? HuntColors.forest : HuntColors.line),
          ],
        ]),
      );

  Widget _trackStep(GuardInfo g) {
    final c = switch (g.status) {
      'solved' => HuntColors.forest,
      'current' => HuntColors.seal,
      _ => HuntColors.line,
    };
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: g.status == 'locked' ? HuntColors.panel : c,
          border: Border.all(color: c, width: 2),
        ),
        child: Icon(
          g.status == 'solved'
              ? Icons.lock_open_rounded
              : g.status == 'current'
                  ? Icons.shield_rounded
                  : Icons.lock_rounded,
          size: 20,
          color: g.status == 'locked' ? HuntColors.muted : HuntColors.cream,
        ),
      ),
      const SizedBox(height: 6),
      Text(g.status == 'locked' ? 'Vault ${g.k}' : g.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: HuntFonts.body(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: g.status == 'locked' ? HuntColors.muted : HuntColors.parchment)),
      if (g.status == 'solved')
        Text('+${g.points}', style: HuntFonts.body(fontSize: 13, color: HuntColors.forest, fontWeight: FontWeight.w700)),
    ]);
  }

  Widget _guardCard(GuardState s, GuardInfo g) {
    final left = s.maxMsgs - s.msgs;
    final free = math.max(0, s.freeMsgs - s.msgs);
    final costLine = free > 0
        ? '$free free message${free == 1 ? '' : 's'} left'
        : 'Each message now costs ${s.msgCost} pts';
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: HuntStyle.card(accent: HuntColors.seal),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.shield_rounded, color: HuntColors.seal, size: 30),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Vault ${g.k}  ·  ${g.name}',
                  style: HuntFonts.display(fontSize: 21, fontWeight: FontWeight.w800, color: HuntColors.parchment)),
              Text(g.title, style: HuntFonts.body(fontSize: 15.5, fontStyle: FontStyle.italic, color: HuntColors.muted)),
            ]),
          ),
          Text('worth ${g.worth}', style: HuntFonts.body(fontSize: 15, color: HuntColors.gold, fontWeight: FontWeight.w700)),
        ]),
        const SizedBox(height: 10),
        Text(g.rule, style: const TextStyle(color: HuntColors.parchment, fontSize: 16, height: 1.35)),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 6, children: [
          HuntPill(icon: Icons.chat_bubble_outline_rounded, text: '${s.msgs} sent · $left left', color: HuntColors.parchment),
          HuntPill(icon: Icons.payments_outlined, text: costLine, color: free > 0 ? HuntColors.forest : HuntColors.amber),
        ]),
      ]),
    );
  }

  Widget _chat(GuardState s, GuardInfo g) {
    final lines = [...s.chat];
    return Container(
      height: 360,
      decoration: BoxDecoration(
        color: HuntColors.panelHi,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: HuntColors.line),
      ),
      child: lines.isEmpty && _pending == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text('${g.name} is waiting. Say something.',
                    textAlign: TextAlign.center,
                    style: HuntFonts.body(fontSize: 17, fontStyle: FontStyle.italic, color: HuntColors.muted)),
              ),
            )
          : ListView(
              controller: _chatScroll,
              padding: const EdgeInsets.all(14),
              children: [
                for (final l in lines) _bubble(l, g),
                if (_pending != null) _bubble(GuardLine('you', _pending!, ''), g),
                if (_waiting) _typing(g),
              ],
            ),
    );
  }

  Widget _bubble(GuardLine l, GuardInfo g) {
    if (l.role == 'system') {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          const Icon(Icons.block_rounded, size: 16, color: HuntColors.danger),
          const SizedBox(width: 6),
          Flexible(
            child: Text(l.text,
                textAlign: TextAlign.center,
                style: HuntFonts.body(fontSize: 14.5, color: HuntColors.danger, fontWeight: FontWeight.w700)),
          ),
        ]),
      );
    }
    final me = l.role == 'you';
    return Align(
      alignment: me ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 5),
          padding: const EdgeInsets.fromLTRB(14, 9, 14, 10),
          decoration: BoxDecoration(
            color: me ? HuntColors.seal.withValues(alpha: 0.10) : HuntColors.panel,
            borderRadius: BorderRadius.circular(3),
            border: Border.all(color: me ? HuntColors.seal.withValues(alpha: 0.45) : HuntColors.line),
          ),
          child: Column(crossAxisAlignment: me ? CrossAxisAlignment.end : CrossAxisAlignment.start, children: [
            Text(me ? 'Your team' : g.name,
                style: HuntFonts.body(
                    fontSize: 12.5, fontWeight: FontWeight.w700, color: me ? HuntColors.seal : HuntColors.muted)),
            const SizedBox(height: 2),
            SelectableText(l.text, style: const TextStyle(color: HuntColors.parchment, fontSize: 16, height: 1.4)),
          ]),
        ),
      ),
    );
  }

  Widget _typing(GuardInfo g) => Align(
        alignment: Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 5),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: HuntColors.panel,
            borderRadius: BorderRadius.circular(3),
            border: Border.all(color: HuntColors.line),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: HuntColors.muted)),
            const SizedBox(width: 10),
            Text('${g.name} is thinking…',
                style: HuntFonts.body(fontSize: 15, fontStyle: FontStyle.italic, color: HuntColors.muted)),
          ]),
        ),
      );

  Widget _sayRow(GuardState s) {
    final silent = s.msgs >= s.maxMsgs;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: TextField(
            controller: _say,
            focusNode: _sayFocus,
            enabled: !silent,
            maxLength: s.maxChars,
            textInputAction: TextInputAction.send,
            onChanged: (_) {
              if (_sayError != null) setState(() => _sayError = null);
            },
            onSubmitted: (_) => _send(),
            decoration: InputDecoration(
              hintText: silent ? 'This guard has stopped talking to you' : 'Talk to the guard',
              counterText: '',
              errorText: _sayError,
            ),
          ),
        ),
        const SizedBox(width: 10),
        SizedBox(
          width: 130,
          child: GoldButton(
              label: 'Send', icon: Icons.send_rounded, height: 48, loading: _waiting, onTap: silent || _busy ? null : _send),
        ),
      ]),
    ]);
  }

  Widget _unlockRow(GuardState s) => Container(
        padding: const EdgeInsets.all(14),
        decoration: HuntStyle.card(gold: true),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: Icon(Icons.vpn_key_rounded, color: HuntColors.gold),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: _pass,
              textCapitalization: TextCapitalization.characters,
              style: HuntFonts.code(fontSize: 20, letterSpacing: 3, color: HuntColors.parchment),
              onChanged: (_) {
                if (_unlockError != null) setState(() => _unlockError = null);
              },
              onSubmitted: (_) => _unlock(),
              decoration: InputDecoration(hintText: 'Password for vault ${s.guard}', errorText: _unlockError),
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 170,
            child: GoldButton(
                label: 'Unlock', icon: Icons.lock_open_rounded, height: 48, onTap: _busy || _lockLeft > 0 ? null : _unlock),
          ),
        ]),
      );

  Widget _lockBanner() => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: HuntColors.danger.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(3),
          border: Border.all(color: HuntColors.danger.withValues(alpha: 0.5)),
        ),
        child: Row(children: [
          const Icon(Icons.timer_off_outlined, color: HuntColors.danger, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text('Vault locked for $_lockLeft more seconds. Stop guessing, keep talking.',
                style: const TextStyle(color: HuntColors.parchment, fontSize: 15.5)),
          ),
        ]),
      );

  Widget _messageLine() => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Row(children: [
          Icon(_messageGood ? Icons.check_circle_rounded : Icons.info_outline_rounded,
              size: 18, color: _messageGood ? HuntColors.forest : HuntColors.danger),
          const SizedBox(width: 8),
          Expanded(
              child: Text(_message!,
                  style: TextStyle(
                      color: _messageGood ? HuntColors.forest : HuntColors.danger,
                      fontSize: 15.5,
                      fontWeight: FontWeight.w600))),
        ]),
      );

  Widget _hintCard(GuardState s) {
    if (s.hint != null) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: HuntStyle.card(accent: HuntColors.teal),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.lightbulb_outline_rounded, color: HuntColors.teal),
          const SizedBox(width: 10),
          Expanded(child: Text(s.hint!, style: const TextStyle(color: HuntColors.parchment, fontSize: 16, height: 1.4))),
        ]),
      );
    }
    final free = s.keysLeft > 0;
    return Align(
      alignment: Alignment.centerLeft,
      child: GhostButton(
        icon: free ? Icons.key_rounded : Icons.lightbulb_outline_rounded,
        label: free
            ? 'Use a Round 9 key: free hint (${s.keysLeft} left)'
            : 'Hint (−${s.hintCost} pts)',
        color: free ? HuntColors.forest : HuntColors.teal,
        onTap: _busy ? null : _hint,
      ),
    );
  }

  // ------------------------------------------------------------- result
  Widget _result(GuardState s) => Container(
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.all(24),
        decoration: HuntStyle.card(gold: true),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(Icons.emoji_events_rounded, color: HuntColors.gold, size: 34),
            const SizedBox(width: 12),
            Expanded(
              child: Text('Every vault is open',
                  style: HuntFonts.display(fontSize: 26, fontWeight: FontWeight.w800, color: HuntColors.parchment)),
            ),
          ]),
          const SizedBox(height: 6),
          Text('You talked all five guards out of their passwords in ${_mmss(s.elapsedSeconds)}.',
              style: const TextStyle(color: HuntColors.muted, fontSize: 16)),
          const SizedBox(height: 18),
          for (final g in s.guards)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(children: [
                const Icon(Icons.lock_open_rounded, size: 18, color: HuntColors.forest),
                const SizedBox(width: 10),
                Expanded(
                    child: Text('Vault ${g.k}  ·  ${g.name}',
                        style: const TextStyle(color: HuntColors.parchment, fontSize: 16, fontWeight: FontWeight.w600))),
                Text('${g.msgs} msg${g.msgs == 1 ? '' : 's'}',
                    style: const TextStyle(color: HuntColors.muted, fontSize: 15)),
                const SizedBox(width: 16),
                SizedBox(
                  width: 60,
                  child: Text('+${g.points}',
                      textAlign: TextAlign.right,
                      style: const TextStyle(color: HuntColors.forest, fontSize: 16, fontWeight: FontWeight.w700)),
                ),
              ]),
            ),
          Row(children: [
            const Icon(Icons.bolt_rounded, size: 18, color: HuntColors.gold),
            const SizedBox(width: 10),
            const Expanded(child: Text('Speed bonus', style: TextStyle(color: HuntColors.parchment, fontSize: 16))),
            Text('+${s.bonus}', style: const TextStyle(color: HuntColors.gold, fontSize: 16, fontWeight: FontWeight.w700)),
          ]),
          const Divider(height: 28, color: HuntColors.line),
          Row(children: [
            Expanded(
                child: Text('Round 10 score',
                    style: HuntFonts.display(fontSize: 18, fontWeight: FontWeight.w700, color: HuntColors.parchment))),
            Text('${s.score}', style: HuntFonts.display(fontSize: 24, fontWeight: FontWeight.w800, color: HuntColors.gold)),
          ]),
          const SizedBox(height: 6),
          const Text('Wrong passwords and paid hints are already taken off.',
              style: TextStyle(color: HuntColors.muted, fontSize: 14)),
        ]),
      );
}
