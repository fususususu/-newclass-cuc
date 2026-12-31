import 'campus_dining.dart';

/// 旗山、河西校区离线示意图。坐标只用于图内检索，不能转换为导航坐标。
/// 参照校友总会旗山平面图、FJNU Wiki 教学/生活区图、协和考点公开示意图。
/// 依据和未细分区域见 docs/campus-map.md。绘制标签和搜索使用同一份数据。
const campusMapWidth = 1280.0;
const campusMapHeight = 1800.0;

/// 河西采用统一的局部平面坐标，向右为东，向下为南。
const hexiLeft = 20.0, hexiTop = 1270.0, hexiScale = .62;

enum PlaceType {
  study('教学'),
  residence('宿舍'),
  food('餐饮'),
  sport('运动'),
  service('服务'),
  gate('校门'),
  landscape('景观'),
  road('道路');

  const PlaceType(this.title);
  final String title;
}

class CampusPlace {
  const CampusPlace(
    this.name,
    double left,
    double top,
    this.type, {
    this.aliases = const [],
    this.level = 1,
    this.number = 0,
    this.area = false,
    this.note = '',
  }) : hexi = false,
       x = left / campusMapWidth,
       y = top / campusMapHeight;
  const CampusPlace.hexi(
    this.name,
    double east,
    double south,
    this.type, {
    this.aliases = const [],
    this.level = 1,
    this.number = 0,
    this.area = false,
    this.note = '',
  }) : hexi = true,
       x = (hexiLeft + east * hexiScale) / campusMapWidth,
       y = (hexiTop + south * hexiScale) / campusMapHeight;
  final bool hexi;
  double get east => (x * campusMapWidth - hexiLeft) / hexiScale;
  double get south => (y * campusMapHeight - hexiTop) / hexiScale;
  final String name;
  final double x, y;
  final PlaceType type;
  final int level, number;
  final bool area;
  final String note;
  final List<String> aliases;
  Iterable<String> get terms => [
    name,
    ...aliases,
    for (final room in diningByPlace[name] ?? const <DiningRoom>[])
      ...room.terms,
  ];
  String get mapLabel {
    final letter = RegExp(r'^创新创业园([A-H])栋$').firstMatch(name)?.group(1);
    if (letter != null) return letter;
    return switch (name) {
      '星魁楼' => '星魁楼·心理中心',
      '和熙园餐厅' => '和熙园餐厅',
      _ => diningByPlace[name]?.first.building ?? name,
    };
  }
  String get detail {
    if (diningByPlace[name] case final rooms?) {
      return rooms
          .map(
            (r) =>
                '${r.floor} ${r.name.replaceAll("美食餐厅", "").replaceAll("餐厅", "")}',
          )
          .join(' · ');
    }
    return [
      type.title,
      if (area) '区域示意',
      if (note.isNotEmpty) note,
    ].join(' · ');
  }
}

const _study = PlaceType.study,
    _dorm = PlaceType.residence,
    _food = PlaceType.food,
    _sport = PlaceType.sport,
    _service = PlaceType.service,
    _gate = PlaceType.gate,
    _lake = PlaceType.landscape,
    _road = PlaceType.road;

List<CampusPlace> _buildings(
  String group,
  PlaceType type,
  List<(int, double, double)> points,
) => [
  for (final (n, x, y) in points)
    CampusPlace(
      '$group$n号楼',
      x,
      y,
      type,
      level: 3,
      number: n,
      aliases: [
        '$group$n',
        '$group$n栋',
        '$group$n楼',
        if (type == _dorm) '$group宿舍$n号楼',
        if (group == '理工楼') '理工$n号楼',
      ],
    ),
];

