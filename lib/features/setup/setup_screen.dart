import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;

import '../../core/storage/settings_store.dart';
import '../../core/student/student_profile.dart';
import '../../core/ui/app_ui.dart';
import '../../core/ui/campus_drawing.dart';
import '../../core/widgets/widget_data.dart';
import '../backup/backup.dart';
import '../student/profile_page.dart';

class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key});

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  final _accountController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _obscurePassword = true;
  bool _saving = false;
  SettingsRestore? _restore;
  StudentProfile? _student;
  String? _profileAccount;

  Future<void> _chooseStudent() async {
    FocusScope.of(context).unfocus();
    final login = _accountController.text.trim();
    final student = await chooseStudent(context, login, initial: _student);
    if (!mounted ||
        student == null ||
        _accountController.text.trim() != login) {
      return;
    }
    setState(() {
      _student = student;
      _profileAccount = login;
    });
  }

  void _discardRestore() {
    final previous = _restore;
    if (previous == null) return;
    setState(() => _restore = null);
    if (previous.password != null) {
      _passwordController.clear();
      _accountController.clear();
    }
  }

  Future<void> _chooseSettings() async {
    FocusScope.of(context).unfocus();
    final result = await Navigator.push<SettingsRestore>(
      context,
      MaterialPageRoute(builder: (_) => const BackupPage(setup: true)),
    );
    if (!mounted || result == null) return;
    _discardRestore();
    setState(() {
      _restore = result;
      _obscurePassword = true;
    });
    if (result.account != null) {
      _accountController.text = result.account!;
      _passwordController.text = result.password!;
    }
  }

  @override
  void initState() {
    super.initState();
    _accountController.addListener(_refresh);
    _passwordController.addListener(_refresh);
  }

  void _refresh() {
    if (_profileAccount != _accountController.text.trim()) _student = null;
    if (mounted) setState(() {});
  }

  bool get _valid =>
      _accountController.text.trim().isNotEmpty &&
      _passwordController.text.isNotEmpty;

  Future<void> _submit() async {
    if (!_valid || _saving) return;
    // 首次配置必须本人确认培养类型；升级用户仍由今日页非阻塞提示。
    if (_student == null) {
      await _chooseStudent();
      if (!mounted || _student == null || _saving || !_valid) return;
    }
    setState(() => _saving = true);
    final store = context.read<SettingsStore>();
    final widgets = context.read<WidgetPublisher>();
    final messenger = ScaffoldMessenger.of(context);
    final restore = _restore;
    try {
      if (restore?.account != null &&
          restore!.account != _accountController.text.trim()) {
        messenger.showSnackBar(
          const SnackBar(content: Text('账号与设置码不匹配，请取消导入后重试')),
        );
        return;
      }
      await store.saveSetup(
        account: _accountController.text,
        password: _passwordController.text,
        student: _student,
      );
      // saveSetup opens the main shell. Apply the selected preferences only
      // after its account write releases the cache lock.
      if (restore != null) {
        var message = '个人设置已恢复，请登录教务同步课表';
        try {
          await restore.apply(store);
        } catch (_) {
          message = '首次设置已保存，个人偏好未能全部恢复，请从设置页重新扫码';
        }
        if (messenger.mounted) {
          messenger.showSnackBar(SnackBar(content: Text(message)));
        }
      }
      await widgets.publishSchedule(
        schedule: store.schedule,
        semesterStart: store.semesterStart,
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('保存失败，请重试')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _accountController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final compact = MediaQuery.sizeOf(context).height < 720;
    return Scaffold(
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [colors.primaryContainer, colors.surface],
            stops: const [0, .48],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: AutofillGroup(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.auto_stories_rounded,
                            size: 32,
                            color: colors.primary,
                          ),
                          const SizedBox(width: 10),
                          Flexible(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                defaultTargetPlatform == TargetPlatform.windows
                                    ? '协和'
                                    : 'newclass',
                                style: theme.textTheme.headlineSmall,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '福建师范大学协和学院',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      if (!compact) ...[
                        const SizedBox(height: 16),
                        const CampusDrawing(),
                      ],
                      const SizedBox(height: 20),
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(18),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const SectionLabel(text: '教务登录'),
                              if (defaultTargetPlatform ==
                                  TargetPlatform.windows)
                                const Padding(
                                  padding: EdgeInsets.only(top: 8),
                                  child: Text(
                                    '请在可信校园网使用。账号和密码保存在当前 Windows 用户的安全存储中，学校登录接口使用 HTTP。',
                                  ),
                                ),
                              const SizedBox(height: 14),
                              TextField(
                                controller: _accountController,
                                readOnly: _restore?.account != null,
                                textInputAction: TextInputAction.next,
                                autofillHints: const [AutofillHints.username],
                                decoration: const InputDecoration(
                                  labelText: '教务账号',
                                  prefixIcon: Icon(
                                    Icons.person_outline_rounded,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 12),
                              TextField(
                                controller: _passwordController,
                                obscureText: _obscurePassword,
                                textInputAction: TextInputAction.done,
                                onSubmitted: (_) => _submit(),
                                autofillHints: const [AutofillHints.password],
                                decoration: InputDecoration(
                                  labelText: '密码',
                                  prefixIcon: const Icon(
                                    Icons.lock_outline_rounded,
                                  ),
                                  suffixIcon: IconButton(
                                    tooltip: _obscurePassword ? '显示密码' : '隐藏密码',
                                    onPressed: () => setState(
                                      () =>
                                          _obscurePassword = !_obscurePassword,
                                    ),
                                    icon: Icon(
                                      _obscurePassword
                                          ? Icons.visibility_off_outlined
                                          : Icons.visibility_outlined,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Card(
                        child: ListTile(
                          leading: const Icon(Icons.person_pin_outlined),
                          title: const Text('学生个人信息'),
                          subtitle: Text(
                            _student?.summary ?? '选择年级、培养类型、院系与专业',
                          ),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap:
                              _saving || _accountController.text.trim().isEmpty
                              ? null
                              : _chooseStudent,
                        ),
                      ),
                      const SizedBox(height: 18),
                      PrimaryButton(
                        label: '开始使用',
                        icon: Icons.arrow_forward_rounded,
                        loading: _saving,
                        onPressed: _valid ? _submit : null,
                      ),
                      if (supportsSettingsCode) ...[
                        const SizedBox(height: 8),
                        if (_restore case final restore?)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.qr_code_rounded),
                            title: Text('已选择 ${restore.count} 项个人设置'),
                            subtitle: const Text('开始使用后应用，课表需登录同步'),
                            trailing: IconButton(
                              tooltip: '取消导入',
                              onPressed: _saving ? null : _discardRestore,
                              icon: const Icon(Icons.close_rounded),
                            ),
                          )
                        else
                          TextButton.icon(
                            onPressed: _saving ? null : _chooseSettings,
                            icon: const Icon(Icons.qr_code_scanner_rounded),
                            label: const Text('从设置码恢复'),
                          ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
