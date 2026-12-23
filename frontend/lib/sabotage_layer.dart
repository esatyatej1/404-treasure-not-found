import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'api.dart';
import 'pause.dart';
import 'theme.dart';

/// Look of each Black Market item: icon, colour and the verb for "X ___ YOU".
class SabotageLook {
  const SabotageLook(this.icon, this.color, this.verb);
  final IconData icon;
  final Color color;
  final String verb;
}

const sabotageLooks = {
  'freeze': SabotageLook(Icons.ac_unit_rounded, HuntColors.cyan, 'FROZE'),
  'flip': SabotageLook(Icons.screen_rotation_rounded, HuntColors.violet, 'FLIPPED'),
  'reverse': SabotageLook(Icons.swap_horiz_rounded, HuntColors.magenta, 'REVERSED'),
  'blackout': SabotageLook(Icons.dark_mode_rounded, Color(0xFF353C7A), 'BLACKED OUT'),
  'steal': SabotageLook(Icons.paid_rounded, HuntColors.gold, 'ROBBED'),
  'shield': SabotageLook(Icons.shield_rounded, HuntColors.teal, 'SHIELDED'),
  'mirror': SabotageLook(Icons.flip_rounded, Color(0xFF7A4A9C), 'MIRRORED'),
};

/// Wraps the whole app (MaterialApp.builder). While a team is logged in it
/// checks every 1.5 s whether a rival has sabotaged it in Round 7, and if so
/// the attack lands on whatever screen the team is on: frozen, upside down,
/// mirrored left to right or in the dark, with a big "X froze you!" banner.
class SabotageLayer extends StatefulWidget {
  const SabotageLayer({super.key, required this.child});
  final Widget child;

  /// Set while the TV leaderboard is open, so the big screen never gets hit.
  static final suspended = ValueNotifier<bool>(false);

  @override
  State<SabotageLayer> createState() => _SabotageLayerState();
}

class _Banner {
  _Banner(this.text, this.color, this.icon) : until = HuntPause.now().add(const Duration(milliseconds: 3200));
  final String text;
  final Color color;
  final IconData icon;
  final DateTime until;
}

