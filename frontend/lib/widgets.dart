import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'api.dart';
import 'instructions_screen.dart';
import 'round_console_screen.dart';
import 'theme.dart';

// ======================================================================
//  BACKDROP
// ======================================================================

/// An old sea chart: stained paper, coastlines with contour lines, a compass
/// rose that turns slowly, and a ship sailing a dashed route to a red X.
///
/// [calm] is for round screens: the chart is much fainter, with no ship, so it
/// never competes with a puzzle, and nothing in it moves.
class HuntBackdrop extends StatefulWidget {
  const HuntBackdrop({super.key, this.grid = true, this.calm = false});

  /// Draws the chart lines (coasts, rhumb lines).
  final bool grid;
  final bool calm;

  @override
  State<HuntBackdrop> createState() => _HuntBackdropState();
}

class _HuntBackdropState extends State<HuntBackdrop> {
  /// Seconds since the ship set sail. Moves in small steps, not every frame.
  final _time = ValueNotifier<double>(0);
  final _watch = Stopwatch();
  Timer? _tick;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Off while another page covers this one.
    final run = !widget.calm && TickerMode.valuesOf(context).enabled;
    if (run == (_tick != null)) return;
    if (run) {
      _watch.start();
      _tick = Timer.periodic(const Duration(milliseconds: 50), (_) => _time.value = _watch.elapsedMilliseconds / 1000);
    } else {
      _watch.stop();
      _tick?.cancel();
      _tick = null;
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(fit: StackFit.expand, children: [
      RepaintBoundary(child: _MapPicture(chart: widget.grid, calm: widget.calm)),
      if (!widget.calm) RepaintBoundary(child: CustomPaint(painter: _VoyagePainter(_time))),
    ]);
  }
}

/// The still part of the map, drawn once into a picture. Flutter web redraws
/// everything on the page for every frame, so painting the map's hundreds of
/// strokes and shadings live made the whole site slow.
class _MapPicture extends StatefulWidget {
  const _MapPicture({required this.chart, required this.calm});
  final bool chart;
  final bool calm;

  @override
  State<_MapPicture> createState() => _MapPictureState();
}

class _MapPictureState extends State<_MapPicture> {
  ui.Image? _image;
  Size _size = Size.zero;
  Timer? _settle;

  void _draw(Size size) {
    // Sharp enough for soft paper, small enough for any phone.
    final scale = math.min(MediaQuery.devicePixelRatioOf(context), 1.5);
    final rec = ui.PictureRecorder();
    final canvas = Canvas(rec)..scale(scale);
    _PaperPainter(chart: widget.chart, calm: widget.calm).paint(canvas, size);
    final pic = rec.endRecording();
    final next = pic.toImageSync((size.width * scale).ceil(), (size.height * scale).ceil());
    pic.dispose();
    _image?.dispose();
    _image = next;
    _size = size;
  }

  @override
  void dispose() {
    _settle?.cancel();
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final size = box.biggest;
        if (size.isEmpty) return const SizedBox.shrink();
        if (_image == null) {
          _draw(size);
        } else if (size != _size) {
          // Resizing, or a phone keyboard sliding in: stretch the old picture
          // until the size settles, then redraw it once.
          _settle?.cancel();
          _settle = Timer(const Duration(milliseconds: 250), () {
            if (mounted) setState(() => _draw(size));
          });
        }
        return RawImage(image: _image, fit: BoxFit.cover, width: size.width, height: size.height);
      });
}

const _inkBrown = Color(0xFF6B4A22);

/// Paper, stains, coastlines and burnt edges, plus a still compass when [calm].
class _PaperPainter extends CustomPainter {
  const _PaperPainter({required this.chart, required this.calm});
  final bool chart;
  final bool calm;

  /// Closed wobbly outline around [c].
  Path _island(Offset c, double r, int seed) {
    final rnd = math.Random(seed);
    final amp = List.generate(5, (_) => rnd.nextDouble() * 0.14 + 0.03);
    final ph = List.generate(5, (_) => rnd.nextDouble() * 2 * math.pi);
    final path = Path();
    const steps = 120;
    for (var i = 0; i <= steps; i++) {
      final a = i / steps * 2 * math.pi;
      var k = 1.0;
      for (var h = 0; h < 5; h++) {
        k += amp[h] / (h * 0.6 + 1) * math.sin(a * (h + 2) + ph[h]);
      }
      final p = c + Offset(math.cos(a) * r * k * 1.25, math.sin(a) * r * k);
      i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    return path..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final full = Offset.zero & size;
    final w = size.width, h = size.height;
    final m = math.min(w, h);
    canvas.drawRect(full, Paint()..color = HuntColors.night);

    // Light from the top left, age stains elsewhere.
    void blot(Offset c, double r, Color col) {
      final rect = Rect.fromCircle(center: c, radius: r);
      canvas.drawRect(
          rect, Paint()..shader = RadialGradient(colors: [col, col.withValues(alpha: 0)]).createShader(rect));
    }

    blot(Offset(w * 0.2, h * 0.1), w * 0.55, Colors.white.withValues(alpha: 0.38));
    blot(Offset(w * 0.95, h * 0.95), w * 0.5, const Color(0xFF7A4E1C).withValues(alpha: 0.22));
    final rnd = math.Random(404);
    for (var i = 0; i < 9; i++) {
      blot(Offset(rnd.nextDouble() * w, rnd.nextDouble() * h), m * (0.08 + rnd.nextDouble() * 0.2),
          const Color(0xFF8A5C24).withValues(alpha: 0.07));
    }

    // Paper fibres.
    final fibre = Paint()..strokeWidth = 0.7;
    for (var i = 0; i < 420; i++) {
      final p = Offset(rnd.nextDouble() * w, rnd.nextDouble() * h);
      final a = rnd.nextDouble() * math.pi;
      fibre.color = (i.isEven ? _inkBrown : Colors.white).withValues(alpha: 0.10);
      canvas.drawLine(p, p + Offset(math.cos(a), math.sin(a)) * (4 + rnd.nextDouble() * 9), fibre);
    }

    if (chart) {
      final dim = calm ? 0.35 : 1.0;
      final line = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1;

      // Rhumb lines fanning out from the compass rose.
      final rose = _roseCentre(size);
      line.color = _inkBrown.withValues(alpha: 0.10 * dim);
      for (var i = 0; i < 32; i++) {
        final a = i * math.pi / 16;
        canvas.drawLine(rose, rose + Offset(math.cos(a), math.sin(a)) * (w + h), line);
      }

      for (final (x, y, r, seed) in const [
        (0.02, 0.92, 0.30, 11),
        (0.46, 0.06, 0.13, 23),
        (0.98, 0.78, 0.24, 37),
        (0.55, 0.97, 0.12, 51),
      ]) {
        final c = Offset(w * x, h * y);
        // Shoals outside the coast, relief inside it.
        for (var k = 3; k >= 1; k--) {
          line.color = _inkBrown.withValues(alpha: 0.10 * dim);
          canvas.drawPath(_island(c, m * r * (1 + k * 0.07), seed), line);
        }
        final coast = _island(c, m * r, seed);
        canvas.drawPath(coast, Paint()..color = const Color(0xFFB98F4E).withValues(alpha: 0.20 * dim));
        line
          ..strokeWidth = 1.6
          ..color = _inkBrown.withValues(alpha: 0.42 * dim);
        canvas.drawPath(coast, line);
        line.strokeWidth = 1;
        for (var k = 1; k <= 3; k++) {
          line.color = _inkBrown.withValues(alpha: 0.16 * dim);
          canvas.drawPath(_island(c, m * r * (1 - k * 0.2), seed), line);
        }
      }
    }

    if (calm) _VoyagePainter.drawRose(canvas, _roseCentre(size), m * 0.26, 0.35, 0.12);

    // Darkened, handled edges.
    canvas.drawRect(
      full,
      Paint()
        ..shader = RadialGradient(
          radius: 0.95,
          colors: [
            const Color(0xFF5A3714).withValues(alpha: 0),
            const Color(0xFF5A3714).withValues(alpha: calm ? 0.24 : 0.36),
          ],
          stops: const [0.62, 1],
        ).createShader(full),
    );
  }

  @override
  bool shouldRepaint(covariant _PaperPainter old) => old.chart != chart || old.calm != calm;
}

Offset _roseCentre(Size s) => Offset(s.width * (s.width < 700 ? 0.92 : 0.56), s.height * 0.42);

/// The moving layer: compass rose, dashed route, ship.
class _VoyagePainter extends CustomPainter {
  _VoyagePainter(this.time) : super(repaint: time);
  final ValueNotifier<double> time;

