part of 'dashboard_screen.dart';

// "Treasure Coast": every team is a ship sailing through the rounds towards the
// treasure shore, leaving each round's gold in its wake. Look: design_samples/treasure_coast.html.

// Widths and heading height, multiplied by u.
const double _wLeft = 322;
const double _wRight = 204;
const double _hHead = 88;

const _sea = Color(0xFFC6D8D0);
const _seaInk = Color(0xFF5F8583);
const _sand = Color(0xFFE6CF95);
const _grass = Color(0xFF8BA268);
const _hull = Color(0xFF6B4726);
const _prize = Color(0xFFF0C75A);

/// Sail colours; a team keeps its colour while the board is open.
const _sails = [
  Color(0xFF7F2F22), Color(0xFF28566A), Color(0xFF6B4A86), Color(0xFF3D6833), Color(0xFFA3581C), Color(0xFF1F6F68),
  Color(0xFF8A3A63), Color(0xFF4B5563), Color(0xFF7A6212), Color(0xFF3F4F8F), Color(0xFF5D3B2A), Color(0xFF2F5D45),
];

String _ordinal(int n) => switch (n) { 1 => '1st', 2 => '2nd', 3 => '3rd', _ => '${n}th' };

/// Where things sit across the sea.
class _SeaPlan {
  const _SeaPlan(this.width, this.u, this.n);
  final double width;
  final double u;
  final int n;
  double get start => 36 * u;
  double get coast => width - 78 * u;
  double get step => (coast - start - 24 * u) / n;
  double x(double rounds) => start + rounds * step;

  @override
  bool operator ==(Object o) => o is _SeaPlan && o.width == width && o.u == u && o.n == n;
  @override
  int get hashCode => Object.hash(width, u, n);
}

RoundProgress _progressIn(TeamStanding t, int round) =>
    t.rounds.firstWhere((p) => p.round == round, orElse: () => RoundProgress(round, 'pending', 0));

/// How far a team has sailed, in rounds: 3.5 is halfway through the fourth.
double _sailed(TeamStanding t, List<RoundInfo> rounds) {
  if (t.finished) return rounds.length.toDouble();
  var far = 0.0;
  for (final (i, r) in rounds.indexed) {
    final p = _progressIn(t, r.number);
    if (p.status == 'completed') far = math.max(far, i + 1.0);
    if (p.status == 'in_progress') far = math.max(far, i + p.fraction * 0.96);
  }
  return far;
}

/// The line under a team's name.
String _whereabouts(TeamStanding t, List<RoundInfo> rounds) {
  if (t.finished) return 'Finished every round';
  for (final r in rounds.reversed) {
    final p = _progressIn(t, r.number);
    if (p.status != 'in_progress') continue;
    final name = r.revealed ? r.name : 'Round ${r.number}';
    final step = p.total == 0 ? 'starting' : _sentence(p.stepLabel);
    return '$name, $step${p.score > 0 ? '  +${p.score}' : ''}';
  }
  return t.completed == 0 ? 'Waiting to start' : '${t.completed} of ${rounds.length} rounds done';
}

/// Gold between a team and the one just above it. Finishers rank above richer
/// teams that are still playing, so there may be no gap to close.
String _gapText(_Row row, List<_Row> all) {
  if (!row.team.clock.started) return '';
  if (row.position == 1) return row.team.totalScore > 0 ? 'leading' : '';
  final above = all.lastWhere((r) => r.position < row.position, orElse: () => row);
  final gap = above.team.totalScore - row.team.totalScore;
  return gap > 0 ? '$gap behind' : '';
}

/// Rounds that a team is playing right now, by round number.
Set<int> _inPlay(List<_Row> rows) => {
      for (final r in rows)
        for (final p in r.team.rounds)
          if (p.status == 'in_progress') p.round,
    };

/// Best gold in each round, by round number.
Map<int, int> _bestOf(List<_Row> rows, List<RoundInfo> rounds) => {
      for (final r in rounds)
        r.number: rows
            .map((x) => _progressIn(x.team, r.number))
            .where((p) => p.status == 'completed')
            .fold(0, (a, p) => math.max(a, p.score)),
    };

TextPainter _ink(String s, TextStyle style, {double maxWidth = double.infinity}) {
  final tp = TextPainter(
      text: TextSpan(text: s, style: style), textAlign: TextAlign.center, textDirection: TextDirection.ltr)
    ..layout();
  if (tp.width <= maxWidth) return tp;
  final smaller = TextPainter(
      text: TextSpan(text: s, style: style.copyWith(fontSize: style.fontSize! * maxWidth / tp.width)),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr)
    ..layout();
  tp.dispose();
  return smaller;
}

