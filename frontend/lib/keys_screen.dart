import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'api.dart';
import 'theme.dart';
import 'widgets.dart';

/// Round 9 - Five Keys. The team logs in on one laptop, where answers are
/// typed. Four phones scan QR codes shown on the laptop (no login) and each
/// shows only its own card; the cards rotate round the phones after every stage.
class KeysScreen extends StatefulWidget {
  const KeysScreen({super.key, required this.api});
  final HuntApi api;

  @override
  State<KeysScreen> createState() => _KeysScreenState();
}

const _alpha = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';

/// Where phones open the app. On the organisers' own PC the laptop may be on
/// localhost, which a phone can't reach, so use the public address then.
String keysPhoneAddress() {
  final u = Uri.base;
  if (u.host == 'localhost' || u.host == '127.0.0.1' || u.host.isEmpty) return 'https://treasurehunt.xarvis.online';
  return u.origin;
}

Color keysColour(String c) => switch (c) {
      'red' => const Color(0xFFC62828),
      'blue' => const Color(0xFF1F5FBF),
      'green' => const Color(0xFF2E7D32),
      'yellow' => const Color(0xFFF2B900),
      'white' => const Color(0xFFFFFFFF),
      'black' => const Color(0xFF1C1C1C),
      _ => HuntColors.muted,
    };

Widget _keysLabel(String t, {Color c = HuntColors.muted}) =>
    Text(t, style: HuntFonts.body(color: c, fontSize: 14, fontWeight: FontWeight.w700));

/// Key 1..5 track, shared by the laptop and the phones.
Widget keysTrack(int solved, int current) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: HuntStyle.card(),
      child: Row(children: [
        for (var k = 1; k <= 5; k++)
          Expanded(
            child: Column(children: [
              Icon(k <= solved ? Icons.key_rounded : Icons.key_off_rounded,
                  color: k <= solved
                      ? HuntColors.gold
                      : k == current
                          ? HuntColors.seal
                          : HuntColors.muted.withValues(alpha: 0.5),
                  size: 26),
              const SizedBox(height: 4),
              Text('Key $k',
                  style: HuntFonts.body(
                      color: k == current ? HuntColors.seal : HuntColors.muted, fontSize: 13, fontWeight: FontWeight.w700)),
            ]),
          ),
      ]),
    );

/// The framed card: "Phone n: your card", role, text, then [body].
Widget keysCardFrame(Map<String, dynamic> c, Widget body, {String? owner}) {
  final isInput = (c['kind'] as String).startsWith('input_');
  final phone = c['phone'] as int? ?? 0;
  return Container(
    padding: const EdgeInsets.all(18),
    decoration: HuntStyle.card(gold: isInput, accent: isInput ? null : HuntColors.teal),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _keysLabel(owner ?? (phone == 0 ? 'Laptop: type the answer here' : 'Phone $phone: your card'),
          c: isInput ? HuntColors.gold : HuntColors.teal),
      const SizedBox(height: 4),
      Text(c['role'] as String, style: HuntFonts.display(fontSize: 21, fontWeight: FontWeight.w800, color: HuntColors.parchment)),
      const SizedBox(height: 6),
      Text(c['text'] as String, style: const TextStyle(color: HuntColors.parchment, fontSize: 15, height: 1.45)),
      const SizedBox(height: 14),
      body,
    ]),
  );
}

class _KeysScreenState extends State<KeysScreen> {
  KeysState? _s;
  DateTime _fetchedAt = DateTime.now();
  String? _loadError;
  String? _message;
  bool _messageGood = false;
  bool _busy = false;
  bool _skipNext = false;
  int _shownStage = -1;
  DateTime? _rotatedAt;
  String? _inputError;
  bool _showQr = false;

  // Input pads.
  final _word = TextEditingController();
  final List<int> _cut = [];
  String _route = '';
  int _hh = 0;
  int _mm = 0;
  List<int> _code = [0, 0, 0, 0];