  Size? _size;
  late Path _route;
  final _dashes = Path();
  double _len = 0;

  void _layout(Size s) {
    if (_size == s) return;
    _size = s;
    final w = s.width, h = s.height;
    _route = Path()
      ..moveTo(w * 0.47, h + 30)
      ..cubicTo(w * 0.64, h * 0.76, w * 0.46, h * 0.34, w * 0.61, h * 0.13)
      ..cubicTo(w * 0.72, h * -0.01, w * 1.0, h * 0.06, w * 0.98, h * 0.48)
      ..cubicTo(w * 0.97, h * 0.78, w * 0.90, h * 0.90, w * 0.80, h * 0.88);
    _dashes.reset();
    final m = _route.computeMetrics().first;
    _len = m.length;
    for (var d = 0.0; d < _len; d += 17) {
      _dashes.addPath(m.extractPath(d, d + 9), Offset.zero);
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final v = (time.value / 90) % 1.0;
    final m = math.min(size.width, size.height);
    drawRose(canvas, _roseCentre(size), m * 0.32, v * 2 * math.pi, 0.34);

    _layout(size);
    canvas.drawPath(
        _dashes,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 2
          ..color = _inkBrown.withValues(alpha: 0.38));

    // X marks the spot.
    final x = Offset(size.width * 0.80, size.height * 0.88);
    final cross = Paint()
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round
      ..color = HuntColors.seal.withValues(alpha: 0.75);
    canvas.drawLine(x + const Offset(-13, -12), x + const Offset(13, 13), cross);
    canvas.drawLine(x + const Offset(13, -13), x + const Offset(-12, 12), cross);

    // The ship sails the route twice per loop, bobbing on the swell.
    final t = (v * 2) % 1.0;
    final tan = _route.computeMetrics().first.getTangentForOffset(_len * t);
    if (tan == null) return;
    final fade = (math.min(t, 1 - t) * 14).clamp(0.0, 1.0);
    final dir = tan.vector.dx < 0 ? -1.0 : 1.0;
    canvas
      ..save()
      ..translate(tan.position.dx, tan.position.dy + 3 * math.sin(v * 2 * math.pi * 36))
      ..rotate(0.07 * math.sin(v * 2 * math.pi * 27))
      ..scale(1.35 * dir, 1.35);
    _drawShip(canvas, 0.85 * fade);
    canvas.restore();
  }

  void _drawShip(Canvas canvas, double a) {
    final hull = Paint()..color = const Color(0xFF4A3015).withValues(alpha: a);
    final sail = Paint()..color = HuntColors.panelHi.withValues(alpha: a);
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = const Color(0xFF4A3015).withValues(alpha: a);
    canvas.drawPath(
        Path()
          ..moveTo(-22, 0)
          ..lineTo(24, -2)
          ..quadraticBezierTo(18, 12, 10, 12)
          ..lineTo(-14, 12)
          ..quadraticBezierTo(-20, 8, -22, 0)
          ..close(),
        hull);
    canvas.drawLine(const Offset(-8, 0), const Offset(-8, -34), edge);
    canvas.drawLine(const Offset(8, 0), const Offset(8, -28), edge);
    for (final (mx, top, sz) in [(-8.0, -32.0, 13.0), (8.0, -26.0, 10.0)]) {
      final s = Path()
        ..moveTo(mx - sz * 0.6, top)
        ..lineTo(mx + sz * 0.6, top)
        ..quadraticBezierTo(mx + sz * 1.5, top + sz, mx + sz * 0.7, top + sz * 2)
        ..lineTo(mx - sz * 0.7, top + sz * 2)
        ..quadraticBezierTo(mx + sz * 0.1, top + sz, mx - sz * 0.6, top)
        ..close();
      canvas
        ..drawPath(s, sail)
        ..drawPath(s, edge);
    }
    canvas.drawPath(
        Path()
          ..moveTo(-8, -40)
          ..lineTo(4, -37)
          ..lineTo(-8, -34)
          ..close(),
        Paint()..color = HuntColors.seal.withValues(alpha: a));
  }

  /// Sixteen-point compass rose in brown ink, north in wax red.
  static void drawRose(Canvas canvas, Offset c, double r, double angle, double alpha) {
    canvas
      ..save()
      ..translate(c.dx, c.dy)
      ..rotate(angle);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = _inkBrown.withValues(alpha: alpha);
    canvas
      ..drawCircle(Offset.zero, r, line)
      ..drawCircle(Offset.zero, r * 0.93, line)
      ..drawCircle(Offset.zero, r * 0.56, line);
    for (var i = 0; i < 72; i++) {
      final a = i * math.pi / 36;
      final d = Offset(math.cos(a), math.sin(a));
      canvas.drawLine(d * r * 0.93, d * r * (i % 6 == 0 ? 0.86 : 0.90), line);
    }
    void point(double a, double len, double width, Color col) {
      final tip = Offset(math.sin(a), -math.cos(a)) * len;
      for (final side in const [-1.0, 1.0]) {
        final b = a + side * math.pi / 4;
        final base = Offset(math.sin(b), -math.cos(b)) * width;
        final half = Path()
          ..moveTo(0, 0)
          ..lineTo(tip.dx, tip.dy)
          ..lineTo(base.dx, base.dy)
          ..close();
        canvas.drawPath(half, Paint()..color = col.withValues(alpha: side < 0 ? alpha * 0.9 : alpha * 0.25));
        canvas.drawPath(half, line);
      }
    }

    for (var i = 0; i < 4; i++) {
      point(math.pi / 4 + i * math.pi / 2, r * 0.62, r * 0.13, _inkBrown);
    }
    for (var i = 0; i < 4; i++) {
      point(i * math.pi / 2, r * 0.88, r * 0.17, i == 0 ? HuntColors.seal : _inkBrown);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _VoyagePainter old) => old.time != time;
}

/// The compass rose on its own ([t] runs 0..1 and loops).
class CompassPainter extends CustomPainter {
  CompassPainter(this.t);
  final double t;

  @override
  void paint(Canvas canvas, Size size) =>
      _VoyagePainter.drawRose(canvas, size.center(Offset.zero), size.shortestSide * 0.46, t * 2 * math.pi, 0.7);

  @override
  bool shouldRepaint(covariant CompassPainter old) => old.t != t;
}

// ======================================================================
//  BUTTONS
// ======================================================================

/// Primary action: a strip of red sealing wax with an inset cream rule.
class GoldButton extends StatefulWidget {
  const GoldButton({
    super.key,
    required this.label,
    required this.onTap,
    this.loading = false,
    this.icon = Icons.arrow_forward_rounded,
    this.height = 54,
  });
  final String label;
  final bool loading;
  final VoidCallback? onTap;
  final IconData icon;
  final double height;

  @override
  State<GoldButton> createState() => _GoldButtonState();
}

class _GoldButtonState extends State<GoldButton> {
  bool _hover = false;
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final disabled = widget.onTap == null && !widget.loading;
    final hover = _hover && !disabled;
    final ink = disabled ? HuntColors.muted : HuntColors.cream;
    return Semantics(
      button: true,
      enabled: !disabled,
      child: MouseRegion(
        cursor: disabled ? SystemMouseCursors.forbidden : SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTapDown: disabled ? null : (_) => setState(() => _down = true),
          onTapCancel: () => setState(() => _down = false),
          onTapUp: (_) => setState(() => _down = false),
          onTap: widget.onTap,
          child: AnimatedScale(
            scale: _down ? 0.97 : 1,
            duration: const Duration(milliseconds: 90),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              height: widget.height,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(3),
                color: disabled ? HuntColors.deep : (hover ? HuntColors.sealHi : HuntColors.seal),
                border: disabled ? Border.all(color: HuntColors.line) : null,
                boxShadow: disabled
                    ? const []
                    : [
                        BoxShadow(
                            color: HuntColors.sealDark.withValues(alpha: hover ? 0.45 : 0.28),
                            blurRadius: hover ? 16 : 9,
                            offset: const Offset(0, 4)),
                      ],
              ),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(2),
                  border: Border.all(color: ink.withValues(alpha: disabled ? 0.0 : 0.38)),
                ),
                child: Center(
                  child: widget.loading
                      ? const SizedBox(
                          width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.4, color: HuntColors.cream))
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                widget.label.toUpperCase(),
                                overflow: TextOverflow.ellipsis,
                                maxLines: 1,
                                style: HuntFonts.display(
                                    fontSize: widget.height < 44 ? 14 : 16, fontWeight: FontWeight.w700, letterSpacing: 1, color: ink),
                              ),
                            ),
                            const SizedBox(width: 8),
                            AnimatedSlide(
                              duration: const Duration(milliseconds: 180),
                              offset: Offset(hover ? 0.2 : 0, 0),
                              child: Icon(widget.icon, color: ink, size: 18),
                            ),
                          ],
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Secondary action: ink outline on paper that fills faintly on hover.
class GhostButton extends StatefulWidget {
  const GhostButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.color = HuntColors.gold,
    this.height = 48,
  });
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final Color color;
  final double height;