final campusPlaces = List<CampusPlace>.unmodifiable([
  // 以学院《协和路，协和星，协和梦》的编号为准。同一行左 B 右 A，南侧为 1 号。
  const CampusPlace.hexi(
    'A、B楼',
    350,
    250,
    _study,
    aliases: ['河西教学楼群', '河西A楼', '河西B楼', 'A楼', 'B楼', 'AB楼', 'A、B、C楼群', '河西教学区'],
    area: true,
    note: '西侧 B 区，东侧 A 区，均由南向北 1 至 3 号',
  ),
  const CampusPlace.hexi(
    'C楼',
    217,
    385,
    _study,
    aliases: ['河西C楼', 'C区教学楼'],
    area: true,
    note: 'C1 在南、C2 在北',
  ),
  for (final (code, east, south) in const <(String, double, double)>[
    ('A1', 395, 281),
    ('A2', 383, 243),
    ('A3', 394, 201),
    ('B1', 310, 302),
    ('B2', 299, 266),
    ('B3', 318, 222),
    ('C1', 224, 405),
    ('C2', 211, 364),
    ('D2', 659, 404),
    ('D3', 650, 366),
    ('D4', 640, 328),
    ('D5', 620, 266),
  ])
    CampusPlace.hexi(
      '河西$code楼',
      east,
      south,
      _study,
      level: 2,
      aliases: ['河西$code', code, '$code楼', '$code号楼', '河西$code号楼'],
      note: code.startsWith('D') ? '建江路东侧' : '星波湖北岸',
    ),
  const CampusPlace.hexi(
    '协和学院',
    478,
    337,
    _service,
    aliases: ['福建师范大学协和学院', '河西校区', '协和校区', '协和', 'cuc', '河西全图'],
    area: true,
  ),
  const CampusPlace.hexi(
    '协和图书馆',
    507,
    372,
    _study,
    aliases: [
      '协和学院图书馆',
      '河西图书馆',
      '协和学院图书馆大楼',
      '学习资源中心',
      '学习资源中心图书馆',
      'xhtsg',
      '协和学院学习资源中心',
      '协大特色库',
      '综合书库',
      '期刊阅览区',
      '教师电子阅览室',
      '马克思主义学院',
      '马克思主义学院3F',
      '马克思学院',
    ],
    note: '星驰广场南侧，星波湖东岸 · 1–3 楼自习与阅览；3F 马克思主义学院',
  ),
  const CampusPlace.hexi(
    '实验中心',
    625,
    303,
    _study,
    aliases: [
      '实验楼',
      '协和实验楼',
      '河西实验楼',
      'D楼',
      '河西D楼',
      '河西D区',
      '实验楼群',
      '河西D1楼',
      '工程中心',
      '工科中心',
    ],
    level: 2,
    area: true,
    note: 'D5 南侧、D4 北侧；含实验楼 D 区（D1–D5），机房请核对教务通知',
  ),
  const CampusPlace.hexi(
    '协和行政楼',
    546,
    129,
    _service,
    aliases: [
      '河西行政楼',
      '学院行政楼',
      '协和学院行政楼',
      '国际商学系',
      '外语系',
      '国际教育学院',
    ],
    level: 2,
    note: '国际商学系 3F、外语系 2F、国际教育学院 2F',
  ),
  const CampusPlace.hexi(
    '湖前广场',
    570,
    190,
    _service,
    aliases: ['湖前'],
    level: 2,
    area: true,
    note: '行政楼南侧、星渚广场西侧、藤山大道北侧',
  ),
  const CampusPlace.hexi('星波湖', 325, 463, _lake, aliases: ['协和湖', 'xbh']),
  const CampusPlace.hexi(
    '星渚广场',
    683,
    152,
    _service,
    level: 2,
    aliases: ['东门广场', '协和东门广场', '星渚', '协和学院东门广场'],
    note: '学府南路下穿段上方，田径场西北侧',
  ),
  const CampusPlace.hexi(
    '星驰广场',
    476,
    317,
    _service,
    level: 1,
    aliases: ['星驰', '学习资源中心北广场'],
  ),
  const CampusPlace.hexi(
    '若榴园',
    455,
    235,
    _service,
    level: 3,
    area: true,
    aliases: ['若榴'],
    note: 'A2/A3 楼东侧、星波湖东北侧',
  ),
  const CampusPlace.hexi(
    '智慧园',
    335,
    335,
    _service,
    level: 3,
    area: true,
    aliases: ['智慧'],
    note: 'B1/A1 楼南侧、星波湖西北侧',
  ),
  const CampusPlace.hexi(
    '丹枫园',
    270,
    430,
    _service,
    level: 3,
    area: true,
    aliases: ['丹枫'],
    note: 'C1/C2 楼东侧、星波湖西北侧',
  ),
  const CampusPlace.hexi(
    '星樵楼',
    521,
    444,
    _dorm,
    level: 2,
    aliases: ['星樵', '星樵公寓', '星樵学生公寓'],
  ),
  const CampusPlace.hexi(
    '星魁楼',
    533,
    489,
    _dorm,
    level: 2,
    aliases: [
      '星魁',
      '星魁公寓',
      '星魁学生公寓',
      '心理咨询',
      '心理健康教育中心',
      '心理中心',
      '心理咨询中心',
      '星魁楼一楼',
      '一站式学生社区服务大厅',
      '一站式服务大厅',
      '社区服务大厅',
    ],
    note: '一楼 · 协和学院心理健康教育中心与一站式学生社区服务大厅',
  ),
  const CampusPlace.hexi(
    '和熙园餐厅',
    444,
    626,
    _food,
    aliases: [
      '和熙园',
      '协和学院和熙园餐厅',
      '协和学院和熙园美食餐厅',
      '和熙园食堂',
      '和熙园美食餐厅',
      '和熙园美食城',
      '协和食堂',
      '河西食堂',
      'hxy',
    ],
  ),
  const CampusPlace.hexi(
    '荷苑',
    395,
    510,
    _dorm,
    aliases: ['协和学生公寓', '协和公寓', '协和宿舍', '河西学生公寓', '协和学院学生公寓', '荷苑宿舍', '荷苑学生公寓'],
    area: true,
    note: '和熙园两侧；1、2 号楼靠东，3—5 号楼靠西，6、7 号楼近正门',
  ),
  for (final (n, x, y) in const <(int, double, double)>[
    (1, 554, 569),
    (2, 493, 609),
    (3, 366, 628),
    (4, 336, 575),
    (5, 226, 600),
    (6, 604, 546),
    (7, 618, 596),
  ])
    CampusPlace.hexi(
      '荷苑$n号楼',
      x,
      y,
      _dorm,
      level: 2,
      number: n,
      aliases: [
        '荷苑$n',
        '荷苑$n栋',
        '荷苑$n楼',
        '荷苑宿舍$n号楼',
        '协和公寓$n',
        '协和公寓$n栋',
        '协和公寓$n楼',
        '协和公寓$n号楼',
        '协和公寓宿舍$n号楼',
        '河西$n号楼',
        '协和学生公寓$n号楼',
        '协和宿舍$n号楼',
      ],
    ),
  const CampusPlace.hexi(
    '协和西南门',
    149,
    617,
    _gate,
    aliases: ['协和西门', '协和学院西门', '师大协和学院西门', '协和学院西南门', '河西西南门'],
    level: 2,
  ),
  const CampusPlace.hexi(
    '协和东门',
    654,
    181,
    _gate,
    aliases: [
      '协和学院东门',
      '协和学院东北门',
      '协和学院东1门',
      '协和东大门',
      '东1门',
      '东大门',
      '河西东门',
      '正大门',
      '正门',
      '协和学院正大门',
      '协和学院正门',
      '东北门',
    ],
    level: 2,
    note: '藤山大道东端，正对星渚广场；校方攻略所称正大门（东北门）',
  ),
  const CampusPlace.hexi(
    '协和田径场',
    815.5,
    266,
    _sport,
    aliases: [
      '协和运动区',
      '河西运动场',
      '协和操场',
      '河西操场',
      '协和足球场',
      '河西足球场',
      '协和运动场',
      '协田',
      '河西田径场',
      '协和学院田径场',
      '协和体育场',
      '协和体育场地',
    ],
    note: '学府南路以东，幼儿园以南，创新创业园以北',
  ),
  const CampusPlace.hexi(
    '协和田径场看台',
    754,
    285,
    _service,
    level: 3,
    aliases: ['协和看台', '河西看台', '河西田径场看台', '协和田径场主席台', '协和主席台'],
    note: '跑道西侧，靠学府南路',
  ),
  const CampusPlace.hexi(
    '河西篮球场',
    665,
    458,
    _sport,
    level: 2,
    aliases: ['协和篮球场', '协和学院篮球场', '河西校区篮球场'],
    area: true,
    note: '实验楼南侧、星魁和星樵公寓东侧的球场区',
  ),
  const CampusPlace.hexi(
    '创新创业园',
    872,
    436,
    _study,
    aliases: ['大学生创新创业园', '创和园', '创咖空间', '协和创业园', '创业园', '大学生创业园', '协和创新创业园'],
    area: true,
    note: '田径场南侧，学府南路与溪源江之间；共 A–H 八栋，按从上到下、从左往右、逆时针顺序排列',
  ),
  // 大学生创新创业园 8 栋：A 最上；B/C/D 沿左侧向下；E 最下；F/G/H 沿右侧向上（逆时针绕一圈）。
  // 依据 2026 学生手册第 3 页、用户 2027-01-01 的明确说明；院系按手册 callout 绑定。
  for (final (letter, east, south, aliases, note) in const <
    (String, double, double, List<String>, String)
  >[
    ('A', 850, 379, ['大学生创新创业园A栋', '创业园A栋', 'A栋', 'A座'], '大学生创新创业园 A 栋（最上）'),
    ('B', 806, 407, ['大学生创新创业园B栋', '创业园B栋', 'B栋', 'B座'], '大学生创新创业园 B 栋（左上）'),
    ('C', 825, 437, ['大学生创新创业园C栋', '创业园C栋', 'C栋', 'C座', '经济与法学系', '经法系', '经济与法学系C栋'], '经济与法学系 C 栋（左中）'),
    ('D', 839, 470, ['大学生创新创业园D栋', '创业园D栋', 'D栋', 'D座', '信息技术系', '信技系', '信息技术系D栋'], '信息技术系 D 栋（左下）'),
    ('E', 876, 504, ['大学生创新创业园E栋', '创业园E栋', 'E栋', 'E座', '管理学系', '管理学系E栋'], '管理学系 E 栋（最下）'),
    ('F', 923, 460, ['大学生创新创业园F栋', '创业园F栋', 'F栋', 'F座', '马克思主义学院F栋', '马院'], '马克思主义学院 F 栋（右下；手册 callout 此处印作 E 栋，按 A–H 顺序应为 F 栋）'),
    ('G', 914, 427, ['大学生创新创业园G栋', '创业园G栋', 'G栋', 'G座', '文化产业系', '文化产业系G栋', '河西实训中心', '协和学院实训中心G栋'], '文化产业系 G 栋（右中）；G 栋为原协和学院实训中心'),
    ('H', 900, 392, ['大学生创新创业园H栋', '创业园H栋', 'H栋', 'H座'], '大学生创新创业园 H 栋（右上）'),
  ])
    CampusPlace.hexi(
      '创新创业园$letter栋',
      east,
      south,
      _study,
      aliases: aliases,
      level: 3,
      area: true,
      note: note,
    ),
  const CampusPlace.hexi(
    '实验幼儿园',
    790,
    200,
    _service,
    level: 1,
    aliases: ['幼儿园', '实验幼儿园旗山园区', '福建师范大学实验幼儿园旗山园区', '协和学院正大门对面幼儿园'],
    note: '星渚广场东侧、协和田径场西北侧（协和学院校内，正大门对面）',
  ),
  const CampusPlace.hexi(
    '星槎桥',
    852,
    136,
    _road,
    level: 2,
    aliases: ['协和星槎桥'],
    note: '跨溪源江，通往旗山主校区',
  ),
  const CampusPlace.hexi('溪源江', 993, 293, _lake, aliases: ['溪源河'], level: 2),
  const CampusPlace.hexi(
    '星槎门',
    1046,
    84,
    _gate,
    aliases: ['星楼门', '星榕门', '星槎桥北门', '协和星槎门'],
    level: 3,
    area: true,
    note: '星槎桥主校区桥头（立诚楼西南侧），旧图称星楼门',
  ),
  for (final (name, x, y) in const <(String, double, double)>[
    ('藤山大道', 540, 235),
    ('仓前路', 498, 190),
    ('樵川东路', 513, 150),
    ('樵川西路', 275, 213),
    ('翠旗路', 133, 336),
    ('旗山路', 180, 590),
    ('建江路', 589, 359),
    ('魁岐东路', 700, 466),
    ('魁岐中路', 485, 556),
    ('魁岐西路', 285, 557),
  ])
    CampusPlace.hexi(
      name,
      x,
      y,
      _road,
      area: true,
      level: 3,
    ),
  const CampusPlace.hexi(
    '学府南路',
    727,
    321,
    _road,
    area: true,
    level: 2,
    aliases: ['学府路', '学府南路下穿通道'],
    note: '东门旁路段下穿星渚广场',
  ),
  // 北生活区与南生活区，号楼逐一按图记录，缺号不自动补齐。
  const CampusPlace(
    '青年教师公寓',
    526,
    354,
    _dorm,
    aliases: ['教师公寓', '青年公寓', '青年教工公寓'],
    level: 2,
    area: true,
  ),
  const CampusPlace(
    '桃苑',
    512,
    453,
    _dorm,
    aliases: ['桃苑宿舍', '桃苑学生公寓', 'taoyuan', 'C区', 'C区宿舍'],
    area: true,
  ),
  ..._buildings('桃苑', _dorm, [
    (1, 498, 562),
    (2, 499, 538),
    (3, 552, 538),
    (4, 552, 515),
    (5, 501, 515),
    (6, 519, 489),
    (7, 521, 464),
    (8, 518, 438),
    (9, 520, 410),
    (10, 581, 353),
    (11, 586, 382),
    (12, 598, 403),
    (13, 607, 426),
  ]),
  const CampusPlace(
    '李苑',
    704,
    553,
    _dorm,
    aliases: ['李苑宿舍', '李苑学生公寓', 'liyuan', 'D区', 'D区宿舍'],
    area: true,
  ),
  ..._buildings('李苑', _dorm, [
    (1, 695, 612),
    (2, 690, 591),
    (3, 688, 568),
    (4, 674, 543),
    (5, 656, 520),
    (6, 647, 498),
    (7, 639, 476),
    (8, 629, 454),
    (9, 751, 689),
    (10, 723, 682),
    (11, 698, 706),
  ]),
  const CampusPlace(
    '桂苑',
    513,
    669,
    _dorm,
    aliases: ['桂苑宿舍', '桂苑学生公寓', 'guiyuan', 'B区', 'B区宿舍'],
    area: true,
  ),
  ..._buildings('桂苑', _dorm, [
    (1, 509, 588),
    (2, 502, 613),
    (3, 501, 638),
    (4, 546, 640),
    (5, 526, 662),
    (6, 524, 684),
    (7, 539, 704),
    (8, 493, 704),
    (9, 494, 728),
    (10, 537, 732),
    (11, 523, 752),
    (12, 581, 738),
    (13, 625, 732),
    (14, 630, 707),
    (15, 600, 686),
    (16, 575, 711),
  ]),
  const CampusPlace(
    '榕苑',
    547,
    823,
    _dorm,
    aliases: ['榕苑宿舍', '榕苑学生公寓', 'rongyuan', 'A区', 'A区宿舍'],
    area: true,
  ),
  ..._buildings('榕苑', _dorm, [
    (1, 566, 871),
    (2, 618, 855),
    (3, 560, 848),
    (4, 609, 835),
    (5, 548, 829),
    (6, 601, 816),
    (7, 550, 807),
    (8, 544, 785),
    (9, 494, 781),
    (10, 492, 806),
    (11, 486, 832),
    (12, 478, 853),
    (13, 474, 882),
    (14, 515, 853),
    (15, 515, 879),
  ]),
  const CampusPlace(
    '兰苑',
    850,
    1551,
    _dorm,
    aliases: ['兰苑宿舍', '兰苑学生公寓', 'lanyuan', '南区宿舍', '南区学生公寓'],
    area: true,
  ),
  ..._buildings('兰苑', _dorm, [
    (1, 853, 1471),
    (2, 861, 1495),
    (3, 870, 1517),
    (4, 877, 1541),
    (5, 890, 1565),
    (6, 893, 1590),
    (7, 796, 1534),
    (8, 802, 1559),
    (9, 811, 1583),
    (10, 813, 1609),
    (11, 782, 1605),
  ]),
  // 教学区
  const CampusPlace(
    '理工楼',
    639,
    1007,
    _study,
    aliases: ['理工楼群', '理工教学楼'],
    area: true,
  ),
  ..._buildings('理工楼', _study, [
    (1, 688, 1031),
    (2, 681, 1010),
    (3, 678, 989),
    (4, 673, 967),
    (5, 633, 953),
    (6, 622, 932),
    (7, 581, 950),
    (8, 582, 974),
    (9, 566, 1001),
    (10, 570, 1022),
    (11, 574, 1047),
    (12, 582, 1068),
  ]),
  const CampusPlace(
    '知明楼',
    620,
    1150,
    _study,
    aliases: ['知明楼群', '知明', 'zml'],
    area: true,
  ),
  const CampusPlace(
    '笃行楼',
    705,
    1122,
    _study,
    aliases: ['笃行楼群', '笃行', 'dxl'],
    area: true,
  ),
  const CampusPlace(
    '立诚楼',
    693,
    1268,
    _study,
    aliases: ['立诚楼群', '立诚', 'lcl'],
    area: true,
  ),
  const CampusPlace(
    '致广楼',
    783,
    1215,
    _study,
    aliases: ['致广楼群', '致广', 'zgl'],
    area: true,
  ),
  const CampusPlace('人文楼', 868, 1312, _study, aliases: ['人文楼群'], area: true),
  const CampusPlace(
    '音乐楼',
    812,
    1436,
    _study,
    aliases: ['音乐学院', '音乐学院楼'],
    level: 2,
  ),
  const CampusPlace(
    '实训中心',
    720,
    1390,
    _study,
    aliases: ['协和实训中心', '协和学院实训中心', '实训楼', '实训中心楼'],
    level: 1,
    area: true,
    note: '立诚楼南侧、音乐楼西侧、星槎门南侧（溪源江东岸）',
  ),
  const CampusPlace(
    '美术楼',
    900,
    1381,
    _study,
    aliases: ['美术学院', '美术学院楼'],
    level: 2,
  ),
  const CampusPlace(
    '体育楼',
    987,
    1195,
    _study,
    aliases: ['体育楼群', '体育科学学院', '体科楼'],
    area: true,
    level: 2,
  ),
  const CampusPlace(
    '软件学院',
    947,
    1480,
    _study,
    aliases: ['软件学院楼', '计算机与网络空间安全学院', '计网学院', '计网学院楼'],
    level: 2,
  ),
  const CampusPlace(
    '旅游学院',
    951,
    1546,
    _study,
    aliases: ['旅游学院楼', '文化旅游与公共管理学院', '文旅学院'],
    level: 2,
  ),
  const CampusPlace(
    '传播学院',
    952,
    1571,
    _study,
    aliases: ['传播学院楼', '星雨剧场'],
    level: 2,
    note: '星雨剧场在传播学院旁，近兰苑5-6号楼',
  ),
  const CampusPlace(
    '海外教育学院',
    922,
    1019,
    _study,
    aliases: ['索莱达大楼', '索莱达学院'],
    level: 2,
  ),
  const CampusPlace('许书典大楼', 1011, 1497, _study, aliases: ['许书典楼'], level: 2),
  const CampusPlace(
    '又玄图书馆',
    810,
    1070,
    _study,
    aliases: ['师大图书馆', '旗山图书馆', '又玄', '校图书馆', 'yxtsg'],
  ),
  const CampusPlace('星雨湖', 837, 1255, _lake, aliases: ['xyh']),
  const CampusPlace(
    '宝琛广场',
    700,
    1189,
    _service,
    aliases: ['宝琛广场名贤园', '名贤园', '钟楼', '钟楼广场'],
    level: 2,
    note: '知明、笃行、立诚、致广四栋教学楼中间，广场立有陈宝琛像',
  ),
  const CampusPlace(
    '行政楼',
    930,
    1091,
    _service,
    aliases: ['行政大楼', '佘明培楼', '行政办公楼', '校工会', '工会', '教代会', '校教代会'],
    note: '校工会办公室在行政楼 921 室',
  ),
  const CampusPlace('青春剧场', 931, 1222, _service, aliases: ['剧场'], level: 2),
  const CampusPlace(
    '校医院',
    551,
    561,
    _service,
    aliases: [
      '医院',
      '医务室',
      '校医',
      '师大医院',
      '福建师范大学医院',
      '旗山急诊',
      '急诊科',
      '旗山校医院',
      '口腔科',
      '保健科',
    ],
    level: 2,
    note: '旗山校区 · 桃苑 3、4 号楼与桃苑餐饮楼之间',
  ),
  const CampusPlace(
    '文化街',
    681,
    640,
    _service,
    aliases: ['学生之家', '教师之家', '文化街区'],
    level: 2,
  ),
  const CampusPlace(
    '校团委',
    923,
    1053,
    _service,
    aliases: ['团委楼', '校团委楼', '老团委楼', '素拓中心'],
    level: 2,
  ),

  const CampusPlace('共青团广场', 600, 750, _service, aliases: ['共青团广场区'], level: 3),
  // 餐饮与运动
  const CampusPlace(
    '嘉树园餐厅',
    554,
    598,
    _food,
    aliases: [
      '嘉树园',
      '嘉树园食堂',
      '桃李园餐厅',
      '桃李园美食餐厅',
      '桃李园',
      '槿灿园餐厅',
      '槿灿园美食餐厅',
      '槿灿园',
      '桃苑食堂',
    ],
    area: true,
  ),
  const CampusPlace(
    '翠竹园餐厅',
    625,
    765,
    _food,
    aliases: ['翠竹园', '翠竹园美食餐厅', '桂苑食堂'],
    level: 2,
  ),
  const CampusPlace(
    '文化街美食餐厅',
    703,
    656,
    _food,
    aliases: [
      '文化街美食',
      '文化街餐厅',
      '千叶餐厅',
      '千叶园餐厅',
      '千叶园',
      '溢香园美食餐厅',
      '溢香园',
      '李苑食堂',
    ],
    area: true,
    level: 2,
  ),
  const CampusPlace(
    '花香园餐厅',
    567,
    903,
    _food,
    aliases: [
      '花香园',
      '花香园美食餐厅',
      '花香园食堂',
      '百草园餐厅',
      '百草园美食餐厅',
      '百草园',
      '三味食屋',
      '榕苑食堂',
    ],
    area: true,
  ),
  const CampusPlace(
    '随园餐厅',
    788,
    1503,
    _food,
    aliases: ['随园', '随园食堂', '展园', '展园餐厅', '展园美食餐厅', '兰苑食堂'],
    area: true,
  ),
  const CampusPlace(
    '教工餐厅',
    900,
    1075,
    _food,
    aliases: ['教工食堂', '行政楼教工餐厅'],
    level: 2,
  ),
  const CampusPlace('西区田径场', 457, 984, _sport, aliases: ['西田', '西区操场', '西操场']),
  const CampusPlace('东区田径场', 773, 851, _sport, aliases: ['东田', '东区操场', '东操场']),
  const CampusPlace(
    '南区田径场',
    1080,
    1451,
    _sport,
    aliases: ['南田', '南区操场', '南操场'],
  ),
  const CampusPlace(
    '室外游泳池',
    790,
    758,
    _sport,
    aliases: ['游泳池', '泳池', '室外游泳馆', '旗山室外游泳馆'],
    level: 2,
  ),
  const CampusPlace('网球场', 730, 757, _sport, aliases: ['东区网球场'], level: 2),
  const CampusPlace('足球场', 855, 953, _sport, aliases: ['东区足球场'], level: 2),
  const CampusPlace('东区篮球场', 845, 853, _sport, level: 2),
  const CampusPlace('东区排球场', 846, 804, _sport, level: 3),
  const CampusPlace('东田看台', 731, 851, _service, aliases: ['东区看台'], level: 3),
  const CampusPlace('足球场西侧篮球场', 777, 937, _sport, level: 3),
  const CampusPlace('西区篮球场', 514, 946, _sport, level: 2),
  const CampusPlace('西区排球场', 516, 1002, _sport, level: 3),
  const CampusPlace(
    '西区网球区',
    494,
    1048,
    _sport,
    aliases: ['西区网球', '西区网球场'],
    level: 3,
  ),
  const CampusPlace('南区篮球场', 1024, 1342, _sport, level: 2),
  const CampusPlace('南区排球场', 1068, 1364, _sport, level: 3),
  const CampusPlace('南区网球区', 1106, 1384, _sport, aliases: ['南区网球'], level: 3),
  const CampusPlace('南田看台', 1034, 1460, _service, aliases: ['南区看台'], level: 3),
  const CampusPlace(
    '室内体育馆',
    1048,
    1231,
    _sport,
    aliases: ['体育馆', '体训馆', '体育科学学院体训馆'],
    level: 2,
  ),
  const CampusPlace(
    '建明76游泳馆',
    977,
    1008,
    _sport,
    aliases: ['建明76', '建明游泳馆', '建明76恒温游泳馆', '恒温游泳馆', '师大游泳馆'],
    level: 2,
    note: '东门索莱达大楼旁，恒温游泳馆',
  ),
  // 校门与道路
  const CampusPlace('北门', 536, 298, _gate, aliases: ['师大北门']),
  const CampusPlace('小东门', 658, 430, _gate, aliases: ['师大小东门']),
  const CampusPlace('西门', 462, 764, _gate, aliases: ['师大西门']),
  const CampusPlace('东门', 1022, 1090, _gate, aliases: ['师大东门']),
  const CampusPlace('南门', 1064, 1546, _gate, aliases: ['师大南门']),
  const CampusPlace('旗山大道', 834, 1156, _road, level: 2, area: true),
  const CampusPlace(
    '乌龙江大道',
    822,
    677,
    _road,
    aliases: ['乌龙江中大道'],
    area: true,
    level: 2,
  ),
  const CampusPlace('科技路', 454, 596, _road, area: true, level: 2),
]);

