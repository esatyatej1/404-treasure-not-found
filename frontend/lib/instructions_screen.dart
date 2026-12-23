import 'package:flutter/material.dart';

import 'admin_screen.dart' show roundIcon;
import 'round_guide.dart';
import 'theme.dart';
import 'widgets.dart';

/// Admin only: the instructions of every round on one page, whatever the state
/// of the hunt. Opening it starts nothing and needs no server.
/// The wording lives in `round_guide.dart`, shared with the rounds themselves.
class InstructionsScreen extends StatefulWidget {
  const InstructionsScreen({super.key, this.round});

  /// Scrolls to this round when the page opens.
  final int? round;

  static Future<void> open(BuildContext context, {int? round}) => Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => InstructionsScreen(round: round)));

  @override
  State<InstructionsScreen> createState() => _InstructionsScreenState();
}

class _InstructionsScreenState extends State<InstructionsScreen> {
  final _anchors = {for (final g in roundGuides) g.number: GlobalKey()};

  @override
  void initState() {
    super.initState();
    final r = widget.round;
    if (r != null) WidgetsBinding.instance.addPostFrameCallback((_) => _jump(r, animate: false));
  }

  void _jump(int n, {bool animate = true}) {
    final c = _anchors[n]?.currentContext;
    if (c == null) return;
    Scrollable.ensureVisible(c,
        duration: animate ? const Duration(milliseconds: 400) : Duration.zero, curve: Curves.easeOutCubic);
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
                    child: Text('Round instructions',
                        style: HuntFonts.display(fontSize: 24, color: HuntColors.parchment)),
                  ),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
                child: Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
                  for (final g in roundGuides)
                    ActionChip(
                      tooltip: g.title,
                      label: Text('${g.number}'),
                      onPressed: () => _jump(g.number),
                    ),
                ]),
              ),
              Expanded(
                // Not a lazy list: jumping needs every card laid out.
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 40),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 860),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        const _PauseNote(),
                        const SizedBox(height: 14),
                        for (final g in roundGuides)
                          Padding(
                            key: _anchors[g.number],
                            padding: const EdgeInsets.only(bottom: 14),
                            child: _GuideCard(g),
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

/// Applies to every round, so it comes before them.
class _PauseNote extends StatelessWidget {
  const _PauseNote();

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(16),
        decoration: HuntStyle.card(accent: HuntColors.seal, radius: 18),
        child: const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.campaign_rounded, size: 22, color: HuntColors.seal),
          SizedBox(width: 12),
          Expanded(
            child: Text(
              'In any round, the organisers can pause the game or send an announcement. It covers every screen and '
              'stops every clock. Play carries on when they resume, and no team loses time.',
              style: TextStyle(color: HuntColors.parchment, fontSize: 16, height: 1.4),
            ),
          ),
        ]),
      );
}

class _GuideCard extends StatelessWidget {
  const _GuideCard(this.guide);
  final RoundGuide guide;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(20),
        decoration: HuntStyle.card(radius: 18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            RoundBadge(number: guide.number, icon: roundIcon(guide.number), size: 48),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Round ${guide.number}', style: const TextStyle(fontSize: 14, color: HuntColors.muted)),
                Text(guide.title,
                    style: HuntFonts.display(fontSize: 22, fontWeight: FontWeight.w800, color: HuntColors.parchment)),
              ]),
            ),
          ]),
          const SizedBox(height: 10),
          Text(guide.tagline, style: const TextStyle(color: HuntColors.muted, fontSize: 15.5, height: 1.4)),
          const SizedBox(height: 14),
          RoundRules(guide.number),
        ]),
      );
}
