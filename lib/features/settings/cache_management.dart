import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/update/apk_installer.dart';
import '../calendar/calendar_store.dart';
import '../calendar/campus_calendar.dart';
import '../weather/weather_service.dart';
import 'temporary_exports.dart';

enum _Item {
  update('更新包', '仅清理超过 7 天的安装包和下载分段。'),
  temporary('临时文件', '仅清理超过 24 小时的回顾图片或诊断报告临时副本。'),
  weather('校园天气', '清除天气预报，下次刷新时重新获取。'),
  calendar('校历缓存', '恢复内置校历，保留个人倒计时。');

  const _Item(this.title, this.note);
  final String title;
  final String note;
}

typedef _Usage = ({int total, int removable, bool active});

String _size(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
}

bool get _ios => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

Future<_Usage?> _measure(_Item item, SharedPreferences? prefs) async {
  try {
    switch (item) {
      case _Item.update:
        final info = await ApkInstaller.cacheInfo();
        return (
          total: info.total,
          removable: info.expired,
          active: info.active,
        );
      case _Item.temporary:
        final info = await temporaryExports(ios: _ios);
        return (total: info.total, removable: info.expired, active: false);
      case _Item.weather:
      case _Item.calendar:
        if (prefs == null) return null;
        final keys = item == _Item.weather
            ? WeatherService.cacheKeys
            : CalendarStore.cacheKeys;
        var bytes = 0;
        for (final key in keys) {
          final value = prefs.get(key);
          if (value is String) {
            bytes += utf8.encode(value).length;
          } else if (value is int) {
            bytes += 8;
          } else if (value != null) {
            return null;
          }
        }
        return (total: bytes, removable: bytes, active: false);
    }
  } catch (_) {
    return null;
  }
}

class CacheManagementPage extends StatefulWidget {
  const CacheManagementPage({super.key});

  @override
  State<CacheManagementPage> createState() => _CacheManagementPageState();
}

class _CacheManagementPageState extends State<CacheManagementPage> {
  final _items = [
    if (ApkInstaller.supported) _Item.update,
    if (ApkInstaller.supported || _ios) _Item.temporary,
    _Item.weather,
    _Item.calendar,
  ];
  Map<_Item, _Usage?> _usage = {};
  bool _busy = true;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    if (!_busy) setState(() => _busy = true);
    SharedPreferences? prefs;
    try {
      final store = await SharedPreferences.getInstance();
      await store.reload();
      prefs = store;
    } catch (_) {
      // File sizes remain available even if preferences cannot be read.
    }
    final entries = await Future.wait(
      _items.map((item) async => MapEntry(item, await _measure(item, prefs))),
    );
    if (!mounted) return;
    setState(() {
      _usage = Map.fromEntries(entries);
      _busy = false;
    });
  }

  Future<void> _clear(_Item item) async {
    if (_busy) return;
    final confirmed = await showDialog<bool>(
      animationStyle: AnimationStyle.noAnimation,
      context: context,
      builder: (context) => AlertDialog(
        title: Text('清理${item.title}？'),
        content: Text(item.note),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认清理'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || _busy) return;
    setState(() => _busy = true);
    var message = '已清理${item.title}';
    try {
      switch (item) {
        case _Item.update:
          await ApkInstaller.clear(expiredOnly: true);
        case _Item.temporary:
          await temporaryExports(ios: _ios, clearExpired: true);
        case _Item.weather:
          await WeatherService.shared.clearCache();
        case _Item.calendar:
          await campusCalendar.clearCache();
      }
    } catch (_) {
      message = '未能完成清理，请在下载或刷新结束后重试';
    }
    if (!mounted) return;
    await _refresh();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _tile(_Item item) {
    final usage = _usage[item];
    final detail = usage == null
        ? '大小暂不可用'
        : '约 ${_size(usage.total)}${usage.active ? ' · 下载任务进行中，已保护' : ' · 可清理 ${_size(usage.removable)}'}';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(item.title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(detail),
            Text(item.note, style: Theme.of(context).textTheme.bodySmall),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                key: ValueKey(item.name),
                onPressed: _busy || usage == null || usage.removable == 0
                    ? null
                    : () => _clear(item),
                child: const Text('清理'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('缓存管理'),
      actions: [
        IconButton(
          tooltip: '重新统计',
          onPressed: _busy ? null : _refresh,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text('仅统计下列缓存的文件或数据大小。清理不会删除登录凭据、课表、作业附件、背景或其他个人数据。'),
              const SizedBox(height: 12),
              if (_busy) const LinearProgressIndicator(),
              if (_usage.isNotEmpty) ..._items.map(_tile),
            ],
          ),
        ),
      ),
    ),
  );
}