void _centred(Canvas canvas, TextPainter tp, Offset c) {
  tp.paint(canvas, c - Offset(tp.width / 2, tp.height / 2));
  tp.dispose();
}

Paint _pen(Color c, double w) => Paint()
  ..style = PaintingStyle.stroke
  ..strokeWidth = w
  ..strokeCap = StrokeCap.round
  ..strokeJoin = StrokeJoin.round
  ..color = c;

// ---------------------------------------------------------------- gold found
/// Everyone's gold together, as shown on the board.
int _goldFound(Dashboard d) => d.standings().fold(0, (a, r) => a + math.max(0, r.$1.totalScore));

/// 19510 to "19,510".
String _commas(int n) => '$n'.replaceAllMapped(RegExp(r'(?<=\d)(?=(\d{3})+$)'), (_) => ',');

/// The whole hunt's treasure chest: the total counts up and coins drop in
/// whenever any team earns gold.
class _GoldFound extends StatefulWidget {
  const _GoldFound({required this.gold, required this.u});
  final int gold;
  final double u;

  @override
  State<_GoldFound> createState() => _GoldFoundState();
}

class _GoldFoundState extends State<_GoldFound> with SingleTickerProviderStateMixin {
  late final AnimationController _drop =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1800));

  @override
  void didUpdateWidget(covariant _GoldFound old) {
    super.didUpdateWidget(old);
    if (widget.gold > old.gold) _drop.forward(from: 0);
  }

  @override
  void dispose() {
    _drop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final u = widget.u;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      CustomPaint(size: Size(76 * u, 62 * u), painter: _HoardPainter(_drop)),
      SizedBox(width: 14 * u),
      TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: widget.gold.toDouble()),
        duration: const Duration(milliseconds: 1800),
        curve: Curves.easeOutCubic,
        builder: (_, v, _) => Text(_commas(v.round()),
            style: _text(46 * u, color: HuntColors.gold, weight: FontWeight.w800, height: 1)),
      ),
      SizedBox(width: 12 * u),
      Text('gold found', style: _text(27 * u, style: FontStyle.italic, weight: FontWeight.w600)),
    ]);
  }
}

/// An open chest heaped with coins; new ones fall in from above.
class _HoardPainter extends CustomPainter {
  _HoardPainter(this.drop) : super(repaint: drop);
  final Animation<double> drop;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 76);
    final ink = _pen(HuntColors.parchment, 2.2);
    final rim = _pen(const Color(0xFF8E6210), 1.4);
    void part(Path p, Color c) {
      canvas.drawPath(p, Paint()..color = c);
      canvas.drawPath(p, ink);
    }

    void coin(double x, double y) {
      final r = Rect.fromCenter(center: Offset(x, y), width: 13, height: 11);
      canvas.drawOval(r, Paint()..color = _prize);
      canvas.drawOval(r, rim);
    }

    // Lid thrown back, then the coins, then the front of the chest.
    part(
        Path()
          ..moveTo(8, 30)
          ..lineTo(13, 13)
          ..quadraticBezierTo(38, 1, 63, 13)
          ..lineTo(68, 30)
          ..close(),
        const Color(0xFF4F331B));
    for (final (x, y) in const [(26.0, 25.0), (38.0, 21.0), (50.0, 25.0), (17.0, 31.0), (31.0, 29.0), (45.0, 29.0), (59.0, 31.0)]) {
      coin(x, y);
    }
    final t = drop.value;
    if (t > 0 && t < 1) {
      for (var i = 0; i < 6; i++) {
        final k = ((t - i * 0.11) / 0.4).clamp(0.0, 1.0);
        if (k > 0 && k < 1) coin(24.0 + (i * 17) % 31, -16 + 44 * k * k);
      }
    }
    part(Path()..addRect(const Rect.fromLTWH(6, 32, 64, 27)), _hull);
    canvas.drawRect(const Rect.fromLTWH(6, 32, 64, 5), Paint()..color = const Color(0xFFD9A325));
    canvas.drawRect(const Rect.fromLTWH(6, 32, 64, 27), ink);
    part(Path()..addRect(const Rect.fromLTWH(32, 32, 12, 14)), _prize);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _HoardPainter o) => false;
}

// --------------------------------------------------------------------- board
class _SeaBoard extends StatelessWidget {
  const _SeaBoard({
    required this.rows,
    required this.ordered,
    required this.rounds,
    required this.colors,
    required this.u,
    required this.loop,
    required this.ambient,
  });
  final List<_Row> rows;
  final List<_Row> ordered; // same rows, the ones to draw on top last
  final List<RoundInfo> rounds;
  final Map<String, Color> colors;
  final double u;
  final Animation<double> loop;
  final Animation<double> ambient;

