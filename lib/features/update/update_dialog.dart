import 'dart:async';
import 'dart:convert';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_links.dart';
import '../../core/ui/app_ui.dart';
import '../../core/update/apk_installer.dart';
import '../../core/update/update_settings.dart';
import '../../data/update_service.dart';

part 'ios_update_dialog.dart';

bool updateDialogOpen = false;

Future<void> showUpdateDialog(
  BuildContext context,
  UpdateInfo info, {
  UpdateDownload? download,
  bool available = true,
  String? warning,
}) async {
  if (updateDialogOpen) return;
  updateDialogOpen = true;
  try {
    await showDialog<void>(
      animationStyle: AnimationStyle.noAnimation,
      context: context,
      barrierDismissible: false,
      builder: (_) => _UpdateDialog(
        info: info,
        download: download,
        available: available,
        warning: warning,
      ),
    );
  } finally {
    updateDialogOpen = false;
  }
}

Future<void> showReleaseHistory(BuildContext context, UpdateInfo info) =>
    showDialog<void>(
      animationStyle: AnimationStyle.noAnimation,
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('完整更新历史'),
        content: SizedBox(
          width: 440,
          height: MediaQuery.sizeOf(context).height * 0.6,
          child: _ReleaseNotes(notes: info.fullHistory),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
        ],
      ),
    );

Future<void> chooseUpdateRoute(
  BuildContext context,
  UpdateSettings settings,
) async {
  final selection = await showDialog<UpdateRoute>(
    animationStyle: AnimationStyle.noAnimation,
    context: context,
    builder: (context) => SimpleDialog(
      title: const Text('更新线路'),
      children: [
        for (final option in UpdateRoute.values)
          ListTile(
            title: Text(option.label),
            subtitle: option == UpdateRoute.automatic
                ? const Text('按下列顺序切换线路')
                : null,
            trailing: settings.route == option
                ? const Icon(Icons.check_rounded)
                : null,
            onTap: () => Navigator.pop(context, option),
          ),
      ],
    ),
  );
  if (selection != null) await settings.select(selection);
}

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({
    required this.info,
    required this.download,
    required this.available,
    this.warning,
  });
  final UpdateInfo info;
  final UpdateDownload? download;
  final bool available;
  final String? warning;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

enum _ExternalStep { installer, website }

