import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/background/background_diagnostics.dart';

const _channel = MethodChannel('newclass/native');
const _unknown = '无法检测';
const _guides = {
  '小米 / Redmi / POCO':
      '设置 → 应用设置 → 授权管理 → 后台自启动。允许 newclass 自启动，再到应用信息 → 省电策略，选择「无限制」。',
  'OPPO / 一加 / realme': '设置 → 应用 → 自启动管理，允许 newclass 自启动。再到电池 → 应用耗电管理，允许后台活动。',
  'vivo / iQOO': '设置 → 应用与权限 → 权限管理 → 自启动，允许 newclass。再到电池 → 后台耗电管理，允许后台高耗电。',
  '荣耀': '设置 → 应用 → 应用启动管理，找到 newclass，关闭自动管理，手动允许自启动、关联启动和后台活动。',
  '华为': '手机管家 → 应用启动管理，找到 newclass，改为手动管理，允许自动启动、关联启动和后台活动。检查电池设置中的省电模式。',
};

String? _guideFor(Map<String, dynamic> data) {
  final names = [
    data['brand'],
    data['manufacturer'],
  ].whereType<String>().map((v) => v.toLowerCase());
  for (final name in names) {
    if (RegExp('xiaomi|redmi|poco|小米').hasMatch(name)) {
      return _guides.keys.elementAt(0);
    }
    if (RegExp('oppo|realme|oneplus|一加').hasMatch(name)) {
      return _guides.keys.elementAt(1);
    }
    if (RegExp('vivo|iqoo').hasMatch(name)) return _guides.keys.elementAt(2);
    if (RegExp('honor|荣耀').hasMatch(name)) return '荣耀';
    if (RegExp('huawei|华为').hasMatch(name)) return '华为';
  }
  return null;
}

String _time(DateTime? value) => value == null
    ? '暂无记录'
    : DateFormat('yyyy-MM-dd HH:mm').format(value.toLocal());

String _outcome(RefreshOutcome? value) => switch (value) {
  RefreshOutcome.started => '已开始，尚无完成记录',
  RefreshOutcome.success => '成功',
  RefreshOutcome.notDue => '未到每日同步时间，已跳过',
  RefreshOutcome.nightPause => '夜间暂停教务同步，06:00 后恢复',
  RefreshOutcome.unconfigured => '未完成配置，已跳过',
  RefreshOutcome.noSession => '没有登录状态，请在课表页同步',
  RefreshOutcome.expired => '登录状态失效，请在课表页同步',
  RefreshOutcome.network => '网络连接失败或超时',
  RefreshOutcome.ambiguousRoom => '有多个同号房间，请先选择楼栋',
  RefreshOutcome.service => '查询失败或返回数据无效',
  RefreshOutcome.superseded => '已有更新数据，未覆盖',
  RefreshOutcome.localFailure => '本机处理失败',
  null => '暂无记录',
};

class DiagnosticsPage extends StatefulWidget {
  const DiagnosticsPage({super.key});

  @override
  State<DiagnosticsPage> createState() => _DiagnosticsPageState();
}

