import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/storage/settings_store.dart';
import '../../theme/appearance.dart';
import '../backup/backup.dart';
import '../calendar/calendar_data.dart';
import '../calendar/campus_calendar.dart';
import '../campus/campus_screen.dart';
import '../classrooms/classrooms.dart';
import '../electricity/electricity_screen.dart';
import '../friends/friends.dart';
import '../report/semester_report.dart';
import '../schedule/cat_profile.dart';
import '../schedule/home_layout.dart';
import '../schedule/insights.dart';
import '../schedule/schedule_preferences.dart';
import '../schedule/schedule_screen.dart';
import '../settings/diagnostics.dart';
import '../settings/settings_screen.dart';
import '../settings/widget_settings_page.dart';
import '../tasks/task_model.dart';
import '../tasks/task_store.dart';
import '../tasks/tasks.dart';
import '../update/update_preferences.dart';
import '../wallpaper/wallpaper.dart';
import 'search_index.dart';

Future<void> showGlobalSearch(BuildContext context) => Navigator.push<void>(
  context,
  MaterialPageRoute(builder: (_) => const GlobalSearchPage()),
);

Widget _panel(String title, Widget child) => Scaffold(
  appBar: AppBar(title: Text(title)),
  body: SafeArea(
    child: ListView(padding: const EdgeInsets.all(16), children: [child]),
  ),
);

final _shortcuts = <SearchEntry<Widget>>[
  SearchEntry(
    SearchGroup.campus,
    '空教室查询',
    '空闲时段、教学楼与收藏',
    const ClassroomsPage(),
    '自习 座位',
  ),
  SearchEntry(
    SearchGroup.campus,
    '好友课表',
    '扫码导入与共同空闲',
    const FriendsPage(),
    '二维码 分享 朋友',
  ),
  SearchEntry(SearchGroup.campus, '作业与待办', '日历、任务与归档', const TasksPage()),
  SearchEntry(
    SearchGroup.campus,
    '校历与倒计时',
    '学期、放假和自定义日期',
    const CalendarPage(),
  ),
  SearchEntry(
    SearchGroup.campus,
    '课程统计',
    '学期进度与课次',
    const StatisticsPage(),
    '早八 晚课',
  ),
  SearchEntry(SearchGroup.campus, '学期回顾', '生成学期报告', const SemesterReportPage()),
  SearchEntry(SearchGroup.campus, '课表变动', '近期教务变更', const ChangesPage(), '调课'),
  SearchEntry(
    SearchGroup.campus,
    '宿舍水电',
    '河西协和智慧学工 / 榕苑师大系统',
    Scaffold(
      appBar: AppBar(title: const Text('宿舍电费')),
      body: const ElectricityScreen(embedded: true),
    ),
    '寝室',
  ),
  SearchEntry(SearchGroup.campus, '快递身份码', '淘宝与拼多多', const IdentityPage()),
  // TODO(待实测): 协和校园地图未制作，入口隐藏。
  // SearchEntry(SearchGroup.campus, '校园地图', '离线查看，双指缩放', const CampusMapPage()),
  SearchEntry(
    SearchGroup.settings,
    '自定义今日主页',
    '模块排序与显示',
    const HomeLayoutPage(),
    '天气 简报',
  ),
  SearchEntry(
    SearchGroup.settings,
    '课表偏好与学期存档',
    '作息、显示与历史课表',
    const SchedulePreferencesPage(),
    '冬季 夏季 周末',
  ),
  SearchEntry(
    SearchGroup.settings,
    '背景与课表壁纸',
    '背景图片、锁屏和桌面',
    const WallpaperPage(),
    '模糊',
  ),
  SearchEntry(
    SearchGroup.settings,
    '桌面组件',
    '添加与独立配置',
    const WidgetSettingsPage(),
    '小部件',
  ),
  SearchEntry(
    SearchGroup.settings,
    '猫咪小屋',
    '名字、装扮与小鱼干',
    const CatProfilePage(),
  ),
  SearchEntry(
    SearchGroup.settings,
    '备份与恢复',
    '个人设置码 · 扫码或从图片恢复',
    const BackupPage(),
    '换机 二维码 迁移',
  ),
  SearchEntry(
    SearchGroup.settings,
    '后台运行与刷新诊断',
    '权限、电池和后台记录',
    const DiagnosticsPage(),
    '精确闹钟',
  ),
  SearchEntry(
    SearchGroup.settings,
    '应用主题',
    '选择配色',
    _panel('应用主题', const AppearancePreferences()),
    '外观 颜色',
  ),
  SearchEntry(
    SearchGroup.settings,
    '应用更新',
    '下载线路与更新偏好',
    _panel('应用更新', const UpdatePreferences()),
    '版本',
  ),
  SearchEntry(
    SearchGroup.settings,
    '账号与学期',
    '教务账号、宿舍房间号、开学日期',
    const SettingsScreen(),
    '密码 设置',
  ),
];

