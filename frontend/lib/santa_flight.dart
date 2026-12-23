import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'theme.dart';

/// Santa on the main screens, and the snow, lights and hats on the TV board.
/// Set to false once Christmas is over.
const kChristmas = true;

/// Santa's sleigh and seven reindeer crossing the top of a screen every now and
/// then. Put it in the page's own Stack, over the content: taps go through it,
/// and it rests while another page covers this one. Keep it off the round
/// screens, where it would hide clues.
class SantaFlight extends StatefulWidget {
  const SantaFlight({super.key, this.rest = const Duration(seconds: 18)});

  /// Quiet time between two flights.
  final Duration rest;

  @override
  State<SantaFlight> createState() => _SantaFlightState();
}

class _SantaFlightState extends State<SantaFlight> with SingleTickerProviderStateMixin {
  late final _fly = AnimationController(vsync: this)..addStatusListener(_landed);
  Timer? _next;
  bool _west = false; // every second flight goes right to left

  @override
  void initState() {
    super.initState();
    if (kChristmas) _next = Timer(const Duration(milliseconds: 1500), _start);
  }

  @override
  void dispose() {
    _next?.cancel();
    _fly.dispose();
    super.dispose();
  }

  void _start() {
    if (!mounted) return;
    if (MediaQuery.disableAnimationsOf(context)) return;
    final w = MediaQuery.sizeOf(context).width;
    final s = _SantaPainter.scaleFor(w);
    // Same pace for its size on a phone and on the TV.
    _fly.duration = Duration(milliseconds: ((w / s + _SantaPainter.train) / 130 * 1000).round());
    _fly.forward(from: 0);
  }

  void _landed(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    setState(() => _west = !_west);
    _next = Timer(widget.rest, _start);
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: ExcludeSemantics(
          child: RepaintBoundary(
            child: ClipRect(child: CustomPaint(size: Size.infinite, painter: _SantaPainter(_fly, west: _west))),
          ),
        ),
      );
}

class _SantaPainter extends CustomPainter {
  _SantaPainter(this.fly, {required this.west}) : super(repaint: fly);
  final AnimationController fly;
  final bool west;

  /// Length of the whole train in drawing units, with room for the stardust.
  static const train = 640.0;
  static const _nose = 330.0; // sleigh centre to Rudolph's nose
  static const _ranks = [104.0, 168.0, 232.0]; // the three pairs, from the sleigh forward
  static const _lead = 294.0;

  static double scaleFor(double width) => (width / 1250).clamp(0.5, 2.0);

  static const _ink = HuntColors.parchment;
  static const _red = Color(0xFFB3241B);
  static const _redDark = Color(0xFF7E1712);
  static const _gold = Color(0xFFD9A32E);
  static const _white = Color(0xFFFFFAEE);
  static const _skin = Color(0xFFF0C09A);

  static Paint _fill(Color c) => Paint()..color = c;
  static Paint _line(Color c, double w) => Paint()
    ..color = c
    ..style = PaintingStyle.stroke
    ..strokeWidth = w
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  void _shape(Canvas c, Path p, Color color, [double ink = 1.3]) {
    c.drawPath(p, _fill(color));
    c.drawPath(p, _line(_ink, ink));
  }

  /// The wavy road through the sky, so the train ripples along it.
  double _y(double x) => 104 + 15 * math.sin(x / 105) + 7 * math.sin(x / 47 + 1);
  double _tilt(double x) => math.atan((_y(x + 4) - _y(x - 4)) / 8) * 0.7;

  void _at(Canvas c, double x, VoidCallback draw, {Offset shift = Offset.zero}) {
    c.save();
    c.translate(x + shift.dx, _y(x) + shift.dy);
    c.rotate(_tilt(x));
    draw();
    c.restore();
  }

  Offset _spot(double x, Offset local) {
    final a = _tilt(x);
    return Offset(x + local.dx * math.cos(a) - local.dy * math.sin(a),
        _y(x) + local.dx * math.sin(a) + local.dy * math.cos(a));
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (!fly.isAnimating) return;
    final s = scaleFor(size.width);
    final t = (fly.lastElapsedDuration?.inMicroseconds ?? 0) / 1e6;
    final w = size.width / s;
    if (west) {
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }
    // On a phone he flies below the header, not over its buttons.
    if (size.width < 900) canvas.translate(0, 62);
    canvas.scale(s);
    final x = -_nose - 15 + fly.value * (w + train); // the sleigh

    _stardust(canvas, x, t);

    final hand = _spot(x, const Offset(27, -33));
    void rein(double at, Offset shift) {
      final to = _spot(at, const Offset(8, -9)) + shift;
      final mid = Offset.lerp(hand, to, 0.5)! + const Offset(0, 9);
      canvas.drawPath(
          Path()
            ..moveTo(hand.dx, hand.dy)
            ..quadraticBezierTo(mid.dx, mid.dy, to.dx, to.dy),
          _line(_redDark, 1.3));
    }

    const far = Offset(9, -9);
    for (final (i, r) in _ranks.indexed) {
      _at(canvas, x + r, () => _deer(canvas, t * 8 + i * 1.3 + 0.8, const Color(0xFF7A4E2C)), shift: far);
    }
    rein(x + _lead, Offset.zero);
    for (final (i, r) in _ranks.indexed) {
      _at(canvas, x + r, () => _deer(canvas, t * 8 + i * 1.3, const Color(0xFF9C6A3E)));
    }
    _at(canvas, x + _lead, () => _deer(canvas, t * 8 + 4.4, const Color(0xFFAD7746), rudolph: true, t: t));
    rein(x + _ranks.first, Offset.zero);
    _at(canvas, x, () => _sleigh(canvas, t));
  }

