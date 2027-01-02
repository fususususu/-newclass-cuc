import 'package:material_ui/material_ui.dart';

import 'account_sync.dart';
import 'sync_engine.dart';

class AccountSyncPage extends StatelessWidget {
  const AccountSyncPage({super.key});
  Future<bool> confirm(BuildContext context, String text) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('确认操作'),
          content: Text(text),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('确认'),
            ),
          ],
        ),
      ) ??
      false;
  Future<void> history(BuildContext context, SyncEngine e, String scope) async {
    try {
      final entries = await e.history(scope);
      if (!context.mounted || !e.active) return;
      final selected = await showDialog<int>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: Text('${syncScopes[scope]} · 历史版本'),
          children: [
            if (entries.isEmpty) const ListTile(title: Text('还没有备份')),
            for (final row in entries)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, row['version']),
                child: Text(
                  "第 ${row['version']} 版   ${DateTime.fromMillisecondsSinceEpoch(row['stamp']).toString().substring(0, 16)}",
                ),
              ),
          ],
        ),
      );
      if (selected == null || !context.mounted || !e.active) return;
      if (await confirm(context, '恢复第 $selected 版？这会替换本机对应内容，并保存为新的云端版本。')) {
        await e.sync(
          only: scope,
          restore: selected,
          expected: entries.first['version'],
        );
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('读取历史失败，请稍后再试')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = AccountSync.instance;
    return Scaffold(
      appBar: AppBar(title: const Text('账号云同步')),
      body: ListenableBuilder(
        listenable: service,
        builder: (context, _) {
          final e = service.engine;
          final allowed = e != null && !e.busy && !e.revoked;
          return ListView(
            padding: const EdgeInsets.all(18),
            children: [
              Icon(
                Icons.cloud_sync_outlined,
                size: 48,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(height: 12),
              Text(
                e?.revoked == true ? '本机已被移除' : service.status,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              const Text(
                '教务登录成功后自动关联。课表变更后加密上传，打开应用、返回前台和运行期间会检查更新。教务密码和登录会话不会上传。',
              ),
              const SizedBox(height: 12),
              if (e?.busy == true) const LinearProgressIndicator(),
              FilledButton(
                onPressed: e?.busy == true ? null : service.refresh,
                child: const Text('立即检查更新'),
              ),
              if (e != null) ...[
                for (final scope in syncScopes.keys) ...[
                  SwitchListTile(
                    title: Text(syncScopes[scope]!),
                    subtitle: Text(
                      e.messages[scope] ?? (e.enabled(scope) ? '等待同步' : '仅本机'),
                    ),
                    value: e.enabled(scope),
                    onChanged: !allowed ? null : (v) => e.toggle(scope, v),
                  ),
                  if (e.enabled(scope))
                    Wrap(
                      children: [
                        TextButton(
                          onPressed: allowed
                              ? () => history(context, e, scope)
                              : null,
                          child: const Text('历史版本'),
                        ),
                        if (e.conflicts.containsKey(scope))
                          for (final source in ['cloud', 'local'])
                            TextButton(
                              onPressed: !allowed
                                  ? null
                                  : () async {
                                      if (await confirm(
                                        context,
                                        source == 'cloud'
                                            ? '用云端版本替换本机未同步的修改？'
                                            : '以本机内容创建新版本，其他设备将收到本次修改。',
                                      )) {
                                        await e.sync(
                                          only: scope,
                                          prefer: source,
                                        );
                                      }
                                    },
                              child: Text(source == 'cloud' ? '使用云端' : '保留本机'),
                            ),
                      ],
                    ),
                ],
                const Text('待办不含附件。个人考试包含手动安排和个人选择。设置仅包含主题、首页布局、背景调节和课表偏好。'),
                const Divider(),
                ListTile(
                  title: const Text('已连接设备'),
                  trailing: IconButton(
                    icon: const Icon(Icons.refresh),
                    onPressed: !allowed ? null : () => devices(context, e),
                  ),
                ),
                for (final d in e.devices)
                  ListTile(
                    title: Text(
                      "${d['platform']} · ${d['device'].substring(0, 6)}",
                    ),
                    subtitle: Text(
                      "最近使用 ${DateTime.fromMillisecondsSinceEpoch(d['seen']).toString().substring(0, 16)}",
                    ),
                    trailing: d['device'] == e.cloud.device
                        ? const Text('本机')
                        : TextButton(
                            onPressed: !allowed
                                ? null
                                : () async {
                                    if (await confirm(
                                          context,
                                          '移除这台设备的同步权限？已下载的内容会留在该设备。',
                                        ) &&
                                        context.mounted) {
                                      await devices(context, e, d['device']);
                                    }
                                  },
                            child: const Text('移除'),
                          ),
                  ),
              ],
            ],
          );
        },
      ),
    );
  }

  Future<void> devices(
    BuildContext context,
    SyncEngine e, [
    String? remove,
  ]) async {
    try {
      await e.listDevices(remove);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('设备列表更新失败')));
      }
    }
  }
}
