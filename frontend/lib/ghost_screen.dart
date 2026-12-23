import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'pause.dart';
import 'round_guide.dart';
import 'theme.dart';
import 'widgets.dart';

/// Round 8 - Ghost Signal. A real-world hunt: decode the riddle, work out the
/// place, find the tiny QR sticker there, scan it with any phone (which only
/// shows a code) and type that code here. 3 beacons, then the Ghost Room, then put the
/// ghost's 8 words in order. Every riddle sits behind two word seals.
class GhostScreen extends StatefulWidget {
  const GhostScreen({super.key, required this.api});
  final HuntApi api;

  @override
  State<GhostScreen> createState() => _GhostScreenState();
}

class _GhostScreenState extends State<GhostScreen> {
  /// The ghost's own ink, used for its accents.
  static const _signal = HuntColors.teal;

  GhostState? _s;
  DateTime _fetchedAt = HuntPause.now();
  String? _loadError;
  String? _message;
  String _messageKind = 'info'; // good | bad | warn | info
  bool _busy = false;
  int _shownStep = -1;
  int _shownSeal = 0;
  String _shownPhase = '';

  final _code = TextEditingController();
  final _word = TextEditingController();
  final List<int> _order = []; // indices into fragments, in the order tapped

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
    _code.dispose();
    _word.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------- data
  Future<void> _load() async {
    try {
      _apply(await widget.api.ghostState());
      if (mounted) setState(() => _loadError = null);
    } catch (e) {
      if (mounted) setState(() => _loadError = e.toString());
    }
  }

  void _apply(GhostState s) {
    if (!mounted) return;
    setState(() {
      _s = s;
      _fetchedAt = HuntPause.now();
      final seal = s.clue?.seal ?? 0;
      if (s.step != _shownStep || s.phase != _shownPhase || seal != _shownSeal) {
        _shownStep = s.step;
        _shownSeal = seal;
        _word.clear();
        _shownPhase = s.phase;
        _order.clear();
      }
    });
  }