  void _stardust(Canvas c, double x, double t) {
    // Each speck stays where it was dropped, sinks and fades.
    const gap = 5.0;
    final first = ((x - 40) / gap).floor();
    for (var i = first; i > first - 46; i--) {
      final age = (x - 40 - i * gap) / (46 * gap);
      final r = math.Random(i * 7919 + 100003);
      final p = Offset(i * gap, _y(i * gap) + 8 + (r.nextDouble() - 0.5) * 34 + age * 30);
      final twinkle = 0.65 + 0.35 * math.sin(t * 9 + i * 2.1);
      final a = ((1 - age) * twinkle).clamp(0.0, 1.0);
      final q = (1.6 + r.nextDouble() * 3.4) * (1 - age * 0.5);
      if (i % 3 == 0) {
        c.drawCircle(p, q * 0.75, _fill(_white.withValues(alpha: a)));
        c.drawCircle(p, q * 0.75, _line(_ink.withValues(alpha: a * 0.35), 0.6));
      } else {
        final star = Path()
          ..moveTo(p.dx, p.dy - q * 1.5)
          ..quadraticBezierTo(p.dx, p.dy, p.dx + q * 1.5, p.dy)
          ..quadraticBezierTo(p.dx, p.dy, p.dx, p.dy + q * 1.5)
          ..quadraticBezierTo(p.dx, p.dy, p.dx - q * 1.5, p.dy)
          ..quadraticBezierTo(p.dx, p.dy, p.dx, p.dy - q * 1.5);
        c.drawPath(star, _fill((i.isEven ? _gold : const Color(0xFFB97A12)).withValues(alpha: a)));
      }
    }
  }

