import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/usage_tracker.dart';

class UsagePreferences extends StatefulWidget {
  const UsagePreferences({super.key});

  @override
  State<UsagePreferences> createState() => _UsagePreferencesState();
}

class _UsagePreferencesState extends State<UsagePreferences> {
  bool _busy = false;

  Future<void> _change(UsageTracker tracker, bool enable) async {
    if (_busy) return;
    if (enable) {
      final confirmed = await showDialog<bool>(
        animationStyle: AnimationStyle.noAnimation,
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('参与使用统计？'),
          content: const SingleChildScrollView(
            child: Text(
              '用于了解每天有多少台设备打开 newclass、平均使用多久。\n\n'
              '仅将北京时间日期、每日随机标识和当天累计前台秒数发送到 newclass 官网的 EdgeOne 云函数。不会发送学号、账号、设备编号或课表。网络服务商在处理请求时可见 IP 地址。\n\n'
              '离线记录最多补传前两天。关闭后停止统计并清空未发送记录，已汇总的数据会保留。是否参与不影响任何功能。',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('不参与'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('同意参与'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    setState(() => _busy = true);
    try {
      await tracker.setEnabled(enable);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('保存失败，请重试')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tracker = context.watch<UsageTracker?>();
    if (tracker == null) return const SizedBox.shrink();
    return SwitchListTile(
      title: const Text('参与使用统计'),
      subtitle: Text(
        !tracker.available
            ? '此版本未启用统计服务，不收集数据'
            : tracker.enabled
            ? switch (tracker.todayConfirmed) {
                true => '服务器已确认今日活跃，使用时长会继续更新',
                false => '今日活跃尚未确认，稍后会自动重试',
                null => '正在等待服务器确认今日活跃',
              }
            : '自愿参与，帮助了解每日活跃安装数和平均使用时长',
      ),
      value: tracker.enabled,
      onChanged: _busy || !tracker.available
          ? null
          : (value) => _change(tracker, value),
    );
  }
}