  @override
  Widget build(BuildContext context) {
    final label = _text(22 * u, color: HuntColors.muted);
    final best = _bestOf(rows, rounds);
    return LayoutBuilder(builder: (context, box) {
      final plan = _SeaPlan(box.maxWidth - (_wLeft + _wRight) * u, u, math.max(1, rounds.length));
      final head = _hHead * u;
      // Rows share the height so every team fits on one screen.
      final slots = math.max(6, rows.length);
      final rowH = math.min((box.maxHeight - head) / slots, 150 * u);
      return Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: _wLeft * u,
            width: plan.width,
            top: 0,
            bottom: 0,
            child: ClipRect(
              child: Stack(fit: StackFit.expand, children: [
                const ColoredBox(color: _sea),
                RepaintBoundary(child: CustomPaint(painter: _WavesPainter(ambient, plan))),
                RepaintBoundary(child: CustomPaint(painter: _CoastPainter(plan, rounds, _inPlay(rows)))),
              ]),
            ),
          ),
          Positioned(left: 24 * u, top: head - 36 * u, child: Text('Team', style: label)),
          Positioned(right: 20 * u, top: head - 36 * u, child: Text('Gold', style: label)),
          for (final r in ordered)
            AnimatedPositioned(
              key: ValueKey(r.team.code),
              duration: const Duration(milliseconds: 1200),
              curve: Curves.easeInOutCubicEmphasized,
              left: 0,
              right: 0,
              top: head + r.index * rowH,
              height: rowH,
              child: _TeamRow(
                row: r,
                rounds: rounds,
                best: best,
                gap: _gapText(r, rows),
                color: colors[r.team.code] ?? _sails.first,
                plan: plan,
                h: rowH,
                loop: loop,
              ),
            ),
          Positioned(
            left: _wLeft * u,
            width: plan.width,
            top: 0,
            bottom: 0,
            child: IgnorePointer(
              child: ClipRect(child: RepaintBoundary(child: CustomPaint(painter: _GullsPainter(ambient, u)))),
            ),
          ),
        ],
      );
    });
  }
}

/// Drifting waves, cloud shadows and foam on the shore. The clock runs 40 s, so
/// everything moves a whole number of cycles in that time and never jumps.
class _WavesPainter extends CustomPainter {
  _WavesPainter(this.t, this.plan) : super(repaint: t);
  final Animation<double> t;
  final _SeaPlan plan;
  Path? _waves;
  Path? _foam;

  @override
  void paint(Canvas canvas, Size size) {
    final u = plan.u, tw = 100 * u, th = 44 * u;
    final waves = _waves ??= () {
      final p = Path();
      for (var y = 0.0; y < size.height; y += th) {
        for (var x = -tw; x < size.width + tw; x += tw) {
          for (final (dx, dy) in [(7.0, 13.0), (57.0, 35.0)]) {
            p
              ..moveTo(x + dx * u, y + dy * u)
              ..relativeQuadraticBezierTo(8 * u, -7 * u, 16 * u, 0)
              ..relativeQuadraticBezierTo(8 * u, 7 * u, 16 * u, 0);
          }
        }
      }
      return p;
    }();
    for (final (start, y) in const [(0.0, 0.24), (0.55, 0.70)]) {
      final w = 380 * u, h = 150 * u;
      final x = ((t.value + start) % 1) * (size.width + 2 * w) - w;
      final r = Rect.fromCenter(center: Offset(x, size.height * y), width: w, height: h);
      canvas.save();
      canvas.translate(r.center.dx, r.center.dy);
      canvas.scale(1, h / w);
      canvas.drawCircle(
          Offset.zero,
          w / 2,
          Paint()
            ..shader = const RadialGradient(colors: [Color(0x40467270), Color(0x00467270)])
                .createShader(Rect.fromCircle(center: Offset.zero, radius: w / 2)));
      canvas.restore();
    }
    for (final (turns, dy, a) in const [(4, 0.0, 0.5), (-2, 22.0, 0.25)]) {
      canvas.save();
      canvas.translate(-((t.value * turns) % 1) * tw, dy * u);
      canvas.drawPath(waves, _pen(_seaInk.withValues(alpha: a * 0.7), 1.6 * u));
      canvas.restore();
    }
    final foam = _foam ??= _shore(plan, size.height);
    for (final (phase, w) in const [(0.0, 7.0), (math.pi, 3.5)]) {
      final s = 0.5 + 0.5 * math.sin(t.value * 2 * math.pi * 10 + phase);
      canvas.save();
      canvas.translate(-(3 + 11 * s) * u, 0);
      canvas.drawPath(foam, _pen(Colors.white.withValues(alpha: 0.85 - 0.6 * s), w * u));
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _WavesPainter o) => o.plan != plan;
}

/// The waterline, from the headings to the foot of the board.
Path _shore(_SeaPlan plan, double height) {
  final u = plan.u, x = plan.coast, top = _hHead * u;
  final p = Path()..moveTo(x + 14 * u, top);
  const bends = [6.0, -4.0, 10.0, -8.0, 7.0, -3.0];
  final seg = (height - top) / bends.length;
  for (final (i, b) in bends.indexed) {
    p.quadraticBezierTo(
        x + (i.isEven ? -14 : 24) * u, top + seg * (i + 0.5), x + b * u, top + seg * (i + 1));
  }
  return p;
}

/// Everything that stays still: round islands, round lines and the treasure shore.
class _CoastPainter extends CustomPainter {
  _CoastPainter(this.plan, this.rounds, this.playing) : super(repaint: PaintingBinding.instance.systemFonts);
  final _SeaPlan plan;
  final List<RoundInfo> rounds;
  final Set<int> playing; // these islands are red

