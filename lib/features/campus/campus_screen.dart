import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/storage/settings_store.dart';
import '../../core/ui/app_ui.dart';
import '../../data/pickup_history.dart';
import '../electricity/dorm_area.dart';
import '../electricity/electricity_screen.dart';
import '../pickup/pickup_screen.dart';
import '../services/xiehe_services.dart';

enum CampusTab {
  overview('总览'),
  services('协和服务'),
  electricity('宿舍电费'),
  identity('快递身份码'),
  pickup('外卖查询');

  const CampusTab(this.label);

  final String label;
}

class CampusScreen extends StatefulWidget {
  const CampusScreen({
    super.key,
    required this.tab,
    required this.onSelected,
    required this.active,
    this.onOpenSchedule,
  });

  final CampusTab tab;
  final ValueChanged<CampusTab> onSelected;
  final bool active;

  /// 「协和服务」里点课表时切到主课表页。
  final VoidCallback? onOpenSchedule;

  @override
  State<CampusScreen> createState() => _CampusScreenState();
}

class _CampusScreenState extends State<CampusScreen> {
  final _visited = <CampusTab>{};
  final _tabPositions = {for (final tab in CampusTab.values) tab: GlobalKey()};
  final _historyStore = PickupHistoryStore();
  Future<List<PickupHistoryEntry>>? _pickupHistory;
  int? _pickupRevision;

  @override
  void initState() {
    super.initState();
    _visitTab();
  }

