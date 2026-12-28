part of 'update_dialog.dart';

Future<void> showIOSHistory(BuildContext context, UpdateRoute route) async {
  final service = UpdateService();
  late final history = service.fetchIOSHistory(route: route);
  try {
    await showDialog<void>(
      animationStyle: AnimationStyle.noAnimation,
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('完整更新历史'),
        content: SizedBox(
          width: 440,
          height: MediaQuery.sizeOf(context).height * 0.6,
          child: FutureBuilder<String>(
            future: history,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return const SingleChildScrollView(
                  child: SelectableText(
                    '暂时无法加载更新历史，可更换线路重试，或在浏览器中查看：\n\n'
                    'https://github.com/$appGithubOwner/$appGithubRepo/blob/main/CHANGELOG.md',
                  ),
                );
              }
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              return _ReleaseNotes(notes: snapshot.requireData);
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  } finally {
    service.close();
  }
}

Future<void> showIOSUpdateDialog(
  BuildContext context,
  IOSUpdateInfo info,
  InstalledVersion current,
  UpdateSettings settings,
) async {
  if (updateDialogOpen) return;
  updateDialogOpen = true;
  final asset = info.assetFor(current);
  final available = info.availableFor(current);
  final title = asset == null
      ? '增强版暂未发布'
      : available
      ? '发现新版本'
      : current.code > info.versionCode
      ? '当前构建高于发布版'
      : '已是最新版本';
  try {
    await showDialog<void>(
      animationStyle: AnimationStyle.noAnimation,
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: SizedBox(
          width: 440,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'iOS ${info.versionName} · 构建 ${info.versionCode}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Text(
                '发布时间 ${DateFormat('yyyy-MM-dd HH:mm').format(info.publishedAt.toLocal())}',
              ),
              const SizedBox(height: 12),
              if (asset == null)
                const Text('当前安装的是增强版。本次仅提供标准版，请等待增强版发布。')
              else ...[
                Text(
                  '${asset.name} · ${(asset.size / 1048576).toStringAsFixed(1)} MB',
                ),
                ExpansionTile(
                  expansionAnimationStyle: AnimationStyle.noAnimation,
                  title: const Text('SHA-256'),
                  tilePadding: EdgeInsets.zero,
                  children: [SelectableText(asset.sha256)],
                ),
              ],
              const SizedBox(height: 8),
              const Text('IPA 未签名，无法在应用内直接安装。请从发布页下载对应版本，用自己的证书重新签名后手动安装。'),
              TextButton(
                onPressed: () => showIOSHistory(context, settings.route),
                child: const Text('完整更新历史'),
              ),
              SizedBox(
                height: MediaQuery.sizeOf(context).height * 0.24,
                child: _ReleaseNotes(
                  notes: info.notes.isEmpty ? '本次发布未提供更新说明。' : info.notes,
                ),
              ),
            ],
          ),
        ),
        actions: [
          if (available)
            TextButton(
              onPressed: () async {
                await settings.skip(info.versionCode);
                if (context.mounted) Navigator.pop(context);
              },
              child: const Text('跳过此版本'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(available ? '稍后' : '关闭'),
          ),
          if (available)
            FilledButton(
              onPressed: () async {
                if (await IOSUpdateService.openRelease() || !context.mounted) {
                  return;
                }
                await showDialog<void>(
                  animationStyle: AnimationStyle.noAnimation,
                  context: context,
                  builder: (context) => AlertDialog(
                    title: const Text('无法打开发布页'),
                    content: const SelectableText(
                      '请复制链接并在浏览器中打开：\n\nhttps://github.com/$appGithubOwner/$appGithubRepo/releases/tag/ios-unsigned',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('关闭'),
                      ),
                    ],
                  ),
                );
              },
              child: const Text('打开发布页'),
            ),
        ],
      ),
    );
  } finally {
    updateDialogOpen = false;
  }
}