class _UpdateDialogState extends State<_UpdateDialog> {
  late final AppLifecycleListener _lifecycle;
  _ExternalStep? _pending;
  bool _resumedDuringLaunch = false;
  bool _installed = false;
  bool _retryInstall = false;
  Timer? _timer;
  UpdateDownload? _download;
  UpdateSettings? _settings;
  bool _busy = false;
  String? _error;
  bool get _active => _download?.active == true;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _onResume);
    final task = widget.download;
    if (task != null && widget.info.samePackage(task.info)) {
      _download = task;
      _retryInstall = task.ready && task.installAttempted;
    }
    UpdateSettings.load().then((value) {
      if (mounted) setState(() => _settings = value);
    });
    if (_active) _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    if (_active && mounted) {
      _timer = Timer(const Duration(seconds: 1), _refresh);
    }
  }

  Future<void> _refresh() async {
    try {
      final task = await ApkInstaller.status();
      if (!mounted) return;
      setState(() {
        _download = task != null && widget.info.samePackage(task.info)
            ? task
            : null;
      });
    } catch (_) {
      if (mounted) setState(() => _error = '暂时无法读取下载进度');
    }
    _schedule();
  }

  void _onResume() {
    final step = _pending;
    if (step == null || !mounted) return;
    // A short-lived external activity may return before the channel reply.
    if (_busy) {
      _resumedDuringLaunch = true;
      return;
    }
    unawaited(
      _run(() async {
        final installed = await ApkInstaller.isInstalled(widget.info);
        if (!mounted) return;
        _installed = installed;
        if (!installed && step == _ExternalStep.website) {
          _error = '尚未检测到新版本，请在浏览器下载后用系统安装器打开';
        }
      }),
    );
  }

  Future<void> _run(
    Future<void> Function() action, {
    _ExternalStep? external,
  }) async {
    if (_busy) return;
    _timer?.cancel();
    setState(() {
      _busy = true;
      _error = null;
      _resumedDuringLaunch = false;
      _pending = external;
      if (external == _ExternalStep.installer) _retryInstall = true;
      if (external == null && _download?.ready != true) _retryInstall = false;
    });
    try {
      await action();
    } catch (error) {
      _pending = null;
      if (mounted) {
        setState(
          () =>
              _error = error is UpdateException ? error.message : '更新失败，请稍后重试',
        );
      }
    } finally {
      if (mounted && _pending == null) await _refresh();
      if (mounted) {
        setState(() => _busy = false);
        if (_resumedDuringLaunch) _onResume();
      }
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_installed) {
      return AlertDialog(
        title: const Text('更新已完成'),
        content: const Text('已确认安装目标版本或更高版本。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
        ],
      );
    }
    final scheme = Theme.of(context).colorScheme;
    return Dialog(
      constraints: const BoxConstraints(maxWidth: 460),
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
      backgroundColor: scheme.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: LayoutBuilder(
          builder: (context, bounds) {
            final height = bounds.maxHeight;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Flexible(
                  child: SingleChildScrollView(
                    primary: false,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _ReleaseHeader(
                          info: widget.info,
                          available: widget.available,
                        ),
                        const SizedBox(height: 18),
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            const SectionLabel(text: '更新内容'),
                            TextButton(
                              onPressed: () =>
                                  showReleaseHistory(context, widget.info),
                              child: const Text('完整历史'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: (height * 0.5).clamp(112.0, 380.0),
                          ),
                          child: _ReleaseNotes(notes: widget.info.notes),
                        ),
                      ],
                    ),
                  ),
                ),
                // Keep the log reachable even when an error wraps above stacked buttons.
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: height * 0.6),
                  child: SingleChildScrollView(
                    primary: false,
                    child: _actions(context),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _actions(BuildContext context) {
    final settings = _settings;
    final task = _download;
    final ready = task?.ready == true;
    final blocked = task?.identityConflict == true;
    final error = blocked
        ? task!.error
        : _error ??
              (task?.error.isNotEmpty == true ? task?.error : widget.warning);
    final notice = switch (_pending) {
      _ExternalStep.installer => '请在系统安装器中确认，返回后将检查安装结果',
      _ExternalStep.website => '请在 GitHub 下载 Android 版，返回后将检查安装结果',
      null when _retryInstall && !_busy && error == null =>
        ready ? '安装未完成或已取消，可重试安装' : '安装未完成，请重新下载',
      _ => null,
    };
    final route = settings?.route ?? UpdateRoute.automatic;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (task != null) _Progress(task: task),
        if (notice != null) Semantics(liveRegion: true, child: Text(notice)),
        if (error != null)
          Semantics(
            liveRegion: true,
            child: Text(
              error,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (!_active && !blocked && widget.available)
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            children: [
              if (ApkInstaller.supported)
                TextButton.icon(
                  onPressed: _busy
                      ? null
                      : () => _run(
                          ApkInstaller.openWebsite,
                          external: _ExternalStep.website,
                        ),
                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                  label: const Text('用浏览器打开 GitHub 下载页'),
                ),
              if (!ready)
                TextButton(
                  onPressed: _busy || settings == null
                      ? null
                      : () async {
                          await chooseUpdateRoute(context, settings);
                          if (mounted) setState(() {});
                        },
                  child: Text('线路 · ${route.label}'),
                ),
              if (!ready)
                TextButton(
                  onPressed: _busy || settings == null
                      ? null
                      : () async {
                          await settings.skip(widget.info.versionCode);
                          if (context.mounted) Navigator.pop(context);
                        },
                  child: const Text('跳过此版本'),
                ),
            ],
          ),
        const SizedBox(height: 8),
        OverflowBar(
          alignment: MainAxisAlignment.end,
          overflowAlignment: OverflowBarAlignment.end,
          spacing: 12,
          overflowSpacing: 6,
          children: [
            if (_active)
              TextButton(
                onPressed: _busy
                    ? null
                    : () => _run(() => ApkInstaller.cancel(widget.info)),
                child: const Text('取消下载'),
              ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(
                _active
                    ? '后台下载'
                    : widget.available
                    ? '稍后'
                    : '关闭',
              ),
            ),
            if (!_active && !blocked && widget.available)
              PrimaryButton(
                onPressed: _busy || settings == null
                    ? null
                    : () => _run(
                        () => ready
                            ? ApkInstaller.install(widget.info)
                            : ApkInstaller.start(widget.info, route),
                        external: ready ? _ExternalStep.installer : null,
                      ),
                label: _busy
                    ? '处理中…'
                    : ready
                    ? (_retryInstall ? '重试安装' : '立即安装')
                    : task == null && !_retryInstall
                    ? '下载更新'
                    : '重试下载',
              ),
          ],
        ),
      ],
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress({required this.task});
  final UpdateDownload task;
  @override
  Widget build(BuildContext context) {
    final seconds = task.remainingSeconds;
    final speed = task.speed < 1024 * 1024
        ? '${(task.speed / 1024).toStringAsFixed(1)} KB/s'
        : '${(task.speed / 1048576).toStringAsFixed(1)} MB/s';
    final status = switch (task.state) {
      'queued' => '等待网络或系统调度',
      'retrying' => '等待重试',
      'verifying' => '正在校验安装包',
      'ready' => '安装包校验通过',
      'cancelled' => '已取消，可断点续传',
      'failed' => task.archiveError == null ? '下载失败' : '安装包校验未通过',
      _ => '正在下载',
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LinearProgressIndicator(value: task.progress),
          const SizedBox(height: 6),
          Text(
            '$status · ${(task.progress * 100).floor()}% · ${(task.received / 1048576).toStringAsFixed(1)} MB',
          ),
          if (task.host.isNotEmpty) Text(task.host),
          if (task.state == 'downloading')
            Text(
              seconds == null
                  ? '正在估算速度与剩余时间'
                  : '$speed · 约剩 ${seconds ~/ 60} 分 ${seconds % 60} 秒',
            ),
        ],
      ),
    );
  }
}