  @override
  void paint(Canvas canvas, Size size) {
    final u = plan.u, top = _hHead * u, w = size.width;
    for (final (i, r) in rounds.indexed) {
      final x = plan.x(i + 1.0);
      _dashed(
          canvas,
          Path()
            ..moveTo(x, top)
            ..lineTo(x, size.height),
          _pen(_seaInk.withValues(alpha: 0.7), 1.2 * u));
      _island(canvas, Offset(plan.x(i + 0.5), 0), r);
    }

    final land = _shore(plan, size.height)
      ..lineTo(w, size.height)
      ..lineTo(w, top)
      ..close();
    canvas.drawPath(land, Paint()..color = _sand);
    canvas.save();
    canvas.clipPath(land);
    final grass = _shore(plan, size.height).shift(Offset(28 * u, 0))
      ..lineTo(w, size.height)
      ..lineTo(w, top)
      ..close();
    canvas.drawPath(grass, Paint()..color = kChristmas ? const Color(0xFFF4F7F6) : _grass.withValues(alpha: 0.65));
    canvas.restore();
    canvas.drawPath(_shore(plan, size.height), _pen(const Color(0xFF8D7346), 2.2 * u));

    final h = size.height - top;
    for (final (y, s) in const [(0.10, 0.62), (0.34, 0.56), (0.68, 0.66), (0.92, 0.54)]) {
      (kChristmas ? _fir : _palm)(canvas, Offset(w - 30 * u, top + h * y), s * u);
    }
    _chest(canvas, Offset(w - 32 * u, top + h * 0.51), 0.85 * u);
  }

  void _island(Canvas canvas, Offset at, RoundInfo r) {
    final u = plan.u, x = at.dx;
    final live = playing.contains(r.number);
    final half = math.min(39 * u, plan.step * 0.46);
    final base = Rect.fromCenter(center: Offset(x, 39 * u), width: half * 2, height: 19 * u);
    canvas.drawOval(base, Paint()..color = _sand);
    canvas.drawOval(base, _pen(const Color(0xFF8D7346), 1.6 * u));
    canvas.drawPath(
        Path()
          ..moveTo(x - half * 0.74, 38 * u)
          ..quadraticBezierTo(x - half * 0.3, 20 * u, x + half * 0.1, 28 * u)
          ..quadraticBezierTo(x + half * 0.5, 28 * u, x + half * 0.76, 38 * u)
          ..close(),
        Paint()..color = kChristmas ? _snow : const Color(0xFF7F9560));
    kChristmas
        ? _fir(canvas, Offset(x + half * 0.62, 21 * u), 0.3 * u)
        : _palm(canvas, Offset(x + half * 0.55, 20 * u), 0.32 * u);
    final c = Offset(x - 5 * u, 23 * u);
    canvas.drawCircle(c, 16.5 * u, Paint()..color = live ? HuntColors.seal : HuntColors.panelHi);
    canvas.drawCircle(c, 16.5 * u, _pen(live ? HuntColors.sealDark : _hull, 2.4 * u));
    _centred(
        canvas,
        _ink('${r.number}', _text(19 * u, weight: FontWeight.w800, color: live ? HuntColors.cream : HuntColors.parchment)),
        c);
    final name = _ink(
        r.revealed ? _twoLines(r.name) : 'Sealed',
        _text(14 * u,
            height: 1.08,
            weight: FontWeight.w700,
            color: live
                ? HuntColors.seal
                : r.revealed
                    ? HuntColors.parchment
                    : HuntColors.muted),
        maxWidth: plan.step * 0.97);
    name.paint(canvas, Offset(x - name.width / 2, 51 * u));
    name.dispose();
  }