class _SabotageLayerState extends State<SabotageLayer> {
  final _api = HuntApi();
  Timer? _poll;
  Timer? _tick;
  String? _token; // whose effects we hold
  Map<String, int> _effects = const {};
  DateTime _fetchedAt = HuntPause.now();
  int _lastSeen = -1;
  _Banner? _banner;
  Offset _torch = const Offset(300, 300);
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _poll = Timer.periodic(const Duration(milliseconds: 1500), (_) => _load());
    _tick = Timer.periodic(const Duration(milliseconds: 110), (_) => _onTick());
  }

  @override
  void dispose() {
    _poll?.cancel();
    _tick?.cancel();
    super.dispose();
  }

  bool get _off => HuntApi.token == null || SabotageLayer.suspended.value;

  Future<void> _load() async {
    if (_busy) return;
    if (_off) {
      if (_effects.isNotEmpty || _banner != null || _token != null) {
        setState(() {
          _effects = const {};
          _banner = null;
          _token = null;
          _lastSeen = -1;
        });
      }
      return;
    }
    _busy = true;
    try {
      final fx = await _api.marketFx();
      if (!mounted) return;
      final token = HuntApi.token;
      setState(() {
        if (token != _token) {
          // new login: don't replay attacks from before
          _token = token;
          _lastSeen = fx.events.isEmpty ? 0 : fx.events.map((e) => e.id).reduce(math.max);
        }
        final fresh = fx.events.where((e) => e.id > _lastSeen).toList()..sort((a, b) => a.id.compareTo(b.id));
        for (final e in fresh) {
          final look = sabotageLooks[e.item]!;
          _banner = switch (e.result) {
            'blocked' => _Banner('Your shield blocked ${e.attackerName}\'s ${e.item}!', HuntColors.teal, Icons.shield_rounded),
            'reflected' => _Banner('Your mirror bounced ${e.attackerName}\'s ${e.item} back at them!',
                const Color(0xFF7A4A9C), Icons.flip_rounded),
            _ => _Banner(
                e.item == 'steal'
                    ? '${e.attackerName} robbed you of ${e.amount} gold!'
                    : '${e.attackerName} ${look.verb.toLowerCase()} you!',
                HuntColors.danger,
                look.icon),
          };
          _lastSeen = math.max(_lastSeen, e.id);
        }
        _effects = fx.effects;
        _fetchedAt = HuntPause.now();
      });
    } catch (_) {
      // no Round 7 on this server, or offline: nothing to show
    } finally {
      _busy = false;
    }
  }

  int _left(String k) => math.max(0, (_effects[k] ?? 0) - HuntPause.now().difference(_fetchedAt).inMilliseconds);

  void _onTick() {
    if (!mounted) return;
    final active = ['freeze', 'flip', 'reverse', 'blackout'].any((k) => _left(k) > 0);
    final bannerDone = _banner != null && HuntPause.now().isAfter(_banner!.until);
    if (!active && !bannerDone) return;
    setState(() {
      if (bannerDone) _banner = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final frozen = _left('freeze');
    final dark = _left('blackout');
    final flipped = _left('flip') > 0;
    final reversed = _left('reverse') > 0;
    return Listener(
      onPointerHover: (e) => _torch = e.position,
      onPointerMove: (e) => _torch = e.position,
      onPointerDown: (e) => _torch = e.position,
      child: Stack(textDirection: TextDirection.ltr, children: [
        // Bare paper behind the page, seen at the edges while it turns.
        const Positioned.fill(child: ColoredBox(color: HuntColors.deep)),
        Positioned.fill(
          child: AnimatedRotation(
            turns: flipped ? 0.5 : 0,
            duration: const Duration(milliseconds: 700),
            curve: Curves.easeInOutBack,
            // Reverse: mirrored left to right. Taps are mirrored with it.
            child: Transform.flip(flipX: reversed, child: widget.child),
          ),
        ),
        if (dark > 0)
          Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: TorchPainter(_torch, dark)))),
        if (frozen > 0) Positioned.fill(child: _frozen(frozen)),
        if (_banner != null) _bannerView(_banner!),
      ]),
    );
  }

  Widget _frozen(int ms) => AbsorbPointer(
        child: Material(
          type: MaterialType.transparency,
          child: Container(
            decoration: BoxDecoration(
              // A sheet of pale ice over the page: ink stays readable in the middle.
              gradient: RadialGradient(radius: 0.9, colors: [
                const Color(0xFFEFF5F6).withValues(alpha: 0.92),
                const Color(0xFF9DBBCB).withValues(alpha: 0.93),
              ]),
            ),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.ac_unit_rounded, color: HuntColors.cyan, size: 96),
              const SizedBox(height: 10),
              Text('Frozen',
                  style: HuntFonts.display(fontSize: 56, fontWeight: FontWeight.w900, color: HuntColors.cyan, letterSpacing: 2)),
              Text('${(ms / 1000).ceil()}',
                  style: HuntFonts.body(fontSize: 48, fontWeight: FontWeight.w700, color: HuntColors.parchment)),
              const SizedBox(height: 8),
              const Text('Sabotaged in the Black Market. Your clocks keep running…',
                  textAlign: TextAlign.center, style: TextStyle(color: HuntColors.parchment, fontSize: 17, fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
      );

  Widget _bannerView(_Banner t) => Positioned(
        top: 90,
        left: 16,
        right: 16,
        child: IgnorePointer(
          child: Material(
            type: MaterialType.transparency,
            child: Center(
              child: TweenAnimationBuilder<double>(
                key: ValueKey(t),
                tween: Tween(begin: 0.6, end: 1),
                duration: const Duration(milliseconds: 380),
                curve: Curves.elasticOut,
                builder: (_, v, child) => Transform.scale(scale: v, child: child),
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 660),
                  padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
                  decoration: BoxDecoration(
                    color: HuntColors.panelHi,
                    borderRadius: BorderRadius.circular(3),
                    border: Border.all(color: t.color, width: 2),
                    boxShadow: [
                      BoxShadow(
                          color: const Color(0xFF3C230A).withValues(alpha: 0.4), blurRadius: 24, offset: const Offset(0, 8)),
                    ],
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(t.icon, color: t.color, size: 34),
                    const SizedBox(width: 14),
                    Flexible(
                      child: Text(t.text,
                          style: HuntFonts.body(color: t.color, fontWeight: FontWeight.w800, fontSize: 19)),
                    ),
                  ]),
                ),
              ),
            ),
          ),
        ),
      );
}

/// Blackout: everything dark except a torch circle around the pointer.
class TorchPainter extends CustomPainter {
  TorchPainter(this.at, this.msLeft);
  final Offset at;
  final int msLeft;

  @override
  void paint(Canvas canvas, Size size) {
    const r = 95.0;
    final edge = Paint()
      ..shader = RadialGradient(
        colors: [Colors.transparent, Colors.black.withValues(alpha: 0.6), Colors.black.withValues(alpha: 0.985)],
        stops: const [0.55, 0.8, 1],
      ).createShader(Rect.fromCircle(center: at, radius: r));
    canvas.saveLayer(Offset.zero & size, Paint());
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.black.withValues(alpha: 0.985));
    canvas.drawCircle(at, r, Paint()..blendMode = BlendMode.clear);
    canvas.drawCircle(at, r, edge);
    canvas.restore();
    final tp = TextPainter(
      text: TextSpan(
          text: 'Blackout: ${(msLeft / 1000).ceil()} s. Move your mouse or finger to look around.',
          style: HuntFonts.body(color: HuntColors.cream, fontWeight: FontWeight.w600, fontSize: 17)),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: size.width - 20);
    tp.paint(canvas, Offset((size.width - tp.width) / 2, size.height - tp.height - 20));
  }

  @override
  bool shouldRepaint(TorchPainter old) => old.at != at || old.msLeft != msLeft;
}
