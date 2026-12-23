part of 'dashboard_screen.dart';

// Christmas dressing for the TV board: falling snow, a string of lights, snow on
// the ledges, Santa hats and decorated firs. All of it goes when [kChristmas] is off.

const _snow = Color(0xFFFFFFFF);
const _snowShade = Color(0xFF8FA6B2);
const _hatRed = Color(0xFFC0281C);
const _bulbs = [Color(0xFFD23325), Color(0xFFF2B632), Color(0xFF3E8E41), Color(0xFF2F78B7)];

/// Flakes over the whole screen. The clock runs 40 s and never jumps, because
/// every flake falls a whole number of screens in that time.
class _SnowPainter extends CustomPainter {
  _SnowPainter(this.t, this.u) : super(repaint: t);
  final Animation<double> t;
  final double u;

  static final _flakes = List.generate(3, (layer) {
    final r = math.Random(layer * 31 + 7);
    return List.generate(const [85, 60, 34][layer],
        (_) => (x: r.nextDouble(), y: r.nextDouble(), turns: 2 + layer + r.nextInt(2), sway: 1 + r.nextInt(4)));
  });

  @override
  void paint(Canvas canvas, Size size) {
    for (final (layer, flakes) in _flakes.indexed) {
      final d = (4 + layer * 2.4) * u; // near flakes are bigger and faster
      final points = [
        for (final f in flakes)
          Offset(f.x * size.width + math.sin((t.value * f.sway * 3 + f.y) * 2 * math.pi) * 16 * u,
              ((f.y + t.value * f.turns) % 1) * (size.height + 20 * u) - 10 * u),
      ];
      // One call per layer. The soft edge keeps white visible on pale paper.
      canvas.drawPoints(PointMode.points, points, _pen(_snowShade.withValues(alpha: 0.5), d + 1.8 * u));
      canvas.drawPoints(PointMode.points, points, _pen(_snow, d));
    }
  }

  @override
  bool shouldRepaint(covariant _SnowPainter o) => o.u != u;
}

/// Fairy lights along the top of the screen; the colours take turns to glow.
class _LightsPainter extends CustomPainter {
  _LightsPainter(this.t, this.u) : super(repaint: t);
  final Animation<double> t;
  final double u;

  @override
  void paint(Canvas canvas, Size size) {
    final n = math.max(4, (size.width / (200 * u)).round());
    final w = size.width / n, sag = 26 * u;
    final wire = Path()..moveTo(0, -4 * u);
    for (var i = 0; i < n; i++) {
      wire.quadraticBezierTo((i + 0.5) * w, -4 * u + sag, (i + 1) * w, -4 * u);
    }
    canvas.drawPath(wire, _pen(const Color(0xFF2F4A2A), 2.2 * u));
    for (var i = 0; i < n * 5; i++) {
      final k = (i % 5 + 0.5) / 5;
      final at = Offset((i ~/ 5 + k) * w, -4 * u + sag * 2 * k * (1 - k) + 6 * u);
      final c = _bulbs[i % 4];
      final glow = 0.5 + 0.5 * math.sin((t.value * 20 + (i % 4) / 4) * 2 * math.pi);
      canvas.drawCircle(at, (7 + 6 * glow) * u, Paint()..color = c.withValues(alpha: 0.10 + 0.25 * glow));
      final bulb = Rect.fromCenter(center: at, width: 8.5 * u, height: 12 * u);
      canvas.drawOval(bulb, Paint()..color = Color.lerp(Color.lerp(c, HuntColors.parchment, 0.25), Colors.white, 0.35 * glow)!);
      canvas.drawOval(bulb, _pen(HuntColors.parchment, 1.1 * u));
    }
  }

  @override
  bool shouldRepaint(covariant _LightsPainter o) => o.u != u;
}

