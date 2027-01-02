part of 'app.dart';

class _MainShell extends StatefulWidget {
  const _MainShell({super.key, required this.destination, required this.now});

  final DateTime Function() now;

  final ValueNotifier<_Destination> destination;

  @override
  State<_MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<_MainShell> {
  // Build tabs on first use. Timed offstage builds compete with scrolling.
  final Set<_MainTab> _visited = {_MainTab.today};
  final _navButtons = <(_MainTab, bool), Widget>{};
  late _MainTab _currentTab;
  // 可见性用稳定监听器下发：切 tab 不再靠翻转 active 参数重建
  // 离开页与进入页整页，页面内部只有时钟/天气等小部件响应。
  final _scheduleVisible = ValueNotifier(true);
  final _studyVisible = ValueNotifier(false);
  final _campusVisible = ValueNotifier(false);
  final _settingsVisible = ValueNotifier(false);
  late final _settingsPage = _SettingsPage(visibility: _settingsVisible);
  // 页面 widget 实例缓存：切 tab 时 destination 变化会重跑整个
  // shell build，此前 IndexedStack 里每个已访问页都拿到新 widget
  // 并整页 rebuild（含隐藏页）。参数未变时返回同一实例，元素
  // 直接跳过更新，只付新页本身的构建成本。
  (bool, double)? _schedulePageKey;
  Widget? _schedulePage;
  Widget? _studyPage;
  CampusTab? _campusPageKey;
  Widget? _campusPage;
  _MainTab _scheduleTab = _MainTab.today;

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
  void dispose() {
    widget.destination.removeListener(_rememberDestination);
    _scheduleVisible.dispose();
    _studyVisible.dispose();
    _campusVisible.dispose();
    _settingsVisible.dispose();
    super.dispose();
  }

  void _rememberDestination() {
    final main = widget.destination.value.main;
    _visited.add(main);
    if (main == _MainTab.today || main == _MainTab.week) _scheduleTab = main;
    _currentTab = main;
    _scheduleVisible.value = main == _MainTab.today || main == _MainTab.week;
    _studyVisible.value = main == _MainTab.study;
    _campusVisible.value = main == _MainTab.campus;
    _settingsVisible.value = main == _MainTab.settings;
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
                      leading: defaultTargetPlatform == TargetPlatform.windows
                          ? Padding(
                              padding: const EdgeInsets.symmetric(vertical: 16),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.auto_stories_rounded,
                                    size: 28,
                                  ),
                                  if (extended) ...[
                                    const SizedBox(width: 12),
                                    Text(
                                      '协和',
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleLarge,
                                    ),
                                  ],
                                ],
                              ),
                            )
                          : null,
                      extended: extended,
                      labelType: extended
                          ? NavigationRailLabelType.none
                          : NavigationRailLabelType.all,
                      minExtendedWidth: (railLabelWidth + 92).clamp(
                        184.0,
                        width / 3,
                      ),
                      scrollable: true,
                      trailing: defaultTargetPlatform == TargetPlatform.windows
                          ? Padding(
                              padding: const EdgeInsets.only(top: 20),
                              child: IconButton(
                                tooltip: syncEndpoint.isEmpty ? '课表同步与手机授权' : '账号云同步',
                                icon: const Icon(Icons.devices_rounded),
                                onPressed: () => Navigator.push(
                                  context,
                                  MaterialPageRoute<void>(
                                    builder: (_) => syncEndpoint.isEmpty
                                        ? const DesktopCloudPage()
                                        : const AccountSyncPage(),
                                  ),
                                ),
                              ),
                            )
                          : null,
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
                  // Offstage suppresses paint; TickerMode pauses hidden animations.
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _page(
                        tab == _MainTab.today || tab == _MainTab.week,
                        _cachedSchedulePage(width),
                      ),
                      _page(
                        tab == _MainTab.study,
                        _visited.contains(_MainTab.study)
                            ? _cachedStudyPage()
                            : const SizedBox.shrink(),
                      ),
                      _page(
                        tab == _MainTab.campus,
                        _visited.contains(_MainTab.campus)
                            ? _cachedCampusPage(destination)
                            : const SizedBox.shrink(),
                      ),
                      _page(
                        tab == _MainTab.settings,
                        _visited.contains(_MainTab.settings)
                            ? _settingsPage
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            bottomNavigationBar: wide
                ? null
                : RepaintBoundary(child: _bottomBar(context, tab)),
          ),
        );
      },
    );
  }

  Widget _page(bool visible, Widget child) => Offstage(
    offstage: !visible,
    child: TickerMode(
      enabled: visible,
      child: ExcludeFocus(
        excluding: !visible,
        child: ExcludeSemantics(excluding: !visible, child: child),
      ),
    ),
  );

  Widget _cachedSchedulePage(double width) {
    final showToday = _scheduleTab == _MainTab.today;
    final limit = _scheduleTab == _MainTab.week || width >= 740
        ? 1160.0
        : 680.0;
    final key = (showToday, limit);
    if (_schedulePageKey != key || _schedulePage == null) {
      _schedulePageKey = key;
      _schedulePage = _limit(
        limit,
        ScheduleScreen(
          now: widget.now,
          showToday: showToday,
          visibility: _scheduleVisible,
        ),
      );
    }
    return _schedulePage!;
  }

  Widget _cachedStudyPage() {
    return _studyPage ??= _limit(
      760,
      StudyScreen(now: widget.now, visibility: _studyVisible),
    );
  }

  Widget _cachedCampusPage(_Destination destination) {
    if (_campusPageKey != destination.campus || _campusPage == null) {
      _campusPageKey = destination.campus;
      _campusPage = _limit(
        760,
        CampusScreen(
          tab: destination.campus,
          onSelected: _selectCampus,
          visibility: _campusVisible,
          onOpenSchedule: () => _select(_MainTab.week),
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
                  child: Icon(
                    selected ? destination.active : destination.icon,
                    size: selected ? 25 : 23,
                    color: foreground,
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
          elevation: 0,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(35),
            side: BorderSide(color: colors.outlineVariant),
          ),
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
                    PositionedDirectional(
                      start: start,
                      top: 7,
                      width: width,
                      height: 34,
                      child: indicator,
                    ),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final item in _items.keys)
                          Expanded(
                            child: _navButtons.putIfAbsent(
                              (item, item == tab),
                              () => Builder(
                                builder: (context) => _navigationButton(
                                  Theme.of(context),
                                  item,
                                  item == tab,
                                ),
                              ),
                            ),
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

class _SettingsPage extends StatelessWidget {
  const _SettingsPage({required this.visibility});

  final ValueListenable<bool> visibility;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: 680),
      child: SettingsScreen(visibility: visibility),
    ),
  );
}
