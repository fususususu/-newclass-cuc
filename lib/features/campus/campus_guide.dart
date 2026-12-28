import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'campus_dining.dart';

enum GuideTopic {
  food('校园餐厅', '14 家餐厅 · 楼层与供餐时间', Icons.restaurant_outlined, ''),
  hospital('校医院', '门急诊时间、电话与就诊流程', Icons.local_hospital_outlined, '校医院'),
  support('心理咨询', '星魁楼一楼 · 免费咨询与预约', Icons.favorite_border, '星魁楼'),
  library('协和图书馆', '开放时间、楼层与索书号查询', Icons.menu_book_outlined, '协和图书馆');

  const GuideTopic(this.title, this.summary, this.icon, this.place);
  final String title, summary, place;
  final IconData icon;
  static GuideTopic? forPlace(String name) {
    if (diningByPlace.containsKey(name)) return food;
    for (final t in values) {
      if (t.place == name && name.isNotEmpty) return t;
    }
    return null;
  }
}

class CampusGuide extends StatefulWidget {
  const CampusGuide(this.topic, {super.key, this.fromPlace, this.mapBuilder});
  final GuideTopic topic;
  final String? fromPlace;
  final Widget Function(String)? mapBuilder;
  @override
  State<CampusGuide> createState() => _CampusGuideState();
}