  @override
  bool shouldRepaint(covariant _CoastPainter o) =>
      o.plan != plan ||
      o.rounds.length != rounds.length ||
      !setEquals(o.playing, playing) ||
      [for (final r in o.rounds) '${r.name}${r.revealed}'].join() !=
          [for (final r in rounds) '${r.name}${r.revealed}'].join();
}

void _palm(Canvas canvas, Offset at, double s) {
  canvas.save();
  canvas.translate(at.dx, at.dy);
  canvas.scale(s);
  canvas.drawPath(
      Path()
        ..moveTo(0, 60)
        ..quadraticBezierTo(-6, 20, 10, -6),
      _pen(const Color(0xFF5A3D20), 8));
  final leaf = Paint()..color = const Color(0xFF3D6833);
  for (final (cx, cy, x, y, bx, by) in const [
    (-34.0, -20.0, -48.0, 8.0, -22.0, -4.0),
    (30.0, -26.0, 50.0, 2.0, 24.0, -8.0),
    (-24.0, 4.0, -26.0, 34.0, -16.0, 12.0),
    (26.0, 4.0, 26.0, 34.0, 18.0, 12.0),
  ]) {
    canvas.drawPath(
        Path()
          ..moveTo(10, -6)
          ..relativeQuadraticBezierTo(cx, cy, x, y)
          ..quadraticBezierTo(10 + bx, -6 + by, 10, -6),
        leaf);
  }
  canvas.restore();
}

void _chest(Canvas canvas, Offset at, double s) {
  canvas.save();
  canvas.translate(at.dx, at.dy);
  canvas.scale(s);
  final ink = _pen(HuntColors.parchment, 3);
  void part(Path p, Color c) {
    canvas.drawPath(p, Paint()..color = c);
    canvas.drawPath(p, ink);
  }

  part(Path()..addRect(const Rect.fromLTWH(-26, 0, 52, 28)), _hull);
  part(
      Path()
        ..moveTo(-26, 0)
        ..quadraticBezierTo(-26, -19, 0, -19)
        ..quadraticBezierTo(26, -19, 26, 0)
        ..close(),
      const Color(0xFFD9A325));
  part(Path()..addRect(const Rect.fromLTWH(-5, -3, 10, 12)), _prize);
  canvas.restore();
}

class _GullsPainter extends CustomPainter {
  _GullsPainter(this.t, this.u) : super(repaint: t);
  final Animation<double> t;
  final double u;

  @override
  void paint(Canvas canvas, Size size) {
    for (final (start, y, beats) in const [(0.0, 0.17, 26), (-0.03, 0.21, 24), (0.5, 0.64, 25)]) {
      final x = ((t.value + start) % 1) * (size.width + 120 * u) - 60 * u;
      final bob = math.sin(t.value * 2 * math.pi * 6 + start * 9) * 8 * u;
      final flap = 0.65 + 0.35 * math.sin(t.value * 2 * math.pi * beats);
      canvas.save();
      canvas.translate(x, size.height * y + bob);
      canvas.scale(u, u * flap);
      canvas.drawPath(
          Path()
            ..moveTo(-18, 0)
            ..quadraticBezierTo(-8, -13, 0, 0)
            ..quadraticBezierTo(8, -13, 18, 0),
          _pen(Colors.white, 3.4));
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _GullsPainter o) => o.u != u;
}

// ---------------------------------------------------------------------- lane
/// One team's water: its wake, the gold of each finished round, the steps left
/// in the round it is playing, and its ship.
class _Lane extends StatelessWidget {
  const _Lane({
    required this.team,
    required this.position,
    required this.rounds,
    required this.best,
    required this.color,
    required this.plan,
    required this.h,
    required this.loop,
  });
  final TeamStanding team;
  final int position;
  final List<RoundInfo> rounds;
  final Map<int, int> best;
  final Color color;
  final _SeaPlan plan;
  final double h;
  final Animation<double> loop;