  Timer? _tick;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _load();
    _tick = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (mounted) setState(() {});
    });
    // Phones join and go online/offline on their own, so keep polling.
    _poll = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!_busy) _load();
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _poll?.cancel();
    _word.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------- data
  Future<void> _load() async {
    try {
      _apply(await widget.api.keysState());
      if (mounted) setState(() => _loadError = null);
    } catch (e) {
      if (mounted) setState(() => _loadError = e.toString());
    }
  }

  void _apply(KeysState s) {
    if (!mounted) return;
    setState(() {
      if (s.stage != _shownStage) {
        if (_shownStage > 0 && s.stage > _shownStage && s.started) _rotatedAt = DateTime.now();
        _shownStage = s.stage;
        _word.clear();
        _cut.clear();
        _route = '';
        _hh = 0;
        _mm = 0;
        _code = [0, 0, 0, 0];
        _inputError = null;
      }
      _s = s;
      _fetchedAt = DateTime.now();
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

  Future<void> _renew(KeysSeat seat) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('New QR for Phone ${seat.phone}?'),
        content: const Text('The old QR code and link stop working. Use it if the wrong phone scanned it, or a phone was lost.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Make a new QR')),
        ],
      ),
    );
    if (ok == true) await _run(() async => _apply(await widget.api.keysRenew(seat.seat)));
  }

  Future<void> _submit(String kind) async {
    final admin = _s?.isAdmin ?? false;
    String text;
    if (admin && _skipNext) {
      _skipNext = false;
      text = 'skip';
    } else {
      switch (kind) {
        case 'input_word':
          text = _word.text.trim();
        case 'input_cut':
          text = _cut.join(',');
        case 'input_walk':
          text = _route;
        case 'input_time':
          text = '${_hh.toString().padLeft(2, '0')}${_mm.toString().padLeft(2, '0')}';
        case 'input_code':
          text = _code.join();
        default:
          text = '';
      }
      if (text.isEmpty && !admin) {
        setState(() => _inputError = 'Enter an answer first');
        return;
      }
      if (text.isEmpty) text = 'skip';
    }
    await _run(() async {
      final r = await widget.api.keysAnswer(text);
      _message = r.ok ? '${r.message}  +${r.points} pts' : r.message;
      _messageGood = r.ok;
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
    final s = secs < 0 ? 0 : secs.floor();
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  BoxDecoration _card({bool gold = false, Color? accent}) => HuntStyle.card(gold: gold, accent: accent);

  Widget _label(String t, {Color c = HuntColors.muted}) => _keysLabel(t, c: c);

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
                RoundTopBar(
                  round: 9,
                  title: 'Five Keys',
                  icon: Icons.key_rounded,
                  trailing: [
                    if (s != null && s.started) HuntPill(icon: Icons.timer_outlined, text: _mmss(_elapsed), color: HuntColors.parchment),
                    if (s != null && s.started) const SizedBox(width: 8),
                    if (s != null && s.started) HuntPill(icon: Icons.stars_rounded, text: '${s.score} pts', color: HuntColors.gold),
                  ],
                ),
                Expanded(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 860),
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                        children: [
                          if (s != null && s.isAdmin) _adminBar(s),
                          if (s != null && s.isAdmin && s.started && !s.finished)
                            AdminSkipBar(
                                round: 9,
                                onSkip: _busy
                                    ? null
                                    : () {
                                        _skipNext = true;
                                        _submit('');
                                      }),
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

  List<Widget> _body(KeysState? s) {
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
    if (!s.started) return _lobby(s);
    if (s.finished) return [_result(s)];
    return _playing(s);
  }

  Widget _adminBar(KeysState s) => Container(
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.all(14),
        decoration: _card(gold: true),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              s.setNo == null
                  ? 'Admin test mode: pick a set to start without phones (you see every card)'
                  : 'Admin test mode: playing set ${s.setNo} (tap another to restart on it)',
              style: HuntFonts.body(color: HuntColors.gold, fontWeight: FontWeight.w700, fontSize: 14)),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (var n = 1; n <= s.setsTotal; n++)
              ChoiceChip(
                label: Text('Set $n'),
                selected: s.setNo == n,
                onSelected: _busy
                    ? null
                    : (_) => _run(() async {
                          _message = null;
                          _shownStage = -1;
                          _apply(await widget.api.keysAdminSet(n));
                        }),
              ),
          ]),
        ]),
      );

  // -------------------------------------------------------- QR codes
  Widget _qrTiles(KeysState s, {required bool big}) {
    final address = keysPhoneAddress();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 14, runSpacing: 14, children: [
        for (final seat in s.seats)
          Container(
            width: big ? 190 : 178,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: HuntColors.night.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(3),
              border: Border.all(color: seat.joined ? HuntColors.forest : HuntColors.line, width: seat.joined ? 1.5 : 1),
            ),
            child: Column(children: [
              Row(children: [
                const Icon(Icons.phone_android_rounded, size: 16, color: HuntColors.parchment),
                const SizedBox(width: 6),
                Text('Phone ${seat.phone}',
                    style: HuntFonts.body(color: HuntColors.parchment, fontSize: 15, fontWeight: FontWeight.w700)),
                const Spacer(),
                Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                      shape: BoxShape.circle, color: seat.online ? HuntColors.forest : (seat.joined ? HuntColors.gold : HuntColors.line)),
                ),
              ]),
              const SizedBox(height: 10),
              // Black on white with a clear margin, so phone cameras can read it.
              Container(
                color: Colors.white,
                padding: const EdgeInsets.all(8),
                child: Image.network(
                  widget.api.keysQrUrl(seat.seat, address),
                  key: ValueKey(seat.key),
                  width: big ? 146 : 130,
                  height: big ? 146 : 130,
                  fit: BoxFit.contain,
                  errorBuilder: (_, e, st) => SizedBox(
                      width: big ? 146 : 130,
                      height: big ? 146 : 130,
                      child: const Center(child: Icon(Icons.qr_code_2_rounded, size: 60, color: HuntColors.muted))),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                  seat.online
                      ? 'Connected'
                      : seat.joined
                          ? 'Scanned. Phone asleep?'
                          : 'Waiting for a scan',
                  style: HuntFonts.body(
                      color: seat.online ? HuntColors.forest : (seat.joined ? HuntColors.gold : HuntColors.muted),
                      fontSize: 14,
                      fontWeight: FontWeight.w700)),
              Text.rich(
                TextSpan(children: [
                  const TextSpan(text: 'Code '),
                  TextSpan(text: seat.key, style: HuntFonts.code(fontSize: 15, color: HuntColors.parchment)),
                ]),
                textAlign: TextAlign.center,
                style: HuntFonts.body(color: HuntColors.muted, fontSize: 14),
              ),
              TextButton(
                onPressed: _busy ? null : () => _renew(seat),
                style: TextButton.styleFrom(minimumSize: const Size(0, 30), padding: const EdgeInsets.symmetric(horizontal: 8)),
                child: const Text('New QR'),
              ),
            ]),
          ),
      ]),
      const SizedBox(height: 10),
      Text('No camera? Open $address/?seat=CODE on the phone, with that phone\'s code.',
          style: const TextStyle(color: HuntColors.muted, fontSize: 14)),
    ]);
  }

  // -------------------------------------------------------------- lobby
  List<Widget> _lobby(KeysState s) {
    final live = s.roundStatus == 'live';
    final closed = s.roundStatus == 'closed';
    final joined = s.seats.where((e) => e.joined).length;
    Widget rule(IconData i, String t) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(i, size: 19, color: HuntColors.teal),
            const SizedBox(width: 12),
            Expanded(child: Text(t, style: const TextStyle(color: HuntColors.parchment, fontSize: 15, height: 1.4))),
          ]),
        );
    return [
      Container(
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.all(24),
        decoration: _card(gold: true),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Five Keys', style: HuntFonts.display(fontSize: 28, fontWeight: FontWeight.w800, color: HuntColors.parchment)),
          const SizedBox(height: 6),
          const Text('One puzzle, split across four phones and this laptop. Nobody can solve it alone.',
              style: TextStyle(color: HuntColors.muted, fontSize: 16, fontStyle: FontStyle.italic)),
          const SizedBox(height: 20),
          rule(Icons.qr_code_scanner_rounded,
              'Four team members each scan one QR code below with their own phone camera. No login needed on the phones.'),
          rule(Icons.visibility_off_rounded,
              'Each phone shows only its own card: a map, a legend, a rule sheet. Read yours out loud. Do not pass phones around.'),
          rule(Icons.laptop_rounded, 'The fifth member stays at this laptop. Answers are typed here, nowhere else.'),
          rule(Icons.autorenew_rounded, '5 stages. After each one the phones\' cards rotate, so everyone plays every part.'),
          rule(Icons.key_rounded, 'Every stage cleared earns a Key fragment. Your keys carry into Round 10, the final.'),
          rule(Icons.stars_rounded,
              'Up to 60 points a stage. A wrong answer costs 5, a hint costs 15. Finish in 15 minutes for +100 bonus (fades to 0 at 40).'),
        ]),
      ),
      const SizedBox(height: 14),
      Container(
        padding: const EdgeInsets.all(20),
        decoration: _card(),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _label('Scan to join: $joined of 4 phones in'),
          const SizedBox(height: 4),
          const Text('One phone per QR code. Keep the phone page open during the round.',
              style: TextStyle(color: HuntColors.parchment, fontSize: 15)),
          const SizedBox(height: 14),
          _qrTiles(s, big: true),
          const SizedBox(height: 16),
          if (!live)
            Row(children: [
              Icon(closed ? Icons.lock_outline_rounded : Icons.hourglass_top_rounded, color: HuntColors.gold),
              const SizedBox(width: 12),
              Expanded(
                  child: Text(
                      closed ? 'Round 9 has closed.' : 'Round 9 is not open yet. Scan the codes now; you can start when the organisers open it.',
                      style: const TextStyle(color: HuntColors.parchment, fontSize: 15, height: 1.4))),
            ])
          else if (s.allJoined)
            GoldButton(label: 'Start Round 9', icon: Icons.play_arrow_rounded, loading: _busy, onTap: () => _run(() async {
                  _message = null;
                  _apply(await widget.api.keysStart());
                }))
          else ...[
            Text('${4 - joined} phone(s) still to scan. Start unlocks when all 4 are in.',
                style: const TextStyle(color: HuntColors.muted, fontSize: 15)),
            if (HuntApi.isTester)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: OutlinedButton(
                  onPressed: _busy ? null : () => _run(() async => _apply(await widget.api.keysStart(force: true))),
                  child: const Text('Test account: start anyway'),
                ),
              ),
          ],
          if (_message != null && !_messageGood)
            Padding(padding: const EdgeInsets.only(top: 12), child: Text(_message!, style: const TextStyle(color: HuntColors.danger, fontSize: 15, fontWeight: FontWeight.w600))),
        ]),
      ),
    ];
  }

  // ------------------------------------------------------------ playing
  List<Widget> _playing(KeysState s) {
    final rotated = _rotatedAt != null && DateTime.now().difference(_rotatedAt!).inSeconds < 8;
    final input = s.cards.where((c) => c['phone'] == 0).toList();
    final others = s.cards.where((c) => c['phone'] != 0).toList();
    return [
      const SizedBox(height: 8),
      keysTrack(s.keys, s.stage),
      const SizedBox(height: 12),
      if (rotated)
        Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Color.lerp(HuntColors.panel, HuntColors.forest, 0.10),
            borderRadius: BorderRadius.circular(3),
            border: Border.all(color: HuntColors.forest.withValues(alpha: 0.6)),
          ),
          child: Row(children: [
            const Icon(Icons.autorenew_rounded, color: HuntColors.forest),
            const SizedBox(width: 12),
            Expanded(
                child: Text('Key ${s.keys} earned. The phones\' cards have rotated: everyone check your phone.',
                    style: const TextStyle(color: HuntColors.parchment, fontSize: 15, fontWeight: FontWeight.w600))),
          ]),
        ),
      Container(
        padding: const EdgeInsets.all(16),
        decoration: _card(accent: HuntColors.violet),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _label('Stage ${s.stage} of 5', c: HuntColors.violet),
          const SizedBox(height: 4),
          Text(s.stageName, style: HuntFonts.display(fontSize: 22, fontWeight: FontWeight.w800, color: HuntColors.parchment)),
          const SizedBox(height: 6),
          Text('The phones read their cards out loud. This laptop holds the ${s.laptopRole ?? 'input'} and sends the answer.',
              style: const TextStyle(color: HuntColors.parchment, fontSize: 15, height: 1.4)),
          const SizedBox(height: 12),
          Wrap(spacing: 10, runSpacing: 10, children: [
            for (final seat in s.seats)
              Container(
                width: 150,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: HuntColors.night.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(3),
                  border: Border.all(color: seat.online ? HuntColors.forest.withValues(alpha: 0.7) : HuntColors.danger.withValues(alpha: 0.6)),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Icon(Icons.phone_android_rounded, size: 16, color: seat.online ? HuntColors.forest : HuntColors.danger),
                    const SizedBox(width: 6),
                    Text('Phone ${seat.phone}',
                        style: HuntFonts.body(color: HuntColors.parchment, fontWeight: FontWeight.w700, fontSize: 15)),
                  ]),
                  const SizedBox(height: 4),
                  Text(seat.role ?? '', style: const TextStyle(color: HuntColors.parchment, fontSize: 14, fontWeight: FontWeight.w600)),
                  Text(seat.online ? 'Connected' : 'Not connected',
                      style: TextStyle(color: seat.online ? HuntColors.forest : HuntColors.danger, fontSize: 14)),
                ]),
              ),
          ]),
          const SizedBox(height: 6),
          TextButton.icon(
            onPressed: () => setState(() => _showQr = !_showQr),
            icon: Icon(_showQr ? Icons.expand_less_rounded : Icons.qr_code_rounded, size: 18),
            label: Text(_showQr ? 'Hide QR codes' : 'A phone dropped out? Show the QR codes'),
          ),
          if (_showQr) _qrTiles(s, big: false),
        ]),
      ),
      const SizedBox(height: 12),
      if (_lockLeft > 0)
        Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Color.lerp(HuntColors.panel, HuntColors.danger, 0.10),
            borderRadius: BorderRadius.circular(3),
            border: Border.all(color: HuntColors.danger.withValues(alpha: 0.5)),
          ),
          child: Row(children: [
            const Icon(Icons.timer_off_outlined, color: HuntColors.danger, size: 20),
            const SizedBox(width: 10),
            Expanded(
                child: Text('Locked for $_lockLeft more seconds. Talk it through.',
                    style: const TextStyle(color: HuntColors.parchment, fontSize: 15))),
          ]),
        ),
      for (final c in input) ...[keysCardFrame(c, _inputBody(c)), const SizedBox(height: 12)],
      if (_message != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(children: [
            Icon(_messageGood ? Icons.check_circle_rounded : Icons.info_outline_rounded,
                size: 18, color: _messageGood ? HuntColors.forest : HuntColors.danger),
            const SizedBox(width: 8),
            Expanded(
                child: Text(_message!,
                    style: TextStyle(color: _messageGood ? HuntColors.forest : HuntColors.danger, fontSize: 15, fontWeight: FontWeight.w600))),
          ]),
        ),
      _hintBox(s),
      if (others.isNotEmpty) ...[
        const SizedBox(height: 18),
        _label('Admin test mode: the phones\' cards', c: HuntColors.gold),
        const SizedBox(height: 8),
        for (final c in others) ...[keysCardFrame(c, KeysCardBody(card: c)), const SizedBox(height: 12)],
      ],
    ];
  }

  Widget _hintBox(KeysState s) => Container(
        padding: const EdgeInsets.all(16),
        decoration: _card(),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.lightbulb_outline_rounded, color: HuntColors.gold, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: s.hint != null
                ? Text('Hint: ${s.hint}', style: const TextStyle(color: HuntColors.parchment, fontSize: 15, height: 1.4))
                : const Text('Stuck? One hint per stage.', style: TextStyle(color: HuntColors.parchment, fontSize: 15, height: 1.4)),
          ),
          if (s.hint == null)
            OutlinedButton(
              onPressed: _busy ? null : () => _run(() async => _apply(await widget.api.keysHint())),
              style: OutlinedButton.styleFrom(foregroundColor: HuntColors.gold, side: const BorderSide(color: HuntColors.gold)),
              child: Text('Hint (−${s.hintCost} pts)'),
            ),
        ]),
      );

  Widget _inputBody(Map<String, dynamic> c) => switch (c['kind'] as String) {
        'input_word' => _inputWord(c),
        'input_cut' => _inputCut(c),
        'input_walk' => _inputWalk(c),
        'input_time' => _inputTime(),
        'input_code' => _inputCode(c),
        _ => KeysCardBody(card: c),
      };

  // --------------------------------------------------------- input pads
  Widget _send(String kind) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SizedBox(height: 14),
        GoldButton(label: 'Send answer', icon: Icons.send_rounded, height: 52, loading: _busy, onTap: () => _submit(kind)),
        if (_inputError != null)
          Padding(padding: const EdgeInsets.only(top: 8), child: Text(_inputError!, style: const TextStyle(color: HuntColors.danger, fontSize: 15))),
      ]);

  Widget _inputWord(Map<String, dynamic> c) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(
          controller: _word,
          maxLength: (c['length'] as int?) ?? 12,
          textCapitalization: TextCapitalization.characters,
          onChanged: (_) => setState(() => _inputError = null),
          onSubmitted: (_) => _submit('input_word'),
          style: HuntFonts.code(color: HuntColors.parchment, fontSize: 24, letterSpacing: 6),
          decoration: InputDecoration(
            hintText: '${c['length']} letters',
            filled: true,
            fillColor: HuntColors.panelHi,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(3)),
          ),
        ),
        _send('input_word'),
      ]);

  Widget _inputCut(Map<String, dynamic> c) {
    final n = (c['n'] as int?) ?? 6;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(spacing: 10, runSpacing: 10, children: [
        for (var i = 1; i <= n; i++)
          OutlinedButton.icon(
            onPressed: _cut.contains(i)
                ? null
                : () => setState(() {
                      _cut.add(i);
                      _inputError = null;
                    }),
            icon: const Icon(Icons.content_cut_rounded, size: 18),
            label: Text('Wire $i'),
          ),
      ]),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(
          child: Text(_cut.isEmpty ? 'Cut order: nothing yet' : 'Cut order: ${_cut.join('  →  ')}',
              style: HuntFonts.body(color: HuntColors.gold, fontSize: 17, fontWeight: FontWeight.w700)),
        ),
        TextButton(onPressed: _cut.isEmpty ? null : () => setState(() => _cut.clear()), child: const Text('Clear')),
      ]),
      _send('input_cut'),
    ]);
  }

  static const _arrows = {'U': '↑', 'R': '→', 'D': '↓', 'L': '←'};

  static const _arrowIcons = {
    'U': Icons.arrow_upward_rounded,
    'R': Icons.arrow_forward_rounded,
    'D': Icons.arrow_downward_rounded,
    'L': Icons.arrow_back_rounded,
  };

  Widget _inputWalk(Map<String, dynamic> c) {
    final max = (c['max'] as int?) ?? 20;
    Widget pad(String d) => Padding(
          padding: const EdgeInsets.all(4),
          child: SizedBox(
            width: 64,
            height: 56,
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(padding: EdgeInsets.zero, backgroundColor: HuntColors.panelHi),
              onPressed: _route.length >= max
                  ? null
                  : () => setState(() {
                        _route += d;
                        _inputError = null;
                      }),
              child: Icon(_arrowIcons[d], size: 26),
            ),
          ),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: HuntColors.panelHi, borderRadius: BorderRadius.circular(3), border: Border.all(color: HuntColors.muted)),
        child: Text(_route.isEmpty ? 'Route: no steps yet' : 'Route (${_route.length}): ${_route.split('').map((e) => _arrows[e]).join(' ')}',
            style: HuntFonts.body(color: HuntColors.gold, fontSize: 18, fontWeight: FontWeight.w700)),
      ),
      const SizedBox(height: 10),
      Center(
        child: Column(children: [
          pad('U'),
          Row(mainAxisSize: MainAxisSize.min, children: [pad('L'), const SizedBox(width: 64), pad('R')]),
          pad('D'),
        ]),
      ),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        TextButton.icon(
            onPressed: _route.isEmpty ? null : () => setState(() => _route = _route.substring(0, _route.length - 1)),
            icon: const Icon(Icons.undo_rounded),
            label: const Text('Undo step')),
        TextButton(onPressed: _route.isEmpty ? null : () => setState(() => _route = ''), child: const Text('Clear')),
      ]),
      _send('input_walk'),
    ]);
  }

  Widget _wheel(String text, VoidCallback up, VoidCallback down) => Container(
        decoration: BoxDecoration(color: HuntColors.panelHi, borderRadius: BorderRadius.circular(3), border: Border.all(color: HuntColors.muted)),
        child: Column(children: [
          InkWell(onTap: up, child: const SizedBox(width: 56, height: 32, child: Icon(Icons.keyboard_arrow_up_rounded, color: HuntColors.muted))),
          Text(text, style: HuntFonts.code(fontSize: 30, color: HuntColors.parchment)),
          InkWell(onTap: down, child: const SizedBox(width: 56, height: 32, child: Icon(Icons.keyboard_arrow_down_rounded, color: HuntColors.muted))),
        ]),
      );

  Widget _inputTime() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          _wheel(_hh.toString().padLeft(2, '0'), () => setState(() => _hh = (_hh + 1) % 24), () => setState(() => _hh = (_hh + 23) % 24)),
          const Padding(
              padding: EdgeInsets.symmetric(horizontal: 10),
              child: Text(':', style: TextStyle(fontSize: 30, color: HuntColors.parchment, fontWeight: FontWeight.w800))),
          _wheel(_mm.toString().padLeft(2, '0'), () => setState(() => _mm = (_mm + 5) % 60), () => setState(() => _mm = (_mm + 55) % 60)),
        ]),
        const SizedBox(height: 6),
        const Center(child: Text('24-hour time. Minutes move in steps of 5.', style: TextStyle(color: HuntColors.muted, fontSize: 14))),
        _send('input_time'),
      ]);

  Widget _inputCode(Map<String, dynamic> c) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        KeysCardBody(card: {...c, 'kind': 'text'}),
        const SizedBox(height: 12),
        _label('The keypad', c: HuntColors.gold),
        const SizedBox(height: 8),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          for (var i = 0; i < 4; i++)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 5),
              child: _wheel('${_code[i]}', () => setState(() => _code[i] = (_code[i] + 1) % 10),
                  () => setState(() => _code[i] = (_code[i] + 9) % 10)),
            ),
        ]),
        _send('input_code'),
      ]);

  // ------------------------------------------------------------- result
  Widget _result(KeysState s) => Container(
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.all(26),
        decoration: _card(gold: true),
        child: Column(children: [
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            for (var i = 0; i < 5; i++) const Icon(Icons.key_rounded, color: HuntColors.gold, size: 34),
          ]),
          const SizedBox(height: 10),
          Text('All five keys', style: HuntFonts.display(fontSize: 26, fontWeight: FontWeight.w800, color: HuntColors.parchment)),
          const SizedBox(height: 6),
          Text('${s.score} of ${s.maxScore} points in ${_mmss(s.elapsedSeconds)}',
              style: HuntFonts.body(color: HuntColors.gold, fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 18),
          for (final st in s.stages)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text('Key ${st.k}, ${st.name}:  ${st.points} pts',
                  textAlign: TextAlign.center, style: HuntFonts.body(color: HuntColors.muted, fontSize: 16)),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Text('Speed bonus:  ${s.bonus} pts', style: HuntFonts.body(color: HuntColors.muted, fontSize: 16)),
          ),
          const SizedBox(height: 14),
          const Text('Your five Key fragments carry into Round 10. Wait for the organisers to open the final.',
              textAlign: TextAlign.center, style: TextStyle(color: HuntColors.parchment, fontSize: 15, height: 1.4)),
        ]),
      );
}


