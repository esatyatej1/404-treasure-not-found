import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'rival_news.dart';
import 'theme.dart';

/// The scroll that drops from the top of the screen when a team finishes a
/// round. Ignores all pointers except its mute button.
class RivalBannerView extends StatefulWidget {
  const RivalBannerView({
    super.key,
    required this.banner,
    required this.onDone,
    required this.muted,
    required this.onMute,
  });

  final RivalBanner banner;
  final VoidCallback onDone;
  final bool muted;
  final VoidCallback onMute;

  @override
  State<RivalBannerView> createState() => _RivalBannerViewState();
}

const _total = 4000, _roll = 450, _shake = 500; // ms
const _rod = 8.0;

/// 0 (rolled up) to 1 (open) at animation time [t].
double _openAt(double t) {
  final ms = t * _total;
  return Curves.easeInOut.transform((math.min(ms, _total - ms) / _roll).clamp(0.0, 1.0));
}

class _RivalBannerViewState extends State<RivalBannerView> with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: _total),
      // Keep the hold time when animations are off; the default would cut it short.
      animationBehavior: AnimationBehavior.preserve,
    )
      ..addStatusListener((s) {
        if (s == AnimationStatus.completed) widget.onDone();
      })
      ..forward();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final b = widget.banner;
    final still = MediaQuery.disableAnimationsOf(context);
    return SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: Material(
              type: MaterialType.transparency,
              child: Semantics(
                container: true,
                liveRegion: true,
                child: b.quiet ? _strip(b) : _scroll(b, still),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Color _accent(RivalTone t) => switch (t) {
        RivalTone.rival => HuntColors.cyan,
        RivalTone.overtaken => HuntColors.danger,
        RivalTone.first => HuntColors.gold,
        RivalTone.mine => HuntColors.forest,
        RivalTone.finale => HuntColors.seal,
      };

  Widget _strip(RivalBanner b) {
    final finale = b.tone == RivalTone.finale;
    final accent = _accent(b.tone);
    return IgnorePointer(
      child: FadeTransition(
        opacity: _c.drive(TweenSequence([
          TweenSequenceItem(tween: Tween(begin: 0.0, end: 1.0), weight: 1),
          TweenSequenceItem(tween: ConstantTween(1.0), weight: 8),
          TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.0), weight: 1),
        ])),
        child: Container(
          height: 32,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: finale ? accent : HuntColors.panelHi,
            borderRadius: BorderRadius.circular(HuntStyle.r),
            border: Border.all(color: accent, width: 1.4),
          ),
          child: Text(
            '${b.title}  ${b.line}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: HuntFonts.body(fontSize: 14, height: 1.1, color: finale ? HuntColors.cream : HuntColors.parchment),
          ),
        ),
      ),
    );
  }

  Widget _scroll(RivalBanner b, bool still) {
    final finale = b.tone == RivalTone.finale;
    final first = b.tone == RivalTone.first;
    final accent = _accent(b.tone);
    final ink = finale ? HuntColors.cream : HuntColors.parchment;

    final paper = Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(
        color: finale ? HuntColors.seal : HuntColors.panelHi,
        border: Border.symmetric(vertical: BorderSide(color: accent, width: first ? 2.5 : 1.4)),
      ),
      child: Row(
        children: [
          _seal(b.tone),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  b.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: HuntFonts.display(fontSize: 19, color: finale ? HuntColors.cream : accent),
                ),
                Text(
                  b.line,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: HuntFonts.body(fontSize: 15, height: 1.15, color: ink),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6 + 36), // room for the mute button
        ],
      ),
    );

    final sheet = IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          boxShadow: [
            BoxShadow(
              color: first ? const Color(0xAAE0A82E) : const Color(0x553C230A),
              blurRadius: first ? 22 : 14,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _rodBar(first),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 7),
              child: still
                  ? paper
                  : AnimatedBuilder(
                      animation: _c,
                      child: paper,
                      builder: (_, child) => ClipRect(
                        child: Align(alignment: Alignment.bottomCenter, heightFactor: _openAt(_c.value), child: child),
                      ),
                    ),
            ),
            _rodBar(first),
          ],
        ),
      ),
    );

    // The button sits above the sheet, not inside it, so that it alone takes
    // taps and everything else reaches the page beneath.
    final scroll = Stack(
      children: [
        sheet,
        Positioned(
          top: 0,
          bottom: 0,
          right: 7 + 8 + (first ? 2.5 : 1.4), // rod overhang, paper padding, border
          child: Center(
            child: still
                ? _muteButton(ink)
                : FadeTransition(opacity: _c.drive(Animatable<double>.fromCallback(_openAt)), child: _muteButton(ink)),
          ),
        ),
      ],
    );

    return AnimatedBuilder(
      animation: _c,
      child: scroll,
      builder: (_, child) {
        final ms = _c.value * _total;
        final dx = finale && !still && ms < _shake ? math.sin(ms / 70 * 2 * math.pi) * 4 * (1 - ms / _shake) : 0.0;
        // With animations on the paper unrolls; only the very ends fade, so the
        // bare rods do not pop. With them off, the whole banner just fades.
        final opacity = still ? _openAt(_c.value) : (math.min(ms, _total - ms) / 150).clamp(0.0, 1.0);
        return Transform.translate(
          offset: Offset(dx, 0),
          child: Opacity(opacity: opacity, child: child),
        );
      },
    );
  }

  Widget _rodBar(bool gold) => Container(
        height: _rod,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(_rod / 2),
          border: Border.all(color: gold ? HuntColors.gold : HuntColors.goldDark),
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: gold
                ? const [Color(0xFFF3D27A), Color(0xFFB8821F)]
                : const [Color(0xFFC4AA78), Color(0xFF735329)],
          ),
        ),
      );

  Widget _seal(RivalTone tone) => Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: HuntColors.seal,
          border: Border.all(
            color: tone == RivalTone.finale ? HuntColors.cream : HuntColors.sealDark,
            width: 2,
          ),
        ),
        child: Icon(
          switch (tone) {
            RivalTone.rival => Icons.flag,
            RivalTone.overtaken => Icons.trending_down,
            RivalTone.first => Icons.emoji_events,
            RivalTone.mine => Icons.verified,
            RivalTone.finale => Icons.local_fire_department,
          },
          color: HuntColors.cream,
          size: 22,
        ),
      );

  // A bare GestureDetector never takes keyboard focus.
  Widget _muteButton(Color color) => Semantics(
        button: true,
        label: widget.muted ? 'Unmute banner sound' : 'Mute banner sound',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onMute,
          child: SizedBox.square(
            dimension: 36,
            child: Icon(widget.muted ? Icons.volume_off : Icons.volume_up, size: 20, color: color),
          ),
        ),
      );
}
