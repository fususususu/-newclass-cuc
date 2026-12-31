import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../core/storage/settings_store.dart';
import '../backup/backup_data.dart';
import '../backup/backup_service.dart';
import 'files.dart';

Future<void> desktopSettings(BuildContext context, SettingsStore store) async {
  final load = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('个人设置备份'),
      content: const Text('包含主题、首页布局、课表显示与作息、猫咪昵称与开关。文件中不包含图片、教务账号、密码和课表。'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('从文件恢复'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('导出设置'),
        ),
      ],
    ),
  );
  if (load == null || !context.mounted) return;
  const fields = {
    BackupItem.appearance,
    BackupItem.preferences,
    BackupItem.cat,
  };
  final service = BackupService(store);
  final account = store.studentOwner;
  String result;
  try {
    if (load) {
      final file = await selectLocal(['json']);
      if (file == null || !context.mounted) return;
      if (await file.length() > 262144) throw const FormatException();
      final data = BackupData.decode(
        await file.readAsString(),
        encrypted: false,
      );
      final selected = data.items.intersection(fields);
      if (selected.isEmpty) throw const FormatException();
      if (!context.mounted) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('替换当前设置？'),
          content: Text(selected.map((item) => item.label).join('\n')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('确认恢复'),
            ),
          ],
        ),
      );
      if (ok != true || store.studentOwner != account) return;
      await service.apply(data, selected);
      result = '设置已恢复';
    } else {
      final data = await service.capture(fields, includeCredentials: false);
      if (!await saveDesktop('协和个人设置.json', utf8.encode(data.encode()))) return;
      result = '个人设置已导出';
    }
  } catch (_) {
    result = '文件格式有误或读写失败，请检查文件。';
  }
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(result)));
  }
}
