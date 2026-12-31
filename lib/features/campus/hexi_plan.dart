// 河西路网和水系简化数据 © OpenStreetMap contributors, ODbL 1.0。
// https://www.openstreetmap.org/copyright  来源、对齐及变更见 docs/campus-map.md。
// 局部平面格只在绘制时统一换算到校园画布，不提供地理导航。
import 'dart:ui';

import 'campus_places.dart';

abstract final class HexiPlan {
  static const roadWidth = 10.0;
  static const fieldAngle = -0.20;
  static const trackWidth = 98.0;
  static const trackLength = 181.0;
  static const blockAngle = -.248;
  // dart format off
  static const lake=<double>[154, 334, 98, 395, 91, 410, 92, 431, 131, 469, 151, 473, 174, 474, 186, 494, 214, 500, 241, 523, 266, 521, 279, 544, 353, 525, 380, 527, 421, 538, 435, 521, 458, 516, 472, 500, 476, 473, 465, 447, 452, 430, 440, 385, 432, 386, 416, 323, 442, 317, 437, 299, 388, 312, 393, 324, 386, 332, 355, 345, 330, 355, 314, 367, 311, 395, 299, 397, 287, 404, 280, 420, 264, 430, 246, 437, 233, 434, 217, 438, 207, 440, 203, 434, 189, 435, 172, 384, 161, 342, 154, 334];
  // dart format on
  // dart format off
  static const island=<double>[413, 439, 420, 440, 440, 451, 446, 467, 449, 492, 439, 501, 427, 500, 419, 481, 414, 460, 413, 439];
  // dart format on
  // dart format off
  static const pond=<double>[639, 174, 557, 196, 528, 184, 522, 187, 513, 205, 505, 214, 492, 213, 451, 197, 445, 179, 442, 180, 440, 184, 434, 185, 439, 196, 440, 207, 441, 218, 447, 229, 454, 256, 454, 268, 450, 277, 459, 314, 460, 299, 466, 296, 468, 284, 478, 287, 489, 268, 503, 266, 500, 281, 490, 295, 487, 305, 489, 308, 492, 305, 491, 300, 501, 298, 502, 303, 515, 299, 515, 295, 520, 291, 525, 285, 532, 283, 548, 276, 542, 253, 537, 249, 529, 243, 523, 231, 520, 216, 522, 207, 530, 196, 553, 206, 558, 205, 641, 184, 639, 174];
  // dart format on
  // dart format off
  static const westRoad=<double>[213, 563, 197, 545, 176, 519, 171, 513, 165, 507, 159, 502, 153, 497, 149, 495, 144, 492, 138, 488, 131, 484, 126, 480, 119, 472, 96, 446, 89, 438, 83, 431, 80, 424, 79, 420, 78, 415, 79, 411, 82, 405, 85, 401, 144, 320, 163, 297, 168, 290, 171, 286, 172, 282, 173, 277, 173, 269, 173, 259, 174, 254, 175, 250, 177, 246, 179, 243, 182, 240, 186, 238, 190, 236, 337, 196, 438, 169, 451, 168, 463, 169, 553, 216, 660, 187];
  // dart format on
  // dart format off
  static const southRoad=<double>[149, 617, 174, 595, 213, 563, 218, 567, 222, 569, 225, 571, 229, 572, 233, 571, 348, 542, 363, 543, 374, 547, 421, 568, 438, 568, 604, 524, 634, 511, 641, 510, 654, 502, 658, 496, 680, 482, 704, 490, 768, 413];
  // dart format on
  // dart format off
  static const centralRoad=<double>[634, 511, 627, 486, 618, 461, 584, 342, 553, 216];
  // dart format on

