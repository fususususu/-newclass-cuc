import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum HomeModule {
  weather('校园天气', Icons.wb_cloudy_outlined),
  timer('课程倒计时', Icons.timer_outlined),
  agenda('今日与明日课程', Icons.today_outlined),
  tasks('作业与待办', Icons.task_alt_rounded),
  calendar('放假倒计时', Icons.beach_access_outlined),
  briefing('每日校园简报', Icons.newspaper_outlined),
  power('宿舍电量', Icons.bolt_rounded),
  pickup('外卖柜', Icons.takeout_dining_outlined);

  const HomeModule(this.label, this.icon);
  final String label;
  final IconData icon;
}

final homeLayout = ValueNotifier(const HomeLayout());

@immutable
class HomeLayout {
  const HomeLayout({
    this.order = HomeModule.values,
    this.hidden = const {HomeModule.power, HomeModule.pickup},
  });
  static const _key = 'home.modules.v1';
  final List<HomeModule> order;
  final Set<HomeModule> hidden;
  Iterable<HomeModule> get visible => order.where((m) => !hidden.contains(m));

  static HomeLayout load(SharedPreferences prefs) {
    final saved = prefs.get(_key);
    if (saved is! List<String>) return const HomeLayout();
    final modules = HomeModule.values.asNameMap();
    final order = <HomeModule>{};
    final hidden = <HomeModule>{};
    for (final entry in saved) {
      final off = entry.startsWith('-');
      final module = modules[off ? entry.substring(1) : entry];
      if (module != null && order.add(module) && off) hidden.add(module);
    }
    if (order.isEmpty) return const HomeLayout();
    hidden.addAll(const HomeLayout().hidden.difference(order));
    order.addAll(HomeModule.values);
    return HomeLayout(order: order.toList(), hidden: hidden);
  }

  HomeLayout move(int from, int to) {
    final items = order.toList();
    items.insert(to, items.removeAt(from));
    return HomeLayout(order: items, hidden: hidden);
  }

  HomeLayout toggle(HomeModule module, bool show) => HomeLayout(
    order: order,
    hidden: show ? hidden.difference({module}) : {...hidden, module},
  );

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    final ok = await prefs.setStringList(_key, [
      for (final m in order) '${hidden.contains(m) ? '-' : ''}${m.name}',
    ]);
    if (!ok) throw StateError('无法保存主页布局');
    homeLayout.value = this;
  }
}

class HomeLayoutPage extends StatefulWidget {
  const HomeLayoutPage({super.key});
  @override
  State<HomeLayoutPage> createState() => _HomeLayoutPageState();
}

class _HomeLayoutPageState extends State<HomeLayoutPage> {
  HomeLayout draft = homeLayout.value;
  bool saving = false;

  Future<void> _save() async {
    setState(() => saving = true);
    try {
      await draft.save();
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (!mounted) return;
      setState(() => saving = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('保存失败，请重试')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('今日主页'),
        actions: [
          TextButton(onPressed: saving ? null : _save, child: const Text('保存')),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ReorderableListView.builder(
              buildDefaultDragHandles: false,
              padding: const EdgeInsets.all(16),
              header: Padding(
                padding: const EdgeInsets.only(left: 8, bottom: 12),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '拖动左侧手柄调整顺序',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    TextButton(
                      onPressed: () =>
                          setState(() => draft = const HomeLayout()),
                      child: const Text('恢复默认'),
                    ),
                  ],
                ),
              ),
              itemCount: draft.order.length,
              onReorderItem: (from, to) =>
                  setState(() => draft = draft.move(from, to)),
              itemBuilder: (context, i) {
                final m = draft.order[i];
                final enabled = !draft.hidden.contains(m);
                return Card(
                  key: ValueKey('layout-${m.name}'),
                  elevation: 0,
                  color: colors.surfaceContainerLowest,
                  child: Row(
                    children: [
                      ReorderableDragStartListener(
                        index: i,
                        child: const SizedBox.square(
                          dimension: 48,
                          child: Icon(Icons.drag_handle_rounded),
                        ),
                      ),
                      Icon(
                        m.icon,
                        color: enabled ? colors.primary : colors.outline,
                        size: 21,
                      ),
                      Expanded(
                        child: SwitchListTile(
                          contentPadding: const EdgeInsetsDirectional.only(
                            start: 10,
                            end: 12,
                          ),
                          value: enabled,
                          title: Text(m.label),
                          subtitle: m == HomeModule.briefing
                              ? const Text('仅控制首页卡片')
                              : null,
                          onChanged: (show) =>
                              setState(() => draft = draft.toggle(m, show)),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