  @override
  State<GhostButton> createState() => _GhostButtonState();
}

class _GhostButtonState extends State<GhostButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final off = widget.onTap == null;
    final c = off ? HuntColors.muted : widget.color;
    return Semantics(
      button: true,
      enabled: !off,
      child: MouseRegion(
        cursor: off ? SystemMouseCursors.basic : SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            height: widget.height,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(3),
              color: Color.lerp(HuntColors.panel, c, _hover && !off ? 0.16 : 0.0),
              border: Border.all(color: c.withValues(alpha: _hover && !off ? 1 : 0.6), width: 1.2),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(widget.icon, size: 16, color: c),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(widget.label.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: HuntFonts.display(color: c, fontWeight: FontWeight.w700, letterSpacing: 0.8, fontSize: 13.5)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ======================================================================
//  SURFACES
// ======================================================================

/// A sheet of lighter paper laid on the map: double ink rule, small corner
/// flourishes, soft shadow and an optional heading.
class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(28),
    this.radius = 3,
    this.accent = HuntColors.muted,
    this.title,
  });
  final Widget child;
  final EdgeInsets padding;
  final double radius;
  final Color accent;

  /// Shown centred in a strip along the top.
  final String? title;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      foregroundPainter: _FramePainter(accent),
      child: Container(
        decoration: BoxDecoration(
          color: HuntColors.panel,
          boxShadow: [
            BoxShadow(color: const Color(0xFF3C230A).withValues(alpha: 0.30), blurRadius: 30, offset: const Offset(0, 12)),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title != null) PanelTitleBar(title: title!, accent: accent),
            Padding(padding: padding, child: child),
          ],
        ),
      ),
    );
  }
}