/// One phone card's content (everything but the laptop's input pads).
class KeysCardBody extends StatefulWidget {
  const KeysCardBody({super.key, required this.card});
  final Map<String, dynamic> card;

  @override
  State<KeysCardBody> createState() => _KeysCardBodyState();
}

class _KeysCardBodyState extends State<KeysCardBody> {
  int _shift = 0;
  final _decode = TextEditingController();

  @override
  void didUpdateWidget(KeysCardBody old) {
    super.didUpdateWidget(old);
    if (old.card['role'] != widget.card['role']) {
      _shift = 0;
      _decode.clear();
    }
  }

  @override
  void dispose() {
    _decode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.card;
    return switch (c['kind'] as String) {
      'grid' => _gridView(c),
      'legend' => _legendView(c),
      'wheel' => _wheelView(),
      'wires' => _wiresView(c),
      'plan' => _planView(c),
      'clock' => Center(
          child: SizedBox(width: 220, height: 220, child: CustomPaint(painter: _ClockPainter(c['h'] as int, c['m'] as int)))),
      _ => _textView(c),
    };
  }

  Widget _textView(Map<String, dynamic> c) {
    final lines = (c['lines'] as List? ?? const []).cast<String>();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (c['big'] != null)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 18),
          decoration: BoxDecoration(
            color: HuntColors.panelHi,
            borderRadius: BorderRadius.circular(3),
            border: Border.all(color: HuntColors.gold.withValues(alpha: 0.6)),
          ),
          child: Text(c['big'] as String,
              textAlign: TextAlign.center,
              style: HuntFonts.code(fontSize: 34, letterSpacing: 7, color: HuntColors.parchment)),
        ),
      for (var i = 0; i < lines.length; i++)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 24,
              height: 24,
              alignment: Alignment.center,
              margin: const EdgeInsets.only(right: 10),
              decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: HuntColors.teal.withValues(alpha: 0.6))),
              child: Text('${i + 1}', style: HuntFonts.body(color: HuntColors.teal, fontSize: 14, height: 1, fontWeight: FontWeight.w700)),
            ),
            Expanded(child: Text(lines[i], style: const TextStyle(color: HuntColors.parchment, fontSize: 16, height: 1.4, fontWeight: FontWeight.w600))),
          ]),
        ),
      if (c['rule'] != null)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(c['rule'] as String, style: const TextStyle(color: HuntColors.goldLight, fontSize: 15, height: 1.4, fontStyle: FontStyle.italic)),
        ),
    ]);
  }

  Widget _num(String t, double w) => SizedBox(
      width: w, height: w, child: Center(child: Text(t, style: HuntFonts.body(color: HuntColors.muted, fontSize: 17, fontWeight: FontWeight.w700))));

  Widget _gridView(Map<String, dynamic> c) {
    final grid = (c['grid'] as List).map((r) => (r as List).map((e) => (e as List).cast<String>()).toList()).toList();
    const cell = 46.0;
    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(children: [
          Row(children: [_num('', 28), for (var i = 0; i < 6; i++) _num('${i + 1}', cell)]),
          for (var r = 0; r < 6; r++)
            Row(children: [
              _num('${r + 1}', 28),
              for (var q = 0; q < 6; q++)
                Container(
                  width: cell - 4,
                  height: cell - 4,
                  margin: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: HuntColors.panelHi,
                    borderRadius: BorderRadius.circular(3),
                    border: Border.all(color: HuntColors.line),
                  ),
                  child: Center(child: ShapeMark(shape: grid[r][q][0], color: keysColour(grid[r][q][1]), size: 26)),
                ),
            ]),
        ]),
      ),
    );
  }

  Widget _legendView(Map<String, dynamic> c) {
    final rows = (c['legend'] as List).cast<Map<String, dynamic>>();
    const cols = ['red', 'blue', 'green'];
    Widget cellText(String t, Color col) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text(t, textAlign: TextAlign.center, style: HuntFonts.code(color: col, fontSize: 20)));
    return Table(
      border: TableBorder(horizontalInside: BorderSide(color: HuntColors.line)),
      children: [
        TableRow(children: [
          const SizedBox(),
          for (final col in cols) cellText(col, keysColour(col)),
        ]),
        for (final r in rows)
          TableRow(children: [
            Padding(padding: const EdgeInsets.all(8), child: Center(child: ShapeMark(shape: r['shape'] as String, color: HuntColors.parchment, size: 24))),
            for (final col in cols) cellText((r['letters'] as Map)[col] as String, HuntColors.parchment),
          ]),
      ],
    );
  }

  Widget _wheelView() {
    String dec(String t) => t.toUpperCase().split('').map((ch) {
          final i = _alpha.indexOf(ch);
          return i < 0 ? ch : _alpha[(i - _shift) % 26];
        }).join();
    Widget row(String label, String Function(int) f, Color col) => Row(children: [
          SizedBox(width: 60, child: Text(label, style: const TextStyle(color: HuntColors.muted, fontSize: 16))),
          for (var i = 0; i < 26; i++)
            SizedBox(width: 22, child: Text(f(i), textAlign: TextAlign.center, style: HuntFonts.code(color: col, fontSize: 20))),
        ]);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        IconButton(onPressed: () => setState(() => _shift = (_shift + 25) % 26), icon: const Icon(Icons.chevron_left_rounded, color: HuntColors.gold)),
        Text('Back $_shift', style: HuntFonts.body(color: HuntColors.gold, fontSize: 18, fontWeight: FontWeight.w700)),
        IconButton(onPressed: () => setState(() => _shift = (_shift + 1) % 26), icon: const Icon(Icons.chevron_right_rounded, color: HuntColors.gold)),
      ]),
      FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          row('Coded', (i) => _alpha[i], HuntColors.parchment),
          const SizedBox(height: 6),
          row('Plain', (i) => _alpha[(i - _shift) % 26], HuntColors.teal),
        ]),
      ),
      const SizedBox(height: 12),
      TextField(
        controller: _decode,
        textCapitalization: TextCapitalization.characters,
        onChanged: (_) => setState(() {}),
        style: HuntFonts.code(color: HuntColors.parchment, fontSize: 19, letterSpacing: 3),
        decoration: InputDecoration(
          labelText: 'Type coded letters',
          filled: true,
          fillColor: HuntColors.panelHi,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(3)),
        ),
      ),
      if (_decode.text.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text('Plain: ${dec(_decode.text)}', style: HuntFonts.code(color: HuntColors.teal, fontSize: 19, letterSpacing: 3)),
        ),
    ]);
  }

  Widget _wiresView(Map<String, dynamic> c) {
    final wires = (c['wires'] as List).cast<Map<String, dynamic>>();
    return Column(children: [
      for (final w in wires)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: Row(children: [
            SizedBox(width: 64, child: Text('Wire ${w['n']}', style: HuntFonts.body(color: HuntColors.parchment, fontSize: 16, fontWeight: FontWeight.w700))),
            Expanded(
              child: Container(
                height: 18,
                decoration: BoxDecoration(
                  color: keysColour(w['colour'] as String),
                  borderRadius: BorderRadius.circular(3),
                  border: Border.all(color: HuntColors.parchment, width: 1.2),
                ),
                child: (w['striped'] as bool)
                    ? ClipRRect(borderRadius: BorderRadius.circular(3), child: const CustomPaint(painter: _StripePainter()))
                    : null,
              ),
            ),
            SizedBox(
                width: 110,
                child: Text('  ${w['colour']}${(w['striped'] as bool) ? ', striped' : ''}',
                    style: const TextStyle(color: HuntColors.muted, fontSize: 14))),
          ]),
        ),
    ]);
  }

  Widget _planView(Map<String, dynamic> c) {
    final plan = (c['plan'] as List).map((r) => (r as List).cast<Map<String, dynamic>>()).toList();
    const cell = 54.0;
    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(children: [
          Row(children: [_num('', 28), for (var i = 0; i < 5; i++) _num('ABCDE'[i], cell)]),
          for (var r = 0; r < 5; r++)
            Row(children: [
              _num('${r + 1}', 28),
              for (var q = 0; q < 5; q++)
                Container(
                  width: cell - 4,
                  height: cell - 4,
                  margin: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: plan[r][q]['wall'] == true ? const Color(0xFF6B4E2A) : HuntColors.panelHi,
                    borderRadius: BorderRadius.circular(3),
                    border: Border.all(color: plan[r][q]['wall'] == true ? HuntColors.parchment : HuntColors.line),
                  ),
                  child: Center(
                    child: plan[r][q]['start'] == true
                        ? Text('S', style: HuntFonts.display(color: HuntColors.teal, fontSize: 24, fontWeight: FontWeight.w900))
                        : plan[r][q]['symbol'] != null
                            ? ShapeMark(shape: plan[r][q]['symbol'] as String, color: HuntColors.gold, size: 26)
                            : null,
                  ),
                ),
            ]),
        ]),
      ),
    );
  }

}