  // dart format off
  static const boulevard=<double>[-135,-639,-63,-635,13,-611,370,-306,389,-298,522,-179,573,-117,610,-59,640,-17,653,32,666,63,704,232,723,305,749,371,772,412,811,462,859,504,926,549,981,574,1041,590,1101,594,1185,587,1361,535,1584,469,1611,461,1814,395,1914,366,2081,312];
  // 星槎桥主校区端落在立诚楼西南侧的道路节点，河西端接 westRoad。
  static const bridge=<double>[660,187,1044.7,85];
  static const fieldWalk=<double>[710,179,721,236,736,300,756,362,779,381,815,394,840,412,852,445,876,479,889,502,890,525];
  static const campusRoads=[westRoad,southRoad,centralRoad];
  static const paths=<List<double>>[
    [230,226,248,288,254,332,253,334],
    [332,198,350,204,354,222,346,246,364,312],
    [424,175,436,229,449,293,451,307],
    [253,334,364,312,449,290],
    [451,307,446,356,486,552],
    [459,422,597,387],
    [553,218,570,228,636,211,655,219,667,247,687,323,721,434,738,449],
    [608,431,695,410,712,405],
    [284,561,300,600,330,650,350,690,433,683],
    [405,561,433,683],[466,557,462,586,478,644,486,651,486,680,433,683],
  ];
  static const park=<double>[28,462,160,290,135,239,538,125,520,81,640,49,664,84,696,197,718,311,760,429,536,622,474,688,408,701,295,583,209,664];
  static const eastPark=<double>[678,59,754,-6,810,39,868,116,922,203,959,282,977,337,986,413,965,507,928,536,857,496,799,444,773,408,745,345,715,238];
  static const river=<double>[-186,-836,15,-845,100,-837,163,-811,184,-791,201,-727,224,-678,253,-643,266,-580,356,-494,420,-432,462,-413,536,-366,608,-309,660,-264,710,-199,817,-48,862,5,923,79,977,161,1015,229,1040,253,1056,337,1064,367,1053,475,1023,570,998,645,943,725,876,806,845,858,834,925,860,1013,951,1134,850,1134,773,1030,749,977,745,916,749,872,810,814,840,789,890,709,943,593,971,563,995,420,983,337,956,258,914,196,875,148,783,38,704,-70,631,-157,546,-240,486,-305,423,-356,374,-397,296,-461,137,-612,100,-679,83,-720,56,-759,22,-775,-78,-778,-186,-738];
  static const clusterNames={'A、B楼','C楼','实验中心','荷苑','协和学院','创新创业园'};
  static const villas=<Offset>[
    Offset(850,379),Offset(806,407),Offset(900,392),Offset(825,437),Offset(914,427),Offset(839,470),Offset(923,460),Offset(876,504),
  ];
  // 创业园支路接回 fieldWalk，不再单独停在草地上。
  static const villaPaths=<List<double>>[
    [850,379,812,393],[806,407,831,405],[900,392,818,396],[825,437,847,430],
    [914,427,843,419],[839,470,865,464],[923,460,859,455],[876,504,886,496],
  ];
  // dart format on

  static Offset anchor(CampusPlace p) => Offset(p.east, p.south);
  static final places = {
    for (final p in campusPlaces)
      if (p.hexi) p.name: p,
  };
  static Offset _at(String name) => anchor(places[name]!);
  static final buildings = <String, Size>{
    for (final row in [
      'A1',
      'A2',
      'A3',
      'B1',
      'B2',
      'B3',
      'C1',
      'C2',
      'D2',
      'D3',
      'D4',
    ])
      '河西$row楼': const Size(65, 16),
    '河西D5楼': const Size(68, 51),
    '协和图书馆': const Size(102, 68),
    '协和行政楼': const Size(81, 31),
    '星魁楼': const Size(91, 19),
    '星樵楼': const Size(91, 19),
    '荷苑1号楼': const Size(79, 18),
    '荷苑2号楼': const Size(41, 57),
    '荷苑3号楼': const Size(57, 53),
    '荷苑4号楼': const Size(72, 18),
    '荷苑5号楼': const Size(88, 18),
    '荷苑6号楼': const Size(65, 18),
    '荷苑7号楼': const Size(65, 18),
    '和熙园餐厅': const Size(40, 82),
    '河西篮球场': const Size(63, 39),
  };

