import 'package:material_ui/material_ui.dart';

import '../calendar/campus_calendar.dart';
import 'records_screen.dart';

/// 「协和服务」聚合：把微信「协和学院智慧教务」与「协和智慧学工」
/// 两个小程序的功能同步进 App。App 已能做的点击直达；绑定微信身份、
/// 需在小程序里办理的，弹说明指引去对应小程序，不编造菜单细节。
enum XieheServiceAction {
  schedule,
  grades,
  exams,
  calendar,
  electricity,
  miniProgram,
}

class XieheServiceItem {
  const XieheServiceItem({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.action,
    this.miniProgram = '',
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final XieheServiceAction action;

  /// action 为 miniProgram 时要去的小程序名。
  final String miniProgram;

  bool get inApp => action != XieheServiceAction.miniProgram;
}

abstract final class XieheServices {
  static const jiaowuGroup = '智慧教务';
  static const xuegongGroup = '智慧学工';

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
    XieheServiceItem(
      title: '我的课程 / 学习进度',
      subtitle: '课程在课表里看，学习进度在小程序',
      icon: Icons.menu_book_outlined,
      action: XieheServiceAction.miniProgram,
      miniProgram: '协和学院智慧教务',
    ),
    XieheServiceItem(
      title: '课程签到',
      subtitle: '课堂签到在小程序办理',
      icon: Icons.how_to_reg_outlined,
      action: XieheServiceAction.miniProgram,
      miniProgram: '协和学院智慧教务',
    ),
    XieheServiceItem(
      title: '课堂评价',
      subtitle: '评教在小程序办理',
      icon: Icons.rate_review_outlined,
      action: XieheServiceAction.miniProgram,
      miniProgram: '协和学院智慧教务',
    ),
    XieheServiceItem(
      title: '学业预警',
      subtitle: '预警通知在小程序查看',
      icon: Icons.warning_amber_outlined,
      action: XieheServiceAction.miniProgram,
      miniProgram: '协和学院智慧教务',
    ),
    XieheServiceItem(
      title: '消息订阅',
      subtitle: '教务消息订阅在小程序设置',
      icon: Icons.notifications_outlined,
      action: XieheServiceAction.miniProgram,
      miniProgram: '协和学院智慧教务',
    ),
    XieheServiceItem(
      title: '学术讲座',
      subtitle: '讲座信息在小程序查看',
      icon: Icons.school_outlined,
      action: XieheServiceAction.miniProgram,
      miniProgram: '协和学院智慧教务',
    ),
    XieheServiceItem(
      title: '打印电子成绩单 / 在学证明',
      subtitle: '电子证明打印在小程序办理',
      icon: Icons.print_outlined,
      action: XieheServiceAction.miniProgram,
      miniProgram: '协和学院智慧教务',
    ),
    XieheServiceItem(
      title: '空教室',
      subtitle: '空教室查询在小程序查看',
      icon: Icons.meeting_room_outlined,
      action: XieheServiceAction.miniProgram,
      miniProgram: '协和学院智慧教务',
    ),
  ];

  static const xuegong = <XieheServiceItem>[
    XieheServiceItem(
      title: '河西宿舍水电',
      subtitle: 'App 内看说明，办理在智慧学工小程序',
      icon: Icons.bolt_outlined,
      action: XieheServiceAction.electricity,
    ),
    XieheServiceItem(
      title: '请假 / 销假',
      subtitle: '请假申请与销假在小程序办理',
      icon: Icons.event_busy_outlined,
      action: XieheServiceAction.miniProgram,
      miniProgram: '协和智慧学工',
    ),
    XieheServiceItem(
      title: '宿舍报修',
      subtitle: '宿舍维修报修在小程序办理',
      icon: Icons.build_outlined,
      action: XieheServiceAction.miniProgram,
      miniProgram: '协和智慧学工',
    ),
    XieheServiceItem(
      title: '节假日去向',
      subtitle: '假期去向登记在小程序办理',
      icon: Icons.luggage_outlined,
      action: XieheServiceAction.miniProgram,
      miniProgram: '协和智慧学工',
    ),
    XieheServiceItem(
      title: '学生证补办',
      subtitle: '学生证补办在小程序办理',
      icon: Icons.badge_outlined,
      action: XieheServiceAction.miniProgram,
      miniProgram: '协和智慧学工',
    ),
  ];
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
        if (onOpenSchedule != null) {
          onOpenSchedule!();
        } else {
          _miniDialog(context, item);
        }
      case XieheServiceAction.electricity:
        if (onOpenElectricity != null) {
          onOpenElectricity!();
        } else {
          _miniDialog(context, item);
        }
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
      case XieheServiceAction.miniProgram:
        _miniDialog(context, item);
    }
  }

  void _miniDialog(BuildContext context, XieheServiceItem item) {
    final name = item.miniProgram.isEmpty ? '协和学院智慧教务' : item.miniProgram;
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(item.title),
        content: Text(
          '这项功能绑定微信身份，本应用无法直接办理。'
          '请在微信里打开「$name」小程序办理。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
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
                  trailing: Icon(
                    items[i].inApp
                        ? Icons.chevron_right_rounded
                        : Icons.open_in_new_rounded,
                    size: 20,
                  ),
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
      _group(context, XieheServices.xuegongGroup, XieheServices.xuegong),
      const SizedBox(height: 12),
      Text(
        '带跳转图标的功能绑定微信身份，需在对应小程序办理；其余在本应用内完成。',
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    ],
  );
}
