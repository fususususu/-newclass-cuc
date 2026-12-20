import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/schedule/zhengfang_records.dart';
import '../../core/storage/settings_store.dart';
import '../../data/schedule_api.dart';

enum RecordsKind { grades, exams }

/// 成绩 / 考试查询：复用课表同步的正方登录会话抓老正方页面。
/// 协和内网页面尚待校园网实测，失败时友好提示，绝不崩溃。
class RecordsScreen extends StatefulWidget {
  const RecordsScreen({super.key, required this.kind});

  final RecordsKind kind;

  @override
  State<RecordsScreen> createState() => _RecordsScreenState();
}

class _RecordsScreenState extends State<RecordsScreen> {
  bool _loading = true;
  String? _error;
  List<GradeRecord> _grades = const [];
  List<ExamRecord> _exams = const [];

  bool get _isGrades => widget.kind == RecordsKind.grades;
  String get _title => _isGrades ? '成绩查询' : '考试安排';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    ScheduleApi? api;
    try {
      final store = context.read<SettingsStore>();
      final raw = await store.readScheduleCookies();
      if (raw == null || raw.trim().isEmpty) {
        throw const ScheduleSessionExpiredException();
      }
      api = ScheduleApi()..importCookiesJson(raw);
      if (_isGrades) {
        _grades = await api.fetchGrades();
      } else {
        _exams = await api.fetchExams();
      }
      if ((_isGrades ? _grades.isEmpty : _exams.isEmpty) && mounted) {
        _error =
            '没有查到${_isGrades ? '成绩' : '考试'}记录。'
            '可能尚未公布，或教务页面结构与预期不同（待校园网实测），'
            '可先在微信「协和学院智慧教务」小程序查看。';
      }
    } on ScheduleSessionExpiredException {
      _error =
          '教务登录已失效。请先连校园网同步一次课表刷新登录，'
          '或在微信「协和学院智慧教务」小程序查看。';
    } on SchedulePausedException {
      _error =
          '夜间暂停访问教务系统，请白天再试，'
          '或在微信「协和学院智慧教务」小程序查看。';
    } on ScheduleException catch (error) {
      _error =
          '${error.message}。请确认已连接校园网（或校园 VPN），'
          '或在微信「协和学院智慧教务」小程序查看。';
    } catch (_) {
      _error =
          '查询失败，请确认已连接校园网（或校园 VPN）后重试，'
          '或在微信「协和学院智慧教务」小程序查看。';
    } finally {
      api?.close();
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(_title),
        actions: [
          IconButton(
            tooltip: '重新查询',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
            child: Text(
              '数据来自协和教务系统，需连接校园网；页面结构待校园网实测验证。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(child: _body(theme)),
        ],
      ),
    );
  }

  Widget _body(ThemeData theme) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.cloud_off_outlined,
                size: 40,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(height: 12),
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton(onPressed: _load, child: const Text('重试')),
            ],
          ),
        ),
      );
    }
    if (_isGrades) {
      return ListView.separated(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        itemCount: _grades.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (context, index) {
          final grade = _grades[index];
          final meta = [
            if (grade.year.isNotEmpty) grade.year,
            if (grade.term.isNotEmpty) '第${grade.term}学期',
            if (grade.nature.isNotEmpty) grade.nature,
            if (grade.credit.isNotEmpty) '${grade.credit} 学分',
            if (grade.gradePoint.isNotEmpty) '绩点 ${grade.gradePoint}',
          ].join(' · ');
          return Card(
            child: ListTile(
              title: Text(grade.courseName),
              subtitle: meta.isEmpty ? null : Text(meta),
              trailing: Text(
                grade.score.isEmpty ? '—' : grade.score,
                style: theme.textTheme.titleMedium?.copyWith(
                  color: theme.colorScheme.primary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          );
        },
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      itemCount: _exams.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final exam = _exams[index];
        final meta = [
          if (exam.time.isNotEmpty) exam.time,
          if (exam.place.isNotEmpty) exam.place,
          if (exam.seat.isNotEmpty) '座位 ${exam.seat}',
        ].join(' · ');
        return Card(
          child: ListTile(
            leading: Icon(
              Icons.assignment_outlined,
              color: theme.colorScheme.primary,
            ),
            title: Text(exam.courseName),
            subtitle: meta.isEmpty ? null : Text(meta),
          ),
        );
      },
    );
  }
}