/// Snow lying along the bottom edge of its box, in uneven heaps.
class _LedgePainter extends CustomPainter {
  const _LedgePainter(this.u, this.seed);
  final double u;
  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    final r = math.Random(seed);
    final foot = size.height;
    final top = Path()..moveTo(0, foot);
    var x = 0.0;
    while (x < size.width) {
      final next = math.min(size.width, x + (50 + r.nextDouble() * 90) * u);
      final high = (0.45 + 0.55 * r.nextDouble()) * size.height;
      top.cubicTo(x + (next - x) * 0.2, foot - high * 1.2, x + (next - x) * 0.8, foot - high * 1.2, next,
          next >= size.width ? foot : foot - size.height * 0.25);
      x = next;
    }
    canvas.drawPath(top, _pen(_snowShade, 2.4 * u));
    canvas.drawPath(
        Path.from(top)
          ..lineTo(size.width, foot + 2 * u)
          ..lineTo(0, foot + 2 * u)
          ..close(),
        Paint()..color = _snow);
  }

  @override
  bool shouldRepaint(covariant _LedgePainter o) => o.u != u || o.seed != seed;
}

/// A Santa hat on a head of radius [r] centred at [at].
void _santaHat(Canvas canvas, Offset at, double r, double line) {
  canvas.save();
  canvas.translate(at.dx, at.dy);
  canvas.scale(r);
  final ink = _pen(HuntColors.parchment, line / r);
  final cone = Path()
    ..moveTo(-0.95, -0.5)
    ..quadraticBezierTo(-0.7, -2.1, 0.35, -2.0)
    ..quadraticBezierTo(1.5, -1.8, 1.65, -0.9)
    ..quadraticBezierTo(1.15, -1.35, 0.85, -1.2)
    ..lineTo(0.95, -0.5)
    ..close();
  canvas.drawPath(cone, Paint()..color = _hatRed);
  canvas.drawPath(cone, ink);
  final brim = RRect.fromRectAndRadius(const Rect.fromLTRB(-1.2, -0.8, 1.2, -0.2), const Radius.circular(0.3));
  for (final part in [Path()..addRRect(brim), Path()..addOval(Rect.fromCircle(center: const Offset(1.6, -0.75), radius: 0.42))]) {
    canvas.drawPath(part, Paint()..color = _snow);
    canvas.drawPath(part, ink);
  }
  canvas.restore();
}

/// A snowy fir with baubles and a star, standing where a palm would.
void _fir(Canvas canvas, Offset at, double s) {
  canvas.save();
  canvas.translate(at.dx, at.dy);
  canvas.scale(s);
  final ink = _pen(const Color(0xFF23401F), 2.4);
  canvas.drawRect(const Rect.fromLTWH(-6, 44, 12, 18), Paint()..color = const Color(0xFF5A3D20));
  for (final (top, foot, half) in const [(4.0, 48.0, 40.0), (-18.0, 24.0, 32.0), (-38.0, 0.0, 23.0)]) {
    final tier = Path()
      ..moveTo(0, top)
      ..quadraticBezierTo(half * 0.45, foot - 12, half, foot)
      ..quadraticBezierTo(0, foot + 9, -half, foot)
      ..quadraticBezierTo(-half * 0.45, foot - 12, 0, top);
    canvas.drawPath(tier, Paint()..color = const Color(0xFF3D7038));
    canvas.drawPath(tier, ink);
    // Snow along the lower edge.
    canvas.drawPath(
        Path()
          ..moveTo(-half, foot)
          ..quadraticBezierTo(0, foot + 9, half, foot)
          ..quadraticBezierTo(half * 0.5, foot - 5, half * 0.25, foot)
          ..quadraticBezierTo(0, foot - 6, -half * 0.3, foot)
          ..quadraticBezierTo(-half * 0.6, foot - 6, -half, foot),
        Paint()..color = _snow);
  }
  for (final (i, o) in const [Offset(-14, 34), Offset(12, 32), Offset(-8, 11), Offset(12, 12), Offset(1, -14)].indexed) {
    canvas.drawCircle(o, 4.6, Paint()..color = _bulbs[const [0, 1, 1, 0, 3][i]]);
  }
  final star = Path();
  for (var i = 0; i < 10; i++) {
    final a = -math.pi / 2 + i * math.pi / 5, r = i.isEven ? 11.0 : 4.8;
    final p = Offset(math.cos(a) * r, -40 + math.sin(a) * r);
    i == 0 ? star.moveTo(p.dx, p.dy) : star.lineTo(p.dx, p.dy);
  }
  star.close();
  canvas.drawPath(star, Paint()..color = _prize);
  canvas.drawPath(star, _pen(const Color(0xFF8E6210), 1.8));
  canvas.restore();
}
