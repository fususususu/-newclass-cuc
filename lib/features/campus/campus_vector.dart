import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'campus_places.dart';
import 'hexi_plan.dart';

const campusCanvas = Size(campusMapWidth, campusMapHeight);
Rect mapBounds(Size viewport) => Alignment.center.inscribe(
  applyBoxFit(BoxFit.contain, campusCanvas, viewport).destination,
  Offset.zero & viewport,
);
Offset mapPoint(Rect area, CampusPlace place) =>
    area.topLeft + Offset(place.x * area.width, place.y * area.height);

Color mapColor(PlaceType type) => switch (type) {
  PlaceType.study => const Color(0xff265d80),
  PlaceType.residence => const Color(0xff845686),
  PlaceType.food => const Color(0xffa74c19),
  PlaceType.gate => const Color(0xff11624e),
  PlaceType.service => const Color(0xff6e4f30),
  PlaceType.road => const Color(0xff59645d),
  PlaceType.sport => const Color(0xff27704b),
  PlaceType.landscape => const Color(0xff116b85),
};

// Group in screen pixels so the touch area stays constant while zooming.
/// 大范围地点（田径场、球场、湖、广场、看台、主要区域）不参与数字聚合，
/// 直接以文字显示，避免数字圆点盖住跑道、幼儿园、湖和广场。
bool showsMarker(CampusPlace place) {
  if (place.area) return false;
  if (place.type == PlaceType.sport ||
      place.type == PlaceType.landscape ||
      place.type == PlaceType.road) {
    return false;
  }
  if (place.name.contains('广场') || place.name.contains('看台')) return false;
  return !const {
    '实验幼儿园',
    '星槎桥',
    '协和学院',
    '实训中心',
    '创新创业园',
  }.contains(place.name);
}

Map<Offset, List<CampusPlace>> campusGroups(Rect area, double zoom) {
  final groups = <Offset, List<CampusPlace>>{};
  // 大田径场和主要地标放在最后分组，让数字标记落在大楼/球场一侧，不压住跑道。
  final marked = campusPlaces.where(showsMarker).toList();
  final ordered = [
    ...marked.where((p) => !p.name.contains('田径场')),
    ...marked.where((p) => p.name.contains('田径场')),
  ];
  for (final place in ordered) {
    final point = mapPoint(area, place);
    var best = point;
    var limit = 32 * 32 / (zoom * zoom);
    for (final anchor in groups.keys) {
      final distance = (anchor - point).distanceSquared;
      if (distance < limit) {
        best = anchor;
        limit = distance;
      }
    }
    (groups[best] ??= []).add(place);
  }
  return groups;
}

/// 校园示意图采用场地相对方位与独立矢量符号，不作道路导航或测距使用。
/// 分级绘制，缩小时隐藏密集栋号，放大后用固定屏幕字号重绘。
class CampusVector extends CustomPainter {
  CampusVector(
    this.controller,
    this.selected,
    this.hits,
    this.fontFamily, {
    this.markers,
  }) : super(repaint: controller);
  final TransformationController controller;
  final CampusPlace? selected;
  final String? fontFamily;
  final Map<CampusPlace, Rect> hits;
  final Map<Offset, List<CampusPlace>>? markers;
  static final _hexiCode = RegExp(r'^河西[A-D]\d楼$');

