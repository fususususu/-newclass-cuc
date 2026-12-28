import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'orbit_period.dart';

const _tau = math.pi * 2;
const _ink = Color(0xff041122);
const _ice = Color(0xffeafcff);

double launchRamp(double t, double start, double end) {
  final u = ((t - start) / (end - start)).clamp(0.0, 1.0);
  return u * u * (3 - 2 * u);
}

Color _alpha(Color color, double opacity) =>
    color.withValues(alpha: opacity.clamp(0.0, 1.0));

/// 背景图在不同屏幕上保持比例，星门和投影光柱始终以同一张底图为参照。
class OrbitLayout {
  OrbitLayout(Size size) {
    const aspect = 841 / 1870;
    final width = math.max(
      size.height * aspect,
      math.min(size.width, size.height * .565),
    );
    final height = width / aspect;
    art = Rect.fromLTWH(
      (size.width - width) / 2,
      (size.height - height) * .56,
      width,
      height,
    );
    center = Offset(size.width / 2, art.top + height * .449);
    shore = art.top + height * .739;
    radius = math.min(
      math.min(width * .286, size.width * .294),
      size.height * .157,
    );
  }
  late final Rect art;
  late final Offset center;
  late final double radius, shore;
}

class _Dust {
  _Dust(math.Random rng)
    : a = rng.nextDouble() * _tau,
      length = .58 + 1.8 * rng.nextDouble(),
      phase = rng.nextDouble(),
      light = rng.nextDouble();
  final double a, length, phase, light;
}

class _Orbit {
  _Orbit(double angle, double tilt)
    : ca = math.cos(angle),
      sa = math.sin(angle),
      ct = math.cos(tilt),
      st = math.sin(tilt);
  final double ca, sa, ct, st;

  // 将各自平面上的圆投影到透视相机，近侧与远侧的光迹和速度随深度变化。
  Offset project(double r, double t, [double depth = 0]) {
    final u = r * math.cos(t), v = r * math.sin(t);
    final y = v * ct - depth * st, z = v * st + depth * ct;
    final scale = 4.2 / (4.2 - z);
    return Offset((u * ca - y * sa) * scale, (u * sa + y * ca) * scale);
  }
}

/// 只让画布重绘。首页、星空底图和文字排版不参与星门逐帧计算。
class OrbitPainter extends CustomPainter {
  OrbitPainter(this.time, this.period) : super(repaint: time);
  final Animation<double> time;
  final OrbitPeriod period;
  static final _dust = _particles();

