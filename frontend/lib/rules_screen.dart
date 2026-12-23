import 'package:flutter/material.dart';

import 'api.dart';
import 'round_guide.dart';
import 'store.dart';
import 'team_home_screen.dart';
import 'theme.dart';
import 'widgets.dart';

/// The rules of the hunt. Every team sees this straight after logging in and
/// has to agree before it reaches its rounds; later it can be read again from
/// the team page. It names no round, because later rounds are still sealed.
class RulesScreen extends StatefulWidget {
  const RulesScreen({super.key, required this.api, this.readOnly = false});
  final HuntApi api;
  final bool readOnly;

  static const _key = 'hunt_rules_agreed';
  static String? _agreedBy;

  static bool get agreed {
    final me = HuntApi.myUsername;
    return HuntApi.isAdmin || (me != null && (_agreedBy ?? storeGet(_key)) == me);
  }

  static void _agree() {
    _agreedBy = HuntApi.myUsername;
    if (_agreedBy != null) storeSet(_key, _agreedBy!);
  }

  /// A fresh login reads the rules again.
  static void forget() {
    _agreedBy = null;
    storeRemove(_key);
  }

  /// Where a logged-in team goes: the rules until it has agreed, then its rounds.
  static Widget entry(HuntApi api) => agreed ? TeamHomeScreen(api: api) : RulesScreen(api: api);

  @override
  State<RulesScreen> createState() => _RulesScreenState();
}

class _RulesScreenState extends State<RulesScreen> {
  bool _ticked = false;

  void _continue() {
    RulesScreen._agree();
    Navigator.of(context)
        .pushReplacement(MaterialPageRoute<void>(builder: (_) => TeamHomeScreen(api: widget.api)));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Stack(children: [
          const Positioned.fill(child: HuntBackdrop(calm: true)),
          SafeArea(
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                child: Row(children: [
                  const HuntBackButton(),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text('Rules of the hunt',
                        style: HuntFonts.display(fontSize: 24, fontWeight: FontWeight.w800, color: HuntColors.parchment)),
                  ),
                ]),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 760),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        const _Terminations(),
                        const SizedBox(height: 16),
                        const _HowItWorks(),
                        if (!widget.readOnly) ...[
                          const SizedBox(height: 16),
                          Container(
                            decoration: HuntStyle.card(),
                            child: Material(
                              type: MaterialType.transparency,
                              child: CheckboxListTile(
                                value: _ticked,
                                onChanged: (v) => setState(() => _ticked = v ?? false),
                                controlAffinity: ListTileControlAffinity.leading,
                                activeColor: HuntColors.seal,
                                title: const Text('Our whole team has read these rules and will follow them.',
                                    style: TextStyle(
                                        color: HuntColors.parchment, fontSize: 16, fontWeight: FontWeight.w600)),
                              ),
                            ),
                          ),
                          const SizedBox(height: 14),
                          GoldButton(
                            label: _ticked ? 'Go to our rounds' : 'Tick the box to continue',
                            icon: Icons.flag_rounded,
                            onTap: _ticked ? _continue : null,
                          ),
                        ],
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

class _Terminations extends StatelessWidget {
  const _Terminations();

  Widget _rule(IconData icon, String title, String text) => Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 30, color: HuntColors.danger),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title,
                  style: HuntFonts.display(fontSize: 19, fontWeight: FontWeight.w800, color: HuntColors.parchment)),
              const SizedBox(height: 4),
              Text(text, style: const TextStyle(color: HuntColors.parchment, fontSize: 16, height: 1.4)),
            ]),
          ),
        ]),
      );

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(20),
        decoration: HuntStyle.card(accent: HuntColors.danger),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Breaking either of these means immediate termination from the hunt',
              style: HuntFonts.display(
                  fontSize: 20, fontWeight: FontWeight.w800, color: HuntColors.danger, height: 1.25)),
          _rule(Icons.smart_toy_outlined, 'No AI',
              'Do not use ChatGPT, Gemini, Copilot, Claude or any other AI tool, on any device, in any round. '
                  'The only exception is an AI character that is part of the game, inside this app.'),
          _rule(Icons.qr_code_2_rounded, 'No removing QR codes',
              'Do not peel off, move, cover, damage or swap a QR code anywhere in the venue, even after you have '
                  'scanned it. Scan it and leave it exactly where it is.'),
        ]),
      );
}

class _HowItWorks extends StatelessWidget {
  const _HowItWorks();

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 10),
        decoration: HuntStyle.card(),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('How the hunt works',
              style: HuntFonts.display(fontSize: 20, fontWeight: FontWeight.w800, color: HuntColors.parchment)),
          const SizedBox(height: 14),
          const RuleLine('There are 10 rounds, played in order. Finishing one opens the next.',
              icon: Icons.format_list_numbered_rounded),
          const RuleLine('Every round opens on its own instructions. Read them together first. '
              'The clock starts only when you press the red button below them.', icon: Icons.menu_book_rounded),
          const RuleLine('Right answers earn gold coins. Hints and wrong answers usually cost some.',
              icon: Icons.toll_rounded),
          const RuleLine('Teams that finish every round rank above teams that do not. After that, the most gold wins.',
              icon: Icons.emoji_events_outlined),
          const RuleLine('When the first team finishes Round 10, the others have 10 minutes to reach Round 10. '
              'If none does, the hunt ends and that team wins, whatever the gold.', icon: Icons.hourglass_bottom_rounded),
          const RuleLine('Keep a laptop, your phones, headphones, and a pen and paper with you.',
              icon: Icons.backpack_outlined),
          const RuleLine('The organisers can pause the game. Every clock stops, so no team loses time.',
              icon: Icons.pause_circle_outline_rounded),
          const RuleLine('If something is not working, ask an organiser.', icon: Icons.support_agent_rounded),
        ]),
      );
}
