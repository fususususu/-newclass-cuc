import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/storage/settings_store.dart';

/// 宿舍区文案：河西在协和校区内，走协和后勤；榕苑在师大旗山校区内，
/// 水电与后勤走师大系统。河西公开入口未查到，只写说明不编造链接。
abstract final class DormAreaText {
  static String label(String area) =>
      area == SettingsStore.dormAreaRongyuan ? '榕苑（师大）' : '河西（协和）';

  static List<String> buildings(String area) =>
      area == SettingsStore.dormAreaRongyuan
      ? [for (var i = 1; i <= 15; i++) '榕$i']
      : [for (var i = 1; i <= 10; i++) '河西$i#'];

  static String electricityTitle(String area, [String building = '']) {
    final system = area == SettingsStore.dormAreaRongyuan ? '师大系统' : '协和智慧学工';
    final place = building.isEmpty
        ? (area == SettingsStore.dormAreaRongyuan ? '榕苑' : '河西')
        : building;
    return '$place水电 · $system';
  }

  static String dormLabel(String area, String building, String room) {
    final parts = [
      label(area),
      if (building.isNotEmpty) building,
      if (room.isNotEmpty) '$room室',
    ];
    return parts.join(' · ');
  }

  static List<String> electricityLines(String area) =>
      area == SettingsStore.dormAreaRongyuan
      ? const [
          '榕苑在师大旗山校区内，水电费每月结算一次（暑假两月一并结算），全宿舍一起算。',
          '缴费：打开中国工商银行 App，进入「水电费」缴纳；首次需扫楼栋缴费二维码绑定，业主姓名填「福建师范大学」。',
          '单价：电费 0.533 元/度，水费 2.6 元/吨。',
          '免额度：每人每月免 5 度电、2 吨水，缴费前按宿舍实住人数直接扣除。',
          '金额为 0 元的项目不要勾选，否则缴费会报错；到缴费时间楼管会在楼下和楼栋群通知。',
        ]
      : const [
          '河西宿舍在协和校区内，水电走协和学院自己的系统，与榕苑的师大系统不通用。',
          '查询/缴费：在微信里打开「协和智慧学工」小程序，宿舍水电在里面办理。',
          '小程序绑定的是微信身份，本应用无法直接读取里面的电量数据。',
        ];

  static String logisticsTitle(String area, [String building = '']) =>
      building.isEmpty
      ? (area == SettingsStore.dormAreaRongyuan ? '宿舍后勤 · 师大' : '宿舍后勤 · 协和')
      : '$building后勤 · ${area == SettingsStore.dormAreaRongyuan ? '师大' : '协和'}';

  static List<String> logisticsLines(String area) =>
      area == SettingsStore.dormAreaRongyuan
      ? const [
          '榕苑门禁与报修走师大后勤：进楼可用福Star App 身份码或刷脸，也可刷校园卡。',
          '水电缴费走师大系统，见「宿舍电费」页说明。',
        ]
      : const [
          '河西宿舍事务走协和学院自己的系统：在微信里打开「协和智慧学工」小程序办理。',
          '水电也走协和系统，见「宿舍电费」页说明。',
        ];
}

/// 河西 / 榕苑分段选择，写入 SettingsStore 并持久化。
class DormAreaSelector extends StatelessWidget {
  const DormAreaSelector({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.watch<SettingsStore>();
    return SegmentedButton<String>(
      segments: const [
        ButtonSegment(
          value: SettingsStore.dormAreaHexi,
          label: Text('河西（协和）'),
          icon: Icon(Icons.apartment_rounded),
        ),
        ButtonSegment(
          value: SettingsStore.dormAreaRongyuan,
          label: Text('榕苑（师大）'),
          icon: Icon(Icons.school_outlined),
        ),
      ],
      selected: {store.dormArea},
      onSelectionChanged: (selection) => store.setDormArea(selection.first),
    );
  }
}

/// 宿舍三级选择：区 → 楼栋 → 房间号（可选填）。
class DormSelector extends StatelessWidget {
  const DormSelector({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.watch<SettingsStore>();
    final buildings = DormAreaText.buildings(store.dormArea);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const DormAreaSelector(),
        const SizedBox(height: 12),
        Text(
          store.isRongyuan ? '楼栋（榕1–榕15）' : '楼栋（以实际楼栋为准）',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final building in buildings)
              ChoiceChip(
                label: Text(building),
                selected: store.dormBuilding == building,
                onSelected: (_) => store.setDormBuilding(building),
              ),
            ActionChip(
              label: const Text('自定义'),
              onPressed: () => _customBuilding(context, store),
            ),
          ],
        ),
        if (store.dormBuilding.isEmpty) ...[
          const SizedBox(height: 8),
          Text(
            '还没选楼栋，选好后水电与后勤说明会按你的楼栋显示。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
        const SizedBox(height: 12),
        TextFormField(
          key: ValueKey('dorm-room-${store.dormArea}-${store.dormBuilding}'),
          initialValue: store.dormRoom,
          decoration: const InputDecoration(
            labelText: '房间号（可选填）',
            hintText: '如 301',
            border: OutlineInputBorder(),
          ),
          onFieldSubmitted: store.setDormRoom,
          onChanged: (value) {
            if (value.trim().isEmpty) store.setDormRoom('');
          },
        ),
      ],
    );
  }

  Future<void> _customBuilding(
    BuildContext context,
    SettingsStore store,
  ) async {
    final controller = TextEditingController(text: store.dormBuilding);
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('自定义楼栋'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: '如 河西4# / 榕7'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text.trim()),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    if (value != null && value.isNotEmpty) {
      await store.setDormBuilding(value);
    }
  }
}

/// 按宿舍区展示水电/后勤说明卡。
class DormAreaInfoCard extends StatelessWidget {
  const DormAreaInfoCard({
    super.key,
    required this.title,
    required this.lines,
    this.icon = Icons.info_outline_rounded,
  });

  final String title;
  final List<String> lines;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 22, color: colors.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(title, style: theme.textTheme.titleMedium),
                ),
              ],
            ),
            const SizedBox(height: 10),
            for (final line in lines) ...[
              Text(
                line,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
            ],
          ],
        ),
      ),
    );
  }
}
