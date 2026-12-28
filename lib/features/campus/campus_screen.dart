import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import 'campus_guide.dart';
import '../../core/ui/app_ui.dart';
import '../services/xiehe_services.dart';
import 'campus_map.dart';

enum CampusTab {
  overview('总览'),
  services('协和服务');

  const CampusTab(this.label);

  final String label;
}

class CampusScreen extends StatefulWidget {
  const CampusScreen({
    super.key,
    required this.tab,
    required this.onSelected,
    this.active = true,
    this.visibility,
    this.onOpenSchedule,
  });

  final CampusTab tab;
  final ValueChanged<CampusTab> onSelected;
  final bool active;

  /// 主壳下发的稳定可见性监听器，切 tab 不翻转构造参数整页重建。
  final ValueListenable<bool>? visibility;

  /// 「协和服务」里点课表时切到主课表页。
  final VoidCallback? onOpenSchedule;

  @override
  State<CampusScreen> createState() => _CampusScreenState();
}

class _CampusScreenState extends State<CampusScreen> {
  final _visited = <CampusTab>{};
  final _tabPositions = {for (final tab in CampusTab.values) tab: GlobalKey()};

  bool get _visible => widget.visibility?.value ?? widget.active;

  @override
  void initState() {
    super.initState();
    widget.visibility?.addListener(_visitTab);
    _visitTab();
  }

  @override
  void didUpdateWidget(covariant CampusScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.visibility != widget.visibility) {
      oldWidget.visibility?.removeListener(_visitTab);
      widget.visibility?.addListener(_visitTab);
    }
    if (widget.tab != oldWidget.tab ||
        (_visible && !oldWidget.active && widget.visibility == null)) {
      _visitTab();
    }
  }

  @override
  void dispose() {
    widget.visibility?.removeListener(_visitTab);
    super.dispose();
  }

  void _visitTab() {
    if (!_visible) return;
    final tab = widget.tab;
    final isNew = _visited.add(tab);
    if (isNew && mounted) setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_visible || widget.tab != tab) return;
      final tabContext = _tabPositions[tab]?.currentContext;
      if (tabContext != null) {
        Scrollable.ensureVisible(tabContext, alignment: .5);
      }
    });
  }

  // 页面实例缓存：切 tab 时 IndexedStack 其余已访问页拿到同一 widget
  // 实例直接跳过重建，不再整页 rebuild。
  final _pageCache = <CampusTab, Widget>{};

  Widget _buildPage(CampusTab tab) {
    return _pageCache.putIfAbsent(
      tab,
      () => switch (tab) {
        CampusTab.overview => const _CampusOverview(),
        CampusTab.services => XieheServicesScreen(
          onOpenSchedule: widget.onOpenSchedule,
        ),
      },
    );
  }

  Widget _buildTab(CampusTab tab, ThemeData theme) {
    final selected = widget.tab == tab;
    final colors = theme.colorScheme;
    return Semantics(
      key: _tabPositions[tab],
      button: true,
      selected: selected,
      child: Material(
        color: selected ? colors.primaryContainer : Colors.transparent,
        shape: const StadiumBorder(),
        clipBehavior: Clip.hardEdge,
        child: InkWell(
          key: ValueKey('campus-${tab.name}'),
          onTap: () => widget.onSelected(tab),
          child: Container(
            constraints: const BoxConstraints(minWidth: 56, minHeight: 42),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
            child: Text(
              tab.label,
              maxLines: 1,
              style: theme.textTheme.labelLarge?.copyWith(
                color: selected ? colors.primary : colors.onSurfaceVariant,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      type: MaterialType.transparency,
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            if (MediaQuery.sizeOf(context).height -
                    MediaQuery.viewInsetsOf(context).bottom >=
                560)
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 16, 20, 4),
                child: PageHeader(title: '校园'),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 4),
              child: Card(
                shape: const StadiumBorder(),
                clipBehavior: Clip.hardEdge,
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: LayoutBuilder(
                    builder: (context, constraints) => SingleChildScrollView(
                      primary: false,
                      scrollDirection: Axis.horizontal,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minWidth: constraints.maxWidth,
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            for (final tab in CampusTab.values)
                              _buildTab(tab, theme),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  for (final tab in CampusTab.values)
                    Offstage(
                      key: ValueKey(tab),
                      offstage: widget.tab != tab,
                      child: TickerMode(
                        enabled: widget.tab == tab,
                        child: ExcludeSemantics(
                          excluding: widget.tab != tab,
                          child: _visited.contains(tab)
                              ? _buildPage(tab)
                              : const SizedBox.shrink(),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CampusOverview extends StatelessWidget {
  const _CampusOverview();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListView(
      primary: false,
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      children: [
        Card(
          clipBehavior: Clip.hardEdge,
          child: Column(
            children: [
              _CampusSummary(
                accent: colors.tertiary,
                title: '校园地图',
                icon: Icons.map_outlined,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const CampusMapPage(),
                  ),
                ),
                details: const [Text('旗山校区平面图，含协和教学区')],
              ),
              for (final topic in GuideTopic.values) ...[
                const Divider(height: 1, indent: 68),
                _CampusSummary(
                  title: topic.title,
                  icon: topic.icon,
                  details: [Text(topic.summary)],
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => CampusGuide(
                        topic,
                        mapBuilder: (name) => CampusMapPage(room: name),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _CampusSummary extends StatelessWidget {
  const _CampusSummary({
    required this.title,
    required this.icon,
    required this.details,
    this.accent,
    this.onTap,
  });

  final String title;
  final IconData icon;
  final List<Widget> details;
  final Color? accent;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final color = accent ?? colors.primary;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
        child: Row(
          crossAxisAlignment: onTap == null
              ? CrossAxisAlignment.start
              : CrossAxisAlignment.center,
          children: [
            IconBadge(
              icon: icon,
              color: color,
              background: color.withValues(alpha: .11),
              iconSize: 22,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: DefaultTextStyle.merge(
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: colors.onSurface,
                      ),
                    ),
                    ...details,
                  ],
                ),
              ),
            ),
            if (onTap != null) ...[
              const SizedBox(width: 6),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: colors.outline,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