/// A small flat symbol: star, triangle, circle, square or diamond.
class ShapeMark extends StatelessWidget {
  const ShapeMark({super.key, required this.shape, required this.color, this.size = 24});
  final String shape;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) =>
      SizedBox(width: size, height: size, child: CustomPaint(painter: _ShapePainter(shape, color)));
}

class _ShapePainter extends CustomPainter {
  _ShapePainter(this.shape, this.color);
  final String shape;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = color;
    final w = size.width, h = size.height, c = Offset(w / 2, h / 2);
    final path = Path();
    switch (shape) {
      case 'star':
        for (var i = 0; i < 10; i++) {
          final r = i.isEven ? w / 2 : w / 4.6;
          final a = -math.pi / 2 + i * math.pi / 5;
          final pt = c + Offset(math.cos(a) * r, math.sin(a) * r);
          i == 0 ? path.moveTo(pt.dx, pt.dy) : path.lineTo(pt.dx, pt.dy);
        }
        path.close();
      case 'triangle':
        path
          ..moveTo(w / 2, h * 0.06)
          ..lineTo(w * 0.96, h * 0.9)
          ..lineTo(w * 0.04, h * 0.9)
          ..close();
      case 'square':
        path.addRect(Rect.fromLTWH(w * 0.12, h * 0.12, w * 0.76, h * 0.76));
      case 'diamond':
        path
          ..moveTo(w / 2, 0)
          ..lineTo(w, h / 2)
          ..lineTo(w / 2, h)
          ..lineTo(0, h / 2)
          ..close();
      default:
        path.addOval(Rect.fromCircle(center: c, radius: w * 0.42));
    }
    canvas.drawPath(path, p);
  }

  @override
  bool shouldRepaint(_ShapePainter o) => o.shape != shape || o.color != color;
}