class _CampusGuideState extends State<CampusGuide> {
  String query = '', area = '全部';
  Widget _box(String title, List<Widget> body) => Card(
    margin: const EdgeInsets.only(bottom: 12),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 9,
        children: [
          Text(
            title,
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
          ...body,
        ],
      ),
    ),
  );
  Widget _map(String place, String label) => TextButton.icon(
    onPressed: () => Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => widget.mapBuilder!(place)),
    ),
    icon: const Icon(Icons.map_outlined),
    label: Text(label),
  );
  Widget _call(String label, String number) => OutlinedButton.icon(
    icon: const Icon(Icons.phone_outlined, size: 18),
    label: Text('$label  $number'),
    onPressed: () async {
      try {
        if (await launchUrl(
          Uri(scheme: 'tel', path: number.replaceAll('-', '')),
        )) {
          return;
        }
      } catch (_) {}
      if (mounted) await _copy(number, '未能打开拨号盘，号码已复制');
    },
  );
  Future<void> _copy(String value, String message) async {
    try {
      await Clipboard.setData(ClipboardData(text: value));
    } catch (_) {
      message = '复制失败，请长按文字复制';
    }
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Widget _wechat(String name, {bool qr = false}) => _box('微信公众号', [
    SelectableText(name),
    TextButton.icon(
      icon: const Icon(Icons.copy),
      label: const Text('复制公众号名称'),
      onPressed: () => _copy(name, '公众号名称已复制'),
    ),
    if (qr)
      Image.asset(
        'assets/guide_wechat.png',
        height: 176,
        filterQuality: FilterQuality.none,
        semanticLabel: '心理健康教育中心公众号二维码',
      ),
  ]);
  Widget _steps(String title, List<String> items) => _box(title, [
    for (final (i, t) in items.indexed)
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${i + 1}.  ',
            style: TextStyle(color: Theme.of(context).colorScheme.primary),
          ),
          Expanded(child: Text(t)),
        ],
      ),
  ]);
  List<Widget> _food() {
    final fixed = widget.fromPlace;
    final rooms = diningRooms
        .where(
          (r) =>
              (fixed == null || r.place == fixed) &&
              (area == '全部' || r.area == area) &&
              r.matches(query),
        )
        .toList();
    return [
      if (fixed == null) ...[
        TextField(
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: '搜餐厅、楼层或方位',
          ),
          onChanged: (s) => setState(() => query = s.trim()),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Wrap(
            spacing: 6,
            children: [
              for (final a in {'全部', ...diningRooms.map((r) => r.area)})
                ChoiceChip(
                  label: Text(a),
                  labelPadding: const EdgeInsets.symmetric(horizontal: 6),
                  selected: area == a,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => area = a),
                ),
            ],
          ),
        ),
      ],
      const Padding(
        padding: EdgeInsets.only(bottom: 12),
        child: Text('各窗口供餐时间以现场为准。'),
      ),
      if (rooms.isEmpty) const Text('没有匹配的餐厅，请切换区域或换个关键词。'),
      for (final b in rooms.map((r) => r.place).toSet())
        _box(
          b == '和熙园餐厅'
              ? '协和学院 · 和熙园'
              : '校本部 · ${diningByPlace[b]!.first.building}',
          [
            for (final r in rooms.where((r) => r.place == b)) ...[
              const Divider(height: 1),
              Text('${r.floor}  ${r.name}'),
              Text(
                r.hours,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: Theme.of(context).colorScheme.primary,
                  height: 1.55,
                ),
              ),
            ],
            if (widget.mapBuilder != null)
              _map(
                diningByPlace[b]!.first.building,
                '在地图查看${diningByPlace[b]!.first.building}',
              ),
          ],
        ),
    ];
  }

  List<Widget> _library() {
    final key = query.isEmpty ? '' : query[0].toUpperCase();
    const floors = ['IJKNOPQRSTUVXZ', 'ABCDEFGH'];
    final floor = floors.indexWhere((f) => f.contains(key));
    return [
      _box('学习资源中心 · 1–3 楼', [
        const Text('周三　07:00–12:00（中午闭馆）\n其他六天　07:00–22:00'),
        _call('图书馆咨询', '0591-22868712'),
      ]),
      _box('按索书号找书', [
        const Text('一至三楼均可自习。找书时，输入索书号的首字母。'),
        TextField(
          decoration: const InputDecoration(
            hintText: '例如 TP311',
            prefixIcon: Icon(Icons.search),
          ),
          onChanged: (v) => setState(() => query = v.trim()),
        ),
        if (key.isNotEmpty)
          Text(
            floor < 0
                ? '手册中未列出该类别，请咨询一楼服务台。'
                : '$key 类图书在${floor == 0 ? "二" : "三"}楼综合书库',
          ),
      ]),
      _box('1F · 咨询与自习', [
        const Text('综合阅读区提供咨询、自习和数字资源阅览。另设密集书库和采编部，负责图书存放及中文图书采购、编目和加工。'),
      ]),
      _box('2F · 综合书库与期刊', [
        const Text('可开架阅览、看期刊或自习。协大特色库收藏校史资料，可预约参观或开展活动。'),
        Text(floors[0].split('').join(' · ')),
      ]),
      _box('3F · 综合书库与自习', [
        const Text('可开架阅览或自习。304 室为教师电子阅览室，仅供教师使用。'),
        Text(floors[1].split('').join(' · ')),
      ]),
      const Text('节假日安排、座位预约和活动请查看图书馆公众号。'),
      _wechat('福建师范大学协和学院图书馆'),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.topic;
    return Scaffold(
      appBar: AppBar(title: Text(t.title)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 32),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        children: [
          if (widget.mapBuilder != null && t.place.isNotEmpty)
            _map(t.place, '查看${t.place}位置'),
          ...switch (t) {
            GuideTopic.food => _food(),
            GuideTopic.library => _library(),
            GuideTopic.hospital => <Widget>[
              _box('校医院急诊电话', [
                _call('旗山急诊', '0591-22867671'),
                _call('仓山急诊', '0591-83465082'),
              ]),
              _box('门诊与急诊 · 手册时间', [
                const Text('普通门诊　周一至周五，随校部机关作息。各科出诊以当日排班为准。'),
                const Text('冬季急诊　12:00–14:00、17:00–次日 08:00'),
                const Text('夏季急诊　12:00–14:30、17:30–次日 08:00'),
                const Text('节假日　全天急诊'),
                const Text('手册所列急诊时段仅开放急诊室。普通就诊请在门诊时间前往，换季及假期安排以医院通知为准。'),
              ]),
              _box('其他常用电话', [
                _call('旗山保健科', '0591-22867677'),
                _call('旗山口腔科', '0591-22867680'),
                _call('仓山保健科', '0591-83465081'),
                _call('仓山口腔科', '0591-83431093'),
                _call('住院部', '0591-83465083'),
                _call('院办公室', '0591-83452589'),
                _call('医保办（公医办）', '0591-83465132'),
              ]),
              _steps('就诊流程', [
                '挂号后，到相应科室就诊。',
                '如需检查，按医嘱到对应科室办理。检查项目包括 B 超、心电图、脑电图、化验、胸透、拍片、造影或胃镜等。',
                '带检查结果回诊，由医生确定诊疗方案。',
                '核对费用并缴费。',
                '按医嘱取药、接受治疗或办理住院。治疗项目包括注射、换药、超声雾化、理疗、推拿、激光或手术等。',
              ]),
              _box('手册所列科室', [
                const Text(
                  '内科、外科、妇科、儿科、中医科、中西医结合科、耳鼻咽喉科、眼科、口腔科、皮肤科、理疗科、骨科、激光科、超声科、急诊科、肛肠科、老干部诊室',
                ),
              ]),
            ],
            GuideTopic.support => <Widget>[
              _box('星魁楼一楼 · 心理健康教育中心', [
                const Text('校内师生免费咨询，中心尊重你的选择，保护个人隐私。'),
                _call('咨询预约', '0591-22867181'),
                const Text('周一至周五　09:00–12:00、14:00–17:00\n周六、周日　14:00–17:00'),
                const Text('以上为值班时间，面谈时间以预约确认为准。'),
              ]),
              _box('心理援助', [
                const Text('想尽快找人聊聊，可以直接拨打心理援助热线，无需等待校内预约。'),
                _call('全国心理援助', '12356'),
                _call('指定福州接听', '0591-12356'),
                const Text('号码来源于福建省卫健委公告。'),
              ]),
              _wechat('福建师大协和心理健康教育中心', qr: true),
              _steps('预约与面谈', [
                '在值班时间打电话，或通过微信公众号预约。',
                '了解服务内容和咨询须知，选择咨询师和时间。',
                '签署咨询同意书，填写预约表。',
                '提前 10 分钟到中心等候，再与咨询师面谈。',
                '面谈结束后，可按需预约下一次咨询。',
              ]),
              const Text('如需改期，请提前 1 天告知中心。'),
            ],
          },
          const SizedBox(height: 16),
          Text(
            '参考学生手册第 143–148 页，临时调整以校方通知为准。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
