import 'dart:async';

import 'package:flutter/material.dart';

import 'api.dart';
import 'keys_screen.dart';
import 'pause.dart';
import 'theme.dart';
import 'widgets.dart';

/// Round 9 - Five Keys, phone side. Opened from a QR code on the team's laptop
/// (/?seat=CODE), no login. Shows only this phone's card; answers are typed on
/// the laptop.
class KeysPhoneScreen extends StatefulWidget {
  const KeysPhoneScreen({super.key, required this.seatKey});
  final String seatKey;

  @override
  State<KeysPhoneScreen> createState() => _KeysPhoneScreenState();
}

class _KeysPhoneScreenState extends State<KeysPhoneScreen> {
  final _api = HuntApi();
  Map<String, dynamic>? _d;
  String? _error;
  int _shownStage = -1;
  DateTime? _rotatedAt;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _load();
    _poll = Timer.periodic(const Duration(seconds: 2), (_) => _load());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final d = await _api.keysPhone(widget.seatKey);
      if (!mounted) return;
      setState(() {
        final stage = d['stage'] as int;
        if (_shownStage > 0 && stage > _shownStage) _rotatedAt = HuntPause.now();
        _shownStage = stage;
        _d = d;
        _error = null;
      });
    } on TerminatedException catch (e) {
      if (mounted) {
        setState(() {
          _d = null; // the card goes too
          _error = '${e.message}.';
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Cannot reach the hunt server. Retrying…');
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    return Scaffold(
      body: Stack(children: [
        const Positioned.fill(child: HuntBackdrop(calm: true)),
        SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 32),
                children: [
                  _header(d),
                  const SizedBox(height: 12),
                  if (_error != null)
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(14),
                      decoration: HuntStyle.card(accent: HuntColors.danger),
                      child: Text(_error!, style: HuntFonts.body(color: HuntColors.danger, fontSize: 15, fontWeight: FontWeight.w600, height: 1.4)),
                    ),
                  if (d == null && _error == null)
                    const Padding(
                        padding: EdgeInsets.only(top: 60),
                        child: Center(child: CircularProgressIndicator(color: HuntColors.seal))),
                  if (d != null) ..._body(d),
                ],
              ),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _header(Map<String, dynamic>? d) => Row(children: [
        Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(
              shape: BoxShape.circle, color: HuntColors.seal, border: Border.all(color: HuntColors.sealDark, width: 1.5)),
          child: Center(
              child: Text(d == null ? '?' : '${d['phone']}',
                  style: HuntFonts.display(color: HuntColors.cream, fontSize: 22, height: 1.1))),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(d == null ? 'Five Keys' : 'Trial ${roman(9)}, phone ${d['phone']}',
                style: HuntFonts.body(color: HuntColors.muted, fontSize: 15, fontStyle: FontStyle.italic, height: 1.2)),
            Text(d == null ? 'Connecting…' : d['team_name'] as String,
                overflow: TextOverflow.ellipsis,
                style: HuntFonts.display(fontSize: 22, color: HuntColors.parchment)),
          ]),
        ),
      ]);

  Widget _note(IconData icon, String text, {Color color = HuntColors.gold}) => Container(
        padding: const EdgeInsets.all(18),
        decoration: HuntStyle.card(accent: color),
        child: Row(children: [
          Icon(icon, color: color, size: 26),
          const SizedBox(width: 14),
          Expanded(child: Text(text, style: HuntFonts.body(color: HuntColors.parchment, fontSize: 16, height: 1.4))),
        ]),
      );

  List<Widget> _body(Map<String, dynamic> d) {
    final started = d['started'] as bool;
    final finished = d['finished'] as bool;
    final keys = d['keys'] as int;
    final stage = d['stage'] as int;
    if (!started) {
      return [
        _note(Icons.check_circle_rounded,
            "You're in as Phone ${d['phone']}. Keep this page open. Your card appears here when your team starts Trial ${roman(9)} on the laptop.",
            color: HuntColors.forest),
        const SizedBox(height: 12),
        _note(Icons.record_voice_over_rounded,
            'Only you see your card. Read it out loud to your team. Answers are typed on the laptop, not here.'),
      ];
    }
    if (finished) {
      return [
        keysTrack(keys, 6),
        const SizedBox(height: 12),
        _note(Icons.emoji_events_rounded, 'All five keys earned. Great teamwork! Your keys carry into Trial ${roman(10)}.', color: HuntColors.forest),
      ];
    }
    final rotated = _rotatedAt != null && HuntPause.now().difference(_rotatedAt!).inSeconds < 10;
    final card = d['card'] as Map<String, dynamic>?;
    return [
      keysTrack(keys, stage),
      const SizedBox(height: 12),
      if (rotated) ...[
        _note(Icons.autorenew_rounded, 'Key $keys earned! You have a new card now. Read it out.', color: HuntColors.forest),
        const SizedBox(height: 12),
      ],
      Text('Stage $stage of 5: ${d['stage_name']}',
          style: HuntFonts.display(color: HuntColors.parchment, fontSize: 17)),
      const SizedBox(height: 8),
      if (card != null) keysCardFrame(card, KeysCardBody(card: card)),
      const SizedBox(height: 12),
      Text("Answers are typed on your team's laptop.",
          textAlign: TextAlign.center,
          style: HuntFonts.body(color: HuntColors.muted, fontSize: 15, fontStyle: FontStyle.italic)),
    ];
  }
}
