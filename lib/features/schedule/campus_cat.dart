import 'dart:convert';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../core/schedule/today_agenda.dart';

enum CatScene {
  bag('背书包去上课'),
  reading('上课中 · 认真听讲'),
  desk('趴桌等下课'),
  study('自习中 · 记笔记'),
  stretch('早起伸懒腰'),
  wave('举爪打招呼'),
  play('扑毛线球'),
  asleep('打个盹'),
  meal('抱饭盒'),
  battery('电量告急'),
  night('戴睡帽睡觉'),
  vacation('墨镜度假');

  const CatScene(this.label);
  final String label;

  static CatScene forDay(
    DateTime now,
    TodayAgenda? agenda, {
    required bool vacation,
  }) {
    final lesson = agenda?.focus;
    if (lesson?.status == LessonStatus.active) {
      return lesson!.minutesLeft! <= 10 ? desk : reading;
    }
    if (lesson != null && lesson.minutesLeft! <= 60) return bag;
    if (now.hour >= 21 || now.hour < 6) return night;
    if (vacation && lesson == null) return CatScene.vacation;
    return switch (now.hour) {
      6 || 7 => stretch,
      11 || 12 || 17 || 18 => meal,
      14 || 15 || 16 || 19 || 20 => study,
      _ => asleep,
    };
  }
}

enum CatRole {
  ginger('橘子', 0, Color(0xffffb14d), Color(0xffdd682a)),
  silver('银渐层', 3, Color(0xffc4d3e2), Color(0xff74889e)),
  calico('三花', 7, Color(0xfffff5dc), Color(0xffdd8035)),
  cocoa('暹罗', 15, Color(0xffe4b78f), Color(0xff815342)),
  snow('雪团', 25, Color(0xfffff9f1), Color(0xffb0c2d5)),
  peach('蜜桃橘', 40, Color(0xffffba91), Color(0xffd56b68));

  const CatRole(this.label, this.cost, this.coat, this.mark);
  final String label;
  final int cost;
  final Color coat;
  final Color mark;
}

enum CatWeather {
  umbrella('撑起小伞'),
  fan('摇扇纳凉'),
  sun('晒太阳'),
  scarf('围上围巾');

  const CatWeather(this.label);
  final String label;
}

enum CatFestival {
  ribbon('节日蝴蝶结'),
  lantern('新年小灯笼'),
  flower('教师节小花'),
  moon('中秋玉兔耳饰'),
  leaf('端午粽子发夹');

  const CatFestival(this.label);
  final String label;
}

class CampusCat extends StatelessWidget {
  const CampusCat(
    this.scene, {
    super.key,
    this.size = 62,
    this.active = true,
    this.role = CatRole.ginger,
    this.weather,
    this.festival,
    this.petted = false,
  });
  final CatScene scene;
  final double size;
  final bool active;
  final CatRole role;
  final CatWeather? weather;
  final CatFestival? festival;
  final bool petted;

  @override
  Widget build(BuildContext context) {
    final motion =
        active &&
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled;
    final child = CustomPaint(
      key: ValueKey((scene, role, weather, festival, petted)),
      size: Size.square(size),
      painter: _CatArt(scene, role, weather, festival, petted),
    );
    return Semantics(
      label: [
        role.label,
        scene.label,
        ?weather?.label,
        ?festival?.label,
      ].join('，'),
      image: true,
      child: RepaintBoundary(
        child: motion
            ? AnimatedSwitcher(
                duration: const Duration(milliseconds: 280),
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: ScaleTransition(
                    scale: Tween(begin: .84, end: 1.0).animate(animation),
                    child: child,
                  ),
                ),
                child: child,
              )
            : child,
      ),
    );
  }
}

// Both launchers can change poses offline without starting a Flutter engine.
// Keep only one coat's small PNGs in memory, independent of the account.
const widgetCatScenes = [
  CatScene.bag,
  CatScene.reading,
  CatScene.desk,
  CatScene.study,
  CatScene.stretch,
  CatScene.asleep,
  CatScene.meal,
  CatScene.night,
  CatScene.vacation,
];
CatRole? _cachedRole;
Map<String, String>? _cachedArt;