  Future<void> _run(Future<void> Function() job) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await job();
    } on ApiException catch (e) {
      _flash(e.message, 'bad');
      _load();
    } catch (_) {
      _flash('Cannot reach the hunt server. Try again.', 'bad');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _flash(String text, String kind) {
    if (!mounted) return;
    setState(() {
      _message = text;
      _messageKind = kind;
    });
  }

  void _reply(GhostReply r) {
    _apply(r.state);
    final kind = r.good
        ? 'good'
        : const {'decoy', 'garbled', 'unknown'}.contains(r.result)
            ? 'bad'
            : 'warn';
    _flash(r.message, kind);
  }

  Future<void> _start() => _run(() async {
        _message = null;
        _apply(await widget.api.ghostStart());
      });

  Future<void> _scan(String raw) => _run(() async {
        final code = raw.trim().toUpperCase();
        if (code.isEmpty) {
          _flash('Type the 4-character code your phone showed.', 'warn');
          return;
        }
        final r = await widget.api.ghostScan(code);
        _code.clear();
        _reply(r);
      });

  Future<void> _breakSeal() => _run(() async {
        final word = _word.text.trim();
        if (word.isEmpty && !(_s?.isAdmin ?? false)) {
          _flash('Type the word this seal is hiding.', 'warn');
          return;
        }
        _reply(await widget.api.ghostSeal(word));
      });

  Future<void> _skip() => _run(() async => _reply(await widget.api.ghostAdminSkip()));

  Future<void> _hint() async {
    final s = _s;
    if (s == null) return;
    final cost = s.phase == 'final' ? s.fin?.nextHintCost ?? 0 : s.clue?.nextHintCost ?? 0;
    final name = s.phase == 'final'
        ? ((s.fin?.hintsUsed ?? 0) == 0 ? 'the first and last word' : 'every word position')
        : (s.clue?.nextHintName ?? '').toLowerCase();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Buy a hint?'),
        content: Text('Reveal $name for $cost gold coins?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text('Reveal (−$cost)')),
        ],
      ),
    );
    if (ok != true) return;
    await _run(() async => _apply(await widget.api.ghostHint()));
  }

  Future<void> _transmit() async {
    final s = _s;
    if (s == null) return;
    if (_order.length != s.fragments.length && !s.isAdmin) {
      _flash('Tap all ${s.fragments.length} words into order first.', 'warn');
      return;
    }
    final words = _order.isEmpty ? ['skip'] : [for (final i in _order) s.fragments[i]];
    await _run(() async {
      final r = await widget.api.ghostFinal(words);
      _order.clear();
      _reply(r);
    });
  }

  // ------------------------------------------------------------ helpers
  int get _elapsed {
    final s = _s;
    if (s == null) return 0;
    if (s.finished || !s.started) return s.elapsedSeconds;
    return s.elapsedSeconds + HuntPause.now().difference(_fetchedAt).inSeconds;
  }

  int get _jamLeft {
    final s = _s;
    if (s == null) return 0;
    return math.max(0, s.jamSeconds - HuntPause.now().difference(_fetchedAt).inSeconds);
  }

  static String _mmss(num secs) {
    final s = secs.isNaN || secs < 0 ? 0 : secs.floor();
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  BoxDecoration _card({bool gold = false, Color? accent}) => HuntStyle.card(gold: gold, accent: accent);

  TextStyle get _label => HuntFonts.body(color: HuntColors.muted, fontSize: 14, fontWeight: FontWeight.w700);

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
                      constraints: const BoxConstraints(maxWidth: 720),
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(14, 8, 14, 32),
                        children: [
                          if (s != null && s.isAdmin) _adminBar(s),
                          if (s != null && s.isAdmin && !s.finished)
                            AdminSkipBar(round: 8,
                                label: s.phase == 'final' ? 'Solve' : 'Scan next',
                                onSkip: _busy ? null : _skip),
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

  Widget _header(GhostState? s) => RoundTopBar(
        round: 8,
        title: 'Ghost Signal',
        icon: Icons.sensors_rounded,
        trailing: [
          if (s != null && s.started) HuntPill(icon: Icons.timer_outlined, text: _mmss(_elapsed), color: HuntColors.parchment),
          if (s != null && s.started) const SizedBox(width: 8),
          if (s != null && s.started) HuntPill.gold(s.score),
        ],
      );

  List<Widget> _body(GhostState? s) {
    if (s == null) {
      return [
        const SizedBox(height: 80),
        Center(
          child: _loadError != null
              ? Column(children: [
                  Text(_loadError!, textAlign: TextAlign.center, style: const TextStyle(color: HuntColors.danger, fontSize: 15)),
                  const SizedBox(height: 12),
                  OutlinedButton(onPressed: _load, child: const Text('Try again')),
                ])
              : const CircularProgressIndicator(color: HuntColors.seal),
        ),
      ];
    }
    if (!s.started) return [_intro(s), if (_message != null) _banner()];
    if (s.finished) return [if (_message != null) _banner(), _result(s)];
    return [
      const SizedBox(height: 8),
      _meter(s),
      const SizedBox(height: 12),
      if (_jamLeft > 0) _jamBanner(),
      if (_message != null) _banner(),
      if (s.phase == 'final') ..._finalStep(s) else ..._hunt(s),
    ];
  }

  // ------------------------------------------------------- admin set picker
  Widget _adminBar(GhostState s) => Container(
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.all(14),
        decoration: _card(gold: true),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              s.setNo == null
                  ? 'Admin test mode: pick any route (restarts Round 8)'
                  : 'Admin test mode: route ${s.setNo} (tap another to restart on it)',
              style: HuntFonts.body(color: HuntColors.gold, fontWeight: FontWeight.w700, fontSize: 14)),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (var n = 1; n <= s.setsTotal; n++)
              ChoiceChip(
                label: Text('Route $n'),
                selected: s.setNo == n,
                onSelected: _busy
                    ? null
                    : (_) => _run(() async {
                          _message = null;
                          _shownStep = -1;
                          _apply(await widget.api.ghostAdminSet(n));
                        }),
              ),
          ]),
        ]),
      );

  // -------------------------------------------------------------- intro
  Widget _intro(GhostState s) {
    final live = s.roundStatus == 'live';
    final closed = s.roundStatus == 'closed';
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(22),
      decoration: _card(accent: _signal),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Ghost Signal',
              style: HuntFonts.display(fontSize: 28, fontWeight: FontWeight.w800, color: HuntColors.parchment)),
          const SizedBox(height: 6),
          const Text('A ghost is broadcasting in pieces. Its beacons are hidden around the venue.',
              style: TextStyle(color: HuntColors.muted, fontSize: 16, fontStyle: FontStyle.italic)),
          const SizedBox(height: 18),
          const RoundRules(8),
          const SizedBox(height: 12),
          if (!live)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: HuntColors.night.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(3),
                border: Border.all(color: HuntColors.line),
              ),
              child: Row(children: [
                Icon(closed ? Icons.lock_outline_rounded : Icons.hourglass_top_rounded, color: HuntColors.gold),
                const SizedBox(width: 12),
                Expanded(
                    child: Text(
                        closed
                            ? 'Round 8 has closed.'
                            : 'Round 8 is still sealed. It opens once your earlier trials are done and the organisers have started the hunt.',
                        style: const TextStyle(color: HuntColors.parchment, fontSize: 15, height: 1.4))),
              ]),
            )
          else
            GoldButton(label: 'Start Round 8', icon: Icons.play_arrow_rounded, loading: _busy, onTap: _start),
        ],
      ),
    );
  }

  // ----------------------------------------------------------- messages
  Widget _banner() {
    final c = switch (_messageKind) {
      'good' => HuntColors.forest,
      'bad' => HuntColors.danger,
      'warn' => HuntColors.gold,
      _ => HuntColors.muted,
    };
    final icon = switch (_messageKind) {
      'good' => Icons.sensors_rounded,
      'bad' => Icons.sensors_off_rounded,
      'warn' => Icons.signal_cellular_connected_no_internet_0_bar_rounded,
      _ => Icons.info_outline_rounded,
    };
    return Container(
      margin: const EdgeInsets.only(bottom: 12, top: 4),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Color.lerp(HuntColors.panel, c, 0.10),
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: c.withValues(alpha: 0.6)),
      ),
      child: Row(children: [
        Icon(icon, color: c),
        const SizedBox(width: 12),
        Expanded(
          child: Text(_message!,
              style: const TextStyle(color: HuntColors.parchment, fontSize: 15, fontWeight: FontWeight.w600, height: 1.35)),
        ),
        IconButton(
          onPressed: () => setState(() => _message = null),
          icon: const Icon(Icons.close_rounded, size: 18, color: HuntColors.muted),
        ),
      ]),
    );
  }

  Widget _jamBanner() => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Color.lerp(HuntColors.panel, HuntColors.danger, 0.10),
          borderRadius: BorderRadius.circular(3),
          border: Border.all(color: HuntColors.danger.withValues(alpha: 0.5)),
        ),
        child: Row(children: [
          const Icon(Icons.portable_wifi_off_rounded, color: HuntColors.danger, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text('Signal jammed. Scanning comes back in $_jamLeft seconds.',
                style: const TextStyle(color: HuntColors.parchment, fontSize: 15)),
          ),
        ]),
      );

  // -------------------------------------------------------------- meter
  Widget _meter(GhostState s) {
    final ghostLit = s.phase == 'final';
    final beacons = s.total - 1;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: _card(),
      child: Column(children: [
        Row(children: [
          for (var k = 0; k < beacons; k++)
            Expanded(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 400),
                height: 8,
                margin: const EdgeInsets.only(right: 4),
                decoration: BoxDecoration(
                  color: k < s.step
                      ? HuntColors.forest
                      : k == s.step && s.phase == 'hunt'
                          ? HuntColors.gold
                          : HuntColors.line,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          const SizedBox(width: 6),
          Icon(Icons.blur_on_rounded,
              size: 20,
              color: ghostLit
                  ? HuntColors.violet
                  : s.phase == 'ghost'
                      ? HuntColors.gold
                      : HuntColors.muted.withValues(alpha: 0.55)),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Text('Places reached: ${s.step} of ${s.total}', style: _label),
          const Spacer(),
          if (s.penalties > 0)
            Text('Penalties −${s.penalties}', style: _label.copyWith(color: HuntColors.danger)),
        ]),
      ]),
    );
  }

  // --------------------------------------------------------------- hunt
  List<Widget> _hunt(GhostState s) {
    final c = s.clue;
    if (c == null) return const [];
    return [
      Container(
        padding: const EdgeInsets.all(18),
        decoration: _card(accent: c.isGhost ? HuntColors.violet : _signal),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text(c.isGhost ? 'Place ${c.n} of ${s.total}: the Ghost Room' : 'Place ${c.n} of ${s.total}',
                style: HuntFonts.display(fontSize: 18, fontWeight: FontWeight.w700, color: HuntColors.parchment)),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: HuntStyle.pill(HuntColors.violet),
              child: Text('Seal ${c.seal} of ${c.sealsTotal}: ${c.title}',
                  style: HuntFonts.body(color: HuntColors.violet, fontSize: 14, fontWeight: FontWeight.w700)),
            ),
          ]),
          if (c.won.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text('Words won here:', style: _label),
              for (final w in c.won) _chip(w, lit: true),
            ]),
          ],
          const SizedBox(height: 14),
          Text(c.cue,
              style: const TextStyle(
                  color: HuntColors.parchment, fontSize: 16, height: 1.45, fontStyle: FontStyle.italic)),
          const SizedBox(height: 14),
          if (c.isLight)
            Center(child: _WanderingLight(key: ValueKey('light-${s.setNo}-${c.n}'), clue: c))
          else
            // Plain text on purpose: it cannot be selected or copied out.
            Text(
              c.text,
              style: HuntFonts.code(
                  fontSize: c.isRiddle ? 18 : 24, height: 1.55, color: HuntColors.parchment, letterSpacing: 0.6),
            ),
          if (!c.isRiddle) ...[const SizedBox(height: 16), _sealBox()],
          for (final h in c.hints) _hintLine(h.name, h.text),
        ]),
      ),
      const SizedBox(height: 12),
      if (c.isRiddle) ...[_scanBox(s), const SizedBox(height: 12)],
      if (c.hintsLeft > 0)
        OutlinedButton.icon(
          onPressed: _busy ? null : _hint,
          icon: const Icon(Icons.lightbulb_outline_rounded),
          label: Text('Hint: ${c.nextHintName.toLowerCase()}  (−${c.nextHintCost})'),
        ),
      const SizedBox(height: 14),
      _fragmentsCard(s),
    ];
  }

  /// Where the word behind a seal is typed.
  Widget _sealBox() {
    final off = _busy || _jamLeft > 0;
    return Row(children: [
      Expanded(
        child: TextField(
          controller: _word,
          enabled: _jamLeft <= 0,
          maxLength: 12,
          textCapitalization: TextCapitalization.characters,
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp('[A-Za-z]')),
            TextInputFormatter.withFunction((o, n) => n.copyWith(text: n.text.toUpperCase())),
          ],
          style: HuntFonts.code(fontSize: 20, letterSpacing: 4, color: HuntColors.parchment),
          decoration: const InputDecoration(
            counterText: '',
            labelText: 'The word behind this seal',
            prefixIcon: Icon(Icons.key_rounded, size: 20),
          ),
          onSubmitted: (_) => _breakSeal(),
        ),
      ),
      const SizedBox(width: 10),
      SizedBox(
        height: 54,
        child: FilledButton.icon(
          onPressed: off ? null : _breakSeal,
          icon: const Icon(Icons.lock_open_rounded),
          label: const Text('Break seal'),
        ),
      ),
    ]);
  }

  Widget _hintLine(String name, String text) => Container(
        margin: const EdgeInsets.only(top: 10),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: HuntColors.gold.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(3),
          border: Border.all(color: HuntColors.gold.withValues(alpha: 0.35)),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(name == 'The exact spot' ? Icons.place_rounded : Icons.lightbulb_rounded, size: 18, color: HuntColors.gold),
          const SizedBox(width: 10),
          Expanded(
            child: Text.rich(TextSpan(children: [
              TextSpan(text: '$name:  ', style: _label.copyWith(color: HuntColors.gold)),
              TextSpan(text: text, style: const TextStyle(color: HuntColors.parchment, fontSize: 15, height: 1.4)),
            ])),
          ),
        ]),
      );

  Widget _scanBox(GhostState s) {
    final jammed = _jamLeft > 0;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: _card(),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.qr_code_scanner_rounded, color: _signal),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
                s.clue?.isGhost ?? false
                    ? 'Found the Ghost Room? Scan its sticker with any phone, scratch the card to reveal the code, then type it here.'
                    : 'Found the place? Scan its sticker with any phone, scratch the card to reveal the code, then type it here.',
                style: const TextStyle(color: HuntColors.parchment, fontSize: 15, height: 1.35, fontWeight: FontWeight.w600)),
          ),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: TextField(
              controller: _code,
              enabled: !jammed,
              maxLength: 4,
              textCapitalization: TextCapitalization.characters,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9]')),
                TextInputFormatter.withFunction((o, n) => n.copyWith(text: n.text.toUpperCase())),
              ],
              style: HuntFonts.code(fontSize: 22, letterSpacing: 5, color: HuntColors.parchment),
              decoration: const InputDecoration(
                counterText: '',
                labelText: 'Sticker code',
                prefixIcon: Icon(Icons.keyboard_rounded, size: 20),
              ),
              onSubmitted: (v) => _scan(v),
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            height: 54,
            child: FilledButton.icon(
              onPressed: _busy || jammed ? null : () => _scan(_code.text),
              icon: const Icon(Icons.send_rounded),
              label: const Text('Send'),
            ),
          ),
        ]),
      ]),
    );
  }

  Widget _fragmentsCard(GhostState s) => Container(
        padding: const EdgeInsets.all(16),
        decoration: _card(),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Words found: ${s.fragments.length} of ${s.wordsTotal}', style: _label),
          const SizedBox(height: 4),
          const Text('In the order you found them, not the order of the message.',
              style: TextStyle(color: HuntColors.muted, fontSize: 14)),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (var i = 0; i < s.wordsTotal; i++)
              i < s.fragments.length ? _chip(s.fragments[i], lit: true) : _chip('· · ·', lit: false),
          ]),
        ]),
      );

  Widget _chip(String t, {required bool lit, VoidCallback? onTap, bool used = false}) => Opacity(
        opacity: used ? 0.35 : 1,
        child: InkWell(
          onTap: used ? null : onTap,
          borderRadius: BorderRadius.circular(3),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: lit ? HuntColors.panelHi : Colors.transparent,
              borderRadius: BorderRadius.circular(3),
              border: Border.all(color: lit ? _signal.withValues(alpha: 0.55) : HuntColors.line),
            ),
            child: Text(t,
                style: HuntFonts.body(
                    fontSize: 16, fontWeight: FontWeight.w700, color: lit ? HuntColors.parchment : HuntColors.muted)),
          ),
        ),
      );

  // -------------------------------------------------------------- final
  List<Widget> _finalStep(GhostState s) {
    final f = s.fin;
    final words = s.fragments;
    return [
      Container(
        padding: const EdgeInsets.all(18),
        decoration: _card(accent: HuntColors.violet),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('The Ghost Room: restore the message',
              style: HuntFonts.display(fontSize: 19, fontWeight: FontWeight.w700, color: HuntColors.violet)),
          const SizedBox(height: 8),
          const Text('Tap the 8 words in the order the ghost spoke them. A wrong message costs 10 gold coins.',
              style: TextStyle(color: HuntColors.parchment, fontSize: 15, height: 1.4)),
          const SizedBox(height: 14),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (var i = 0; i < words.length; i++)
              _chip(words[i], lit: true, used: _order.contains(i), onTap: () => setState(() => _order.add(i))),
          ]),
          const SizedBox(height: 16),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: HuntColors.night.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(3),
              border: Border.all(color: HuntColors.line),
            ),
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              for (var p = 0; p < words.length; p++)
                Column(mainAxisSize: MainAxisSize.min, children: [
                  Text('${p + 1}', style: _label.copyWith(fontSize: 13)),
                  const SizedBox(height: 3),
                  _chip(p < _order.length ? words[_order[p]] : (f?.revealed[p + 1] != null ? '(${f!.revealed[p + 1]})' : '____'),
                      lit: p < _order.length),
                ]),
            ]),
          ),
          if (f != null && f.revealed.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text('Revealed: ${f.revealed.entries.map((e) => '${e.key} = ${e.value}').join(',  ')}',
                style: const TextStyle(color: HuntColors.gold, fontSize: 15, fontWeight: FontWeight.w600)),
          ],
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: Wrap(alignment: WrapAlignment.spaceBetween, spacing: 8, runSpacing: 10, children: [
              Wrap(spacing: 8, children: [
                OutlinedButton(
                  onPressed: _order.isEmpty ? null : () => setState(() => _order.removeLast()),
                  child: const Text('Undo'),
                ),
                OutlinedButton(
                  onPressed: _order.isEmpty ? null : () => setState(_order.clear),
                  child: const Text('Clear'),
                ),
              ]),
              FilledButton.icon(
                onPressed: _busy || _jamLeft > 0 ? null : _transmit,
                style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                icon: const Icon(Icons.cell_tower_rounded),
                label: const Text('Transmit'),
              ),
            ]),
          ),
        ]),
      ),
      const SizedBox(height: 12),
      if (f != null && f.hintsLeft > 0)
        OutlinedButton.icon(
          onPressed: _busy ? null : _hint,
          icon: const Icon(Icons.lightbulb_outline_rounded),
          label: Text(f.hintsUsed == 0
              ? 'Hint: reveal the first and last word  (−${f.nextHintCost})'
              : 'Hint: reveal every position  (−${f.nextHintCost})'),
        ),
    ];
  }

  // ------------------------------------------------------------- result
  Widget _result(GhostState s) {
    final beacons = s.stepPoints.fold<int>(0, (a, b) => a + b);
    Widget line(String a, String b, {Color c = HuntColors.parchment}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            Expanded(child: Text(a, style: const TextStyle(color: HuntColors.muted, fontSize: 16))),
            Text(b, style: HuntFonts.body(color: c, fontSize: 16, fontWeight: FontWeight.w700)),
          ]),
        );
    final finalPts = s.score - beacons - s.bonus + s.penalties;
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(22),
      decoration: _card(accent: HuntColors.forest),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Signal decoded', style: HuntFonts.display(fontSize: 28, fontWeight: FontWeight.w800, color: HuntColors.forest)),
        const SizedBox(height: 6),
        Text('The ghost is at rest. Time: ${_mmss(s.elapsedSeconds)}',
            style: const TextStyle(color: HuntColors.muted, fontSize: 15)),
        const SizedBox(height: 14),
        Wrap(spacing: 8, runSpacing: 8, children: [for (final w in s.fragments) _chip(w, lit: true)]),
        const SizedBox(height: 16),
        line('Places (${s.total})', '+$beacons'),
        line('Ghost message', '+$finalPts'),
        line('Speed bonus', '+${s.bonus}'),
        if (s.penalties > 0) line('Wrong words, codes and decoys', '−${s.penalties}', c: HuntColors.danger),
        const Divider(height: 22),
        line('Round 8 gold', '${s.score} / ${s.maxScore}', c: HuntColors.gold),
      ]),
    );
  }
}

