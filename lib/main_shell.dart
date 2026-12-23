part of 'app.dart';

class _MainShell extends StatefulWidget {
  const _MainShell({super.key, required this.destination, required this.now});

  final DateTime Function() now;

  final ValueNotifier<_Destination> destination;

  @override
  State<_MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<_MainShell>
    with SingleTickerProviderStateMixin {
  final Set<_MainTab> _visited = {_MainTab.today};
  late final _pageMotion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 205),
    value: 1,
  );
  late _MainTab _currentTab;
  // 页面 widget 实例缓存：切 tab 时 destination 变化会重跑整个
  // shell build，此前 IndexedStack 里每个已访问页都拿到新 widget
  // 并整页 rebuild（含隐藏页）。参数未变时返回同一实例，元素
  // 直接跳过更新，只付新页本身的构建成本。
  (bool, bool, double)? _schedulePageKey;
  Widget? _schedulePage;
  bool? _studyActive;
  Widget? _studyPage;
  (CampusTab, bool)? _campusPageKey;
  Widget? _campusPage;
  _MainTab _scheduleTab = _MainTab.today;
  double _motionDirection = 0;
  bool _reduceMotion = false;

  static const _items = {
    _MainTab.today: (
      label: '今日课表',
      icon: Icons.today_outlined,
      active: Icons.today_rounded,
    ),
    _MainTab.week: (
      label: '课表',
      icon: Icons.grid_view_outlined,
      active: Icons.grid_view_rounded,
    ),
    _MainTab.study: (
      label: '学习',
      icon: Icons.menu_book_outlined,
      active: Icons.menu_book_rounded,
    ),
    _MainTab.campus: (
      label: '校园',
      icon: Icons.account_balance_outlined,
      active: Icons.account_balance_rounded,
    ),
    _MainTab.settings: (
      label: '设置',
      icon: Icons.settings_outlined,
      active: Icons.settings_rounded,
    ),
  };

  @override
  void initState() {
    super.initState();
    _currentTab = widget.destination.value.main;
    _rememberDestination();
    widget.destination.addListener(_rememberDestination);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_reduceMotion) _pageMotion.value = 1;
  }

  @override
  void dispose() {
    widget.destination.removeListener(_rememberDestination);
    _pageMotion.dispose();
    super.dispose();
  }

  void _rememberDestination() {
    final main = widget.destination.value.main;
    _visited.add(main);
    if (main == _MainTab.today || main == _MainTab.week) _scheduleTab = main;
    if (main == _currentTab) return;
    _motionDirection = main.index > _currentTab.index ? 1 : -1;
    _currentTab = main;
    if (!_reduceMotion) _pageMotion.forward(from: 0);
  }

  void _select(_MainTab tab) {
    if (tab != _currentTab) unawaited(AppHaptics.tap());
    FocusManager.instance.primaryFocus?.unfocus();
    widget.destination.value = (
      main: tab,
      campus: widget.destination.value.campus,
    );
  }

  void _selectCampus(CampusTab tab) {
    FocusManager.instance.primaryFocus?.unfocus();
    widget.destination.value = (main: _MainTab.campus, campus: tab);
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 840;
    final extended = width >= 1100;
    final railLabelWidth = MediaQuery.textScalerOf(context).scale(14) * 4;
    return ValueListenableBuilder<_Destination>(
      valueListenable: widget.destination,
      builder: (context, destination, _) {
        final tab = destination.main;
        return AppBackground(
          child: Scaffold(
            backgroundColor: Colors.transparent,
            body: Row(
              children: [
                if (wide)
                  SafeArea(
                    right: false,
                    child: NavigationRail(
                      extended: extended,
                      labelType: extended
                          ? NavigationRailLabelType.none
                          : NavigationRailLabelType.all,
                      minExtendedWidth: (railLabelWidth + 92).clamp(
                        184.0,
                        width / 3,
                      ),
                      scrollable: true,
                      selectedIndex: tab.index,
                      onDestinationSelected: (index) =>
                          _select(_MainTab.values[index]),
                      destinations: [
                        for (final MapEntry(key: item, value: destination)
                            in _items.entries)
                          NavigationRailDestination(
                            icon: Icon(destination.icon),
                            selectedIcon: Icon(destination.active),
                            label: Text(
                              destination.label,
                              key: ValueKey('main-${item.name}'),
                            ),
                          ),
                      ],
                    ),
                  ),
                Expanded(
                  key: const ValueKey('pages'),
                  child: AnimatedBuilder(
                    animation: _pageMotion,
                    builder: (context, child) {
                      final progress = Curves.easeOutCubic.transform(
                        _pageMotion.value,
                      );
                      // 只做平移合成：此前整页 Opacity<1 每帧强制
                      // 全屏 saveLayer 离屏合成，低端机切 tab 掉帧；
                      // ClipRect 同样多一层裁剪，一并去掉。
                      return FractionalTranslation(
                        translation: Offset(
                          _motionDirection * .022 * (1 - progress),
                          0,
                        ),
                        child: child,
                      );
                    },
                    // 页面内容栅格缓存，切换动画只做合成不重绘整页。
                    child: RepaintBoundary(
                      child: IndexedStack(
                        index: switch (tab) {
                          _MainTab.today || _MainTab.week => 0,
                          _MainTab.study => 1,
                          _MainTab.campus => 2,
                          _MainTab.settings => 3,
                        },
                        sizing: StackFit.expand,
                        children: [
                          _cachedSchedulePage(tab, width),
                          // 与校园/设置一致：访问后常驻，避免每次切回重建
                          // 整页并重算课程统计；隐藏时停掉分钟 tick。
                          if (_visited.contains(_MainTab.study))
                            _cachedStudyPage(tab)
                          else
                            const SizedBox.shrink(),
                          if (_visited.contains(_MainTab.campus))
                            _cachedCampusPage(destination, tab)
                          else
                            const SizedBox.shrink(),
                          if (_visited.contains(_MainTab.settings))
                            _limit(680, const SettingsScreen())
                          else
                            const SizedBox.shrink(),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            bottomNavigationBar: wide ? null : _bottomBar(context, tab),
          ),
        );
      },
    );
  }

  Widget _cachedSchedulePage(_MainTab tab, double width) {
    final showToday = _scheduleTab == _MainTab.today;
    final active = tab == _MainTab.today;
    final limit = _scheduleTab == _MainTab.week || width >= 740
        ? 1160.0
        : 680.0;
    final key = (showToday, active, limit);
    if (_schedulePageKey != key || _schedulePage == null) {
      _schedulePageKey = key;
      _schedulePage = RepaintBoundary(
        child: _limit(
          limit,
          ScheduleScreen(now: widget.now, showToday: showToday, active: active),
        ),
      );
    }
    return _schedulePage!;
  }

  Widget _cachedStudyPage(_MainTab tab) {
    final active = tab == _MainTab.study;
    if (_studyActive != active || _studyPage == null) {
      _studyActive = active;
      _studyPage = RepaintBoundary(
        child: _limit(760, StudyScreen(now: widget.now, active: active)),
      );
    }
    return _studyPage!;
  }

  Widget _cachedCampusPage(_Destination destination, _MainTab tab) {
    final active = tab == _MainTab.campus;
    final key = (destination.campus, active);
    if (_campusPageKey != key || _campusPage == null) {
      _campusPageKey = key;
      _campusPage = RepaintBoundary(
        child: _limit(
          760,
          CampusScreen(
            tab: destination.campus,
            onSelected: _selectCampus,
            active: active,
            onOpenSchedule: () => _select(_MainTab.week),
          ),
        ),
      );
    }
    return _campusPage!;
  }

  Widget _limit(double width, Widget page) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: width),
      child: page,
    ),
  );

  Widget _navigationButton(ThemeData theme, _MainTab item, bool selected) {
    final destination = _items[item]!;
    final colors = theme.colorScheme;
    final foreground = selected ? colors.primary : colors.onSurfaceVariant;
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        key: ValueKey('main-${item.name}'),
        customBorder: const StadiumBorder(),
        onTap: () => _select(item),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 34,
                child: Center(
                  child: AnimatedScale(
                    scale: selected ? 1.08 : 1,
                    duration: _reduceMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    child: Icon(
                      selected ? destination.active : destination.icon,
                      size: 23,
                      color: foreground,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 3),
              Text(
                destination.label,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelMedium?.copyWith(
                  fontSize: 11.7,
                  color: foreground,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bottomBar(BuildContext context, _MainTab tab) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(15, 0, 15, 10),
      child: Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 4),
        child: Material(
          color: colors.surfaceContainerLowest,
          elevation: 2,
          surfaceTintColor: Colors.transparent,
          shadowColor: colors.shadow.withValues(alpha: .23),
          borderRadius: BorderRadius.circular(35),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
            child: LayoutBuilder(
              builder: (context, bounds) {
                final slot = bounds.maxWidth / _items.length;
                final width = (slot * .86).clamp(0.0, 62.0).toDouble();
                final start = slot * tab.index + (slot - width) / 2;
                final indicator = IgnorePointer(
                  key: const ValueKey('main-indicator'),
                  child: DecoratedBox(
                    decoration: ShapeDecoration(
                      shape: const StadiumBorder(),
                      color: colors.primaryContainer,
                    ),
                  ),
                );
                return Stack(
                  children: [
                    if (_reduceMotion)
                      PositionedDirectional(
                        start: start,
                        top: 7,
                        width: width,
                        height: 34,
                        child: indicator,
                      )
                    else
                      AnimatedPositionedDirectional(
                        start: start,
                        top: 7,
                        width: width,
                        height: 34,
                        duration: const Duration(milliseconds: 260),
                        curve: Curves.easeOutCubic,
                        child: indicator,
                      ),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final item in _items.keys)
                          Expanded(
                            child: _navigationButton(theme, item, item == tab),
                          ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