  @override
  void paint(Canvas canvas, Size size) {
    final area = mapBounds(size);
    final zoom = controller.value.getMaxScaleOnAxis();
    final unit = area.width / campusMapWidth;
    final k = zoom * unit;
    final level = k >= 1.24
        ? 3
        : k >= .59
        ? 2
        : 1;
    canvas.save();
    canvas.translate(area.left, area.top);
    canvas.scale(unit);
    final fill = Paint();
    void line(List<double> coords, double width, Color color) {
      final path = Path()..moveTo(coords[0], coords[1]);
      for (int i = 2; i < coords.length; i += 2) {
        path.lineTo(coords[i], coords[i + 1]);
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }

    void land(List<double> points, Color color) {
      final path = Path()..moveTo(points[0], points[1]);
      for (int i = 2; i < points.length; i += 2) {
        path.lineTo(points[i], points[i + 1]);
      }
      path.close();
      canvas.drawPath(path, fill..color = color);
    }

    const park = Color(0xffdcebd7);
    const grove = Color(0xffc2dfcb);
    const water = Color(0xff9ad5e3);
    const street = Color(0xffffffff);
    const border = Color(0xffbccfc0);
    const campus = <double>[
      342,
      1015,
      433,
      872,
      469,
      739,
      478,
      410,
      515,
      304,
      582,
      272,
      626,
      307,
      1029,
      1078,
      1252,
      1503,
      839,
      1631,
      693,
      1645,
      655,
      1604,
      683,
      1490,
      641,
      1362,
      516,
      1218,
      422,
      1102,
    ];
    // 校园范围边界把旗山主校区和河西校区包在同一个轮廓里；
    // 河西段绕过星波湖、和熙园与协和田径场，桥和两岸道路都在范围内。
    const campusBoundary = <double>[
      342,
      1015,
      433,
      872,
      469,
      739,
      478,
      410,
      515,
      304,
      582,
      272,
      626,
      307,
      1029,
      1078,
      1252,
      1503,
      839,
      1631,
      693,
      1645,
      655,
      1604,
      683,
      1490,
      680,
      1600,
      660,
      1650,
      600,
      1700,
      480,
      1720,
      300,
      1730,
      160,
      1710,
      80,
      1680,
      35,
      1620,
      35,
      1500,
      80,
      1400,
      200,
      1335,
      300,
      1325,
      400,
      1320,
      480,
      1320,
      540,
      1325,
      580,
      1310,
      600,
      1295,
      516,
      1218,
      422,
      1102,
    ];
    land(campus, park);
    land([583, 446, 669, 584, 671, 671, 568, 610], grove);
    land([
      696,
      698,
      635,
      762,
      735,
      899,
      704,
      1001,
      797,
      994,
      816,
      898,
      871,
      826,
      777,
      701,
    ], grove);
    land([1070, 1205, 1139, 1361, 1055, 1487, 974, 1423, 1023, 1237], grove);
    land([938, 1324, 1005, 1348, 1017, 1434, 920, 1446], grove);
    land([713, 1241, 823, 1232, 871, 1285, 723, 1374], grove);
    land([531, 1135, 588, 1185, 627, 1269, 572, 1245], grove);
    fill.color = water;
    canvas.drawPath(
      Path()
        ..moveTo(805, 1179)
        ..lineTo(864, 1168)
        ..lineTo(880, 1246)
        ..quadraticBezierTo(911, 1261, 884, 1277)
        ..quadraticBezierTo(851, 1260, 829, 1300)
        ..quadraticBezierTo(791, 1345, 759, 1296)
        ..quadraticBezierTo(852, 1271, 805, 1179),
      fill,
    );
    for (final lake in [
      const Rect.fromLTWH(1012, 1332, 70, 53),
      const Rect.fromLTWH(613, 1066, 107, 18),

      const Rect.fromLTWH(736, 1042, 18, 63),
    ]) {
      canvas.drawOval(lake, fill);
    }

    final campusPath = Path()..moveTo(campus[0], campus[1]);
    for (int i = 2; i < campus.length; i += 2) {
      campusPath.lineTo(campus[i], campus[i + 1]);
    }
    campusPath.close();

    final boundaryPath = Path()
      ..moveTo(campusBoundary[0], campusBoundary[1]);
    for (int i = 2; i < campusBoundary.length; i += 2) {
      boundaryPath.lineTo(campusBoundary[i], campusBoundary[i + 1]);
    }
    boundaryPath.close();

    // 主干路端点伸到校园边界，由边界裁切；边界本身不参与道路绘制。
    final roads = <(List<double>, double)>[
      (
        [
          425,
          1105,
          440,
          1093,
          528,
          1007,
          589,
          914,
          675,
          797,
          713,
          705,
          785,
          625,
        ],
        11,
      ),
      (
        [
          467,
          763,
          565,
          774,
          653,
          793,
          677,
          846,
          706,
          901,
          795,
          967,
          838,
          1007,
          974,
          1045,
          1004,
          1030,
        ],
        11,
      ),
      ([548, 288, 565, 325, 561, 546, 568, 618, 561, 753], 11),
      ([663, 429, 636, 419, 584, 446, 565, 468], 11),
      ([684, 418, 663, 429, 617, 450, 673, 579, 692, 637, 713, 704], 11),
      ([462, 761, 547, 759, 622, 753, 685, 779], 11),
      (
        [
          433,
          871,
          450,
          875,
          545,
          895,
          657,
          867,
          702,
          936,
          742,
          1024,
          764,
          1138,
          769,
          1157,
        ],
        11,
      ),
      ([473, 1061, 493, 1081, 638, 1047, 858, 1004, 935, 982, 969, 964], 11),
      ([519, 1221, 533, 1209, 716, 1170, 1026, 1095, 1035, 1090], 17),
      ([589, 1197, 592, 1211, 671, 1353, 766, 1462, 833, 1625], 11),
      (
        [
          544,
          1069,
          548,
          1084,
          615,
          1198,
          674,
          1321,
          760,
          1362,
          866,
          1355,
          1138,
          1275,
        ],
        11,
      ),
      ([862, 1009, 891, 1120, 913, 1228, 969, 1379, 1035, 1562], 11),
      ([701, 1331, 742, 1319, 884, 1281, 1044, 1245, 1060, 1298], 11),
      ([673, 1432, 764, 1450, 1026, 1397, 1161, 1394, 1188, 1380], 11),
      ([677, 1515, 656, 1510, 728, 1478, 805, 1449], 15),
      ([615, 1198, 611, 1204, 642, 1178, 676, 1164, 679, 1178], 15),
      ([779, 1493, 760, 1501, 821, 1490, 866, 1611, 869, 1622], 8),
    ];
    // 步行支路先画，主路整体压在下面；支路两端都落进主路或由校园边界裁切，
    // 不再留出悬在草地里的圆头。主路全部先描边、再统一填白，
    // 路口就不会出现后画道路的细边把前一条路切成一段段的条块。
    canvas.save();
    canvas.clipPath(campusPath);
    if (level >= 2) {
      for (final p in <List<double>>[
        [474, 564, 492, 564, 539, 554, 538, 494, 562, 494],
        [471, 664, 480, 664, 568, 680],
        [526, 760, 528, 793, 557, 898, 556, 892],
        [586, 1059, 594, 1093, 654, 1125, 711, 1138, 764, 1138],
        [784, 1018, 785, 1023, 804, 1149],
        [804, 1359, 832, 1417, 842, 1434],
        [974, 1108, 988, 1167, 1099, 1286],
        [714, 963, 691, 973, 712, 1052, 725, 1109, 757, 1103],
        [792, 965, 785, 974, 830, 929, 892, 914, 932, 893],
        [500, 886, 492, 925, 537, 972, 633, 928, 598, 902],
        [498, 885, 496, 894, 538, 952, 524, 1020, 488, 1072, 493, 1081],
        [996, 1316, 1068, 1344, 1134, 1378, 1134, 1395],
      ]) {
        line(p, 6, street);
      }
    }
    for (final (way, width) in roads) {
      line(way, width + 2, border);
    }
    for (final (way, width) in roads) {
      line(way, width, street);
    }
    canvas.restore();
    void block(
      Offset center,
      double w,
      double h,
      Color color, {
      double angle = -.17,
    }) {
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(angle);
      final shape = RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset.zero, width: w, height: h),
        const Radius.circular(3.2),
      );
      canvas.drawRRect(
        shape.shift(const Offset(1.4, 2.5)),
        fill..color = const Color(0x25533c32),
      );
      canvas.drawRRect(shape, fill..color = color);
      if (level >= 2) {
        canvas.drawRRect(
          shape,
          Paint()
            ..style = PaintingStyle.stroke
            ..color = Colors.white
            ..strokeWidth = 1,
        );
      }
      canvas.restore();
    }

