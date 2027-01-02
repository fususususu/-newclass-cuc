import 'dart:async';
import 'dart:io' show SocketException;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/storage/settings_store.dart';
import '../../core/schedule/web_rows.dart';
import '../../data/schedule_api.dart';
import 'windows_sync.dart';

class DesktopCloud extends ChangeNotifier {
  static final instance = DesktopCloud();
  late SettingsStore store;
  WindowsSync? pc;
  String state = '请先同步教务课表';
  int generation = 0;
  bool busy = false;
  String owner = '';
  Timer? debounce;
  Timer? periodic;
  bool _attached = false;
  bool _disposed = false;
  String? schoolNotice;
  DateTime? _failedAt;
  void _schoolError(String text) {
    schoolNotice = text;
    _failedAt = store.originalSchedule?.fetchedAt;
  }

  @override
  void dispose() {
    if (_attached) store.removeListener(changed);
    _disposed = true;
    generation++;
    debounce?.cancel();
    periodic?.cancel();
    pc?.close();
    super.dispose();
  }

  void attach(SettingsStore s) {
    if (_attached) store.removeListener(changed);
    _attached = true;
    store = s;

    s.addListener(changed);
    changed();
    periodic?.cancel();
    periodic = Timer.periodic(const Duration(minutes: 15), (_) {
      if (pc?.enabled == true && !busy) run('sync');
    });
  }

  void changed() {
    if (owner != store.studentOwner ||
        (_failedAt != null && store.originalSchedule?.fetchedAt != _failedAt)) {
      schoolNotice = null;
      _failedAt = null;
    }
    if (owner != store.studentOwner) {
      owner = store.studentOwner;
      generation++;
      pc?.close();
      pc = null;
      state = '请先同步教务课表';
    }
    debounce?.cancel();
    debounce = Timer(const Duration(seconds: 2), () {
      if (busy) {
        changed();
        return;
      }
      if (store.schedule != null && owner.isNotEmpty) run('check');
    });
  }

  Future<Map<String, Object>?> run(
    String task, [
    Map<String, Object> args = const {},
  ]) async {
    final schedule = store.schedule;
    if (busy || schedule == null || store.account.isEmpty) return null;
    final g = generation;
    busy = true;
    notifyListeners();
    try {
      var c = pc;
      if (c == null) {
        c = WindowsSync(
          ScheduleApi(),
          store.account,
          webRows(schedule, store.semesterStart),
        );
        await c.load();
        if (g != generation) {
          c.close();
          return null;
        }
        pc = c;
      }
      c.rows = webRows(schedule, store.semesterStart);
      if (task == 'sync') {
        final rev = store.revision;
        final raw = await store.readScheduleCookies();
        if (g != generation) return null;
        if (raw == null || raw.isEmpty) {
          _schoolError('尚未登录教务，请在今日课表点击同步。');
          return null;
        }
        final api = ScheduleApi();
        try {
          api.importCookiesJson(raw);
          final data = await api.fetchSchedule(silent: true);
          if (g != generation || rev != store.revision) return null;
          await store.saveSchedule(
            data,
            expectedRevision: rev,
            cookies: api.exportCookiesJson(),
          );
        } finally {
          api.close();
        }
        if (g != generation) return null;
        schoolNotice = null;
        _failedAt = null;
        c.rows = webRows(store.schedule!, store.semesterStart);
        await c.publish();
      } else if (task == 'check' || task == 'backup') {
        if (c.enabled) await c.publish();
      } else {
        final result = await c.handle('/$task', args);
        if (g != generation) return null;
        state = c.message;
        return result;
      }
      if (g == generation) state = c.message;
    } on TimeoutException {
      if (g == generation) state = '请求超时，未确认上传结果。请稍后重试';
    } on SocketException {
      if (g == generation) state = '网络连接失败，已保留本机课表，请联网后重试';
    } on FormatException catch (e) {
      if (g == generation) state = e.message;
    } on ScheduleSessionExpiredException {
      if (g == generation) _schoolError('教务登录已过期，请在今日课表点击同步并填写验证码。');
    } on ScheduleException {
      if (g == generation) _schoolError('教务刷新失败，请检查校园网后在今日课表重新同步。');
    } on ScheduleReviewRequired {
      if (g == generation) _schoolError('发现课表变动，请在今日课表同步确认');
    } catch (_) {
      if (g == generation) state = '同步失败，请检查网络和本机安全存储';
    } finally {
      busy = false;
      if (!_disposed) notifyListeners();
    }
    return null;
  }
}

class DesktopCloudPage extends StatefulWidget {
  const DesktopCloudPage({super.key});
  @override
  State<DesktopCloudPage> createState() => _DesktopCloudPageState();
}