/// Heading strip for a panel or a list.
class PanelTitleBar extends StatelessWidget {
  const PanelTitleBar({super.key, required this.title, this.accent = HuntColors.muted, this.trailing});
  final String title;
  final Color accent;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 42),
      padding: const EdgeInsets.fromLTRB(20, 9, 20, 7),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.10),
        border: Border(bottom: BorderSide(color: accent.withValues(alpha: 0.5))),
      ),
      child: Row(children: [
        Expanded(
          child: Text(title,
              overflow: TextOverflow.ellipsis,
              style: HuntFonts.display(fontSize: 16, fontWeight: FontWeight.w700, color: HuntColors.parchment, letterSpacing: 0.8)),
        ),
        if (trailing != null) trailing!,
      ]),
    );
  }
}

/// Outer rule, thin inner rule and a notch at each corner.
class _FramePainter extends CustomPainter {
  _FramePainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final full = Offset.zero & size;
    final p = Paint()
      ..color = color.withValues(alpha: 0.85)
      ..strokeWidth = 1.4
      ..style = PaintingStyle.stroke;
    canvas.drawRect(full.deflate(0.7), p);
    p
      ..strokeWidth = 0.8
      ..color = color.withValues(alpha: 0.35);
    canvas.drawRect(full.deflate(5), p);
    final dot = Paint()..color = color;
    for (final c in [full.topLeft, full.topRight, full.bottomLeft, full.bottomRight]) {
      canvas
        ..save()
        ..translate(c.dx + (c.dx == 0 ? 5 : -5), c.dy + (c.dy == 0 ? 5 : -5))
        ..rotate(math.pi / 4)
        ..drawRect(Rect.fromCenter(center: Offset.zero, width: 7, height: 7), dot)
        ..restore();
    }
  }

  @override
  bool shouldRepaint(covariant _FramePainter old) => old.color != color;
}

/// Small ink-stamped tag: icon + bold text in an accent colour.
class HuntPill extends StatelessWidget {
  const HuntPill({super.key, required IconData this.icon, required this.text, required this.color, this.border})
      : silver = false;

  /// Gold coins won: what every team is ranked by.
  const HuntPill.gold(int amount, {super.key})
      : icon = null,
        silver = false,
        text = '$amount gold',
        color = HuntColors.gold,
        border = null;

  /// Black Market silver: only spent in the Round 7 shop.
  const HuntPill.silver(int amount, {super.key})
      : icon = null,
        silver = true,
        text = '$amount silver',
        color = HuntColors.muted,
        border = null;

  /// Null draws a coin instead.
  final IconData? icon;
  final bool silver;
  final String text;
  final Color color;
  final Color? border;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: HuntStyle.pill(border ?? color),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon == null) GoldCoin(size: 20, silver: silver) else Icon(icon, size: 15, color: color),
        const SizedBox(width: 7),
        Text(text, style: HuntFonts.body(color: color, fontWeight: FontWeight.w700, fontSize: 14)),
      ]),
    );
  }
}

/// A struck coin with an X on its face, as on the map. Gold is what teams win;
/// [silver] is the Black Market's spending money.
class GoldCoin extends StatelessWidget {
  const GoldCoin({super.key, this.size = 18, this.silver = false});
  final double size;
  final bool silver;

  @override
  Widget build(BuildContext context) =>
      ExcludeSemantics(child: CustomPaint(size: Size.square(size), painter: _CoinPainter(silver)));
}

/// The coin lies tilted towards the viewer, lit from the top left: a thick
/// ridged edge, a raised rim, a sunken face and an X standing up from it.
class _CoinPainter extends CustomPainter {
  const _CoinPainter(this.silver);
  final bool silver;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final (shine, light, mid, dark, ink) = silver
        ? (const Color(0xFFFFFFFF), const Color(0xFFE9EBEE), const Color(0xFFB4B8BE), const Color(0xFF70757D), const Color(0xFF3B3F46))
        : (const Color(0xFFFFF9D2), const Color(0xFFFFD95A), const Color(0xFFEBA91C), const Color(0xFFAB6606), const Color(0xFF633603));
    canvas.save();
    canvas.translate((size.width - s) / 2, (size.height - s) / 2);

    // The edge: the coin's outline carried straight down by its thickness.
    final thick = s * 0.15;
    final top = Rect.fromLTWH(s * 0.03, s * 0.02, s * 0.94, s * 0.80);
    final low = top.shift(Offset(0, thick));
    final edge = Path()
      ..moveTo(top.left, top.center.dy)
      ..lineTo(low.left, low.center.dy)
      ..arcTo(low, math.pi, -math.pi, false)
      ..lineTo(top.right, top.center.dy)
      ..close();
    canvas.drawPath(
        edge,
        Paint()
          ..shader = LinearGradient(colors: [dark, mid, light, mid, dark, ink], stops: const [0, 0.14, 0.3, 0.52, 0.8, 1])
              .createShader(low));
    // Ridges, only where there are enough pixels to show them.
    if (s >= 24) {
      final ridge = Paint()
        ..strokeWidth = s * 0.018
        ..color = ink.withValues(alpha: 0.55);
      for (var a = 0.12; a < math.pi - 0.05; a += 0.17) {
        final at = top.center + Offset(math.cos(a) * top.width / 2, math.sin(a) * top.height / 2);
        canvas.drawLine(at, at + Offset(0, thick), ridge);
      }
    }
    final outline = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = s * 0.03
      ..strokeJoin = StrokeJoin.round
      ..color = ink;
    canvas.drawPath(edge, outline);

    // From here on a flat circle of radius 1, squashed into the tilted top.
    canvas.translate(top.center.dx, top.center.dy);
    canvas.scale(top.width / 2, top.height / 2);
    const unit = Rect.fromLTRB(-1, -1, 1, 1);
    Paint fill(List<Color> colors, [List<double>? stops]) => Paint()
      ..shader = LinearGradient(begin: const Alignment(-0.7, -0.8), end: const Alignment(0.7, 0.8), colors: colors, stops: stops)
          .createShader(unit);
    canvas.drawCircle(Offset.zero, 1, fill([shine, light, mid, dark], const [0, 0.28, 0.62, 1]));
    // The step down inside the rim faces the other way, so its light is reversed.
    canvas.drawCircle(Offset.zero, 0.79, fill([ink, dark, light, shine], const [0, 0.35, 0.8, 1]));
    canvas.drawCircle(Offset.zero, 0.71, fill([mid, light, mid], const [0, 0.42, 1]));

    // A band of shine across the sunken face.
    canvas.save();
    canvas.clipPath(Path()..addOval(Rect.fromCircle(center: Offset.zero, radius: 0.71)));
    canvas.rotate(math.pi / 5);
    canvas.drawRect(const Rect.fromLTRB(-0.52, -1, -0.16, 1), Paint()..color = shine.withValues(alpha: 0.5));
    canvas.drawRect(const Rect.fromLTRB(-0.06, -1, 0.03, 1), Paint()..color = shine.withValues(alpha: 0.38));
    canvas.restore();