  /// One galloping reindeer facing right, about 62 units long.
  void _deer(Canvas c, double phase, Color coat, {bool rudolph = false, double t = 0}) {
    final dark = Color.lerp(coat, _ink, 0.45)!;
    final hop = math.sin(phase) * 1.8;
    c.translate(0, hop);

    void leg(double hipX, double swing, Color color, {required bool front}) {
      final a = swing * 0.75 + (front ? -0.35 : 0.3); // from straight down
      final hip = Offset(hipX, 5);
      final knee = hip + Offset(-math.sin(a) * 11, math.cos(a) * 11);
      final b = a + (front ? 0.75 - swing * 0.5 : 0.45 + swing * 0.35);
      final hoof = knee + Offset(-math.sin(b) * 11, math.cos(b) * 11);
      final p = Path()
        ..moveTo(hip.dx, hip.dy)
        ..lineTo(knee.dx, knee.dy)
        ..lineTo(hoof.dx, hoof.dy);
      c.drawPath(p, _line(_ink, 5.2));
      c.drawPath(p, _line(color, 3.2));
      c.drawCircle(hoof, 2.3, _fill(_ink));
    }

    leg(-13, math.sin(phase + 0.7), dark, front: false);
    leg(13, math.sin(phase + 3.6), dark, front: true);

    // Antlers sit behind the head.
    for (final (dx, color) in [(3.0, dark), (0.0, const Color(0xFF6B4A2A))]) {
      final antler = Path()
        ..moveTo(23 + dx, -23)
        ..quadraticBezierTo(15 + dx, -30, 17 + dx, -42)
        ..moveTo(18.5 + dx, -30)
        ..quadraticBezierTo(11 + dx, -31, 9 + dx, -38)
        ..moveTo(17 + dx, -35)
        ..quadraticBezierTo(23 + dx, -37, 24 + dx, -43);
      c.drawPath(antler, _line(_ink, 3.2));
      c.drawPath(antler, _line(color, 1.8));
    }

    // Tail, then body with neck and head in one outline.
    _shape(c, Path()..addOval(Rect.fromCenter(center: const Offset(-23, -6), width: 9, height: 7)), _white, 1.1);
    final body = Path()
      ..moveTo(-21, -4)
      ..quadraticBezierTo(-20, -11, -10, -10)
      ..quadraticBezierTo(2, -7, 10, -11)
      ..quadraticBezierTo(16, -15, 18, -22)
      ..quadraticBezierTo(21, -28, 27, -26)
      ..quadraticBezierTo(33, -23, 37, -19)
      ..quadraticBezierTo(38, -15, 33, -14.5)
      ..quadraticBezierTo(27, -14, 25, -13)
      ..quadraticBezierTo(24, -3, 18, 4)
      ..quadraticBezierTo(12, 10, 2, 7)
      ..quadraticBezierTo(-8, 5, -14, 9)
      ..quadraticBezierTo(-22, 8, -21, -4)
      ..close();
    _shape(c, body, coat);
    c.drawPath(
        Path()
          ..moveTo(21, -13)
          ..quadraticBezierTo(22, -3, 15, 4)
          ..quadraticBezierTo(16, -6, 21, -13),
        _fill(_white.withValues(alpha: 0.75)));
    _shape(
        c,
        Path()
          ..moveTo(20, -24)
          ..quadraticBezierTo(12, -27, 11, -22)
          ..quadraticBezierTo(15, -19, 20, -21)
          ..close(),
        coat,
        1);

    leg(-15, math.sin(phase), coat, front: false);
    leg(11, math.sin(phase + 2.9), coat, front: true);

    // Red harness with gold bells.
    c.drawPath(
        Path()
          ..moveTo(4, -9.5)
          ..quadraticBezierTo(7, 0, 4, 7.5),
        _line(_red, 3));
    c.drawPath(
        Path()
          ..moveTo(12, -12)
          ..quadraticBezierTo(19, -8, 24, -9),
        _line(_red, 3));
    for (final o in const [Offset(6, 1), Offset(18, -8)]) {
      c.drawCircle(o, 2.1, _fill(_gold));
      c.drawCircle(o, 2.1, _line(_ink, 0.7));
    }

    c.drawCircle(const Offset(28, -21.5), 1.4, _fill(_ink));
    if (rudolph) {
      final glow = 0.5 + 0.5 * math.sin(t * 5);
      c.drawCircle(const Offset(37, -18), 9 + glow * 4, _fill(const Color(0xFFFF3B22).withValues(alpha: 0.16 + 0.12 * glow)));
      c.drawCircle(const Offset(37, -18), 3.6, _fill(const Color(0xFFE5251A)));
      c.drawCircle(const Offset(36, -19.2), 1.1, _fill(_white));
    } else {
      c.drawCircle(const Offset(36.5, -18), 2, _fill(_ink));
    }
  }

  void _gift(Canvas c, Rect r, Color color, Color ribbon, double turn) {
    c.save();
    c.translate(r.center.dx, r.center.dy);
    c.rotate(turn);
    final b = Rect.fromCenter(center: Offset.zero, width: r.width, height: r.height);
    c.drawRect(b, _fill(color));
    c.drawLine(b.topCenter, b.bottomCenter, _line(ribbon, 2.6));
    c.drawRect(b, _line(_ink, 1.2));
    for (final d in const [-3.0, 3.0]) {
      c.drawOval(Rect.fromCenter(center: b.topCenter + Offset(d, -2), width: 6, height: 4), _line(ribbon, 1.8));
    }
    c.restore();
  }