class _ReleaseHeader extends StatelessWidget {
  const _ReleaseHeader({required this.info, required this.available});
  final bool available;

  final UpdateInfo info;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final published = info.publishedAt?.toLocal();
    final detail = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            IconBadge(
              icon: Icons.system_update_alt_rounded,
              color: scheme.primary,
              background: scheme.primary.withValues(alpha: 0.11),
              size: 46,
              iconSize: 24,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    available ? '发现新版本' : '已是最新版本',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: scheme.primary,
                    ),
                  ),
                  Text(info.versionName, style: theme.textTheme.headlineSmall),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 4,
          children: [
            Text('构建 ${info.versionCode}', style: detail),
            if (info.size > 0)
              Text('${info.sizeMb.toStringAsFixed(1)} MB', style: detail),
          ],
        ),
        if (published != null) ...[
          const SizedBox(height: 3),
          Text(
            '发布时间 ${DateFormat('yyyy-MM-dd HH:mm').format(published)}',
            style: detail,
          ),
        ],
      ],
    );
  }
}

class _ReleaseNotes extends StatefulWidget {
  const _ReleaseNotes({required this.notes});

  final String notes;

  @override
  State<_ReleaseNotes> createState() => _ReleaseNotesState();
}

class _ReleaseNotesState extends State<_ReleaseNotes> {
  final _scroll = ScrollController();
  late final _lines = const LineSplitter()
      .convert(widget.notes)
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .toList();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        child: Scrollbar(
          controller: _scroll,
          thumbVisibility: true,
          child: ListView.builder(
            shrinkWrap: true,
            controller: _scroll,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            itemCount: _lines.isEmpty ? 1 : _lines.length,
            itemBuilder: (context, index) {
              if (_lines.isEmpty) return const Text('本次更新包含界面优化和问题修复。');
              return _noteLine(context, index);
            },
          ),
        ),
      ),
    );
  }

  Widget _noteLine(BuildContext context, int index) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final line = _lines[index];
    if (line.startsWith('## ')) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (index > 0) const Divider(height: 24),
          StatusBadge(
            label: line.substring(3).trim(),
            foreground: scheme.primary,
            background: scheme.primary.withValues(alpha: 0.1),
          ),
          const SizedBox(height: 4),
        ],
      );
    }
    if (line.startsWith('###')) {
      return Padding(
        padding: EdgeInsets.only(top: index == 0 ? 0 : 8, bottom: 3),
        child: Text(
          line.replaceFirst(RegExp(r'^#+\s*'), ''),
          style: theme.textTheme.titleSmall,
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.only(
              top: MediaQuery.textScalerOf(context).scale(8),
            ),
            child: Icon(Icons.circle, size: 5, color: scheme.tertiary),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              line.replaceFirst(RegExp(r'^[-*]\s*'), ''),
              style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
            ),
          ),
        ],
      ),
    );
  }
}