    // The raised X: shadow, lit side, then its top.
    void cross(Offset by, double w, Color c) {
      final p = Paint()
        ..strokeWidth = w
        ..strokeCap = StrokeCap.round
        ..color = c;
      const x = 0.31;
      canvas.drawLine(by + const Offset(-x, -x), by + const Offset(x, x), p);
      canvas.drawLine(by + const Offset(x, -x), by + const Offset(-x, x), p);
    }

    cross(const Offset(0.07, 0.10), 0.25, ink.withValues(alpha: 0.75));
    cross(const Offset(-0.045, -0.055), 0.23, shine);
    cross(Offset.zero, 0.21, Color.lerp(dark, ink, 0.25)!);

    canvas.drawCircle(
        Offset.zero,
        1,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.045
          ..color = ink.withValues(alpha: 0.8));
    // Glint on the rim.
    canvas.drawArc(
        Rect.fromCircle(center: Offset.zero, radius: 0.89),
        math.pi * 1.08,
        math.pi * 0.42,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 0.08
          ..color = shine);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _CoinPainter o) => o.silver != silver;
}

/// Top bar for a round: back key, a wax seal with the round's numeral, the
/// title, then any live stat tags. The team's live HUD sits under it.
class RoundTopBar extends StatelessWidget {
  const RoundTopBar({
    super.key,
    required this.round,
    required this.title,
    required this.icon,
    this.trailing = const [],
  });
  final int round;
  final String title;
  final IconData icon;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _bar(context),
        // On phones the stat tags get their own line so the title is never cut.
        if (trailing.isNotEmpty && MediaQuery.sizeOf(context).width < 560)
          Container(
            color: HuntColors.panel,
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
            child: Wrap(runSpacing: 6, children: trailing),
          ),
        RoundHud(round: round),
      ],
    );
  }

  Widget _bar(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 560;
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 7, 12, 7),
      decoration: const BoxDecoration(
        color: HuntColors.panel,
        border: Border(bottom: BorderSide(color: HuntColors.muted, width: 1.4)),
      ),
      child: Row(
        children: [
          const HuntBackButton(),
          const SizedBox(width: 10),
          RoundBadge(number: round, icon: icon, size: narrow ? 38 : 46),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!narrow)
                  Text('Trial ${roman(round)}',
                      style: HuntFonts.body(fontSize: 13, fontStyle: FontStyle.italic, color: HuntColors.muted, height: 1.1)),
                Text(title,
                    overflow: TextOverflow.ellipsis,
                    style: HuntFonts.display(
                        fontSize: narrow ? 16 : 21, fontWeight: FontWeight.w700, color: HuntColors.parchment, height: 1.2)),
              ],
            ),
          ),
          if (!narrow) ...trailing,
        ],
      ),
    );
  }
}

// ======================================================================
//  LIVE ROUND HUD
// ======================================================================

/// Block progress bar: one square cell per step, cleared ones solid, the
/// current one blinking. Falls back to a single bar when there are many steps.
class StepMeter extends StatefulWidget {
  const StepMeter({
    super.key,
    required this.done,
    required this.total,
    this.height = 10,
    this.color = HuntColors.gold,
  });
  final int done;
  final int total;
  final double height;
  final Color color;

  @override
  State<StepMeter> createState() => _StepMeterState();
}

class _StepMeterState extends State<StepMeter> {
  /// Repaints only when the blink flips, about twice a second.
  final _on = ValueNotifier<bool>(true);
  late final Timer _blink;

  @override
  void initState() {
    super.initState();
    _blink = Timer.periodic(const Duration(milliseconds: 600), (_) {
      if (widget.done < widget.total && TickerMode.valuesOf(context).enabled) _on.value = !_on.value;
    });
  }

  @override
  void dispose() {
    _blink.cancel();
    _on.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: widget.height,
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: widget.done.toDouble()),
        duration: const Duration(milliseconds: 600),
        curve: Curves.easeOutCubic,
        builder: (_, done, _) => CustomPaint(
          size: Size.infinite,
          painter: _StepMeterPainter(done: done, total: widget.total, color: widget.color, blink: _on),
        ),
      ),
    );
  }
}

class _StepMeterPainter extends CustomPainter {
  _StepMeterPainter({required this.done, required this.total, required this.color, required this.blink}) : super(repaint: blink);
  final double done;
  final int total;
  final Color color;
  final ValueNotifier<bool> blink;

  @override
  void paint(Canvas canvas, Size size) {
    final h = size.height;
    final n = total <= 0 ? 1 : total;
    final segmented = n <= 24;
    final gap = segmented ? 3.0 : 0.0;
    final w = (size.width - gap * (n - 1)) / n;
    final on = blink.value;
    final empty = Paint()..color = color.withValues(alpha: 0.10);
    final fill = Paint()..color = color;

    if (!segmented) {
      canvas.drawRect(Offset.zero & size, empty);
      final fw = size.width * (done / n).clamp(0.0, 1.0);
      canvas.drawRect(Rect.fromLTWH(0, 0, fw, h), fill);
      if (on && fw < size.width) canvas.drawRect(Rect.fromLTWH(fw, 0, 4, h), fill);
      return;
    }
    for (var i = 0; i < n; i++) {
      final rect = Rect.fromLTWH(i * (w + gap), 0, w, h);
      final part = (done - i).clamp(0.0, 1.0);
      canvas.drawRect(rect, empty);
      if (part > 0) canvas.drawRect(Rect.fromLTWH(rect.left, 0, w * part, h), fill);
      if (part < 1 && total > 0 && i == done.floor() && on) {
        canvas.drawRect(rect, Paint()..color = color.withValues(alpha: 0.45));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _StepMeterPainter o) => o.done != done || o.total != total || o.color != color;
}

/// A game clock that ticks once a second while it runs.
class GameClockText extends StatefulWidget {
  const GameClockText(this.clock, {super.key, required this.style, this.prefix = ''});
  final GameClock clock;
  final TextStyle style;
  final String prefix;

  @override
  State<GameClockText> createState() => _GameClockTextState();
}

class _GameClockTextState extends State<GameClockText> {
  late final Timer _t;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 1), (_) {
      if (widget.clock.running) setState(() {});
    });
  }

  @override
  void dispose() {
    _t.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text(
        widget.clock.started ? '${widget.prefix}${clockLabel(widget.clock.now)}' : '${widget.prefix}–',
        maxLines: 1,
        softWrap: false,
        style: widget.style.copyWith(fontFeatures: const [FontFeature.liningFigures(), FontFeature.tabularFigures()]),
      );
}