Future<Map<String, String>> widgetCatArt(CatRole role) async {
  if (_cachedRole == role && _cachedArt != null) return _cachedArt!;
  final art = <String, String>{};
  const size = 144;
  for (final scene in widgetCatScenes) {
    final recorder = ui.PictureRecorder();
    _CatArt(
      scene,
      role,
      null,
      null,
      false,
    ).paint(Canvas(recorder), const Size.square(144));
    final picture = recorder.endRecording();
    ui.Image? image;
    try {
      image = await picture.toImage(size, size);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes != null) {
        art[scene.name] = base64Encode(
          bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
        );
      }
    } finally {
      image?.dispose();
      picture.dispose();
    }
  }
  _cachedRole = role;
  return _cachedArt = Map.unmodifiable(art);
}

class _CatArt extends CustomPainter {
  const _CatArt(
    this.scene,
    this.role,
    this.weather,
    this.festival,
    this.petted,
  );
  final CatScene scene;
  final CatRole role;
  final CatWeather? weather;
  final CatFestival? festival;
  final bool petted;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 100);
    const ink = Color(0xff573422), cream = Color(0xfffff5dc);
    final ginger = role.coat;
    const red = Color(0xffe74b4a),
        gold = Color(0xffffd355),
        rust = Color(0xffdd682a),
        green = Color(0xff74c3a8),
        blue = Color(0xff829ddd);
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    void draw(Path p, Color? fill, [double stroke = 3]) {
      if (fill != null) {
        canvas.drawPath(
          p,
          paint
            ..color = fill
            ..style = PaintingStyle.fill,
        );
      }
      if (stroke > 0) {
        canvas.drawPath(
          p,
          paint
            ..color = ink
            ..strokeWidth = stroke
            ..style = PaintingStyle.stroke,
        );
      }
    }

    void oval(
      double x,
      double y,
      double w,
      double h,
      Color c, [
      double stroke = 0,
    ]) => draw(
      Path()
        ..addOval(Rect.fromCenter(center: Offset(x, y), width: w, height: h)),
      c,
      stroke,
    );
    void box(double x, double y, double w, double h, Color c, [double r = 6]) =>
        draw(
          Path()..addRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(x, y, w, h),
              Radius.circular(r),
            ),
          ),
          c,
        );
    final sleepy =
        scene == CatScene.desk ||
        scene == CatScene.asleep ||
        scene == CatScene.night;
    if (weather == CatWeather.umbrella) {
      draw(
        Path()
          ..moveTo(50, 2)
          ..lineTo(50, 9),
        null,
      );
      draw(
        Path()
          ..moveTo(4, 24)
          ..cubicTo(7, -3, 93, -3, 96, 24)
          ..quadraticBezierTo(81, 16, 66, 24)
          ..quadraticBezierTo(50, 16, 34, 24)
          ..quadraticBezierTo(19, 16, 4, 24)
          ..close(),
        blue,
      );
      draw(
        Path()
          ..moveTo(34, 24)
          ..quadraticBezierTo(35, 5, 50, 4)
          ..quadraticBezierTo(65, 5, 66, 24)
          ..quadraticBezierTo(50, 16, 34, 24),
        cream,
        2,
      );
      canvas.translate(8, 17);
      canvas.scale(.84);
    }
    oval(50, 91, 84, 10, const Color(0x24523222));
    if (scene == CatScene.bag) {
      box(5, 42, 39, 45, green, 12);
      box(4, 61, 22, 22, cream);
    }
    oval(51, 70, 55, 43, ginger, 3);
    oval(51, 76, 37, 30, cream);
    canvas.save();
    if (sleepy) canvas.translate(0, 12);
    if (scene == CatScene.bag) canvas.translate(6, 0);
    if (scene == CatScene.stretch || scene == CatScene.play) {
      canvas.translate(50, 50);
      canvas.rotate(scene == CatScene.stretch ? -.12 : .15);
      canvas.translate(-50, -50);
    }
    draw(
      Path()
        ..moveTo(17, 37)
        ..quadraticBezierTo(15, 2, 24, 11)
        ..lineTo(39, 22)
        ..quadraticBezierTo(49, 19, 61, 22)
        ..lineTo(77, 10)
        ..quadraticBezierTo(85, 7, 83, 37)
        ..cubicTo(102, 77, -2, 77, 17, 37)
        ..close(),
      ginger,
    );
    draw(
      Path()
        ..moveTo(22, 31)
        ..lineTo(23, 18)
        ..lineTo(33, 26)
        ..close()
        ..moveTo(67, 26)
        ..lineTo(77, 18)
        ..lineTo(78, 31)
        ..close(),
      const Color(0xffed8261),
      0,
    );
    if (role == CatRole.calico) {
      oval(32, 35, 25, 20, role.mark);
      oval(69, 34, 21, 18, const Color(0xff716367));
    } else if (role == CatRole.cocoa) {
      oval(50, 45, 50, 32, role.mark);
    } else {
      for (final x in [41.0, 50.0, 59.0]) {
        oval(x, 27, 4, x == 50 ? 12 : 8, role.mark);
      }
    }
    oval(50, 54, 36, 20, cream);
    for (final x in [35.0, 65.0]) {
      if (petted) {
        draw(
          Path()
            ..moveTo(x - 5, 43)
            ..relativeQuadraticBezierTo(5, -7, 10, 0),
          null,
        );
      } else if (sleepy) {
        draw(
          Path()
            ..moveTo(x - 5, 42)
            ..relativeQuadraticBezierTo(5, 6, 10, 0),
          null,
        );
      } else {
        oval(x, 42, 6.5, 9, ink);
        oval(x - 1, 40, 2.3, 2.3, cream);
      }
      oval(x < 50 ? 26 : 74, 50, 10, 5, const Color(0xfffa8770));
    }
    draw(
      Path()
        ..moveTo(43, 52)
        ..quadraticBezierTo(47, 56, 50, 50)
        ..quadraticBezierTo(53, 56, 57, 52),
      null,
      2,
    );
    oval(50, 48, 5, 3.5, ink);
    draw(
      Path()
        ..moveTo(19, 48)
        ..lineTo(10, 46)
        ..moveTo(19, 53)
        ..lineTo(11, 55)
        ..moveTo(81, 48)
        ..lineTo(90, 46)
        ..moveTo(81, 53)
        ..lineTo(89, 55),
      null,
      2,
    );
    if (scene == CatScene.vacation) {
      box(21, 34, 25, 15, ink);
      box(54, 34, 25, 15, ink);
      draw(
        Path()
          ..moveTo(46, 39)
          ..lineTo(54, 39),
        null,
      );
      for (final x in [26.0, 59.0]) {
        oval(x + 2, 39, 6, 3, cream);
      }
    }
    if (scene == CatScene.night) {
      draw(
        Path()
          ..moveTo(31, 17)
          ..quadraticBezierTo(60, -17, 90, 19)
          ..quadraticBezierTo(69, 12, 68, 26)
          ..close(),
        blue,
      );
      box(29, 15, 43, 11, cream);
      oval(89, 19, 12, 12, cream, 2);
    }
    switch (festival) {
      case CatFestival.lantern:
        box(23, 7, 13, 22, gold, 3);
        oval(29, 17, 24, 17, red, 2);
        oval(29, 17, 9, 16, gold, 1);
      case CatFestival.flower:
        for (final x in [23.0, 34.0]) {
          for (final y in [14.0, 25.0]) {
            oval(x, y, 14, 14, red, 1.5);
          }
        }
        oval(28.5, 19.5, 12, 12, gold, 2);
      case CatFestival.ribbon:
        draw(
          Path()
            ..moveTo(33, 22)
            ..quadraticBezierTo(9, 0, 17, 29)
            ..quadraticBezierTo(18, 32, 33, 23)
            ..quadraticBezierTo(57, 39, 48, 15)
            ..quadraticBezierTo(46, 11, 33, 22),
          red,
          2,
        );
        oval(33, 22, 10, 10, gold, 2);
      case CatFestival.moon:
        oval(25, 13, 8, 20, cream, 2);
        oval(36, 13, 8, 20, cream, 2);
        oval(31, 24, 24, 16, cream, 2);
        for (final x in [26.0, 36.0]) {
          oval(x, 24, 3, 4, ink);
        }
        oval(31, 27, 3, 2, red);
      case CatFestival.leaf:
        draw(
          Path()
            ..moveTo(16, 28)
            ..quadraticBezierTo(27, -7, 42, 26)
            ..quadraticBezierTo(31, 35, 16, 28),
          green,
          2,
        );
        draw(
          Path()
            ..moveTo(20, 20)
            ..lineTo(36, 29)
            ..moveTo(29, 25)
            ..lineTo(38, 19),
          null,
          2,
        );
      case null:
        break;
    }
    if (petted) {
      draw(
        Path()
          ..moveTo(77, 28)
          ..cubicTo(55, 14, 71, 5, 77, 14)
          ..cubicTo(83, 5, 99, 14, 77, 28),
        red,
        2,
      );
    }
    canvas.restore();
    switch (scene) {
      case CatScene.reading:
        draw(
          Path()
            ..moveTo(19, 59)
            ..lineTo(50, 65)
            ..lineTo(81, 59)
            ..lineTo(81, 85)
            ..lineTo(50, 91)
            ..lineTo(19, 85)
            ..close(),
          green,
        );
        draw(
          Path()
            ..moveTo(50, 65)
            ..lineTo(50, 89),
          null,
        );
      case CatScene.study:
        box(20, 65, 58, 25, cream, 3);
        for (final y in [72.0, 78.0, 84.0]) {
          box(30, y, 18, 1, blue, 1);
        }
        draw(
          Path()
            ..moveTo(52, 84)
            ..lineTo(56, 73)
            ..lineTo(77, 56)
            ..lineTo(84, 63)
            ..lineTo(63, 81)
            ..close(),
          gold,
          2,
        );
        oval(55, 81, 4, 4, ink);
      case CatScene.play:
        draw(
          Path()
            ..moveTo(5, 89)
            ..cubicTo(25, 68, 31, 104, 47, 82),
          null,
          2,
        );
        oval(50, 79, 31, 31, red, 2);
        for (final y in [69.0, 76.0, 83.0]) {
          draw(
            Path()
              ..moveTo(39, y)
              ..relativeQuadraticBezierTo(10, -3, 21, 6),
            null,
            1.5,
          );
        }
      case CatScene.wave || CatScene.stretch:
        for (final x in [if (scene == CatScene.stretch) 13.0, 87.0]) {
          oval(x, 51, 20, 28, cream, 2.5);
          oval(x, 55, 11, 9, red);
          for (final dx in [-5.0, 0.0, 5.0]) {
            oval(x + dx, dx == 0 ? 43 : 46, 4, 5, red);
          }
        }
      case CatScene.meal:
        box(24, 65, 52, 23, rust);
        box(21, 61, 58, 9, cream);
        oval(50, 78, 12, 8, cream);
      case CatScene.battery:
        box(24, 64, 50, 23, cream);
        box(74, 70, 6, 11, ink, 2);
        box(29, 69, 9, 13, rust, 2);
      case CatScene.desk:
        box(6, 79, 88, 11, ginger);
      case CatScene.asleep || CatScene.night:
        box(15, 77, 70, 14, scene == CatScene.night ? blue : green);
      case CatScene.bag:
        draw(
          Path()
            ..moveTo(27, 56)
            ..lineTo(38, 82),
          null,
          5,
        );
      case CatScene.vacation:
        box(29, 63, 42, 18, green);
        box(43, 63, 14, 18, cream);
    }
    switch (weather) {
      case CatWeather.sun:
        oval(11, 18, 14, 14, gold, 1.5);
        for (final sign in [-1.0, 1.0]) {
          draw(
            Path()
              ..moveTo(11, 18 + 10 * sign)
              ..relativeLineTo(0, 4 * sign)
              ..moveTo(11 + sign * 7, 10)
              ..relativeLineTo(sign * 2, -3),
            null,
            2,
          );
        }
      case CatWeather.scarf:
        final y = sleepy ? 73.0 : 61.0;
        box(61, y, 13, 21, red, 4);
        box(23, y, 54, 10, red);
        box(58, y, 13, 11, gold, 4);
      case CatWeather.fan:
        draw(
          Path()
            ..moveTo(65, 86)
            ..lineTo(83, 67),
          null,
          4,
        );
        oval(83, 66, 29, 29, green, 2);
        draw(
          Path()
            ..moveTo(74, 76)
            ..lineTo(75, 62)
            ..moveTo(74, 76)
            ..lineTo(87, 62)
            ..moveTo(74, 76)
            ..lineTo(88, 74),
          null,
          2,
        );
      case CatWeather.umbrella:
        draw(
          Path()
            ..moveTo(97, 5)
            ..lineTo(97, 76)
            ..quadraticBezierTo(97, 92, 82, 84),
          null,
          4,
        );
      case null:
        break;
    }
    final holding = [
      CatScene.meal,
      CatScene.battery,
      CatScene.reading,
      CatScene.study,
      CatScene.play,
    ].contains(scene);
    final shift = holding ? 26.0 : 15.0;
    for (final x in [50 - shift, 50 + shift]) {
      oval(
        x,
        holding
            ? 77
            : sleepy
            ? 81
            : 86,
        16,
        12,
        cream,
        2.5,
      );
    }
  }

  @override
  bool shouldRepaint(_CatArt old) =>
      old.scene != scene ||
      old.role != role ||
      old.weather != weather ||
      old.festival != festival ||
      old.petted != petted;
}
