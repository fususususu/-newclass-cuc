// TODO(待实测): 协和校园地图尚未制作。原校地点已清空，地图入口已隐藏。
// 已知地点名（待协和地图图与标注坐标）：河西A1、河西A3、河西B1、河西B3
// 教学楼、西区田径场、机房。拿到协和地图后按图上位置填回 campusPlaces。
// Label centres on the campus map image, measured from the top left.
const campusMapWidth = 1280.0;
const campusMapHeight = 937.0;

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

const campusPlaces = <CampusPlace>[];

String _normalize(String text) => text
    .replaceAllMapped(
      RegExp('[０-９Ａ-Ｚａ-ｚ]'),
      (m) => String.fromCharCode(m[0]!.codeUnitAt(0) - 0xfee0),
    )
    .replaceAll(RegExp(r'[\s\-－—_·]'), '')
    .replaceAllMapped(
      RegExp(r'(?<!\d)[1-8](?!\d)'),
      (m) => '一二三四五六七八'[int.parse(m[0]!) - 1],
    );

final _roomNumber = RegExp(r'^[A-Za-z]{0,3}\d{2,4}[A-Za-z]?(?:教室|室)?$');

// Only a complete building name (or alias) and an optional room number
// can trigger a jump. A unique substring is still just a suggestion.
CampusPlace? matchCampusRoom(String room) {
  final query = _normalize(room);
  for (final place in campusPlaces) {
    for (final term in place.terms) {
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
        .where((p) => p.name.endsWith('教') || p.name.endsWith('楼'))
        .toList();
  }
  return [
    for (final place in campusPlaces)
      if (place.terms.any(
        (term) => term.contains(query) || query.contains(term),
      ))
        place,
  ];
}
