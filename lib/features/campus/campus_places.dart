// 底图为福建师范大学旗山校区平面图（1080x1591，见 campus_map_image.dart），
// 协和学院教学区/生活区在左下。坐标按图上可见标签估读（左上角起像素），
// 河西A/B 楼群在图上只标 A/B/C 楼群，教室映射为大致位置，待实测校准。
const campusMapWidth = 1080.0;
const campusMapHeight = 1591.0;

class CampusPlace {
  const CampusPlace(
    this.name,
    double left,
    double top, [
    this.aliases = const [],
  ]) : x = left / campusMapWidth,
       y = top / campusMapHeight;

  final String name;
  final double x, y;
  final List<String> aliases;

  Iterable<String> get terms => [name, ...aliases];
}

const campusPlaces = <CampusPlace>[
  // 协和学院（左下教学区/生活区）
  CampusPlace('协和行政楼', 268, 1175, ['行政楼']),
  // TODO(待实测): 河西A1/A3 具体栋位图上未标，暂映射 A 楼群。
  CampusPlace('A楼群', 190, 1175, ['河西A1', '河西A3', 'A楼']),
  // TODO(待实测): 河西B1/B3 具体栋位图上未标，暂映射 B 楼群。
  CampusPlace('B楼群', 128, 1190, ['河西B1', '河西B3', 'B楼']),
  CampusPlace('C楼群', 78, 1250, ['C楼']),
  CampusPlace('协和图书馆', 212, 1335),
  CampusPlace('星波湖', 165, 1295),
  CampusPlace('协和生活区', 255, 1470, ['协和宿舍']),
  // TODO(待实测): 机房具体位置图上未标，暂映射协和教学区。
  CampusPlace('协和教学区', 430, 1430, ['机房七', '机房']),
  CampusPlace('实训中心', 575, 1255),
  CampusPlace('星榕门', 435, 1085),
  // 师大宿舍区
  CampusPlace('榕苑', 360, 650, ['榕苑宿舍']),
  CampusPlace('桂苑', 315, 480),
  CampusPlace('桃苑', 320, 360),
  CampusPlace('李苑', 565, 385),
  CampusPlace('兰苑', 665, 1435),
  // 师大主要地点
  CampusPlace('西区田径场', 365, 760),
  CampusPlace('东区田径场', 660, 700),
  CampusPlace('南区田径场', 880, 1280),
  CampusPlace('师大图书馆', 675, 830, ['聚览楼']),
  CampusPlace('知明楼', 625, 915),
  CampusPlace('宏达厅', 800, 915, ['教工餐厅']),
  CampusPlace('室内体育场', 800, 1065, ['体育场']),
  CampusPlace('学生之家', 640, 470, ['社团之家']),
  CampusPlace('旗山接待中心', 475, 215, ['藤山酒店']),
  // 校门
  CampusPlace('北门', 335, 235),
  CampusPlace('小东门', 555, 260),
  CampusPlace('西门', 300, 545),
  CampusPlace('东门', 855, 955),
  CampusPlace('南门', 770, 1385),
];

String _normalize(String text) => text
    .replaceAllMapped(
      RegExp('[０-９Ａ-Ｚａ-ｚ]'),
      (m) => String.fromCharCode(m[0]!.codeUnitAt(0) - 0xfee0),
    )
    .replaceAll(RegExp(r'[\s\-－—_·]'), '');

final _roomNumber = RegExp(r'^[A-Za-z]{0,3}\d{2,4}[A-Za-z]?(?:教室|室)?$');

// Only a complete building name (or alias) and an optional room number
// can trigger a jump. A unique substring is still just a suggestion.
CampusPlace? matchCampusRoom(String room) {
  final query = _normalize(room);
  for (final place in campusPlaces) {
    for (final rawTerm in place.terms) {
      // 别名含数字（如河西A1）时与查询同样归一化，否则 1→一 对不上。
      final term = _normalize(rawTerm);
      if (query == term ||
          (query.startsWith(term) &&
              _roomNumber.hasMatch(query.substring(term.length)))) {
        return place;
      }
    }
  }
  return null;
}

List<CampusPlace> searchCampusPlaces(String text) {
  final query = _normalize(text);
  if (query.isEmpty) return campusPlaces;
  final exact = matchCampusRoom(text);
  if (exact != null) return [exact];
  // A room code alone doesn't identify a building on the map.
  if (_roomNumber.hasMatch(query)) {
    return campusPlaces
        .where((p) => p.name.endsWith('楼群') || p.name.endsWith('教学区'))
        .toList();
  }
  return [
    for (final place in campusPlaces)
      if (place.terms.any((rawTerm) {
        final term = _normalize(rawTerm);
        return term.contains(query) || query.contains(term);
      }))
        place,
  ];
}