String _normalized(String text) => text
    .trim()
    .toLowerCase()
    .replaceAllMapped(
      RegExp('[０-９ａ-ｚＡ-Ｚ]'),
      (m) => String.fromCharCode(m[0]!.codeUnitAt(0) - 0xfee0).toLowerCase(),
    )
    .replaceAll(RegExp(r'[\s\-—－_·、()（）]'), '')
    .replaceAll('幢', '栋')
    .replaceAllMapped(RegExp(r'([一二三四五六七八九十]{1,3})(?=号楼|楼|栋)'), (m) {
      const digits = '零一二三四五六七八九';
      final parts = m[0]!.split('十');
      if (parts.length == 1) return digits.indexOf(parts.first).toString();
      if (parts.length != 2) return m[0]!;
      return ((parts.first.isEmpty ? 1 : digits.indexOf(parts.first)) * 10 +
              (parts.last.isEmpty ? 0 : digits.indexOf(parts.last)))
          .toString();
    });

final _index = {
  for (final place in campusPlaces) place: place.terms.map(_normalized).toSet(),
};
final _names = {
  for (final entry in _index.entries)
    for (final term in entry.value) term: entry.key,
};
final _roomNumber = RegExp(r'^[a-z]{0,3}\d{2,4}[a-z]?(?:教室|室)?$');