  static List<_Dust> _particles() {
    final rng = math.Random(715);
    return List.generate(76, (_) => _Dust(rng), growable: false);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final frame = OrbitLayout(size);
    final t = time.value;
    final c = frame.center, r = frame.radius;
    final primary = period.primary, secondary = period.secondary;
    final draw = Paint()..isAntiAlias = true;
    final arrival = launchRamp(t, .015, .32);
    final wake = launchRamp(t, .07, .47);
    final release = launchRamp(t, .86, 1);
    final flare = math.sin(math.pi * launchRamp(t, .11, .51));
    final angle = period.index * .58;

    void streak(Offset from, Offset to, Color tint, double px) {
      draw
        ..shader = null
        ..color = tint
        ..style = PaintingStyle.stroke
        ..strokeWidth = px
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(from, to, draw);
    }

    void halo(Offset p, double width, Color tint, double power) {
      if (width < .01 || power < .005) return;
      draw
        ..style = PaintingStyle.fill
        ..color = Colors.white
        ..shader = ui.Gradient.radial(
          p,
          width,
          [_alpha(tint, power), _alpha(tint, power * .48), _alpha(tint, 0)],
          const [0, .22, 1],
        );
      canvas.drawCircle(p, width, draw);
      draw.shader = null;
    }

    // 来自湖面的脉冲，经过全部轨环后形成星核。
    final beam = Offset(c.dx, ui.lerpDouble(frame.shore, c.dy, arrival)!);
    final platform = Offset(c.dx, frame.shore);
    final ray = Paint()
      ..shader = ui.Gradient.linear(
        Offset(c.dx - 5, 0),
        Offset(c.dx + 5, 0),
        [
          _alpha(primary, 0),
          _alpha(primary, .26),
          _alpha(_ice, .86),
          _alpha(primary, .26),
          _alpha(primary, 0),
        ],
        const [0, .42, .5, .58, 1],
      );
    canvas.drawRect(Rect.fromLTRB(c.dx - 5, c.dy, c.dx + 5, frame.shore), ray);
    halo(platform, r * (.20 + .25 * arrival), primary, .42 * (1 - t));
    if (arrival < 1) {
      halo(beam, r * .19, primary, .94);
      streak(
        beam,
        Offset(c.dx, math.min(beam.dy + r * .4, frame.shore)),
        _ice,
        1.8,
      );
    }
    halo(c, r * 1.33, primary, .075 + .18 * flare);
    final push = launchRamp(t, .02, .52);
    for (final p in _dust) {
      final phase = (p.phase + .15 * t + push * .44) % 1;
      final distance = r * (.29 + p.length * phase * phase);
      final heading = p.a + angle + t * .025;
      final unit = Offset(math.cos(heading), math.sin(heading));
      final opacity =
          (.28 + .6 * p.light) *
          math.sin(phase * math.pi) *
          (.28 + .68 * flare);
      final head = c + unit * distance;
      final tail = head - unit * (.6 + flare * phase * phase * 22);
      streak(
        tail,
        head,
        _alpha(p.light > .65 ? _ice : primary, opacity),
        .45 + p.light * .8,
      );
    }
    // 水面出现相应的细小反光。只画新光线，不对底图作逐帧变形。
    for (var i = 0; i < 15; i++) {
      final delta = i + 1.0;
      final phase = i * 1.53 + t * 8;
      final center = Offset(
        c.dx + math.sin(phase) * delta * .42,
        frame.shore + r * delta * .085,
      );
      final unit = Offset(1 + .48 * delta * (1 + math.cos(phase)), 0);
      streak(
        center - unit,
        center + unit,
        _alpha(primary, .22 * (1 - i / 16) * wake),
        .8,
      );
    }

    canvas.save();
    canvas.translate(c.dx, c.dy);
    final scale =
        r *
        (.23 +
            .77 * Curves.easeOutCubic.transform(launchRamp(t, .05, .52)) +
            .045 * release);
    canvas.scale(scale);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.butt;
    void arc(
      _Orbit track,
      double radius,
      double first,
      double length,
      double width,
      Color color, {
      double depth = 0,
      int? steps,
    }) {
      if (length.abs() < .001 || color.a < .004) return;
      final n = steps ?? math.max(3, (length.abs() * 13).ceil());
      final path = Path();
      for (var i = 0; i <= n; i++) {
        final v = track.project(radius, first + length * i / n, depth);
        if (i == 0) {
          path.moveTo(v.dx, v.dy);
        } else {
          path.lineTo(v.dx, v.dy);
        }
      }
      stroke
        ..color = color
        ..strokeWidth = width / scale;
      canvas.drawPath(path, stroke);
    }

    void beacon(Offset p, Color color, double size) {
      halo(p, size * 4.5, color, .65);
      canvas.drawCircle(p, size, Paint()..color = _ice);
      streak(
        p - Offset(size * 4, 0),
        p + Offset(size * 4, 0),
        _alpha(color, .86),
        .5 / scale,
      );
    }

    final orbit = _Orbit(
      -.38 + .11 * math.cos(angle) + .15 * t,
      1.25 + .11 * math.sin(angle) - .16 * wake,
    );
    final satellite = angle + 4.2 * t + 1.35 * arrival;
    arc(orbit, 1.38, 0, _tau, .7, _alpha(primary, .48 * wake));
    arc(orbit, 1.38, satellite - 1.24, 1.24, 1.15, _alpha(primary, .92 * wake));
    if (wake > .18) beacon(orbit.project(1.38, satellite), primary, .017);
    final orbitB = _Orbit(
      .68 + .05 * math.sin(angle) - .13 * t,
      1.10 + .10 * math.cos(angle),
    );
    arc(orbitB, 1.27, 0, _tau, .48, _alpha(secondary, .42 * wake));
    arc(orbitB, 1.27, -satellite, .78, 1.1, _alpha(secondary, .8 * wake));
    if (wake > .26) beacon(orbitB.project(1.27, -satellite), secondary, .012);
    final swing = 1 - launchRamp(t, .06, .57);
    final dial = _Orbit(-.33 + angle * .1 + .3 * t, .09 + 1.22 * swing);
    final rotation = 1.5 * swing + .40 * t + angle;
    final light = launchRamp(t, .05, .26);

    // 具有厚度的环形舱段。每段都按三维位置投影，一次提交所有金属表面。
    final vertices = <Offset>[];
    final colors = <Color>[];
    void facet(Offset a, Offset b, Offset c, Offset d, Color near, Color far) {
      vertices.addAll([a, b, c, a, c, d]);
      colors.addAll([near, near, far, near, far, far]);
    }

    for (int segment = 0; segment < 14; segment++) {
      final start = segment * _tau / 14 + rotation;
      final span = _tau / 14 - .033;
      for (int j = 0; j < 5; j++) {
        final a = start + j * span / 5, b = a + span / 5;
        final glint = math
            .pow(.5 + .5 * math.cos(a * 2 + .66 - t * 3.5), 5)
            .toDouble();
        final edge = Color.lerp(primary, _ice, .6 * glint)!;
        final f0 = dial.project(1.014, a), f1 = dial.project(1.014, b);
        final back0 = dial.project(1.014, a, -.066),
            back1 = dial.project(1.014, b, -.066);
        final inner0 = dial.project(.948, a), inner1 = dial.project(.948, b);
        facet(
          f0,
          f1,
          back1,
          back0,
          _alpha(edge, .45 * light),
          _alpha(_ink, .92 * light),
        );
        facet(
          f0,
          f1,
          inner1,
          inner0,
          _alpha(edge, (.14 + .61 * glint) * light),
          _alpha(period.sky, .88 * light),
        );
      }
      final fire = segment.isEven ? primary : secondary;
      arc(dial, 1.014, start, span, .75, _alpha(primary, .70 * light));
      arc(
        dial,
        .968,
        start + .021,
        span * (segment.isEven ? 0.74 : .36),
        1.46,
        _alpha(fire, .87 * light),
      );
    }
    final mesh = ui.Vertices(ui.VertexMode.triangles, vertices, colors: colors);
    canvas.drawVertices(mesh, BlendMode.srcOver, Paint());
    mesh.dispose();
    arc(
      dial,
      .923,
      rotation * 2,
      _tau * light,
      .85,
      _alpha(primary, .92 * light),
    );
    final phase = angle * .2 - t * .36;
    for (var i = 0; i < 72; i++) {
      final a = phase + i * _tau / 72;
      final main = i % 6 == 0;
      streak(
        dial.project(.891, a),
        dial.project(main ? 0.841 : .872, a),
        _alpha(main ? _ice : primary, (main ? 0.93 : .57) * light),
        (main ? 1.1 : .65) / scale,
      );
    }
    for (var i = 0; i < 7; i++) {
      final a = i * _tau / 7 - math.pi / 2 - phase;
      final current = i == period.index;
      final p = dial.project(1.074, a);
      if (current) halo(p, .088, secondary, .78 * light);
      canvas.drawCircle(
        p,
        current ? 0.026 : .012,
        Paint()..color = _alpha(current ? _ice : primary, .91 * light),
      );
    }
    final faceReveal = launchRamp(t, .16, .46);
    final inner = Paint()
      ..shader = ui.Gradient.radial(
        Offset.zero,
        .805,
        [
          _alpha(_ink, .96 * faceReveal),
          _alpha(period.sky, .94 * faceReveal),
          _alpha(primary, .17 * faceReveal),
        ],
        const [0, .84, 1],
      );
    canvas.drawCircle(Offset.zero, .805, inner);
    final front = _Orbit(0, 0);
    arc(
      front,
      .79,
      -math.pi / 2,
      _tau * faceReveal,
      1,
      _alpha(_ice, .68 * faceReveal),
    );
    arc(
      front,
      .748,
      angle + 1.25 * t,
      1.1,
      1.5,
      _alpha(primary, .79 * faceReveal),
    );
    arc(
      front,
      .748,
      angle + math.pi + 1.25 * t,
      1.1,
      1.5,
      _alpha(primary, .79 * faceReveal),
    );
    final scan = launchRamp(t, .26, .79);
    final highlight = front.project(.806, -math.pi / 2 + _tau * scan);
    if (scan > 0 && scan < 1) {
      arc(
        front,
        .806,
        -math.pi / 2 + _tau * scan - 1.25,
        1.25,
        2,
        _alpha(primary, .75),
      );
      beacon(highlight, primary, .021);
    }
    halo(Offset.zero, .55, primary, .82 * flare * (1 - faceReveal));
    canvas.restore();
  }

  @override
  bool shouldRepaint(OrbitPainter old) =>
      old.period != period || old.time != time;
}