    HexiPlan.draw(canvas, k * hexiScale);
    // 边界画在河西图层之后，避免被河西底图盖住；细虚线不是道路。
    for (final metric in boundaryPath.computeMetrics()) {
      double distance = 0;
      while (distance < metric.length) {
        final end = math.min(distance + 10, metric.length);
        canvas.drawPath(
          metric.extractPath(distance, end),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.6
            ..strokeCap = StrokeCap.round
            ..color = const Color(0xff718d79),
        );
        distance = end + 7;
      }
    }
    for (final place in campusPlaces) {
      if (place.hexi) continue;
      final p = Offset(place.x * campusMapWidth, place.y * campusMapHeight);
      if (place.number > 0) {
        block(
          p,
          36,
          14,
          place.type == PlaceType.residence
              ? const Color(0xffd8b8cd)
              : const Color(0xff9fbfd3),
          angle: p.dy < 920 && p.dx < 550 ? 0 : -.2,
        );
        continue;
      }
      switch (place.type) {
        case PlaceType.study:
          if (place.name == '理工楼') continue;
          final count = place.area ? 3 : 2;
          for (int j = 0; j < count; j++) {
            block(
              p + Offset(-3.8 * (j - 1), 21.0 * (j - (count - 1) / 2)),
              55,
              16,
              const Color(0xffafc9dd),
            );
          }
          block(
            p + const Offset(-21, 0),
            11,
            18.0 * count,
            const Color(0xffafc9dd),
          );
        case PlaceType.sport:
          if (place.name.contains('田径场')) {
            final trackAngle = place.name == '南区田径场' ? -.24 : 0.0;
            const w = 66.0, h = 110.0;
            canvas.save();
            canvas.translate(p.dx, p.dy);
            canvas.rotate(trackAngle);
            final ring = RRect.fromRectAndRadius(
              Rect.fromCenter(center: Offset.zero, width: w, height: h),
              Radius.circular(w / 2 + 1),
            );
            canvas.drawRRect(ring, fill..color = const Color(0xffe19b80));
            for (final offset in [3.0, 7.0, 11.0]) {
              canvas.drawRRect(
                ring.deflate(offset),
                Paint()
                  ..style = PaintingStyle.stroke
                  ..strokeWidth = 1
                  ..color = Colors.white,
              );
            }
            canvas.drawRRect(
              ring.deflate(14),
              fill..color = const Color(0xff80bf91),
            );
            canvas.restore();
          } else if (place.name.contains('篮球场') || place.name.contains('排球场')) {
            final courtColor = place.name.contains('排球场')
                ? const Color(0xff72b488)
                : const Color(0xff80bf91);
            final box = Rect.fromCenter(center: p, width: 42, height: 48);
            canvas.drawRect(box, fill..color = courtColor);
            final stripe = Paint()
              ..color = Colors.white
              ..strokeWidth = 1
              ..style = PaintingStyle.stroke;
            canvas.drawRect(box.deflate(3), stripe);
            canvas.drawLine(box.centerLeft, box.centerRight, stripe);
            if (place.name.contains('篮球场')) {
              canvas.drawCircle(p, 5, stripe);
            }
          } else {
            final box = Rect.fromCenter(
              center: p,
              width: place.name == '足球场' ? 88 : 40,
              height: 49,
            );
            canvas.drawRect(
              box,
              fill
                ..color = place.name.contains('泳')
                    ? water
                    : const Color(0xff80bf91),
            );
            final stripe = Paint()
              ..color = Colors.white
              ..strokeWidth = 1
              ..style = PaintingStyle.stroke;
            canvas.drawRect(box.deflate(3), stripe);
            canvas.drawLine(box.centerLeft, box.centerRight, stripe);
            canvas.drawCircle(p, 5, stripe);
          }
        case PlaceType.food:
          block(p, 47, 27, const Color(0xffefb576));
        case PlaceType.gate:
          canvas.drawCircle(p, 12, fill..color = mapColor(place.type));
          canvas.drawCircle(p, 5, fill..color = Colors.white);
        case PlaceType.service:
          if (!place.area) block(p, 52, 30, const Color(0xffdbc5a3));
        default:
          break;
      }
    }
    canvas.restore();
    final dots = markers;
    if (dots != null) {
      dots
        ..clear()
        ..addAll(campusGroups(area, zoom));
      final viewport = (Offset.zero & size).inflate(16);
      final paint = Paint();
      for (final entry in dots.entries) {
        final center = entry.key;
        if (!viewport.contains(
          MatrixUtils.transformPoint(controller.value, center),
        )) {
          continue;
        }
        final count = entry.value.length;
        final radius = count > 1 ? 12.0 : 5.0;
        canvas.drawCircle(
          center,
          (radius + 2) / zoom,
          paint..color = Colors.white,
        );
        canvas.drawCircle(
          center,
          radius / zoom,
          paint
            ..color = entry.value.contains(selected)
                ? const Color(0xffba1538)
                : const Color(0xff14655e),
        );
        if (count > 1) {
          final number = TextPainter(
            textDirection: TextDirection.ltr,
            text: TextSpan(
              text: '$count',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 12 / zoom,
              ),
            ),
          )..layout();
          number.paint(
            canvas,
            center - Offset(number.width / 2, number.height / 2),
          );
          number.dispose();
        }
      }
    }
    _labels(canvas, size, area, zoom, level);
  }

  void _labels(Canvas canvas, Size size, Rect area, double zoom, int level) {
    hits.clear();
    final occupied = <Rect>[];
    final chosen = selected;
    final localScale = area.width * zoom * hexiScale / campusMapWidth;
    final individual = localScale >= .7;
    bool cluster(CampusPlace p) =>
        p.hexi && HexiPlan.clusterNames.contains(p.name);
    final sorted = <CampusPlace>[
      if (chosen != null && !(individual && cluster(chosen))) chosen,
      for (final name in [
        '协和田径场',
        '西区田径场',
        '东区田径场',
        '南区田径场',
        '实验幼儿园',
        '星渚广场',
        '湖前广场',
        '实验中心',
        '创新创业园',
        '协和图书馆',
        '星波湖',
        '河西篮球场',
        '星槎桥',
        '和熙园餐厅',
        '荷苑',
        '藤山大道',
      ])
        for (final spot in campusPlaces)
          if (spot.name == name &&
              spot != chosen &&
              spot.level <= level)
            spot,
      for (int l = 1; l <= level; l++)
        for (final place in campusPlaces)
          if (place != chosen &&
              place.level == l &&
              !(individual && cluster(place)))
            place,
    ];
    final seen = <CampusPlace>{};
    if (chosen != null) {
      occupied.add(
        Rect.fromCircle(center: mapPoint(area, chosen), radius: 10 / zoom),
      );
    }
    final inverse = Matrix4.inverted(controller.value);
    final visible = MatrixUtils.transformRect(inverse, Offset.zero & size);
    occupied.addAll([
      MatrixUtils.transformRect(inverse, const Rect.fromLTWH(0, 0, 148, 54)),
      MatrixUtils.transformRect(
        inverse,
        Rect.fromLTWH(size.width - 69, size.height - 124, 69, 124),
      ),
    ]);
    for (final place in sorted) {
      if (!seen.add(place)) continue;
      final anchor = mapPoint(area, place);
      if (!visible.inflate(60 / zoom).contains(anchor)) continue;
      final focus = place == chosen;
      final small = place.number > 0 && !focus && !place.hexi;
      final compactHexi = place.hexi && _hexiCode.hasMatch(place.name);
      if (!focus &&
          place.hexi &&
          ((!individual && (compactHexi || place.number > 0)) ||
              const {'实训中心', '星槎门'}.contains(place.name))) {
        continue;
      }
      final text = small
          ? '${place.number}'
          : compactHexi
          ? place.name.substring(2, place.name.length - 1)
          : place.hexi && place.number > 0
          ? '${place.number}号楼'
          : place.name == '协和田径场看台'
          ? '西侧看台'
          : place.mapLabel;
      final color = mapColor(place.type);
      final tp = TextPainter(
        textDirection: TextDirection.ltr,
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontFamily: fontFamily,
            fontSize:
                (focus
                    ? 14.0
                    : small
                    ? 10.5
                    : place.level == 1
                    ? 12.5
                    : 11.5) /
                zoom,
            color: focus || place.type == PlaceType.gate ? Colors.white : color,
            fontWeight: FontWeight.w700,
            height: 1.1,
          ),
        ),
      )..layout();
      final field = place.name.contains('田径场');
      final lift = field
          ? 0.0
          : focus
          ? (place.hexi ? -23.0 : -28.0)
          : markers == null
          ? 0.0
          : -25.0;
      final center = anchor + Offset(0, lift / zoom);
      final box = Rect.fromCenter(
        center: center,
        width: tp.width + (small ? 3 : 9) / zoom,
        height: tp.height + 5 / zoom,
      );
      final safe = visible.deflate(2 / zoom);
      if (!safe.contains(box.topLeft) ||
          !safe.contains(box.bottomRight) ||
          (!focus && occupied.any((r) => r.overlaps(box)))) {
        tp.dispose();
        continue;
      }
      occupied.add(box.inflate(1.6 / zoom));
      hits[place] = box;
      final tile = RRect.fromRectAndRadius(box, Radius.circular(5 / zoom));
      if (!small) {
        canvas.drawRRect(
          tile.shift(Offset(0, 1.25 / zoom)),
          Paint()..color = const Color(0x1850391d),
        );
        canvas.drawRRect(
          tile,
          Paint()
            ..color = focus || place.type == PlaceType.gate
                ? color
                : const Color(0xf7ffffff),
        );
      }
      tp.paint(canvas, box.center - Offset(tp.width / 2, tp.height / 2));
      tp.dispose();
    }
  }

  @override
  bool shouldRepaint(CampusVector old) =>
      old.controller != controller ||
      old.selected != selected ||
      old.hits != hits ||
      old.markers != markers ||
      old.fontFamily != fontFamily;
}