class _StripePainter extends CustomPainter {
  const _StripePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = Colors.white.withValues(alpha: 0.85)
      ..strokeWidth = 4;
    final dark = Paint()
      ..color = Colors.black.withValues(alpha: 0.7)
      ..strokeWidth = 2;
    for (double x = -size.height; x < size.width; x += 14) {
      canvas.drawLine(Offset(x, size.height), Offset(x + size.height, 0), p);
      canvas.drawLine(Offset(x + 5, size.height), Offset(x + 5 + size.height, 0), dark);
    }
  }

  @override
  bool shouldRepaint(_StripePainter o) => false;
}

class _ClockPainter extends CustomPainter {
  _ClockPainter(this.h, this.m);
  final int h;
  final int m;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2 - 4;
    canvas.drawCircle(c, r, Paint()..color = HuntColors.panelHi);
    canvas.drawCircle(c, r, Paint()
      ..color = HuntColors.gold
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3);
    for (var i = 0; i < 60; i++) {
      final a = i * math.pi / 30 - math.pi / 2;
      final big = i % 5 == 0;
      final inner = r - (big ? 16 : 7);
      canvas.drawLine(c + Offset(math.cos(a), math.sin(a)) * inner, c + Offset(math.cos(a), math.sin(a)) * (r - 3),
          Paint()
            ..color = big ? HuntColors.parchment : HuntColors.muted
            ..strokeWidth = big ? (i == 0 ? 6 : 3) : 1.2);
    }
    void hand(double turns, double len, double width, Color col) {
      final a = turns * 2 * math.pi - math.pi / 2;
      canvas.drawLine(c, c + Offset(math.cos(a), math.sin(a)) * len, Paint()
        ..color = col
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round);
    }

    hand(((h % 12) + m / 60) / 12, r * 0.5, 7, HuntColors.parchment);
    hand(m / 60, r * 0.78, 4, HuntColors.gold);
    canvas.drawCircle(c, 6, Paint()..color = HuntColors.gold);
  }

  @override
  bool shouldRepaint(_ClockPainter o) => o.h != h || o.m != m;
}