/// Live strip under a round's top bar, like the TV board but just for this
/// team: rank, total score, the gap to the team ahead, and how far through
/// this round they are. Refreshes itself every few seconds.
class RoundHud extends StatefulWidget {
  const RoundHud({super.key, required this.round});
  final int round;

  @override
  State<RoundHud> createState() => _RoundHudState();
}

class _RoundHudState extends State<RoundHud> with TickerProviderStateMixin {
  final _api = HuntApi();
  Timer? _poll;
  Dashboard? _dash;
  late final AnimationController _flash;
  int _gain = 0;
  int _rankUp = 0;

  @override
  void initState() {
    super.initState();
    // Created here, not lazily: dispose() must never be the first to touch it.
    _flash = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));
    _load();
    _poll = Timer.periodic(const Duration(seconds: 4), (_) => _load());
  }

  @override
  void dispose() {
    _poll?.cancel();
    _flash.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final d = await _api.dashboard();
      if (!mounted) return;
      final before = _mine(_dash), after = _mine(d);
      setState(() {
        if (before != null && after != null) {
          _gain = after.$1.totalScore - before.$1.totalScore;
          _rankUp = after.$1.finished || d.result.decided ? 0 : before.$2 - after.$2;
          if (_gain > 0 || _rankUp > 0) _flash.forward(from: 0);
        }
        _dash = d;
      });
    } catch (_) {
      // Keep the last good numbers; the round itself still works offline of this.
    }
  }

  /// This team and its position, as on the TV board (ties share a position).
  (TeamStanding, int)? _mine(Dashboard? d) {
    final me = HuntApi.me?.code;
    if (d == null || me == null) return null;
    return d.standings(me: me).where((x) => x.$1.code == me).firstOrNull;
  }

  @override
  Widget build(BuildContext context) {
    final d = _dash;
    final mine = _mine(d);
    if (d == null || mine == null) return const SizedBox.shrink();
    final (me, pos) = mine;
    final list = d.standings(me: me.code);
    final chase = list.where((x) => x.$2 < pos).lastOrNull?.$1;
    final chaser = list.where((x) => x.$2 > pos).firstOrNull?.$1;
    final here = me.rounds.firstWhere((p) => p.round == widget.round, orElse: () => RoundProgress(widget.round, 'pending', 0));
    final narrow = MediaQuery.sizeOf(context).width < 640;
    final lead = me.totalScore > 0 && pos == 1;
    // Once the team is done, its rank and the race would give the winner away.
    final racing = !me.finished && !d.result.decided;

    final String gapText;
    if (me.totalScore == 0) {
      gapText = 'win gold to get on the board';
    } else if (chase == null) {
      final by = chaser == null ? 0 : me.totalScore - chaser.totalScore;
      gapText = by > 0 ? 'leading by $by gold' : 'you lead';
    } else if (chase.finished && !me.finished) {
      gapText = 'finish every round to catch ${chase.teamName}'; // gold alone can't
    } else if (chase.totalScore == me.totalScore) {
      gapText = 'level on gold with ${chase.teamName}';
    } else {
      gapText = '${chase.totalScore - me.totalScore} gold behind ${chase.teamName}';
    }

    final num = HuntFonts.body(fontSize: narrow ? 18 : 22, fontWeight: FontWeight.w800, color: HuntColors.parchment);

    final rank = _HudBlock(
      label: 'RANK',
      child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text('#$pos', style: num.copyWith(color: lead ? HuntColors.gold : HuntColors.parchment)),
            Text('/${list.length}', style: HuntFonts.body(fontSize: 12, color: HuntColors.muted)),
            if (_rankUp > 0) ...[const SizedBox(width: 4), const Icon(Icons.north_rounded, color: HuntColors.gold, size: 16)],
          ]),
    );
    final total = _HudBlock(
      label: 'GOLD',
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: me.totalScore.toDouble()),
        duration: const Duration(milliseconds: 1000),
        curve: Curves.easeOutCubic,
        builder: (_, v, _) => Row(mainAxisSize: MainAxisSize.min, children: [
          GoldCoin(size: narrow ? 20 : 25),
          const SizedBox(width: 6),
          Text('${v.round()}', style: num.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
        ]),
      ),
    );
    final time = _HudBlock(label: 'GAME TIME', child: GameClockText(me.clock, style: num));
    final roundDone = here.status == 'completed';
    // Once this round is done the next one is waiting on the team's page.
    final next = !roundDone || HuntApi.isAdmin
        ? null
        : me.rounds.where((p) => p.access == 'open' || p.access == 'playing').firstOrNull;
    final onward = next == null
        ? null
        : GoldButton(label: 'Next trial', height: 38, onTap: () => Navigator.of(context).maybePop());
    final progress = _HudBlock(
      label: roundDone ? 'THIS ROUND, CLEARED' : 'THIS ROUND',
      expand: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(children: [
            Text(
                roundDone
                    ? '${here.unit} ${here.total}/${here.total}'
                    : here.status == 'pending'
                        ? 'Not started'
                        : here.stepLabel,
                style: HuntFonts.body(
                    fontSize: narrow ? 12.5 : 14,
                    fontWeight: FontWeight.w800,
                    color: roundDone ? HuntColors.gold : HuntColors.parchment)),
            const Spacer(),
            Text('${here.score} gold',
                style: HuntFonts.body(fontSize: narrow ? 12 : 13.5, fontWeight: FontWeight.w700, color: HuntColors.gold)
                    .copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
          ]),
          const SizedBox(height: 5),
          StepMeter(done: roundDone ? here.total : here.done, total: here.total, height: narrow ? 6 : 8),
        ],
      ),
    );
    final gap = Text(gapText,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: HuntFonts.body(fontSize: 12, fontWeight: FontWeight.w600, color: lead ? HuntColors.gold : HuntColors.muted));

    final body = narrow
        ? Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              if (racing) ...[rank, const SizedBox(width: 16)],
              total,
              const SizedBox(width: 16),
              time,
              if (racing) ...[const SizedBox(width: 12), Expanded(child: gap)],
            ]),
            const SizedBox(height: 8),
            Row(children: [progress]),
            if (onward != null) ...[const SizedBox(height: 8), onward],
          ])
        : Row(children: [
            if (racing) ...[rank, _divider()],
            total,
            _divider(),
            time,
            _divider(),
            progress,
            if (onward != null) ...[_divider(), SizedBox(width: 160, child: onward)]
            else if (racing) ...[_divider(), SizedBox(width: 200, child: _HudBlock(label: 'RACE', child: gap))],
          ]);

    return AnimatedBuilder(
      animation: _flash,
      builder: (_, child) {
        final f = _flash.isAnimating ? math.sin(_flash.value * math.pi) : 0.0;
        return Stack(clipBehavior: Clip.none, children: [
          Container(
            padding: EdgeInsets.symmetric(horizontal: narrow ? 12 : 18, vertical: narrow ? 7 : 8),
            decoration: BoxDecoration(
              color: Color.lerp(HuntColors.deep, HuntColors.gold, 0.18 * f),
              border: Border(bottom: BorderSide(color: Color.lerp(HuntColors.line, HuntColors.gold, f)!)),
            ),
            child: child,
          ),
          if (f > 0 && _gain > 0)
            Positioned(
              right: 18,
              top: 4 - 10 * _flash.value,
              child: Opacity(
                opacity: f,
                child: Text('+$_gain', style: HuntFonts.body(fontSize: 20, fontWeight: FontWeight.w800, color: HuntColors.gold)),
              ),
            ),
        ]);
      },
      child: body,
    );
  }

  Widget _divider() =>
      Container(width: 1, height: 34, margin: const EdgeInsets.symmetric(horizontal: 18), color: HuntColors.line);
}

