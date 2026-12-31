import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'cloud_sync.dart';

class CloudPage extends StatefulWidget {
  const CloudPage({super.key});
  @override
  State<CloudPage> createState() => _CloudPageState();
}

class _CloudPageState extends State<CloudPage> {
  final cloud = CloudSync.instance;
  final input = TextEditingController();
  bool waiting = false;
  String info = '';
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() action) async {
    if (waiting) return;
    setState(() {
      waiting = true;
      info = '';
    });
    try {
      await action();
    } on CloudProblem catch (e) {
      info = e.message;
    } on FormatException catch (e) {
      info = e.message;
    } catch (_) {
      info = '操作未完成，请检查权限或网络后重试';
    } finally {
      if (mounted) setState(() => waiting = false);
    }
  }

  Future<bool> ask(String title, String text) async {
    return await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: Text(title),
            content: Text(text),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Text('确认'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> authorize() async {
    final value = input.text.trim();
    final link = parseLink(value);
    final code = cloud.code;
    if (!await ask(
      '授权网页登录？',
      '请核对本人网页上的字符：${link.token.substring(0, 6)}\n\n该浏览器将长期只读访问已备份课表，包括后续更新。仅在自己信任的设备上确认。',
    )) {
      return;
    }
    if (code != cloud.code) return;
    await cloud.authorize(value);
    input.clear();
    info = '已授权，请回到网页查看课表';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('课表云备份')),
    body: SafeArea(
      child: ListenableBuilder(
        listenable: cloud,
        builder: (context, _) {
          final disabled = waiting || cloud.busy;
          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
            children: [
              Text(cloud.status, style: Theme.of(context).textTheme.titleLarge),
              if (cloud.lastTime.isNotEmpty) Text('上次备份  ${cloud.lastTime}'),
              const SizedBox(height: 12),
              const Text(
                '仅上传课程名、日期、时间、节次和地点。课表在本机加密，备份不会自动删除。教务账号、密码、登录状态与备注不上传。',
              ),
              const SizedBox(height: 8),
              const Text(
                '多设备：复制完整配对码，在另一台 Android 或 Windows 粘贴绑定同一份备份，设备数量不限；网页只读码也可同时在多个浏览器使用。邀请码只用于第一台设备。',
              ),
              if (cloud.bound) ...[
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('自动上传'),
                  subtitle: const Text('课表变更后自动备份，打开或返回 App 时检查遗漏。'),
                  value: cloud.enabled,
                  onChanged: disabled
                      ? null
                      : (v) => run(() => cloud.setEnabled(v)),
                ),
                OutlinedButton(
                  onPressed: disabled
                      ? null
                      : () => run(() => cloud.sync(force: true)),
                  child: const Text('立即备份'),
                ),
                const Divider(height: 30),
                Text('授权网页登录', style: Theme.of(context).textTheme.titleMedium),
                const Text('在网页点「教务登录」，扫描二维码或粘贴登录码。'),
              ] else
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 14),
                  child: Text('首次使用请输入写入邀请码。已绑定过的账号请使用之前保存的完整配对码。'),
                ),
              const SizedBox(height: 10),
              TextField(
                controller: input,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  labelText: cloud.bound
                      ? '网页登录码'
                      : '邀请码（首台）或完整配对码（多设备）',
                ),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                icon: const Icon(Icons.qr_code_scanner_rounded),
                label: const Text('扫描二维码'),
                onPressed: disabled
                    ? null
                    : () => run(() async {
                        final text = await const MethodChannel(
                          'newclass/cloudQr',
                        ).invokeMethod<String>('scan');
                        if (!mounted || text == null) return;
                        input.text = text;
                        if (cloud.bound) await authorize();
                      }),
              ),
              FilledButton(
                onPressed: disabled
                    ? null
                    : () => run(() async {
                        if (cloud.bound) {
                          await authorize();
                          return;
                        }
                        await cloud.bind(input.text);
                        input.clear();
                        info = '请复制并保管完整配对码；其他 Android/Windows 用完整配对码绑定，数量不限。丢失后无法解密。';
                      }),
                child: Text(cloud.bound ? '授权网页登录' : '绑定并开启自动上传'),
              ),
              if (info.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(info),
                ),
              if (cloud.bound) ...[
                const Divider(height: 28),
                for (final full in [false, true])
                  TextButton(
                    onPressed: disabled
                        ? null
                        : () => run(() async {
                            await Clipboard.setData(
                              ClipboardData(
                                text: full
                                    ? cloud.code
                                    : cloud.code.split('.').take(2).join('.'),
                              ),
                            );
                            info = '已复制，请仅在本人设备上使用并及时清理剪贴板。';
                          }),
                    child: Text(full ? '复制完整配对码' : '复制网页只读码'),
                  ),
                TextButton(
                  onPressed: disabled
                      ? null
                      : () => run(() async {
                          if (await ask(
                            '解除绑定？',
                            '请先保存完整配对码。解除后本机停止上传，已授权网页和云端快照仍保留。',
                          )) {
                            await cloud.disconnect();
                            input.clear();
                          }
                        }),
                  child: const Text('解除本机绑定'),
                ),
              ],
            ],
          );
        },
      ),
    ),
  );
}
