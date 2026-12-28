import 'package:material_ui/material_ui.dart';

import '../../core/app_version.dart' show AppVersion;

import '../../core/update/apk_installer.dart';
import '../../core/update/update_settings.dart';
import '../../data/update_service.dart';
import 'update_dialog.dart';

bool _checking = false;
int _manualRequest = 0;

Future<void> checkAutomaticUpdate(BuildContext context) async {
  if (_checking ||
      updateDialogOpen ||
      (!AppVersion.isIOS && !ApkInstaller.supported)) {
    return;
  }
  _checking = true;
  final request = _manualRequest;
  final service = UpdateService();
  try {
    if (AppVersion.isIOS) {
      final settings = await UpdateSettings.load();
      if (!settings.automatic) return;
      final current = await service.currentVersion();
      final info = await service.fetchIOSLatest(route: settings.route);
      if (request == _manualRequest &&
          context.mounted &&
          settings.shouldPrompt(info.versionCode) &&
          info.availableFor(current)) {
        await showIOSUpdateDialog(context, info, current, settings);
      }
      return;
    }
    // Reconcile work and clean installed/expired packages even with prompts off.
    final task = await ApkInstaller.status();
    final settings = await UpdateSettings.load();
    if (!settings.automatic || task?.active == true) return;
    final current = await service.currentVersion();
    final info = task?.ready == true
        ? _taskInfo(task!, settings)
        : await settings.fetch(service, current);
    if (request != _manualRequest ||
        !context.mounted ||
        updateDialogOpen ||
        !settings.shouldPrompt(info.versionCode) ||
        info.versionCode <= current.code) {
      return;
    }
    await showUpdateDialog(
      context,
      info.forUpgradeFrom(current.name),
      download: task,
    );
  } catch (_) {
    // Startup checks are best effort. Manual checks report failures.
  } finally {
    service.close();
    _checking = false;
  }
}

UpdateInfo _taskInfo(UpdateDownload task, UpdateSettings settings) {
  final cached = settings.cached;
  return cached != null && task.info.samePackage(cached) ? cached : task.info;
}

/// Used by both Settings and the newclass://update deep link.
Future<void> openUpdateCenter(BuildContext context) =>
    _open(context, history: false);

Future<void> openUpdateEntry(BuildContext context) => openUpdateCenter(context);