class _HudBlock extends StatelessWidget {
  const _HudBlock({required this.label, required this.child, this.expand = false});
  final String label;
  final Widget child;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final col = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: HuntFonts.body(fontSize: 11, letterSpacing: 0.8, fontWeight: FontWeight.w700, color: HuntColors.muted)),
        const SizedBox(height: 2),
        child,
      ],
    );
    return expand ? Expanded(child: col) : col;
  }
}

/// Back key.
class HuntBackButton extends StatelessWidget {
  const HuntBackButton({super.key});

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: 'Back',
      onPressed: () => Navigator.of(context).maybePop(),
      style: IconButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
        backgroundColor: HuntColors.panelHi,
        side: const BorderSide(color: HuntColors.line),
      ),
      icon: const Icon(Icons.arrow_back_rounded, color: HuntColors.parchment, size: 18),
    );
  }
}

/// A blob of sealing wax pressed with the round's icon. [lit] false leaves an
/// empty ink outline.
class RoundBadge extends StatelessWidget {
  const RoundBadge({super.key, required this.number, required this.icon, this.size = 56, this.lit = true});
  final int number;
  final IconData icon;
  final double size;
  final bool lit;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _SealPainter(lit, number),
        child: Center(child: Icon(icon, size: size * 0.38, color: lit ? HuntColors.cream : HuntColors.muted)),
      ),
    );
  }
}

class _SealPainter extends CustomPainter {
  _SealPainter(this.lit, this.seed);
  final bool lit;
  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width * 0.45;
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    if (!lit) {
      ring.color = HuntColors.muted.withValues(alpha: 0.7);
      canvas.drawCircle(c, r, Paint()..color = HuntColors.deep);
      canvas.drawCircle(c, r, ring);
      canvas.drawCircle(c, r * 0.8, ring..color = HuntColors.muted.withValues(alpha: 0.35));
      return;
    }
    // Uneven edge where the wax spread; each round's seal is a little different.
    final blob = Path();
    for (var i = 0; i <= 60; i++) {
      final a = i / 60 * 2 * math.pi;
      final k = 1 + 0.045 * math.sin(a * 5 + seed) + 0.03 * math.sin(a * 9 + seed * 2.3);
      final p = c + Offset(math.cos(a), math.sin(a)) * r * k;
      i == 0 ? blob.moveTo(p.dx, p.dy) : blob.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(blob.shift(Offset(0, size.width * 0.03)), Paint()..color = HuntColors.sealDark.withValues(alpha: 0.5));
    canvas.drawPath(
        blob,
        Paint()
          ..shader = const RadialGradient(
            center: Alignment(-0.35, -0.45),
            colors: [Color(0xFFB9492F), HuntColors.seal, HuntColors.sealDark],
            stops: [0, 0.6, 1],
          ).createShader(Offset.zero & size));
    canvas.drawCircle(c, r * 0.76, ring..color = HuntColors.cream.withValues(alpha: 0.4));
  }

  @override
  bool shouldRepaint(covariant _SealPainter old) => old.lit != lit || old.seed != seed;
}

// ======================================================================
//  TYPE
// ======================================================================

/// Display text in wax-red ink. A glint passes over it once, then it is plain
/// text, so a resting page has nothing left to animate.
class ShimmerText extends StatefulWidget {
  const ShimmerText(this.text, {super.key, required this.style, this.textAlign, this.color});
  final String text;
  final TextStyle style;
  final TextAlign? textAlign;
  final Color? color;

  @override
  State<ShimmerText> createState() => _ShimmerTextState();
}

class _ShimmerTextState extends State<ShimmerText> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2600))..forward();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final col = widget.color ?? HuntColors.seal;
    final hi = Color.lerp(col, const Color(0xFFE08A4A), 0.7)!;
    return AnimatedBuilder(
      animation: _c,
      builder: (_, child) {
        if (_c.isCompleted) {
          return Text(widget.text, textAlign: widget.textAlign, style: widget.style.copyWith(color: col));
        }
        final x = -1.6 + _c.value * 3.2;
        return ShaderMask(
          blendMode: BlendMode.srcIn,
          shaderCallback: (r) => LinearGradient(
            begin: Alignment(x - 0.5, -0.4),
            end: Alignment(x + 0.5, 0.4),
            colors: [col, hi, col],
          ).createShader(r),
          child: child,
        );
      },
      child: Text(widget.text, textAlign: widget.textAlign, style: widget.style.copyWith(color: Colors.white)),
    );
  }
}

/// The app's name, "4̶0̶4̶ : TREASURE NOT FOUND".
const kAppName = '4̶0̶4̶ : TREASURE NOT FOUND';

/// The struck-through "404" on its own (wax red, struck through in ink).
class Struck404 extends StatelessWidget {
  const Struck404({super.key, required this.style, this.barColor = HuntColors.parchment});
  final TextStyle style;
  final Color barColor;

  @override
  Widget build(BuildContext context) {
    final fs = style.fontSize ?? 16;
    return Stack(
      alignment: Alignment.center,
      children: [
        ShimmerText('404', style: style),
        Positioned(
          left: -fs * 0.05,
          right: -fs * 0.05,
          child: Container(height: (fs * 0.08).clamp(1.5, 12.0), color: barColor),
        ),
      ],
    );
  }
}