class _DesktopCloudPageState extends State<DesktopCloudPage> {
  final cloud = DesktopCloud.instance;
  final input = TextEditingController();
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> issue() async {
    final data = await cloud.run('qr');
    if (data == null || !mounted) return;
    final owner = cloud.owner;
    final pin = await showDialog<String>(
      context: context,
      builder: (_) =>
          _Approval(data['url']! as String, data['deadline']! as int),
    );
    if (owner != cloud.owner) return;
    final result = await cloud.run(pin == null ? 'cancel' : 'confirm', {
      'code': pin ?? '',
    });
    if (mounted && result?['approved'] == true) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('授权已发送，请在手机确认课表。')));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('课表同步与手机授权')),
    body: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
        child: ListenableBuilder(
          listenable: cloud,
          builder: (context, _) {
            final c = cloud.pc;
            final enabled = c?.enabled == true;
            final ready =
                !cloud.busy &&
                cloud.owner.isNotEmpty &&
                cloud.store.schedule != null;
            return ListView(
              padding: const EdgeInsets.all(24),
              children: [
                Icon(
                  Icons.devices_rounded,
                  size: 56,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(height: 18),
                Text(
                  cloud.busy ? '正在同步…' : cloud.state,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                if (cloud.schoolNotice case final String text)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Text(
                      text,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                if (c != null && c.when.isNotEmpty)
                  Text('本机上次上传  ${c.when}', textAlign: TextAlign.center),
                if (c != null && enabled)
                  Text(
                    '本机共 ${c.rows.length} 次课 · ${c.last == c.contentDigest ? "与本机上次上传相同" : "待备份"}',
                    textAlign: TextAlign.center,
                  ),
                const SizedBox(height: 24),
                const Text(
                  '开启后，桌面端运行期间每 15 分钟检查一次教务课表，课表变更后加密上传。学号明文用于备份目录，课表只含课程名、日期、时间、节次和地点，不上传教务密码。云端备份不会自动删除。',
                ),
                const SizedBox(height: 8),
                const Text(
                  '多设备：在任意已绑定设备复制完整配对码，粘贴到另一台 Android 或 Windows 即可绑定同一份备份，设备数量不限。网页使用只读码，可同时在多个浏览器查看。',
                ),
                const SizedBox(height: 20),
                if (!enabled) ...[
                  if (c == null || c.key.isEmpty)
                    TextField(
                      controller: input,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: '写入邀请码（首台）或完整配对码（多设备）',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: !ready
                        ? null
                        : () async {
                            await cloud.run('enable', {
                              'invite': input.text.trim(),
                            });
                            input.clear();
                          },
                    child: const Text('开启自动同步'),
                  ),
                ] else ...[
                  FilledButton.icon(
                    onPressed: ready && c!.last.isNotEmpty ? issue : null,
                    icon: const Icon(Icons.qr_code_rounded),
                    label: const Text('授权其他设备'),
                  ),
                  OutlinedButton(
                    onPressed: ready ? () => cloud.run('sync') : null,
                    child: const Text('刷新教务课表并备份'),
                  ),
                  OutlinedButton.icon(
                    onPressed: ready ? () => cloud.run('backup') : null,
                    icon: const Icon(Icons.cloud_upload_outlined),
                    label: const Text('仅备份本机课表'),
                  ),
                  const Text(
                    '无需登录教务。仅在本机课表有变化时上传，多台设备共享备份时请先核对课表。',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: ready && c!.key.isNotEmpty
                        ? () async {
                            final messenger = ScaffoldMessenger.of(context);
                            await Clipboard.setData(
                              ClipboardData(
                                text: '${c.key}.${c.read}.${c.write}',
                              ),
                            );
                            messenger.showSnackBar(
                              const SnackBar(
                                content: Text('已复制完整配对码，请仅在本人设备间使用'),
                              ),
                            );
                          }
                        : null,
                    icon: const Icon(Icons.copy_rounded),
                    label: const Text('复制完整配对码（多设备绑定）'),
                  ),
                  TextButton(
                    onPressed: ready && c!.key.isNotEmpty
                        ? () async {
                            final messenger = ScaffoldMessenger.of(context);
                            await Clipboard.setData(
                              ClipboardData(text: '${c.key}.${c.read}'),
                            );
                            messenger.showSnackBar(
                              const SnackBar(content: Text('已复制网页只读码')),
                            );
                          }
                        : null,
                    child: const Text('复制网页只读码'),
                  ),
                  TextButton(
                    onPressed: ready ? () => cloud.run('pause') : null,
                    child: const Text('暂停自动同步'),
                  ),
                  const Text('手机在授权后可持续只读访问课表。暂停上传不会撤回已有授权。请勿将二维码发给他人。'),
                ],
              ],
            );
          },
        ),
      ),
    ),
  );
}

class _Approval extends StatefulWidget {
  const _Approval(this.url, this.deadline);
  final String url;
  final int deadline;
  @override
  State<_Approval> createState() => _ApprovalState();
}

class _ApprovalState extends State<_Approval> {
  late final Timer timer;
  int get left =>
      widget.deadline - DateTime.now().millisecondsSinceEpoch ~/ 1000;
  String code = '';
  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (left <= 0) {
        timer.cancel();
        Navigator.pop(context);
      } else {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('手机扫码授权'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox.square(
            dimension: 224,
            child: QrImageView(
              data: widget.url,
              size: 224,
              backgroundColor: Colors.white,
            ),
          ),
          Text('用手机相机扫码 · 剩余 $left 秒'),
          const SizedBox(height: 12),
          TextField(
            autofocus: true,
            maxLength: 6,
            decoration: const InputDecoration(labelText: '手机显示的六位码'),
            onChanged: (v) => setState(() => code = v),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: RegExp(r'^\d{6}$').hasMatch(code)
            ? () => Navigator.pop(context, code)
            : null,
        child: const Text('确认只读授权'),
      ),
    ],
  );
}
