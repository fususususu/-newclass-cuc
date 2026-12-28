// 学生手册第 146 页。同楼餐厅共用原地图地点，保留收藏和课程跳转的键。
class DiningRoom {
  const DiningRoom(
    this.place,
    this.building,
    this.floor,
    this.name,
    this.hours,
  );
  final String place, building, floor, name, hours;
  String get area => building == '和熙园' ? '协和学院' : building.substring(0, 2);
  static String _normalize(String s) => s
      .replaceAll('一楼', '1楼')
      .replaceAll('二楼', '2楼')
      .replaceAll('三楼', '3楼')
      .replaceAll(' ', '');
  bool matches(String query) => [
    area,
    '$area$floor',
    place,
    ...terms,
  ].any((v) => _normalize(v).contains(_normalize(query)));
  Iterable<String> get terms => [
    name,
    building,
    '$building$floor',
    '$floor$name',
    if (name == '溢香美食餐厅') '溢香园美食餐厅',
  ];
}

const diningRooms = <DiningRoom>[
  DiningRoom('和熙园餐厅', '和熙园', '一楼', '和熙园餐厅', '07:00–22:00'),
  DiningRoom('和熙园餐厅', '和熙园', '二楼', '和熙园美食餐厅', '07:00–22:30'),
  DiningRoom('花香园餐厅', '榕苑餐饮楼', '一楼', '花香园美食餐厅', '06:30–22:00'),
  DiningRoom('花香园餐厅', '榕苑餐饮楼', '二楼', '百草园美食餐厅', '06:30–22:00'),
  DiningRoom('花香园餐厅', '榕苑餐饮楼', '二楼西南侧', '三味食屋', '10:00–22:00'),
  DiningRoom('翠竹园餐厅', '桂苑餐饮楼', '一楼', '翠竹园美食餐厅', '07:00–23:00'),
  DiningRoom('嘉树园餐厅', '桃苑餐饮楼', '一楼', '嘉树园美食餐厅', '06:30–22:00'),
  DiningRoom('嘉树园餐厅', '桃苑餐饮楼', '二楼', '桃李园美食餐厅', '07:00–22:00'),
  DiningRoom('嘉树园餐厅', '桃苑餐饮楼', '三楼', '槿灿园美食餐厅', '06:30–23:00'),
  DiningRoom('文化街美食餐厅', '李苑餐饮楼', '一楼', '千叶园美食餐厅', '06:30–22:00'),
  DiningRoom('文化街美食餐厅', '李苑餐饮楼', '二楼', '文化街美食餐厅', '06:50–22:00'),
  DiningRoom('文化街美食餐厅', '李苑餐饮楼', '三楼', '溢香美食餐厅', '07:00–21:00'),
  DiningRoom(
    '随园餐厅',
    '兰苑餐饮楼',
    '一楼',
    '随园餐厅',
    '早餐06:30–10:00\n午餐10:30–12:50\n晚餐17:00–18:50',
  ),
  DiningRoom('随园餐厅', '兰苑餐饮楼', '二楼', '展园美食餐厅', '06:30–21:00'),
];
final diningByPlace = <String, List<DiningRoom>>{
  for (final place in diningRooms.map((r) => r.place).toSet())
    place: diningRooms.where((r) => r.place == place).toList(),
};