  @override
  Widget build(BuildContext context) {
    final size = math.min(math.min(h * 1.08, plan.step * 0.78), 96 * plan.u);
    final wobble = team.code.hashCode % 7;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: _sailed(team, rounds)),
      duration: const Duration(milliseconds: 1800),
      curve: Curves.easeInOutCubic,
      child: AnimatedBuilder(
        animation: loop,
        builder: (_, child) {
          final a = (loop.value + wobble / 7) * 2 * math.pi;
          return Transform.translate(
            offset: Offset(0, math.sin(a) * h * 0.012),
            child: Transform.rotate(angle: math.sin(a) * 0.045, alignment: Alignment.bottomCenter, child: child),
          );
        },
        child: RepaintBoundary(child: CustomPaint(size: Size(size, size * 0.9), painter: _ShipPainter(color, '$position'))),
      ),
      builder: (_, at, ship) => Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: RepaintBoundary(
              child: CustomPaint(painter: _LanePainter(at, team, rounds, best, color, plan)),
            ),
          ),
          Positioned(left: plan.x(at) - size / 2, top: h * 0.95 - size * 0.9, child: ship!),
        ],
      ),
    );
  }
}

class _LanePainter extends CustomPainter {
  _LanePainter(this.at, this.team, this.rounds, this.best, this.color, this.plan)
      : super(repaint: PaintingBinding.instance.systemFonts);
  final double at;
  final TeamStanding team;
  final List<RoundInfo> rounds;
  final Map<int, int> best;
  final Color color;
  final _SeaPlan plan;

  @override
  void paint(Canvas canvas, Size size) {
    final u = plan.u, h = size.height, step = plan.step;
    final y = h * 0.84;
    canvas.drawLine(Offset(0, h - 0.5), Offset(plan.coast - 10 * u, h - 0.5), _pen(_seaInk.withValues(alpha: 0.35), 1));
    if (at > 0) {
      canvas.drawLine(Offset(plan.x(0), y), Offset(plan.x(at), y), _pen(color.withValues(alpha: 0.8), 4.2 * u));
    }
    final font = math.min(h * 0.29, 30 * u);
    for (final (i, r) in rounds.indexed) {
      final p = _progressIn(team, r.number);
      final c = Offset(plan.x(i.toDouble()) + step * 0.385, h * 0.42);
      if (p.status == 'completed') {
        final top = p.score > 0 && p.score == best[r.number];
        final tp = _ink('${p.score}',
            _text(font, weight: FontWeight.w800, height: 1.1, color: top ? const Color(0xFF4D3206) : const Color(0xFF29501F)),
            maxWidth: step * 0.52);
        if (top) {
          final pill = RRect.fromRectAndRadius(
              Rect.fromCenter(center: c, width: tp.width + 13 * u, height: tp.height + 2 * u), Radius.circular(tp.height));
          canvas.drawRRect(pill, Paint()..color = _prize);
          canvas.drawRRect(pill, _pen(const Color(0xFF96690F), 1.6 * u));
        }
        _centred(canvas, tp, c);
        final b = Offset(plan.x(i + 1.0), y);
        canvas.drawCircle(b, 5.6 * u, Paint()..color = HuntColors.panel);
        canvas.drawCircle(b, 4 * u, Paint()..color = color);
      } else if (p.status == 'in_progress') {
        final gap = step / math.max(1, p.total);
        final dot = math.min(3.6 * u, gap * 0.34);
        for (var k = p.done + 1; k <= p.total; k++) {
          final o = Offset(plan.x(i + k / p.total), y);
          canvas.drawCircle(o, dot, Paint()..color = HuntColors.panel);
          canvas.drawCircle(o, dot, _pen(color, math.min(1.6 * u, dot * 0.5)));
        }
      } else if (i + 1 <= at) {
        // Passed without playing it (closed or skipped by the organisers).
        canvas.drawLine(c - Offset(7 * u, 0), c + Offset(7 * u, 0), _pen(HuntColors.muted.withValues(alpha: 0.6), 2 * u));
      }
    }
  }

  // A new Dashboard arrives every few seconds, so compare identity.
  @override
  bool shouldRepaint(covariant _LanePainter o) =>
      o.at != at || !identical(o.team, team) || o.plan != plan || o.color != color;
}