  @override
  void didUpdateWidget(covariant CampusScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.tab != oldWidget.tab || (widget.active && !oldWidget.active)) {
      _visitTab();
    }
  }

  void _visitTab() {
    if (!widget.active) return;
    final tab = widget.tab;
    _visited.add(tab);
    if (tab == CampusTab.overview) _pickupHistory = _historyStore.load();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.active || widget.tab != tab) return;
      final tabContext = _tabPositions[tab]?.currentContext;
      if (tabContext != null) {
        Scrollable.ensureVisible(tabContext, alignment: .5);
      }
    });
  }

  void _refreshPickupHistory() {
    if (!mounted || !widget.active || widget.tab != CampusTab.overview) return;
    final history = _historyStore.load();
    setState(() {
      _pickupHistory = history;
    });
  }

  Widget _buildPage(CampusTab tab) => switch (tab) {
    CampusTab.overview => _CampusOverview(
      key: ValueKey(_pickupRevision),
      pickupHistory: _pickupHistory!,
      onSelected: widget.onSelected,
    ),
    CampusTab.services => XieheServicesScreen(
      onOpenSchedule: widget.onOpenSchedule,
      onOpenElectricity: () => widget.onSelected(CampusTab.electricity),
    ),
    CampusTab.electricity => ElectricityScreen(
      embedded: true,
      active: widget.active && widget.tab == tab,
    ),
    CampusTab.identity => const _CampusIdentity(),
    CampusTab.pickup => PickupScreen(
      key: ValueKey(_pickupRevision),
      embedded: true,
      onHistoryChanged: _refreshPickupHistory,
    ),
  };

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
        clipBehavior: Clip.antiAlias,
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
    if (_isIOS) {
      final revision = context.select((SettingsStore store) => store.revision);
      // IndexedStack keeps both pages alive, including the old FutureBuilder data.
      if (_pickupRevision != null &&
          _pickupRevision != revision &&
          _pickupHistory != null) {
        _pickupHistory = _historyStore.load();
      }
      _pickupRevision = revision;
    }
    final theme = Theme.of(context);
    return Material(
      type: MaterialType.transparency,
      child: SafeArea(
        bottom: false,
        child: ExcludeFocus(
          excluding: !widget.active,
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
                  clipBehavior: Clip.antiAlias,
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
                child: IndexedStack(
                  index: widget.tab.index,
                  sizing: StackFit.expand,
                  children: [
                    for (final tab in CampusTab.values)
                      TickerMode(
                        key: ValueKey(tab),
                        enabled: widget.active && widget.tab == tab,
                        child: _visited.contains(tab)
                            ? _buildPage(tab)
                            : const SizedBox.shrink(),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CampusOverview extends StatelessWidget {
  const _CampusOverview({
    super.key,
    required this.pickupHistory,
    required this.onSelected,
  });

  final Future<List<PickupHistoryEntry>> pickupHistory;
  final ValueChanged<CampusTab> onSelected;

  @override
  Widget build(BuildContext context) {
    final balance = context.select((SettingsStore store) => store.balance);
    final dormArea = context.select((SettingsStore store) => store.dormArea);
    final dormBuilding = context.select((SettingsStore store) => store.dormBuilding);
    final degree = balance?.displayDegree ?? '';
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final type = theme.textTheme;
    final format = DateFormat('yyyy-MM-dd HH:mm');
    return ListView(
      primary: false,
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      children: [
        Card(
          clipBehavior: Clip.antiAlias,
          child: _CampusSummary(
            title: '宿舍水电 · ${DormAreaText.electricityTitle(dormArea, dormBuilding)}',
            icon: Icons.bolt_rounded,
            onTap: () => onSelected(CampusTab.electricity),
            details: [
              if (balance == null)
                Text(
                  dormArea == SettingsStore.dormAreaRongyuan
                      ? '师大每月结算，工行 App 缴费，点开看说明'
                      : '微信「协和智慧学工」小程序办理，点开看说明',
                )
              else ...[
                Text(
                  '${degree.isEmpty ? '—' : degree} 度',
                  style: type.headlineMedium?.copyWith(
                    color: colors.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text('最近查询 ${format.format(balance.fetchedAt.toLocal())}'),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        DormAreaInfoCard(
          title: DormAreaText.logisticsTitle(dormArea, dormBuilding),
          lines: DormAreaText.logisticsLines(dormArea),
          icon: Icons.home_work_outlined,
        ),
        const SizedBox(height: 14),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              _CampusSummary(
                accent: colors.secondary,
                title: '空教室查询',
                icon: Icons.meeting_room_outlined,
                onTap: () => showDialog<void>(
                  context: context,
                  builder: (_) => AlertDialog(
                    title: const Text('空教室查询'),
                    content: const Text(
                      '协和教务系统的空教室查询页需要在校园网内实测确认后才能接入，'
                      '暂未开放。需要找自习教室时，可先看课表里河西 A/B 教学楼的占用情况，'
                      '或在微信「协和智慧教务」小程序里查看。',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('知道了'),
                      ),
                    ],
                  ),
                ),
                details: const [Text('协和教务空教室页待校园网实测，暂未开放')],
              ),
              const Divider(height: 1, indent: 68, endIndent: 16),
              _CampusSummary(
                accent: colors.tertiary,
                title: '校园地图',
                icon: Icons.map_outlined,
                onTap: () => showDialog<void>(
                  context: context,
                  builder: (_) => AlertDialog(
                    title: const Text('校园地图'),
                    content: const Text('协和校园地图待制作，河西教学楼、榕苑宿舍区位置确认后上线。'),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('知道了'),
                      ),
                    ],
                  ),
                ),
                details: const [Text('协和校园地图待制作')],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.qr_code_rounded,
                      size: 22,
                      color: colors.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(child: Text('快递取件', style: type.titleMedium)),
                  ],
                ),
                const SizedBox(height: 14),
                const _IdentityButtons(compact: true),
                if (_isIOS) ...[
                  const SizedBox(height: 10),
                  Text(
                    '若只打开首页，请在应用内搜索「身份码」。',
                    style: type.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        FutureBuilder<List<PickupHistoryEntry>>(
          future: pickupHistory,
          builder: (context, snapshot) {
            final latest = snapshot.data?.firstOrNull;
            final loading = snapshot.connectionState == ConnectionState.waiting;
            return Card(
              clipBehavior: Clip.antiAlias,
              child: _CampusSummary(
                title: '外卖柜查询',
                icon: Icons.inventory_2_outlined,
                onTap: () => onSelected(CampusTab.pickup),
                details: [
                  if (latest == null)
                    Text(loading ? '正在读取查询记录…' : '暂无查询记录')
                  else ...[
                    Text(
                      '最近查询 · ${latest.statusLabel}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text(format.format(latest.queriedAt.toLocal())),
                  ],
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}

bool get _isAndroid =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

bool get _isIOS => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

class IdentityPage extends StatelessWidget {
  const IdentityPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('快递身份码')),
    body: const SafeArea(child: _CampusIdentity()),
  );
}

class _CampusIdentity extends StatelessWidget {
  const _CampusIdentity();

  @override
  Widget build(BuildContext context) {
    return ListView(
      primary: false,
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      children: [
        Card(
          child: _CampusSummary(
            title: '打开应用查看身份码',
            icon: Icons.qr_code_rounded,
            details: [
              Text(
                _isIOS ? '需安装对应应用。若只打开首页，请在应用内搜索「身份码」。' : '需安装对应的 Android 应用',
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        const _IdentityButtons(),
        if (_isAndroid) ...[
          const SizedBox(height: 16),
          const Card(
            child: _CampusSummary(
              title: '更多快捷入口',
              icon: Icons.touch_app_outlined,
              details: [
                Text('长按桌面上的应用图标，可打开身份码、今日课表或宿舍电量。'),
                Text('下拉展开快捷设置，点「编辑」，将拼多多身份码或淘宝身份码磁贴拖到常用区域。'),
              ],
            ),
          ),
        ],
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

enum _IdentityTarget {
  pinduoduo('拼多多', Icons.shopping_bag_outlined),
  taobao('淘宝', Icons.shopping_cart_outlined);

  const _IdentityTarget(this.label, this.icon);

  final String label;
  final IconData icon;
}

class _IdentityButtons extends StatelessWidget {
  const _IdentityButtons({this.compact = false});

  final bool compact;

  static const _channel = MethodChannel('newclass/native');

  Future<void> _invoke(
    BuildContext context,
    _IdentityTarget target, {
    bool pin = false,
  }) async {
    if (!_isAndroid && !_isIOS) {
      _showMessage(context, '请在${target.label}应用内查看身份码');
      return;
    }
    final failure = _isIOS
        ? '无法打开${target.label}，请确认已安装应用并在应用内搜索「身份码」。'
        : pin
        ? '无法将${target.label}身份码添加到桌面'
        : '无法打开${target.label}身份码';
    try {
      final accepted = await _channel.invokeMethod<bool>(
        pin ? 'pinCampusIdentity' : 'openCampusIdentity',
        {'target': target.name},
      );
      if (!context.mounted) return;
      if (accepted != true) {
        _showMessage(context, failure);
      } else if (pin) {
        _showMessage(context, '已请求添加${target.label}身份码，请在桌面确认。取消后不会添加。');
      }
    } on PlatformException catch (error) {
      if (!context.mounted) return;
      final message = switch (error.code) {
        _ when _isIOS => failure,
        'activity_not_found' => '未找到可打开身份码的${target.label}应用',
        'security_error' => pin ? '请检查「桌面快捷方式」权限' : '系统限制打开${target.label}',
        'pin_unsupported' => '当前桌面不支持固定快捷方式',
        _ => failure,
      };
      _showMessage(context, message);
    } on MissingPluginException {
      if (context.mounted) _showMessage(context, failure);
    }
  }

  void _showMessage(BuildContext context, String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _sourceCard(BuildContext context, _IdentityTarget target) {
    final colors = Theme.of(context).colorScheme;
    final accent = target == _IdentityTarget.pinduoduo
        ? colors.tertiary
        : colors.secondary;
    final type = Theme.of(context).textTheme;
    return FilledButton.tonal(
      key: ValueKey('identity-${target.name}'),
      onPressed: () => _invoke(context, target),
      style: FilledButton.styleFrom(
        backgroundColor: compact
            ? colors.surfaceContainerLow
            : colors.surfaceContainerLowest,
        foregroundColor: colors.onSurface,
        textStyle: compact ? type.titleSmall : type.titleMedium,
        padding: compact
            ? const EdgeInsets.symmetric(horizontal: 10, vertical: 10)
            : const EdgeInsets.all(18),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(compact ? 15 : 22),
        ),
      ),
      child: Row(
        children: [
          if (compact)
            Icon(target.icon, size: 20, color: accent)
          else
            IconBadge(
              icon: target.icon,
              color: accent,
              background: accent.withValues(alpha: .11),
            ),
          SizedBox(width: compact ? 7 : 14),
          Expanded(child: Text(target.label)),
          const SizedBox(width: 4),
          Icon(
            Icons.arrow_outward_rounded,
            size: compact ? 16 : 20,
            color: colors.onSurfaceVariant,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 8.0;
        final minCardWidth =
            (compact ? 68 : 180) +
            3 * MediaQuery.textScalerOf(context).scale(15);
        final sideBySide = constraints.maxWidth >= 2 * minCardWidth + gap;
        final width = sideBySide
            ? (constraints.maxWidth - gap) / 2
            : constraints.maxWidth;
        return Wrap(
          spacing: gap,
          runSpacing: compact ? gap : 12,
          children: [
            for (final target in _IdentityTarget.values)
              SizedBox(
                width: width,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    _sourceCard(context, target),
                    if (!compact && _isAndroid)
                      TextButton.icon(
                        key: ValueKey('pin-identity-${target.name}'),
                        onPressed: () => _invoke(context, target, pin: true),
                        icon: const Icon(Icons.add_to_home_screen_rounded),
                        label: Text('添加${target.label}身份码到桌面'),
                      ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}
