// 底图为福建师范大学旗山校区手绘平面图（1080x1527，见 campus_map_image.dart），
// 协和学院在左下（A、B楼/C楼/协和图书馆/星波湖/实验楼）。坐标按图上可见
// 标签估读（左上角起像素）；河西A1/A3/B1/B3 具体栋位图上未标，暂映射
// A、B楼，机房位置图上未标，暂映射实验楼，均待实测校准。
const campusMapWidth = 1080.0;
const campusMapHeight = 1527.0;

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
  // 协和学院（左下）
  // TODO(待实测): 河西A1/A3/B1/B3 具体栋位图上未标，暂映射 A、B楼。
  CampusPlace('A、B楼', 237, 1153, ['河西A1', '河西A3', '河西B1', '河西B3', 'A楼', 'B楼']),
  CampusPlace('C楼', 171, 1208),
  CampusPlace('协和图书馆', 316, 1211),
  // TODO(待实测): 机房具体位置图上未标，暂映射实验楼。
  CampusPlace('实验楼', 382, 1194, ['机房七', '机房']),
  CampusPlace('星波湖', 238, 1260),
  CampusPlace('和熙园餐厅', 299, 1325),
  CampusPlace('实训中心', 503, 1228),
  CampusPlace('星榕门', 428, 1034, ['星楼门']),
  // 师大宿舍区
  CampusPlace('榕苑', 423, 658, ['榕苑宿舍']),
  CampusPlace('桂苑', 422, 556),
  CampusPlace('桃苑', 404, 382),
  CampusPlace('李苑', 529, 417),
  CampusPlace('兰苑', 673, 1252),
  // 师大教学楼与主要地点
  CampusPlace('理工楼', 499, 783),
  CampusPlace('知明楼', 496, 918),
  CampusPlace('笃行楼', 555, 875),
  CampusPlace('立诚楼', 572, 999),
  CampusPlace('人文楼', 700, 1048),
  CampusPlace('音乐楼', 635, 1139),
  CampusPlace('美术楼', 724, 1096),
  CampusPlace('体育楼', 808, 983),
  CampusPlace('致广楼', 627, 951),
  CampusPlace('图书馆', 662, 854, ['师大图书馆']),
  CampusPlace('行政楼', 748, 847),
  CampusPlace('青春剧场', 762, 910),
  CampusPlace('软件学院', 762, 1167),
  CampusPlace('旅游学院', 777, 1203),
  CampusPlace('传播学院', 775, 1232),
  CampusPlace('文化街', 555, 515),
  CampusPlace('星雨湖', 606, 1070),
  // 餐厅
  CampusPlace('嘉树园餐厅', 444, 487),
  CampusPlace('花香园餐厅', 464, 721),
  CampusPlace('随园餐厅', 644, 1211),
  // 田径场
  CampusPlace('西区田径场', 348, 782),
  CampusPlace('东区田径场', 618, 661),
  CampusPlace('南区田径场', 875, 1167),
  // 校门
  CampusPlace('北门', 397, 240),
  CampusPlace('小东门', 545, 316),
  CampusPlace('西门', 338, 608),
  CampusPlace('东门', 829, 854),
  CampusPlace('南门', 865, 1245),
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
        .where((p) => p.name.endsWith('楼'))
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