/// 只允许已标明的楼名或栋号自动跳转。数字教室、未知机房不推算楼栋。
CampusPlace? matchCampusRoom(String room) {
  final q = _normalized(room);
  if (q.isEmpty) return null;
  if (_names[q] case final place?) return place;
  final match = RegExp(r'^(?:河西)?([abcd]\d)(?:号楼|楼)?(\d{3,4}[a-z]?)(?:教室|室)?$')
      .firstMatch(q);
  if (match != null) return _names[match[1]];
  final options = _index.entries.where(
    (entry) =>
        entry.key.type == _study &&
        entry.value.any(
          (t) =>
              t.length >= 2 &&
              t.endsWith('楼') &&
              q.startsWith(t) &&
              _roomNumber.hasMatch(q.substring(t.length)),
        ),
  );
  return options.length == 1 ? options.single.key : null;
}

List<CampusPlace> searchCampusPlaces(String text) {
  final q = _normalized(text);
  if (q.isEmpty) return campusPlaces;
  final exact = matchCampusRoom(text);
  if (exact != null) return [exact];
  if (RegExp(r'^(?:河西)?[ab]\d(?:楼|号楼|\d{3,4}(?:教室|室)?)?$').hasMatch(q)) {
    return [campusPlaces.first];
  }
  if (RegExp(r'^(?:河西)?c\d(?:楼|号楼|\d{3,4})?$').hasMatch(q)) {
    return [campusPlaces[1]];
  }
  if (RegExp(r'^(?:河西)?d1(?:楼|号楼|[0-9]{3,4})?$').hasMatch(q)) {
    return [_names['实验中心']!];
  }
  if (_roomNumber.hasMatch(q)) {
    return campusPlaces.where((p) => p.type == _study).toList();
  }
  final tokens = text
      .split(RegExp(r'[\s/，,;；]+'))
      .map(_normalized)
      .where((w) => w.isNotEmpty)
      .toList();
  return [
    for (final e in _index.entries)
      if (e.value.any(
            (t) => t.contains(q) || tokens.length > 1 && tokens.contains(t),
          ) ||
          e.key.type.title == q)
        e.key,
  ];
}