/// A little galleon with the team's colour on its mainsail and its place on it.
/// Aboard: the leader in a captain's hat at the stern and four crew on deck.
class _ShipPainter extends CustomPainter {
  // Painted text has to be redrawn when the web fonts arrive.
  _ShipPainter(this.color, this.label) : super(repaint: PaintingBinding.instance.systemFonts);
  final Color color;
  final String label;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 100);
    final ink = _pen(HuntColors.parchment, 2);
    void part(Path p, Color c, {bool line = true}) {
      canvas.drawPath(p, Paint()..color = c);
      if (line) canvas.drawPath(p, ink);
    }

    final mast = _pen(HuntColors.parchment, 3);
    canvas.drawLine(const Offset(40, 2), const Offset(40, 62), mast);
    canvas.drawLine(const Offset(68, 14), const Offset(68, 62), mast);
    canvas.drawLine(const Offset(88, 64), const Offset(100, 53), mast);
    part(Path()..addPolygon(const [Offset(40, 2), Offset(23, 7), Offset(40, 12)], true), color);
    part(
        Path()
          ..moveTo(24, 15)
          ..lineTo(56, 15)
          ..quadraticBezierTo(63, 28, 56, 41)
          ..lineTo(24, 41)
          ..quadraticBezierTo(31, 28, 24, 15)
          ..close(),
        color);
    part(
        Path()
          ..moveTo(62, 19)
          ..lineTo(80, 19)
          ..quadraticBezierTo(87, 30, 80, 41)
          ..lineTo(62, 41)
          ..quadraticBezierTo(68, 30, 62, 19)
          ..close(),
        HuntColors.panel);
    part(Path()..addRect(const Rect.fromLTWH(66, 27, 17, 7)), color, line: false);
    _crew(canvas);
    part(
        Path()
          ..moveTo(4, 54)
          ..lineTo(25, 54)
          ..lineTo(25, 63)
          ..lineTo(93, 62)
          ..quadraticBezierTo(87, 84, 71, 85)
          ..lineTo(27, 85)
          ..quadraticBezierTo(10, 82, 4, 54)
          ..close(),
        _hull);
    canvas.drawLine(const Offset(11, 69.5), const Offset(87, 69.5), _pen(const Color(0xFFD9A325), 2));
    for (final x in const [35.0, 50.0, 65.0]) {
      canvas.drawCircle(Offset(x, 77), 2.8, Paint()..color = _prize);
    }
    _centred(canvas, _ink(label, _text(23, weight: FontWeight.w800, height: 1, color: Colors.white), maxWidth: 26),
        const Offset(43, 28.5));
    canvas.restore();
  }

  static const _skins = [Color(0xFFC98B5E), Color(0xFFE3B083), Color(0xFF8F5A36), Color(0xFFD49A6A)];
  static const _shirts = [Color(0xFFF7EBCB), Color(0xFFD9A325), Color(0xFFF7EBCB), Color(0xFFD9A325)];

  /// Drawn before the hull, which hides everyone's legs.
  void _crew(Canvas canvas) {
    final line = _pen(HuntColors.parchment, 1.3);
    void person(double x, double head, double r, Color skin, Color shirt) {
      final body = RRect.fromRectAndCorners(Rect.fromLTRB(x - r * 1.25, head + r * 0.8, x + r * 1.25, head + r * 5),
          topLeft: Radius.circular(r), topRight: Radius.circular(r));
      canvas.drawRRect(body, Paint()..color = shirt);
      canvas.drawRRect(body, line);
      canvas.drawCircle(Offset(x, head), r, Paint()..color = skin);
      canvas.drawCircle(Offset(x, head), r, line);
    }

    // Four members, each in a bandana of the team's colour.
    for (var i = 0; i < 4; i++) {
      final x = 33.5 + i * 15.5, head = i.isEven ? 47.5 : 49.0;
      person(x, head, 5.8, _skins[i], _shirts[i]);
      if (kChristmas) {
        _santaHat(canvas, Offset(x, head), 5.8, 1.1);
        continue;
      }
      final scarf = Path()
        ..addArc(Rect.fromCircle(center: Offset(x, head), radius: 6), math.pi, math.pi)
        ..close();
      canvas.drawPath(scarf, Paint()..color = color);
      canvas.drawPath(scarf, line);
    }

    // The leader: taller, on the raised stern, coat in the team's colour.
    const x = 13.0, head = 32.0;
    person(x, head, 6.6, _skins[1], color);
    canvas.drawLine(const Offset(x, head + 8), const Offset(x, 54), _pen(_prize, 2.4));
    if (kChristmas) return _santaHat(canvas, const Offset(x, head), 7.6, 1.4);
    final hat = Path()
      ..moveTo(x - 12, head - 1)
      ..quadraticBezierTo(x - 8, head - 6, x - 6.5, head - 10)
      ..quadraticBezierTo(x, head - 15, x + 6.5, head - 10)
      ..quadraticBezierTo(x + 8, head - 6, x + 12, head - 1)
      ..quadraticBezierTo(x, head - 5, x - 12, head - 1)
      ..close();
    canvas.drawPath(hat, Paint()..color = HuntColors.parchment);
    canvas.drawPath(hat, _pen(_prize, 1.6));
  }

  @override
  bool shouldRepaint(covariant _ShipPainter o) => o.color != color || o.label != label;
}