class GlobalSearchPage extends StatefulWidget {
  const GlobalSearchPage({super.key});
  @override
  State<GlobalSearchPage> createState() => _GlobalSearchPageState();
}

class _GlobalSearchPageState extends State<GlobalSearchPage> {
  final _text = TextEditingController();
  SearchGroup? _group;
  late final SettingsStore _store;
  late final TaskStore _tasks;
  late int _owner;
  List<SearchEntry> _personal = [];
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _store = context.read<SettingsStore>();
    _owner = _store.revision;
    _tasks = TaskStore.of(_store);
    _store.addListener(_changed);
    _tasks.addListener(_changed);
    campusCalendar.addListener(_changed);
    _index();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      await Future.wait([_tasks.ensureLoaded(), campusCalendar.load()]);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  void _index() {
    final now = DateTime.now();
    _personal = personalEntries(
      schedule: _store.schedule,
      semesterStart: _store.semesterStart,
      now: now,
      tasks: _tasks.items,
      events: campusCalendar.events(now, includePast: true),
    ).toList();
  }

  void _changed() {
    if (_owner != _store.revision) {
      _owner = _store.revision;
      _text.clear();
      _group = null;
      _failed = false;
      unawaited(_load());
    }
    setState(_index);
  }

  @override
  void dispose() {
    _store.removeListener(_changed);
    _tasks.removeListener(_changed);
    campusCalendar.removeListener(_changed);
    _text.dispose();
    super.dispose();
  }

  Future<void> _open(SearchEntry item) async {
    if (_owner != _store.revision || !_store.isConfigured) return;
    FocusScope.of(context).unfocus();
    switch (item.value) {
      case CourseMatch(:final course, :final week):
        await showCourseDetails(context, course, week);
      case TaskItem task:
        await openTaskDetail(context, task.id);
      case CalendarEvent event:
        final jump = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(event.label),
            content: Text(
              '${dateKey(event.date)}${event.date == event.end ? '' : ' 至 ${dateKey(event.end)}'}\n${event.status(DateTime.now())}',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('关闭'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('查看校历'),
              ),
            ],
          ),
        );
        if (jump == true && mounted) await _push(const CalendarPage());
      case Widget page:
        await _push(page);
    }
  }

  Future<void> _push(Widget page) =>
      Navigator.push<void>(context, MaterialPageRoute(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final query = _text.text.trim();
    final suggested = query.isEmpty && _group == null;
    final results = suggested
        ? _shortcuts.take(6).toList()
        : searchEntries([..._personal, ..._shortcuts], query, group: _group);
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: TextField(
          autofocus: true,
          controller: _text,
          textInputAction: TextInputAction.search,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => FocusScope.of(context).unfocus(),
          decoration: InputDecoration.collapsed(
            hintText: '搜课程、教师、教室、作业或设置',
            hintStyle: theme.textTheme.bodyMedium,
          ),
        ),
        actions: [
          if (_text.text.isNotEmpty)
            IconButton(
              tooltip: '清空',
              icon: const Icon(Icons.clear),
              onPressed: () => setState(_text.clear),
            ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: Row(
                    children: [
                      for (final g in <SearchGroup?>[
                        null,
                        ...SearchGroup.values,
                      ])
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text(g?.label ?? '全部'),
                            showCheckmark: false,
                            selected: g == _group,
                            onSelected: (_) => setState(() => _group = g),
                          ),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                  child: Text(
                    suggested ? '常用入口' : '${results.length} 个结果',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: colors.primary,
                    ),
                  ),
                ),
                if (_failed || _tasks.failed)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 20),
                    child: Text('部分本地数据读取失败'),
                  ),
                Expanded(
                  child: results.isEmpty
                      ? const Center(child: Text('没有找到匹配内容'))
                      : ListView.builder(
                          key: ValueKey((query, _group)),
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          itemCount: results.length,
                          itemBuilder: (context, i) {
                            final item = results[i];
                            final icon = switch (item.group) {
                              SearchGroup.course => Icons.menu_book_outlined,
                              SearchGroup.task => Icons.task_alt,
                              SearchGroup.calendar => Icons.event_outlined,
                              SearchGroup.campus => Icons.school_outlined,
                              SearchGroup.settings => Icons.settings_outlined,
                            };
                            return ListTile(
                              leading: CircleAvatar(
                                backgroundColor: colors.primaryContainer,
                                foregroundColor: colors.onPrimaryContainer,
                                child: Icon(icon, size: 20),
                              ),
                              title: Text(
                                item.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                item.subtitle,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => _open(item),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