/// Seal 1: a ghost light that wanders over the letter grid, over and over.
/// It runs on the game clock, so it stands still while the hunt is paused.
class _WanderingLight extends StatefulWidget {
  const _WanderingLight({super.key, required this.clue});
  final GhostClue clue;

  @override
  State<_WanderingLight> createState() => _WanderingLightState();
}

class _WanderingLightState extends State<_WanderingLight> {
  static const _beat = 1000; // one light every second
  static const _lit = 700;
  static const _rest = 3000; // dark time before it starts again

  final DateTime _from = HuntPause.now();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 50), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final frames = widget.clue.frames;
    final at = math.max(0, HuntPause.now().difference(_from).inMilliseconds) % (_rest + frames.length * _beat);
    final resting = at < _rest;
    final i = resting ? -1 : (at - _rest) ~/ _beat;
    final on = !resting && (at - _rest) % _beat < _lit ? frames[i] : null;
    return Column(children: [
      SizedBox(
        width: 300,
        child: GridView.count(
          crossAxisCount: 5,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 6,
          crossAxisSpacing: 6,
          children: [
            for (var c = 0; c < 25; c++) _cell(widget.clue.grid[c], on != null && on.cell == c ? on : null),
          ],
        ),
      ),
      const SizedBox(height: 10),
      Text(resting ? 'The light is about to start…' : 'Watch the light',
          style: const TextStyle(color: HuntColors.muted, fontSize: 15)),
    ]);
  }

  Widget _cell(String letter, GhostLight? light) => Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: light?.solid ?? false ? HuntColors.teal : HuntColors.panelHi,
          borderRadius: BorderRadius.circular(3),
          border: Border.all(
              color: light == null ? HuntColors.line : HuntColors.teal, width: light == null ? 1 : 4),
        ),
        child: Text(letter,
            style: HuntFonts.code(
                fontSize: 22, color: light?.solid ?? false ? HuntColors.cream : HuntColors.parchment)),
      );
}