  static void draw(Canvas canvas, double pixelsPerUnit) {
    final detail = pixelsPerUnit >= .46;
    final fine = pixelsPerUnit >= .9;
    canvas.save();
    canvas.translate(hexiLeft, hexiTop);
    canvas.scale(hexiScale);
    Path path(List<double> shape) {
      final p = Path()..moveTo(shape[0], shape[1]);
      for (int i = 2; i < shape.length; i += 2) {
        p.lineTo(shape[i], shape[i + 1]);
      }
      return p;
    }

    void shape(List<double> data, int tint) {
      canvas.drawPath(path(data)..close(), Paint()..color = Color(tint));
    }

    void stroke(
      Path p,
      double width,
      int tint, {
      StrokeCap cap = StrokeCap.round,
    }) {
      canvas.drawPath(
        p,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..strokeCap = cap
          ..strokeJoin = StrokeJoin.round
          ..color = Color(tint),
      );
    }

    void route(
      List<double> coords,
      double width, {
      int tint = 0xffffffff,
      int border = 0xffc3d1c4,
      StrokeCap cap = StrokeCap.round,
    }) {
      final p = path(coords);
      stroke(p, width + 2, border, cap: cap);
      stroke(p, width, tint, cap: cap);
    }

    void tile(
      Offset center,
      Size size,
      double angle,
      int tint, {
      double radius = 2,
      bool shadow = true,
    }) {
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(angle);
      final rr = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset.zero,
          width: size.width,
          height: size.height,
        ),
        Radius.circular(radius),
      );
      if (shadow) {
        canvas.drawRRect(
          rr.shift(const Offset(1.5, 2.5)),
          Paint()..color = const Color(0x28314348),
        );
      }
      canvas.drawRRect(rr, Paint()..color = Color(tint));
      if (detail) {
        canvas.drawRRect(
          rr,
          Paint()
            ..color = const Color(0xe8ffffff)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2,
        );
      }
      canvas.restore();
    }

    shape(park, 0xffdfefdc);
    shape(eastPark, 0xffd4ead4);
    shape(river, 0xff91cede);
    shape(lake, 0xff93d5e5);
    shape(island, 0xffb1d6ac);
    shape(pond, 0xff93d5e5);
    shape([
      170,
      314,
      179,
      263,
      193,
      246,
      221,
      240,
      239,
      308,
      217,
      322,
    ], 0xffbbddb8);
    shape([536, 80, 627, 59, 640, 143, 560, 158, 521, 119], 0xffc1debd);
    shape([768, 385, 914, 358, 968, 408, 939, 538, 836, 468], 0xffc2dfc5);
    // 星渚广场与学府南路的上下层关系。
    route(boulevard, 27, tint: 0xffe4cb9e, border: 0xffd4b782);
    if (detail) stroke(path(boulevard), 1.8, 0xfffdf9ee);
    route(
      bridge,
      15,
      tint: 0xfff7f5ee,
      border: 0xffafc3ba,
      cap: StrokeCap.butt,
    );
    // 星渚广场：手册为竖向白色广场，北接星槎桥、南通藤山大道/正大门。
    shape([645, 75, 700, 62, 732, 235, 677, 250], 0xfff8f6ee);
    if (detail) {
      for (int i = 0; i < 7; i++) {
        final y = 88.0 + 22 * i;
        final x = 654 + (y - 88) * .235;
        stroke(path([x, y, x + 47, y - 11]), 1.1, 0xffded8c9);
      }
    }
    final whiteRoads = <(List<double>, double)>[
      ([811, 462, 775, 490, 536, 682], 10),
      ([83, 431, 25, 479, 149, 617, 297, 784, 536, 682], 12),
      for (final street in campusRoads) (street, roadWidth),
      ([460, 168, 524, 152, 556, 143, 553, 216], 7),
      ([652, 189, 687, 179, 710, 175], 10),
      (fieldWalk, 6),
      ([766, 383, 783, 367, 811, 359, 800, 389], 5),
    ];
    // 先画所有白路描边，再统一填白：交叉口共用一条外轮廓，
    // 避免后画道路的细边把前一条路切成一段段白色条块。
    for (final (way, width) in whiteRoads) {
      stroke(path(way), width + 2, 0xffc3d1c4);
    }
    for (final (way, width) in whiteRoads) {
      stroke(path(way), width, 0xffffffff);
    }
    tile(
      _at('星驰广场'),
      const Size(112, 58),
      blockAngle,
      0xfff8f6ef,
      radius: 5,
      shadow: false,
    );
    if (detail) {
      for (final way in paths) {
        stroke(path(way), 4, 0xffffffff);
      }
      // 创业园支路仅作示意，不猜测单栋座号；每根支路都接回 fieldWalk。
      for (final way in villaPaths) {
        stroke(path(way), 3.8, 0xfffaf9eb);
      }
    }

    const study = 0xff96bcd2, hall = 0xffe2c8ad, dorm = 0xffd2b3cf;
    tile(
      const Offset(421, 254),
      const Size(8, 41),
      blockAngle,
      study,
      shadow: false,
    );
    tile(
      const Offset(336, 277),
      const Size(7, 34),
      blockAngle,
      study,
      shadow: false,
    );
    tile(
      const Offset(217, 385),
      const Size(8, 42),
      blockAngle,
      study,
      shadow: false,
    );
    tile(
      const Offset(569, 460),
      const Size(8, 48),
      blockAngle,
      dorm,
      shadow: false,
    );
    for (final entry in buildings.entries) {
      final name = entry.key;
      final c = _at(name);
      if (name == '河西篮球场') {
        _courts(canvas, c, detail);
        continue;
      }
      final color = switch (places[name]!.type) {
        PlaceType.residence => dorm,
        PlaceType.food => 0xffedb972,
        PlaceType.service => hall,
        _ => study,
      };
      tile(c, entry.value, blockAngle, color);
      if (name == '协和图书馆' || name == '河西D5楼') {
        tile(
          c,
          Size(entry.value.width * .49, entry.value.height * .44),
          blockAngle,
          0xffd4e4d6,
          shadow: false,
        );
      }
      if (name == '荷苑2号楼' || name == '荷苑3号楼') {
        tile(
          c + const Offset(-7, 1),
          const Size(20, 29),
          blockAngle,
          0xffe3efdc,
          shadow: false,
        );
      }
    }
    for (final building in villas) {
      tile(building, const Size(33, 15), blockAngle, 0xffb9b4d4);
    }
    tile(_at('实验幼儿园'), const Size(66, 57), -.52, 0xfff0d27a, radius: 19);
    tile(
      _at('实验幼儿园'),
      const Size(32, 24),
      -.52,
      0xffc2ddc9,
      radius: 8,
      shadow: false,
    );
    _track(canvas, _at('协和田径场'), fine, detail);
    for (final name in ['协和东门', '协和西南门']) {
      final p = _at(name);
      canvas.drawCircle(p, 8, Paint()..color = const Color(0xff20694f));
      canvas.drawCircle(p, 3.8, Paint()..color = const Color(0xffffffff));
    }
    canvas.restore();
  }

  static void _track(Canvas canvas, Offset point, bool fine, bool detail) {
    canvas.save();
    canvas.translate(point.dx, point.dy);
    canvas.rotate(fieldAngle);
    const space = Rect.fromLTRB(
      -trackWidth / 2,
      -trackLength / 2,
      trackWidth / 2,
      trackLength / 2,
    );
    final track = RRect.fromRectAndRadius(
      space,
      const Radius.circular(trackWidth / 2),
    );
    final paint = Paint()..color = const Color(0xffbb624a);
    final lines = Paint()
      ..style = PaintingStyle.stroke
      ..color = const Color(0xfffdf8eb)
      ..strokeWidth = fine ? 0.72 : 1.0;
    canvas.drawRRect(track, paint);
    canvas.drawRRect(
      track.deflate(1.5),
      paint..color = const Color(0xffdc7a5c),
    );
    final lanes = fine
        ? 8
        : detail
        ? 4
        : 2;
    for (int i = 0; i <= lanes; i++) {
      canvas.drawRRect(track.deflate(1.5 + 10.0 * i / lanes), lines);
    }
    canvas.drawRRect(track.deflate(12), paint..color = const Color(0xff78b88b));
    const pitch = Rect.fromLTRB(-32.5, -53, 32.5, 53);
    if (detail) {
      for (int i = 0; i < 10; i += 2) {
        canvas.drawRect(
          Rect.fromLTWH(-32.5, -53 + 10.6 * i, 65, 10.6),
          paint..color = const Color(0xff6aaa7d),
        );
      }
    }
    canvas.drawRect(pitch, lines);
    canvas.drawLine(pitch.centerLeft, pitch.centerRight, lines);
    canvas.drawCircle(Offset.zero, 9.1, lines);
    if (detail) {
      for (final side in [-1.0, 1.0]) {
        canvas.drawRect(
          Rect.fromCenter(
            center: Offset(0, side * 44.75),
            width: 40,
            height: 16.5,
          ),
          lines,
        );
        canvas.drawRect(
          Rect.fromCenter(
            center: Offset(0, side * 50.25),
            width: 18,
            height: 5.5,
          ),
          lines,
        );
        canvas.drawCircle(
          Offset(0, side * 42),
          .95,
          paint..color = const Color(0xffffffff),
        );
      }
    }
    canvas.restore();
    final stand = _at('协和田径场看台');
    canvas.save();
    canvas.translate(stand.dx, stand.dy);
    canvas.rotate(fieldAngle);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTRB(-9, -71, 9, 71),
        const Radius.circular(3),
      ),
      paint..color = const Color(0xff7b8795),
    );
    for (final x in [-5.0, -1.0, 3.0, 7.0]) {
      canvas.drawLine(Offset(x, -68), Offset(x, 68), lines);
    }
    canvas.drawRect(
      const Rect.fromLTRB(-10, -15, 10, 15),
      paint..color = const Color(0xff526579),
    );
    canvas.restore();
  }

  static void _courts(Canvas canvas, Offset center, bool detail) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(blockAngle);
    final paint = Paint()..color = const Color(0xff7198bb);
    final stripe = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = .8
      ..color = const Color(0xfff9fbff);
    canvas.drawRect(const Rect.fromLTRB(-31.5, -19.5, 31.5, 19.5), paint);
    for (final x in [-22.5, -7.5, 7.5, 22.5]) {
      final rect = Rect.fromCenter(center: Offset(x, 0), width: 13, height: 32);
      canvas.drawRect(rect, stripe);
      if (detail) {
        canvas.drawLine(rect.centerLeft, rect.centerRight, stripe);
        canvas.drawCircle(Offset(x, 0), 2.5, stripe);
      }
    }
    canvas.restore();
  }
}
