import 'package:flutter/services.dart' show FilteringTextInputFormatter;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/storage/settings_store.dart';
import '../../core/student/student_profile.dart';

Future<StudentProfile?> chooseStudent(
  BuildContext context,
  String account, {
  StudentProfile? initial,
}) => Navigator.push<StudentProfile>(
  context,
  MaterialPageRoute(
    builder: (_) => StudentProfilePage(account: account, initial: initial),
  ),
);

Future<void> editStudent(BuildContext context) async {
  final store = context.read<SettingsStore>();
  final revision = store.revision;
  final value = await chooseStudent(
    context,
    store.account,
    initial: store.student,
  );
  if (value == null || !context.mounted) return;
  try {
    await store.saveStudent(value, ownerRevision: revision);
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('个人信息已保存，正在重新匹配本地记录')));
    }
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('保存失败，请检查当前教务账号')));
    }
  }
}

class StudentPrompt extends StatelessWidget {
  const StudentPrompt({super.key});

  @override
  Widget build(BuildContext context) {
    if (!context.select<SettingsStore, bool>((s) => s.promptForStudent)) {
      return const SizedBox.shrink();
    }
    final store = context.read<SettingsStore>();
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ListTile(
        leading: const Icon(Icons.badge_outlined),
        title: const Text('补全学生个人信息'),
        subtitle: const Text('用于匹配考试和通知，可稍后在设置中补全'),
        onTap: () => editStudent(context),
        trailing: TextButton(
          onPressed: () async {
            try {
              await store.saveStudent(null, ownerRevision: store.revision);
            } catch (_) {
              if (context.mounted) {
                ScaffoldMessenger.of(context)
                    .showSnackBar(const SnackBar(content: Text('未能保存，请重试')));
              }
            }
          },
          child: const Text('暂时跳过'),
        ),
      ),
    );
  }
}

class StudentProfilePage extends StatefulWidget {
  const StudentProfilePage({super.key, required this.account, this.initial});
  final String account;
  final StudentProfile? initial;
  @override
  State<StudentProfilePage> createState() => _StudentProfilePageState();
}

class _StudentProfilePageState extends State<StudentProfilePage> {
  late int? _year = widget.initial?.year;
  late Training? _type = widget.initial?.training;
  late String? _department = widget.initial?.department;
  late String? _major = widget.initial?.major;
  late int? _number = widget.initial?.classNo;
  late bool? _sports = widget.initial?.sportsHealth;
  late bool _enrolled = widget.initial?.enrolled ?? true;
  bool _otherClass = false;
  final _form = GlobalKey<FormState>();

  bool get _unlisted =>
      _year != null &&
      (_year! < Admissions.firstYear || _year! > Admissions.lastYear);

  void _resetMajor() {
    _major = null;
    _number = null;
    _otherClass = false;
  }

  void _save() {
    if (!_form.currentState!.validate() ||
        _type == null ||
        _year == null ||
        _department == null ||
        _major == null) {
      return;
    }
    Navigator.of(context).pop(
      StudentProfile(
        year: _year!,
        training: _type!,
        department: _department!,
        major: _major!,
        classNo: _number,
        sportsHealth: _sports,
        enrolled: _enrolled,
      ),
    );
  }

  Widget _select<T extends Object>(
    String label,
    T? value,
    Iterable<T> options,
    String Function(T) describe,
    ValueChanged<T> update, {
    String? hint,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: DropdownButtonFormField<T>(
        key: ValueKey((label, value, options.join('/'))),
        initialValue: value,
        isExpanded: true,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          border: const OutlineInputBorder(),
        ),
        items: [
          for (final option in options)
            DropdownMenuItem<T>(
              value: option,
              child: Text(describe(option), overflow: TextOverflow.ellipsis),
            ),
        ],
        validator: (v) => v == null ? '请选择$label' : null,
        onChanged: options.isEmpty
            ? null
            : (v) {
                if (v != null) setState(() => update(v));
              },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final serial = StudentProfile.serial(widget.account);
    final current = DateTime.now().year;
    final years = <int>{};
    years.addAll([
      ?_year,
      for (
        int y = current > Admissions.lastYear ? current : Admissions.lastYear;
        y >= Admissions.firstYear || y >= current - 7;
        y--
      )
        y,
    ]);
    final departments = _type == null || _year == null
        ? const <String>[]
        : _unlisted
        ? Admissions.departments.keys
        : Admissions.faculties(_year!, _type!);
    final majors = _department == null
        ? const <String>[]
        : _unlisted
        ? Admissions.departments[_department!]!
        : Admissions.majors(_year!, _type!, _department!);
    final numbers = _major == null
        ? const <int>[]
        : Admissions.classes(_year!, _type!, _major!);
    final extra = _number != null && !_otherClass && !numbers.contains(_number);
    return Scaffold(
      appBar: AppBar(title: const Text('学生个人信息')),
      body: SafeArea(
        child: Form(
          key: _form,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 36),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '教务账号  ${widget.account}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Text(
                  serial == null
                      ? '账号未识别为数字学号，号段将待核对'
                      : '学号序号  $serial · 仅用于本机匹配',
                ),
                const SizedBox(height: 20),
                _select<int>('入学年级', _year, years, (v) => '$v级', (v) {
                  _year = v;
                  _department = null;
                  _resetMajor();
                }),
                _select<Training>(
                  '培养类型',
                  _type,
                  Training.values,
                  (v) => v.label,
                  (v) {
                    _type = v;
                    _department = null;
                    _resetMajor();
                  },
                ),
                if (_unlisted)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 12),
                    child: Text('该年级暂无招生计划，以下为历年专业，请按本人实际情况核实。'),
                  ),
                _select<String>('所属院系', _department, departments, (v) => v, (
                  v,
                ) {
                  _department = v;
                  _resetMajor();
                }, hint: '请先选择年级和培养类型'),
                _select<String>('所属专业', _major, majors, (v) => v, (v) {
                  _resetMajor();
                  _major = v;
                }, hint: '请先选择院系'),
                _select<int>(
                  '行政班级',
                  _otherClass ? -1 : _number ?? 0,
                  [0, ...numbers, if (extra) _number!, -1],
                  (v) => switch (v) {
                    0 => '尚未确定',
                    -1 => '填写本人班号',
                    _ => '$v班',
                  },
                  (v) {
                    _otherClass = v == -1;
                    _number = v > 0 ? v : null;
                  },
                ),
                if (_otherClass)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: TextFormField(
                      decoration: const InputDecoration(
                        labelText: '班号',
                        hintText: '例如 2 代表 2 班',
                        border: OutlineInputBorder(),
                      ),
                      keyboardType: TextInputType.number,
                      maxLength: 2,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      onChanged: (v) => _number = int.tryParse(v),
                      validator: (v) =>
                          (int.tryParse(v ?? '') ?? 0) < 1 ? '请填写实际班号' : null,
                    ),
                  ),
                _select<int>(
                  '体育保健班（可选）',
                  _sports == null
                      ? 0
                      : _sports!
                      ? 1
                      : 2,
                  const [0, 1, 2],
                  (v) => const ['暂不确定', '是', '否'][v],
                  (v) => _sports = v == 0 ? null : v == 1,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('目前在校就读'),
                  value: _enrolled,
                  onChanged: (v) => setState(() => _enrolled = v),
                ),
                Text(
                  '选项来自协和学院招生计划和教务部考试总表。班号以本人确认为准，不用学号推算。未确定的条件会标记为待核对。',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 18),
                FilledButton.icon(
                  onPressed: _save,
                  icon: const Icon(Icons.check_rounded),
                  label: const Text('确认学生信息'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