class _DiagnosticsPageState extends State<DiagnosticsPage>
    with WidgetsBindingObserver {
  bool get _android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  bool get _ios => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
  Map<String, dynamic> _system = {};
  RefreshDiagnostics? _local;
  bool _busy = false;
  DateTime? _checked;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<T?> _tryRead<T>(Future<T?> Function() read) async {
    try {
      return await read().timeout(const Duration(seconds: 5));
    } catch (_) {
      return null;
    }
  }

  Future<void> _check() async {
    if (_busy) return;
    setState(() => _busy = true);
    final (local, system) = await (
      _tryRead(RefreshDiagnostics.read),
      _tryRead(
        () async => _android || _ios
            ? _channel.invokeMapMethod<String, dynamic>('backgroundDiagnostics')
            : null,
      ),
    ).wait;
    if (!mounted) return;
    setState(() {
      _local = local;
      _system = system ?? {};
      _checked = DateTime.now();
      _busy = false;
    });
  }

  Future<void> _open(String target) async {
    final opened = await _tryRead(
      () => _channel.invokeMethod<bool>('openDiagnosticSettings', {
        'target': target,
      }),
    );
    if (!mounted || opened == true) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('无法打开，请到系统设置 → 应用 → newclass 手动查看')),
    );
  }

  Widget _section(IconData icon, String title, List<Widget> children) {
    final theme = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
              child: Row(
                children: [
                  Icon(icon, color: theme.colorScheme.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(title, style: theme.textTheme.titleMedium),
                  ),
                ],
              ),
            ),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _note(String text) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodySmall
          ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );

  Widget _row(
    String title,
    String detail, {
    String? target,
    bool warning = false,
  }) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: target == null ? null : () => _open(target),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: theme.textTheme.labelLarge),
                  const SizedBox(height: 2),
                  Text(
                    detail,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: warning
                          ? theme.colorScheme.error
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            if (target != null) const Icon(Icons.open_in_new, size: 18),
          ],
        ),
      ),
    );
  }

  Widget _setting(
    String key,
    String title,
    String yes,
    String no,
    String target, {
    bool expect = true,
  }) {
    final value = _system[key];
    return _row(
      title,
      value is bool ? (value ? yes : no) : _unknown,
      target: target,
      warning: value is bool && value != expect,
    );
  }

  String get _work => switch (_system['workState']) {
    'ENQUEUED' => '已排队，等待系统调度',
    'RUNNING' => '正在运行',
    'BLOCKED' => '暂时受阻',
    'INACTIVE' => '未发现活动的周期任务，请重新打开应用后再检测',
    _ => _unknown,
  };

  String get _next {
    final next = _system['nextAt'];
    if (_system['workState'] != 'ENQUEUED' ||
        next is! int ||
        next <= 0 ||
        next > 8640000000000000) {
      return _unknown;
    }
    final time = DateTime.fromMillisecondsSinceEpoch(next);
    return '${_time(time)}${time.isAfter(DateTime.now()) ? '' : ' · 已到预计时间，等待系统执行'}';
  }

  Widget _business(String title, RefreshRecord record) => _row(
    title,
    [
      '最近检查　${_time(record.checked)}',
      '检查结果　${_outcome(record.outcome)}',
      if (record.attempt != null)
        '最近尝试　${_time(record.attempt)} · ${_outcome(record.attemptOutcome)}',
      '最近成功　${_time(record.success)}',
    ].join('\n'),
  );

  Widget _widgets() {
    final counts = _system['widgets'];
    const labels = {
      'schedule': '今日课表',
      'electricity': '宿舍电量',
      'combined': '组合组件',
      'tasks': '待办',
      'countdown': '倒计时',
      'nextClass': '下一节课',
      'weekSchedule': '周课表',
      'weather': '校园天气',
      'cat': '校园橘猫',
    };
    return _section(Icons.widgets_outlined, '桌面组件', [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Wrap(
          spacing: 16,
          runSpacing: 12,
          children: labels.entries.map((entry) {
            final n = counts is Map ? counts[entry.key] : null;
            return Text(
              '${entry.value}　${n is int && n >= 0 ? '$n 个' : _unknown}',
            );
          }).toList(),
        ),
      ),
      if (_system['scheduleRenderedAt'] case final int ms
          when ms > 0 && ms <= 8640000000000000)
        _row('课表组件最近完整刷新', _time(DateTime.fromMillisecondsSinceEpoch(ms))),
      _note('刷新时间以应用向系统提交课表组件为准，不包含每分钟的倒计时更新。桌面实际显示时间由系统决定。'),
    ]);
  }

  Widget _brands() {
    final matched = _guideFor(_system);
    return _section(Icons.phone_android, '按品牌手动核查', [
      _note('自启动、后台保活和厂商省电策略无法检测。不同系统版本的菜单名称可能不同，可在设置中搜索「自启动」或「后台活动」。'),
      for (final brand in [
        ?matched,
        ..._guides.keys.where((b) => b != matched),
      ])
        ExpansionTile(
          key: ValueKey(brand),
          title: Text(brand),
          initiallyExpanded: brand == matched,
          children: [_note(_guides[brand]!)],
        ),
      _row('应用信息', '查看 newclass 的权限、电池和后台活动设置', target: 'app'),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final local = _local;
    return Scaffold(
      appBar: AppBar(title: const Text('后台刷新诊断')),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                FilledButton.icon(
                  onPressed: _busy ? null : _check,
                  icon: const Icon(Icons.refresh),
                  label: Text(_busy ? '检测中…' : '一键检测'),
                ),
                _note(
                  '仅读取本机状态，不会发起查询。${_checked == null ? '' : '\n最近检测　${_time(_checked)}'}',
                ),
                if (_checked != null) ...[
                  if (!_android && !_ios) _note('当前平台不支持系统诊断和后台调度。'),
                  if ((_android || _ios) && _system.isEmpty)
                    _note('暂时无法检测系统状态，请稍后重试。'),
                  if (_ios) ...[
                    _section(Icons.update, '后台 App 刷新', [
                      _setting(
                        'backgroundRefresh',
                        '后台 App 刷新',
                        '可用',
                        '已关闭或受限',
                        'app',
                      ),
                      _setting(
                        'powerSaver',
                        '低电量模式',
                        '已开启，可能暂停刷新',
                        '未开启',
                        'app',
                        expect: false,
                      ),
                      _row('系统调度', _work),
                      _row('最早执行时间', _next),
                      _row('最近一次后台任务', switch (_system['lastResult']) {
                        'success' => '已完成，查询结果见下方记录',
                        'expired' => '系统执行时间已用完',
                        'unavailable' => '暂时无法调度或启动后台任务',
                        'failed' => '刷新未完成，保留原有缓存',
                        _ => '暂无记录',
                      }),
                      _note('实际执行由 iOS 安排，可能延迟或跳过。'),
                      if (local != null) ...[
                        _business('后台课表同步', local.schedule),
                        _business('后台电量查询', local.power),
                      ],
                    ]),
                  ],
                  _section(Icons.history, '最近数据', [
                    if (local == null)
                      _note('暂时无法读取本机记录')
                    else ...[
                      _row('最近教务同步', _time(local.syncedAt)),
                      _row('电量成功查询', _time(local.queriedAt)),
                      _row('最近发现电量变化', _time(local.changedAt)),
                      _note(
                        '这里包含前台和后台查询。学校读数可能延迟，连续查到相同读数时，只更新查询时间。首次读数不计为变化。',
                      ),
                    ],
                  ]),
                  if (_android) ...[
                    _section(Icons.update, '后台刷新记录', [
                      _row(
                        'WorkManager 周期任务',
                        _work,
                        warning: _system['workState'] == 'INACTIVE',
                      ),
                      _row('预计下次执行', _next),
                      _note('约每 3 小时查电，每日同步课表。预计时间是最早可调度时间，网络和省电策略可能导致延迟。'),
                      if (local != null) ...[
                        const Divider(),
                        _business('后台课表同步', local.schedule),
                        _business('后台电量查询', local.power),
                        _note('后台记录也包含桌面组件发起的刷新。任务运行后可能跳过查询，只有实际更新成功才记为成功。'),
                      ],
                    ]),
                    _section(Icons.schedule, '组件刷新时间', [
                      _setting('exact', '精确闹钟', '可用', '未允许，组件刷新可能延迟', 'exact'),
                    ]),
                    _section(Icons.battery_saver_outlined, '电池与后台活动', [
                      _setting(
                        'exempt',
                        '电池优化',
                        '已豁免',
                        '正在优化，可能延迟刷新',
                        'battery',
                      ),
                      _setting(
                        'restricted',
                        '系统后台限制',
                        '后台活动受限',
                        '系统未报告限制',
                        'app',
                        expect: false,
                      ),
                      _setting(
                        'powerSaver',
                        '省电模式',
                        '已开启，可能延迟刷新',
                        '未开启',
                        'powerSaver',
                        expect: false,
                      ),
                    ]),
                    _widgets(),
                    _brands(),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