/// Coins that jump off the ship and fly to the team's gold when a round is done.
class _CoinsPainter extends CustomPainter {
  _CoinsPainter(this.a, this.from, this.u) : super(repaint: a);
  final Animation<double> a;
  final double from;
  final double u;

  static final _coins = List.generate(16, (i) {
    final r = math.Random(i * 97 + 5);
    return (dx: r.nextDouble() * 150 - 75, dy: 18 + r.nextDouble() * 75, late: i * 0.022, size: 9 + r.nextDouble() * 4);
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (a.value <= 0 || a.value >= 1) return;
    final start = Offset(from, size.height * 0.5);
    final end = Offset(size.width - 110 * u, size.height * 0.4);
    for (final c in _coins) {
      final t = ((a.value - c.late) / 0.64).clamp(0.0, 1.0);
      if (t <= 0 || t >= 1) continue;
      final up = start + Offset(c.dx * u, -c.dy * u);
      final pos = t < 0.35
          ? Offset.lerp(start, up, Curves.easeOut.transform(t / 0.35))!
          : Offset.lerp(up, end, Curves.easeInOut.transform((t - 0.35) / 0.65))!;
      final r = c.size * u;
      // Spinning: the face narrows and widens.
      final face = Rect.fromCenter(
          center: pos, width: 2 * r * (0.35 + 0.65 * math.cos(t * 14 + c.dx).abs()), height: 2 * r);
      canvas.drawOval(face, Paint()..color = _prize);
      canvas.drawOval(face, _pen(const Color(0xFF8E6210), 1.8 * u));
    }
  }

  @override
  bool shouldRepaint(covariant _CoinsPainter o) => o.from != from || o.u != u;
}

// -------------------------------------------------------------------- ribbon
/// "Lost Compass finished Shifting Maze, +433": a notice across the sea that
/// leaves the headings and the leaders in view.
class _Ribbon extends StatelessWidget {
  const _Ribbon({super.key, required this.event, required this.anim, required this.u});
  final _Event event;
  final Animation<double> anim;
  final double u;

  @override
  Widget build(BuildContext context) {
    final m = event.moment!;
    final card = Container(
      width: 900 * u,
      padding: EdgeInsets.all(6 * u),
      decoration: BoxDecoration(
        color: HuntColors.panelHi,
        border: Border.all(color: HuntColors.goldDark, width: 3 * u),
        boxShadow: [BoxShadow(color: _shade.withValues(alpha: 0.5), blurRadius: 44 * u, offset: Offset(0, 14 * u))],
      ),
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: 32 * u, vertical: 14 * u),
        decoration:
            BoxDecoration(border: Border.all(color: HuntColors.goldDark.withValues(alpha: 0.6), width: 1.2 * u)),
        child: Row(children: [
          CustomPaint(size: Size(132 * u, 119 * u), painter: _ShipPainter(m.color, '${m.place}')),
          SizedBox(width: 28 * u),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(event.team, maxLines: 1, style: _title(39 * u, color: m.color, height: 1.25))),
                if (event.title.isNotEmpty)
                  FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(event.title, maxLines: 1, style: _text(25 * u, weight: FontWeight.w600))),
                if (event.detail.isNotEmpty)
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(children: [
                      Icon(Icons.arrow_upward_rounded, color: HuntColors.forest, size: 27 * u),
                      SizedBox(width: 6 * u),
                      Text(event.detail, style: _text(25 * u, color: HuntColors.forest, weight: FontWeight.w800)),
                    ]),
                  ),
              ],
            ),
          ),
          if (m.gold > 0) ...[
            SizedBox(width: 20 * u),
            GoldCoin(size: 50 * u),
            SizedBox(width: 10 * u),
            Text('+${m.gold}', style: _text(54 * u, color: HuntColors.gold, weight: FontWeight.w800, height: 1.1)),
          ],
        ]),
      ),
    );
    return IgnorePointer(
      child: Align(
        alignment: const Alignment(0.12, 0.32),
        child: AnimatedBuilder(
          animation: anim,
          child: card,
          builder: (_, child) {
            final t = anim.value;
            final enter = Curves.easeOutCubic.transform((t / 0.1).clamp(0.0, 1.0));
            final exit = Curves.easeInCubic.transform(((t - 0.9) / 0.1).clamp(0.0, 1.0));
            return Opacity(
              opacity: (enter * (1 - exit)).clamp(0.0, 1.0),
              child: Transform.translate(
                offset: Offset(0, 36 * u * exit),
                child: Transform.scale(scaleX: 0.05 + 0.95 * enter, child: child),
              ),
            );
          },
        ),
      ),
    );
  }
}
