import 'package:material_ui/material_ui.dart';

import '../calendar/campus_calendar.dart';
import 'records_screen.dart';

/// 「协和服务」：只放 App 内能直接查看/办理的功能。
/// 只能去微信小程序办理的事项不在这里列入口。
enum XieheServiceAction { schedule, grades, exams, calendar, electricity }

class XieheServiceItem {
  const XieheServiceItem({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.action,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final XieheServiceAction action;
}

abstract final class XieheServices {
  static const jiaowuGroup = '教务';
  static const dormGroup = '宿舍';

  static const jiaowu = <XieheServiceItem>[
    XieheServiceItem(
      title: '本周课表',
      subtitle: 'App 内查看，校园网同步后离线可用',
      icon: Icons.calendar_view_week_outlined,
      action: XieheServiceAction.schedule,
    ),
    XieheServiceItem(
      title: '成绩查询',
      subtitle: '期中、期末成绩（校园网实测待验证）',
      icon: Icons.grading_outlined,
      action: XieheServiceAction.grades,
    ),
    XieheServiceItem(
      title: '考试安排',
      subtitle: '考试时间、地点与座位（校园网实测待验证）',
      icon: Icons.assignment_outlined,
      action: XieheServiceAction.exams,
    ),
    XieheServiceItem(
      title: '校历',
      subtitle: '2026–2027 学年校历与假期倒计时',
      icon: Icons.event_note_outlined,
      action: XieheServiceAction.calendar,
    ),
  ];

  static const dorm = <XieheServiceItem>[
    XieheServiceItem(
      title: '宿舍水电',
      subtitle: '按河西 / 榕苑及楼栋查看水电说明',
      icon: Icons.bolt_outlined,
      action: XieheServiceAction.electricity,
    ),
  ];

  static const all = <XieheServiceItem>[...jiaowu, ...dorm];
}

class XieheServicesScreen extends StatelessWidget {
  const XieheServicesScreen({
    super.key,
    this.onOpenSchedule,
    this.onOpenElectricity,
  });

  final VoidCallback? onOpenSchedule;
  final VoidCallback? onOpenElectricity;

  void _open(BuildContext context, XieheServiceItem item) {
    switch (item.action) {
      case XieheServiceAction.schedule:
        onOpenSchedule?.call();
      case XieheServiceAction.electricity:
        onOpenElectricity?.call();
      case XieheServiceAction.calendar:
        Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const CalendarPage()));
      case XieheServiceAction.grades:
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => const RecordsScreen(kind: RecordsKind.grades),
          ),
        );
      case XieheServiceAction.exams:
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => const RecordsScreen(kind: RecordsKind.exams),
          ),
        );
    }
  }

  Widget _group(
    BuildContext context,
    String title,
    List<XieheServiceItem> items,
  ) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 4, 8),
          child: Text(
            title,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) const Divider(height: 1, indent: 68, endIndent: 16),
                ListTile(
                  leading: Icon(
                    items[i].icon,
                    color: theme.colorScheme.primary,
                  ),
                  title: Text(items[i].title),
                  subtitle: Text(items[i].subtitle),
                  trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                  onTap: () => _open(context, items[i]),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ListView(
    primary: false,
    padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
    children: [
      _group(context, XieheServices.jiaowuGroup, XieheServices.jiaowu),
      const SizedBox(height: 16),
      _group(context, XieheServices.dormGroup, XieheServices.dorm),
    ],
  );
}