  void _sleigh(Canvas c, double t) {
    // Sack and presents behind Santa.
    _gift(c, const Rect.fromLTWH(-20, -45, 15, 15), HuntColors.teal, _gold, 0.18);
    _shape(
        c,
        Path()
          ..moveTo(-42, -12)
          ..quadraticBezierTo(-54, -34, -36, -42)
          ..quadraticBezierTo(-39, -48, -33, -50)
          ..quadraticBezierTo(-25, -50, -27, -42)
          ..quadraticBezierTo(-12, -34, -14, -12)
          ..close(),
        const Color(0xFFA9793F),
        1.5);
    c.drawLine(const Offset(-37, -42), const Offset(-26, -42), _line(_red, 2.6));
    _gift(c, const Rect.fromLTWH(-47, -31, 14, 13), HuntColors.forest, _white, -0.2);

    // Santa: coat, waving arm, head.
    final bob = math.sin(t * 5) * 0.8;
    c.save();
    c.translate(0, bob);
    final wave = -2.3 + math.sin(t * 6) * 0.32;
    c.save();
    c.translate(-3, -34);
    c.rotate(wave);
    c.drawLine(Offset.zero, const Offset(17, 0), _line(_ink, 10));
    c.drawLine(Offset.zero, const Offset(17, 0), _line(_redDark, 7.6));
    c.drawLine(const Offset(16, -3), const Offset(16, 3), _line(_white, 4));
    c.drawCircle(const Offset(22, 0), 4.2, _fill(HuntColors.forest));
    c.drawCircle(const Offset(22, 0), 4.2, _line(_ink, 1.1));
    c.restore();
    _shape(
        c,
        Path()
          ..moveTo(-12, -6)
          ..quadraticBezierTo(-16, -34, -2, -41)
          ..quadraticBezierTo(14, -43, 18, -26)
          ..quadraticBezierTo(21, -14, 18, -6)
          ..close(),
        _red,
        1.5);
    c.drawLine(const Offset(-12, -15), const Offset(19, -15), _line(_ink, 4));
    c.drawRect(const Rect.fromLTWH(6, -18, 6, 6), _fill(_gold));

    // Hat behind, face, beard, brim.
    final flap = math.sin(t * 7) * 3;
    _shape(
        c,
        Path()
          ..moveTo(-5, -56)
          ..quadraticBezierTo(-3, -72, -20, -68 + flap)
          ..quadraticBezierTo(-4, -84, 14, -58)
          ..close(),
        _red,
        1.4);
    c.drawCircle(Offset(-21, -66 + flap), 4.2, _fill(_white));
    c.drawCircle(Offset(-21, -66 + flap), 4.2, _line(_ink, 1.1));
    _shape(c, Path()..addOval(Rect.fromCircle(center: const Offset(6, -50), radius: 9.5)), _skin, 1.2);
    _shape(
        c,
        Path()
          ..moveTo(-4, -53)
          ..quadraticBezierTo(-8, -36, 4, -31)
          ..quadraticBezierTo(17, -32, 16, -46)
          ..quadraticBezierTo(11, -48, 9, -46)
          ..quadraticBezierTo(2, -45, 0, -53)
          ..close(),
        _white,
        1.2);
    c.drawCircle(const Offset(15.5, -49.5), 2.6, _fill(const Color(0xFFDE8467)));
    c.drawCircle(const Offset(10, -52.5), 1.3, _fill(_ink));
    final brim = Path()
      ..moveTo(-5, -56)
      ..lineTo(14, -58.5);
    c.drawPath(brim, _line(_ink, 7.6));
    c.drawPath(brim, _line(_white, 5.4));

    // Arm that holds the reins.
    final arm = Path()
      ..moveTo(4, -32)
      ..quadraticBezierTo(12, -25, 24, -32);
    c.drawPath(arm, _line(_ink, 10));
    c.drawPath(arm, _line(_red, 7.6));
    c.drawLine(const Offset(21, -34), const Offset(23, -28), _line(_white, 4));
    c.drawCircle(const Offset(27, -33), 4.2, _fill(HuntColors.forest));
    c.drawCircle(const Offset(27, -33), 4.2, _line(_ink, 1.1));
    c.restore();

    // Runner with its struts, then the sleigh's body.
    final runner = Path()
      ..moveTo(-46, 19)
      ..lineTo(34, 19)
      ..quadraticBezierTo(56, 18, 53, 3)
      ..quadraticBezierTo(50, -4, 45, 2);
    for (final (a, b) in const [(-28.0, -32.0), (20.0, 24.0)]) {
      c.drawLine(Offset(a, 6), Offset(b, 19), _line(_ink, 4.6));
      c.drawLine(Offset(a, 6), Offset(b, 19), _line(_gold, 2.6));
    }
    c.drawPath(runner, _line(_ink, 5.4));
    c.drawPath(runner, _line(_gold, 3.2));
    _shape(
        c,
        Path()
          ..moveTo(-52, -25)
          ..quadraticBezierTo(-46, -16, -30, -15)
          ..lineTo(14, -14)
          ..quadraticBezierTo(28, -14, 32, -24)
          ..quadraticBezierTo(38, -36, 46, -28)
          ..quadraticBezierTo(48, -22, 42, -22)
          ..quadraticBezierTo(44, 4, 24, 9)
          ..lineTo(-28, 9)
          ..quadraticBezierTo(-48, 6, -52, -25)
          ..close(),
        _red,
        1.7);
    c.drawPath(
        Path()
          ..moveTo(-46, -13)
          ..quadraticBezierTo(-40, -9, -28, -9)
          ..lineTo(16, -8)
          ..quadraticBezierTo(30, -9, 36, -20),
        _line(_gold, 2.6));
    c.drawPath(
        Path()
          ..moveTo(-26, 1)
          ..quadraticBezierTo(-14, -8, -4, 1)
          ..quadraticBezierTo(8, 9, 20, -1),
        _line(_gold, 1.8));
  }

  @override
  bool shouldRepaint(_SantaPainter old) => old.west != west || old.fly != fly;
}
