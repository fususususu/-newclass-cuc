import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;

import '../desktop/files.dart';

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/models/schedule_data.dart';
import '../../core/storage/settings_store.dart';
import '../calendar/campus_calendar.dart' show schoolTerm;
import 'friend_plan.dart';
import 'friend_store.dart';

const _channel = MethodChannel('newclass/friends');

String friendDate(DateTime date) => '${date.year}.${date.month}.${date.day}';
String friendRange(FriendPlan plan) =>
    '${friendDate(plan.start)} – ${friendDate(plan.end)}';

String friendError(Object error) => switch (error) {
  FormatException e => e.message,
  PlatformException e => e.message ?? '操作失败，请重试',
  MissingPluginException() => '请在 Android 或 iOS 版使用扫码和文件分享',
  _ => '操作失败，请重新打开好友课表',
};

enum FriendSource {
  scan('扫码导入', Icons.qr_code_scanner_rounded),
  image('从图片识别二维码', Icons.image_outlined),
  file('从文件导入', Icons.file_open_outlined);

  const FriendSource(this.label, this.icon);
  final String label;
  final IconData icon;
}

Future<String?> pickFriend(BuildContext context) async {
  if (defaultTargetPlatform == TargetPlatform.windows) {
    final f = await selectLocal(['json']);
    if (f == null) return null;
    if (await f.length() > 262144) throw const FormatException('文件过大');
    return f.readAsString();
  }
  final source = await showModalBottomSheet<FriendSource>(
    sheetAnimationStyle: AnimationStyle.noAnimation,
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          for (final option in FriendSource.values)
            ListTile(
              leading: Icon(option.icon),
              title: Text(option.label),
              onTap: () => Navigator.pop(context, option),
            ),
        ],
      ),
    ),
  );
  if (source == null || !context.mounted) return null;
  return _channel.invokeMethod<String>(source.name);
}

class FriendSharePage extends StatefulWidget {
  const FriendSharePage(this.owner, this.schedule, this.start, {super.key});
  final FriendStore owner;
  final ScheduleData schedule;
  final DateTime start;
  @override
  State<FriendSharePage> createState() => _FriendSharePageState();
}

class _FriendSharePageState extends State<FriendSharePage> {
  bool _title = true, _room = false, _teacher = false, _working = false;
  Uint8List? _png;
  String? _message;

  void _change(void Function() action) => setState(() {
    action();
    _png = null;
    _message = null;
  });

  Future<void> _export(String method) async {
    if (_working || !widget.owner.current) return;
    setState(() {
      _working = true;
      _message = null;
    });
    try {
      if (method == 'saveImage') {
        final saved = await _channel.invokeMethod<bool>(method, {
          'bytes': _png,
        });
        if (saved == true) _message = '二维码图片已保存';
        return;
      }
      final document = FriendPlan.fromSchedule(
        widget.schedule,
        widget.start,
        official: schoolTerm(widget.schedule.semester),
        privacy: FriendPrivacy(title: _title, room: _room, teacher: _teacher),
      ).encode();
      if (method == 'qr') {
        _png = await _channel.invokeMethod<Uint8List>('qr', {
          'document': document,
        });
        if (_png == null) _message = '课表超出二维码容量，请导出完整课表文件，或减少分享字段';
      } else {
        final saved = defaultTargetPlatform == TargetPlatform.windows
            ? await saveDesktop('好友课表.json', utf8.encode(document))
            : await _channel.invokeMethod<bool>(method, {
                'bytes': utf8.encode(document),
              });
        if (saved == true) _message = '好友课表文件已保存';
      }
    } catch (e) {
      _message = friendError(e);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    context.watch<SettingsStore>();
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('分享我的课表')),
      body: !widget.owner.current
          ? const Center(child: Text('账号已切换，请返回'))
          : SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 580),
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Text('分享哪些信息', style: theme.textTheme.titleMedium),
                      const SizedBox(height: 8),
                      const Text('始终包含日期、节次和时间。默认隐藏教师和教室，始终移除私人备注、账号和身份信息。'),
                      CheckboxListTile(
                        title: const Text('课程名称'),
                        value: _title,
                        onChanged: _working
                            ? null
                            : (v) => _change(() => _title = v!),
                      ),
                      CheckboxListTile(
                        title: const Text('教师'),
                        value: _teacher,
                        onChanged: _working
                            ? null
                            : (v) => _change(() => _teacher = v!),
                      ),
                      CheckboxListTile(
                        title: const Text('教室'),
                        value: _room,
                        onChanged: _working
                            ? null
                            : (v) => _change(() => _room = v!),
                      ),
                      if (!_title && !_teacher && !_room) const Text('仅分享忙碌时段'),
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Text('二维码与文件均未加密，请只发给信任的人。好友收到的是只读副本，不会自动更新。'),
                      ),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          if (defaultTargetPlatform != TargetPlatform.windows)
                            FilledButton.icon(
                              onPressed: _working ? null : () => _export('qr'),
                              icon: const Icon(Icons.qr_code_rounded),
                              label: const Text('生成二维码'),
                            ),
                          OutlinedButton.icon(
                            onPressed: _working
                                ? null
                                : () => _export('saveFile'),
                            icon: const Icon(Icons.file_download_outlined),
                            label: const Text('导出课表文件'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      if (_working) const LinearProgressIndicator(),
                      if (_message != null)
                        Semantics(liveRegion: true, child: Text(_message!)),
                      if (_png != null) ...[
                        Center(
                          child: Image.memory(
                            _png!,
                            width: 420,
                            filterQuality: FilterQuality.none,
                            semanticLabel: '好友课表二维码',
                            errorBuilder: (_, _, _) =>
                                const Text('二维码显示失败，请使用文件'),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: _working
                              ? null
                              : () => _export('saveImage'),
                          icon: const Icon(Icons.save_alt_rounded),
                          label: const Text('保存二维码图片'),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}
