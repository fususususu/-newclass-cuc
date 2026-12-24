import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/storage/settings_store.dart';
import 'backup_data.dart';
import 'backup_service.dart';

const _channel = MethodChannel('newclass/backup');

bool get supportsSettingsCode =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

class SettingsRestore {
  SettingsRestore(this._data, Set<BackupItem> selected)
    : _selected = Set.unmodifiable(selected);

  final BackupData _data;
  final Set<BackupItem> _selected;

  String? get account => _data.account;
  String? get password => _data.password;
  int get count => _selected.length;

  Future<void> apply(SettingsStore store) =>
      BackupService(store).apply(_data, _selected);
}

class BackupPage extends StatefulWidget {
  const BackupPage({super.key, this.setup = false});

  final bool setup;

  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  final _items = BackupItem.available.toSet();
  bool _includeLogin = false;
  bool _busy = false;

  void _message(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } on BackupError catch (error) {
      _message(error.message);
    } on PlatformException catch (error) {
      _message(switch (error.code) {
        'camera' => '相机不可用，可从相册选择设置码图片',
        'crypto' => '备份口令错误或设置码损坏，未修改设置',
        'capacity' => '一张二维码放不下，请减少勾选项再生成',
        'invalid' => '未识别到有效的个人设置码，请使用清晰原图',
        'launch' || 'picker' => '无法打开系统选择器，请稍后重试',
        'save' => '保存失败，请检查可用空间和文件权限',
        'busy' => '请先完成上一次操作',
        _ => '无法处理设置码，请检查图片或稍后重试',
      });
    } on FormatException {
      _message('设置码内容无效，未修改设置');
    } catch (_) {
      _message('处理设置码失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _passphrase(bool restore) => showDialog<String>(
    animationStyle: AnimationStyle.noAnimation,
    context: context,
    builder: (_) => _PasswordDialog(restore: restore),
  );

  Future<void> _generate() async {
    final store = context.read<SettingsStore>();
    final revision = store.revision;
    final encrypted = _includeLogin;
    final password = encrypted ? await _passphrase(false) : null;
    if (!mounted || (encrypted && password == null)) return;
    if (encrypted) setState(() => _includeLogin = false);
    if (revision != store.revision) throw const BackupError('账号已变化，请重新生成');
    final data = await BackupService(store)
        .capture(Set.of(_items), includeCredentials: encrypted);
    if (!mounted || store.revision != revision) return;
    if ((data.account != null || data.password != null) && password == null) {
      throw const BackupError('登录信息必须加密');
    }
    final bytes = await _channel.invokeMethod<Uint8List>('generate', {
      'document': data.encode(),
      'password': ?password,
    });
    if (bytes == null || bytes.isEmpty) throw const BackupError('未能生成设置码');
    if (!mounted || store.revision != revision) return;
    final save = await showDialog<bool>(
      animationStyle: AnimationStyle.noAnimation,
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 24),
        title: Text(encrypted ? '加密设置码' : '个人设置码'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.memory(
              bytes,
              width: 400,
              fit: BoxFit.contain,
              filterQuality: FilterQuality.none,
              semanticLabel: '个人设置二维码',
            ),
            const SizedBox(height: 12),
            Text(
              encrypted
                  ? '含加密的教务账号和密码。请私下保管，不要与口令一起分享。'
                  : '仅含个人设置，未加密。请用新设备扫码或保存原图。',
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(context, true),
            icon: const Icon(Icons.download_rounded),
            label: const Text('保存图片'),
          ),
        ],
      ),
    );
    if (!mounted || save != true || store.revision != revision) return;
    if (await _channel.invokeMethod<bool>('saveImage', {'bytes': bytes}) ==
        true) {
      _message('设置码已保存');
    }
  }

  Future<void> _restore(String method) async {
    final store = context.read<SettingsStore>();
    final revision = store.revision;
    final code = await _channel.invokeMethod<String>(method);
    if (code == null || !mounted) return;
    final encrypted = code.startsWith('NCE1:');
    if ((!encrypted && !code.startsWith('NCS1:')) || code.length > 2953) {
      throw const BackupError('请使用 newclass 个人设置码');
    }
    final password = encrypted ? await _passphrase(true) : null;
    if (!mounted || (encrypted && password == null)) return;
    final document = await _channel.invokeMethod<String>('decode', {
      'code': code,
      'password': ?password,
    });
    if (document == null || !mounted) return;
    final data = BackupData.decode(document, encrypted: encrypted);
    if (revision != store.revision ||
        (!widget.setup &&
            data.account != null &&
            data.account != store.account)) {
      throw const BackupError('教务账号不匹配，未修改设置');
    }
    final available = data.items.where((item) => item.supported).toList();
    if (available.isEmpty) throw const BackupError('设置码中没有适用于当前设备的设置');
    final selected = available.toSet();
    final confirm = await showDialog<bool>(
      animationStyle: AnimationStyle.noAnimation,
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, change) => AlertDialog(
          scrollable: true,
          title: const Text('恢复预览'),
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.setup
                    ? '点击「开始使用」后应用勾选项。课表需登录教务同步。'
                    : '只覆盖勾选的设置，保留本机课表和其他记录。',
              ),
              if (data.account != null) ...[
                const SizedBox(height: 8),
                Text(widget.setup ? '将填入已解密的教务账号和密码。' : '已核对账号，保留当前登录信息。'),
              ],
              if (available.length != data.items.length)
                const Text('已跳过不适用于 iOS 的桌面组件或更新设置。'),
              for (final item in available) _itemTile(item, selected, change),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: selected.isEmpty
                  ? null
                  : () => Navigator.pop(context, true),
              child: Text(widget.setup ? '填入设置' : '确认恢复'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || confirm != true) return;
    if (store.revision != revision) throw const BackupError('账号已变化，请重新扫码');
    final restore = SettingsRestore(data, selected);
    if (widget.setup) {
      Navigator.pop(context, restore);
      return;
    }
    await restore.apply(store);
    _message('个人设置已恢复');
  }

  Widget _itemTile(
    BackupItem item,
    Set<BackupItem> selected,
    StateSetter? change,
  ) => CheckboxListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(item.label),
    value: selected.contains(item),
    onChanged: change == null
        ? null
        : (checked) => change(() {
            if (checked == true) {
              selected.add(item);
            } else {
              selected.remove(item);
            }
          }),
  );

  @override
  Widget build(BuildContext context) {
    final enabled = supportsSettingsCode && !_busy;
    final theme = Theme.of(context);
    final all = _items.length == BackupItem.available.length;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: Text(widget.setup ? '恢复个人设置' : '备份与恢复')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 32),
            children: [
              Material(
                color: theme.colorScheme.secondaryContainer,
                borderRadius: BorderRadius.circular(22),
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('个人设置码', style: theme.textTheme.titleLarge),
                      const SizedBox(height: 8),
                      Text(
                        supportsSettingsCode
                            ? '只迁移设置。课表需登录教务同步，作业、图片等个人记录留在原设备。'
                            : '请在 Android 或 iOS 设备上生成或恢复设置码。',
                      ),
                      const SizedBox(height: 16),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            onPressed: enabled
                                ? () => _run(() => _restore('scan'))
                                : null,
                            icon: const Icon(Icons.qr_code_scanner_rounded),
                            label: const Text('扫码恢复'),
                          ),
                          OutlinedButton.icon(
                            onPressed: enabled
                                ? () => _run(() => _restore('image'))
                                : null,
                            icon: const Icon(Icons.image_outlined),
                            label: const Text('从图片恢复'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              if (_busy && ModalRoute.isCurrentOf(context) == true)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: LinearProgressIndicator(),
                ),
              if (!widget.setup) ...[
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: Text('选择设置', style: theme.textTheme.titleMedium),
                    ),
                    TextButton(
                      onPressed: enabled
                          ? () => setState(() {
                              if (all) {
                                _items.clear();
                              } else {
                                _items.addAll(BackupItem.available);
                              }
                            })
                          : null,
                      child: Text(all ? '取消全选' : '全选'),
                    ),
                  ],
                ),
                for (final item in BackupItem.available)
                  _itemTile(item, _items, enabled ? setState : null),
                const Divider(),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('包含教务账号和密码'),
                  subtitle: const Text('只用于首次设置时填入登录信息。开启后需设置独立备份口令。'),
                  value: _includeLogin,
                  onChanged: enabled
                      ? (value) => setState(() => _includeLogin = value)
                      : null,
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: enabled && _items.isNotEmpty
                      ? () => _run(_generate)
                      : null,
                  icon: const Icon(Icons.qr_code_rounded),
                  label: Text(_includeLogin ? '生成加密设置码' : '生成设置码'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({required this.restore});
  final bool restore;
  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _password = TextEditingController();
  final _repeat = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    _repeat.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _password.text;
    if (text.length < 8 || text.length > 128 || text.trim().isEmpty) {
      setState(() => _error = '请输入 8 至 128 位口令');
    } else if (!widget.restore && text != _repeat.text) {
      setState(() => _error = '两次输入的口令不一致');
    } else if (!widget.restore &&
        text == context.read<SettingsStore>().password) {
      setState(() => _error = '请使用与教务密码不同的口令');
    } else {
      Navigator.pop(context, text);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(widget.restore ? '解密设置码' : '设置备份口令'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          widget.restore
              ? '请输入生成这张设置码时的口令。'
              : '请设置 8 至 128 位独立口令。应用不会保存口令，遗忘后无法解密。',
        ),
        for (final repeat in [false, if (!widget.restore) true])
          TextField(
            controller: repeat ? _repeat : _password,
            autofocus: !repeat,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            textInputAction: repeat || widget.restore
                ? TextInputAction.done
                : TextInputAction.next,
            onSubmitted: repeat || widget.restore ? (_) => _submit() : null,
            decoration: InputDecoration(labelText: repeat ? '再次输入口令' : '备份口令'),
          ),
        if (_error != null)
          Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: _submit,
        child: Text(widget.restore ? '解密' : '生成'),
      ),
    ],
  );
}