Future<void> _open(BuildContext context, {required bool history}) async {
  if (updateDialogOpen) return;
  final request = ++_manualRequest;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final service = UpdateService();
  var offerWebsite = false;
  try {
    final settings = await UpdateSettings.load();
    if (AppVersion.isIOS) {
      if (!context.mounted || request != _manualRequest) return;
      if (history) {
        await showIOSHistory(context, settings.route);
        return;
      }
      final current = await service.currentVersion();
      if (!context.mounted || request != _manualRequest) return;
      messenger?.showSnackBar(const SnackBar(content: Text('正在检查更新…')));
      final IOSUpdateInfo info;
      try {
        info = await service.fetchIOSLatest(route: settings.route);
      } finally {
        if (request == _manualRequest && messenger?.mounted == true) {
          messenger!.hideCurrentSnackBar();
        }
      }
      if (context.mounted && request == _manualRequest) {
        await showIOSUpdateDialog(context, info, current, settings);
      }
      return;
    }
    final task = await ApkInstaller.status();
    final current = await service.currentVersion();
    if (!context.mounted || request != _manualRequest) return;
    if (!history && task != null && (task.active || task.ready)) {
      await showUpdateDialog(
        context,
        _taskInfo(task, settings).forUpgradeFrom(current.name),
        download: task,
      );
      return;
    }
    UpdateInfo? info = history ? settings.cached : null;
    String? warning;
    if (info == null) {
      messenger?.showSnackBar(const SnackBar(content: Text('正在检查更新…')));
      try {
        // Locally installed builds can be ahead of the published changelog.
        info = history
            ? await service.fetchLatest(route: settings.route)
            : await settings.fetch(service, current);
      } on UpdateException catch (error) {
        if (task == null) {
          offerWebsite = !history && ApkInstaller.supported;
          rethrow;
        }
        info = _taskInfo(task, settings);
        warning = '${error.message}。显示上次任务';
      } finally {
        if (request == _manualRequest && messenger?.mounted == true) {
          messenger!.hideCurrentSnackBar();
        }
      }
    }
    if (!context.mounted || request != _manualRequest) return;
    if (history) {
      await showReleaseHistory(context, info);
    } else {
      if (info.versionCode < current.code) {
        messenger?.showSnackBar(
          SnackBar(
            content: Text(
              '当前版本 ${current.name} 高于 GitHub 正式版 ${info.versionName}，无需更新',
            ),
          ),
        );
        return;
      }
      final newer = info.versionCode > current.code;
      await showUpdateDialog(
        context,
        newer ? info.forUpgradeFrom(current.name) : info,
        download: task,
        available: newer,
        warning: warning,
      );
    }
  } catch (error) {
    if (context.mounted && request == _manualRequest) {
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            error is UpdateException ? error.message : '检查更新失败，请稍后重试',
          ),
          action: offerWebsite
              ? SnackBarAction(
                  label: 'GitHub 更新',
                  onPressed: () async {
                    try {
                      await ApkInstaller.openWebsite();
                    } catch (error) {
                      if (messenger.mounted) {
                        messenger.showSnackBar(
                          SnackBar(
                            content: Text(
                              error is UpdateException
                                  ? error.message
                                  : '无法打开 GitHub',
                            ),
                          ),
                        );
                      }
                    }
                  },
                )
              : null,
        ),
      );
    }
  } finally {
    service.close();
  }
}

class UpdatePreferences extends StatefulWidget {
  const UpdatePreferences({super.key});
  @override
  State<UpdatePreferences> createState() => _UpdatePreferencesState();
}

class _UpdatePreferencesState extends State<UpdatePreferences> {
  final _settings = UpdateSettings.load();

  Future<void> _clear() async {
    final confirm = await showDialog<bool>(
      animationStyle: AnimationStyle.noAnimation,
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清理安装包？'),
        content: const Text('删除已下载的安装包和未完成的分段。下载中请先取消任务。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('返回'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('清理'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    String message = '已清理更新缓存';
    try {
      await ApkInstaller.clear();
    } catch (error) {
      message = error is UpdateException ? error.message : '暂时无法清理';
    }
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<UpdateSettings>(
    future: _settings,
    builder: (context, snapshot) {
      final settings = snapshot.data;
      if (settings == null) return const SizedBox.shrink();
      return ValueListenableBuilder<int>(
        valueListenable: UpdateSettings.changes,
        builder: (context, _, _) => Column(
          children: [
            SwitchListTile(
              title: const Text('自动检查更新'),
              subtitle: const Text('启动时提醒新版本，手动检查不受影响'),
              value: settings.automatic,
              onChanged: settings.setAutomatic,
            ),
            if (settings.skipped != null)
              ListTile(
                title: Text('已跳过构建 ${settings.skipped}'),
                subtitle: const Text('点按恢复提醒'),
                onTap: () => settings.skip(null),
              ),
            if (!AppVersion.isIOS)
              ListTile(
                title: const Text('安装包下载线路'),
                subtitle: Text(settings.route.label),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => chooseUpdateRoute(context, settings),
              ),
            ListTile(
              title: const Text('完整更新历史'),
              trailing: const Icon(Icons.history_rounded),
              onTap: () => _open(context, history: true),
            ),
            if (ApkInstaller.supported)
              ListTile(
                title: const Text('清理更新缓存'),
                trailing: const Icon(Icons.delete_outline_rounded),
                onTap: _clear,
              ),
          ],
        ),
      );
    },
  );
}