/// One-line app title for headers: struck "404" + " : TREASURE NOT FOUND".
class BrandTitle extends StatelessWidget {
  const BrandTitle({super.key, required this.style});
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Struck404(style: style),
          Text(' : TREASURE NOT FOUND', style: style.copyWith(color: HuntColors.parchment)),
        ],
      ),
    );
  }
}

/// Small italic line above a heading, with a short rule before it.
class Kicker extends StatelessWidget {
  const Kicker({super.key, this.text = 'EST Treasure Hunt, 2026'});
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(width: 28, height: 1.4, color: HuntColors.muted),
        const SizedBox(width: 10),
        Flexible(
          child: Text(text,
              style: HuntFonts.body(fontSize: 17, fontStyle: FontStyle.italic, color: HuntColors.muted)),
        ),
      ],
    );
  }
}

/// Cycles through [phrases], each one inked in letter by letter from left to
/// right and then left to fade.
class InkText extends StatefulWidget {
  const InkText({super.key, required this.phrases, required this.style});
  final List<String> phrases;
  final TextStyle style;

  @override
  State<InkText> createState() => _InkTextState();
}

class _InkTextState extends State<InkText> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 5200))
    ..addStatusListener((st) {
      if (st == AnimationStatus.completed) {
        setState(() => _i = (_i + 1) % widget.phrases.length);
        _c.forward(from: 0);
      }
    })
    ..forward();
  int _i = 0;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final col = widget.style.color ?? HuntColors.muted;
    return AnimatedBuilder(
      animation: _c,
      builder: (_, _) {
        final text = widget.phrases[_i];
        final v = _c.value;
        final out = v > 0.88 ? 1 - (v - 0.88) / 0.12 : 1.0;
        final pen = v / 0.35 * (text.length + 6);
        return Text.rich(
          TextSpan(children: [
            for (var k = 0; k < text.length; k++)
              TextSpan(
                  text: text[k],
                  style: TextStyle(color: col.withValues(alpha: ((pen - k) / 6).clamp(0.0, 1.0) * out))),
          ]),
          maxLines: 1,
          overflow: TextOverflow.clip,
          style: widget.style,
        );
      },
    );
  }
}

/// Small section label.
class Eyebrow extends StatelessWidget {
  const Eyebrow(this.text, {super.key, this.color = HuntColors.muted});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: HuntFonts.display(color: color, fontSize: 13, letterSpacing: 1, fontWeight: FontWeight.w700));
}

/// Round status light that breathes.
class PulseDot extends StatefulWidget {
  const PulseDot({super.key, this.color = HuntColors.gold, this.size = 8});
  final Color color;
  final double size;

  @override
  State<PulseDot> createState() => _PulseDotState();
}

class _PulseDotState extends State<PulseDot> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    return SizedBox.square(
      dimension: s * 2,
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, _) => Center(
          child: Container(
            width: s,
            height: s,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: widget.color.withValues(alpha: 0.35 + 0.65 * (0.5 + 0.5 * math.cos(_c.value * 2 * math.pi))),
              
            ),
          ),
        ),
      ),
    );
  }
}

// ======================================================================
//  MOTION
// ======================================================================

/// Fades and lifts its child into place after [delay].
class FadeSlideIn extends StatefulWidget {
  const FadeSlideIn({super.key, required this.child, this.delay = Duration.zero, this.dy = 14});
  final Widget child;
  final Duration delay;
  final double dy;

  @override
  State<FadeSlideIn> createState() => _FadeSlideInState();
}

class _FadeSlideInState extends State<FadeSlideIn> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 450));

  @override
  void initState() {
    super.initState();
    Future.delayed(widget.delay, () {
      if (mounted) _c.forward();
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = CurvedAnimation(parent: _c, curve: Curves.easeOutCubic);
    return AnimatedBuilder(
      animation: a,
      builder: (_, child) => Opacity(
        opacity: a.value,
        child: Transform.translate(offset: Offset(0, widget.dy * (1 - a.value)), child: child),
      ),
      child: widget.child,
    );
  }
}

/// App-wide page transition: quick fade with a small sideways slide.
class HuntPageTransitions extends PageTransitionsBuilder {
  const HuntPageTransitions();

  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation, Widget child) {
    final a = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
    final out = CurvedAnimation(parent: secondaryAnimation, curve: Curves.easeInCubic);
    return FadeTransition(
      opacity: a,
      child: SlideTransition(
        position: Tween(begin: const Offset(0.025, 0), end: Offset.zero).animate(a),
        child: FadeTransition(opacity: Tween(begin: 1.0, end: 0.0).animate(out), child: child),
      ),
    );
  }
}

/// TESTING: shown only to the admin/admin account. One tap clears the current
/// step (any answer counts), so every round can be walked end to end.
class AdminSkipBar extends StatelessWidget {
  const AdminSkipBar({super.key, required this.onSkip, required this.round, this.label = 'Skip'});
  final VoidCallback? onSkip;
  final int round;
  final String label;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(top: 8, bottom: 4),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: HuntColors.amber.withValues(alpha: 0.06),
          border: Border.all(color: HuntColors.amber.withValues(alpha: 0.55)),
        ),
        child: Wrap(
          spacing: 10,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('Admin skip: any answer is accepted (empty submit works too)',
                style: HuntFonts.body(color: HuntColors.amber, fontWeight: FontWeight.w700, fontSize: 14)),
            OutlinedButton.icon(
              onPressed: () => Navigator.of(context)
                  .push(MaterialPageRoute<void>(builder: (_) => RoundConsoleScreen(api: HuntApi(), round: round))),
              style: OutlinedButton.styleFrom(
                  foregroundColor: HuntColors.amber, side: BorderSide(color: HuntColors.amber.withValues(alpha: 0.6))),
              icon: const Icon(Icons.key_rounded, size: 16),
              label: const Text('Answers'),
            ),
            OutlinedButton.icon(
              onPressed: () => InstructionsScreen.open(context, round: round),
              style: OutlinedButton.styleFrom(
                  foregroundColor: HuntColors.amber, side: BorderSide(color: HuntColors.amber.withValues(alpha: 0.6))),
              icon: const Icon(Icons.menu_book_rounded, size: 16),
              label: const Text('Instructions'),
            ),
            FilledButton.icon(
              onPressed: onSkip,
              style: FilledButton.styleFrom(backgroundColor: HuntColors.amber, foregroundColor: HuntColors.cream),
              icon: const Icon(Icons.skip_next_rounded),
              label: Text(label),
            ),
          ],
        ),
      );
}
