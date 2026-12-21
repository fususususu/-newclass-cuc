import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/schedule/study_insights.dart';
import '../../core/schedule/zhengfang_records.dart';
import '../../core/storage/settings_store.dart';
import '../../data/schedule_api.dart';

enum RecordsKind { grades, exams }

/// 成绩 / 考试查询：复用课表同步的正方登录会话抓老正方页面。
/// 协和内网页面尚待校园网实测，失败时友好提示，绝不崩溃。
class RecordsScreen extends StatefulWidget {
  const RecordsScreen({super.key, required this.kind, this.now = DateTime.now});

  final RecordsKind kind;
  final DateTime Function() now;

  @override
  State<RecordsScreen> createState() => _RecordsScreenState();
}

class _RecordsScreenState extends State<RecordsScreen> {
  bool _loading = true;
  String? _error;
  List<GradeRecord> _grades = const [];
  List<ExamRecord> _exams = const [];
  // 统计/倒计时在数据到达时算一次，build 只查表，避免滚动/重建时重复解析。
  List<GradeSummary> _summaries = const [];
  List<String> _gradeMetas = const [];
  List<String> _examMetas = const [];
  List<String?> _examCountdowns = const [];
  int _nearestExam = -1;

  bool get _isGrades => widget.kind == RecordsKind.grades;
  String get _title => _isGrades ? '成绩查询' : '考试安排';

  static String _gradeMeta(GradeRecord grade) => [
    if (grade.year.isNotEmpty) grade.year,
    if (grade.term.isNotEmpty) '第${grade.term}学期',
    if (grade.nature.isNotEmpty) grade.nature,
    if (grade.credit.isNotEmpty) '${grade.credit} 学分',
    if (grade.gradePoint.isNotEmpty) '绩点 ${grade.gradePoint}',
  ].join(' · ');

  static String _examMeta(ExamRecord exam) => [
    if (exam.time.isNotEmpty) exam.time,
    if (exam.place.isNotEmpty) exam.place,
    if (exam.seat.isNotEmpty) '座位 ${exam.seat}',
  ].join(' · ');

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
        _summaries = summarizeGrades(_grades);
        _gradeMetas = [for (final grade in _grades) _gradeMeta(grade)];
      } else {
        // 排序一次即可，build 不再重复解析考试时间。
        final now = widget.now();
        _exams = sortExams(await api.fetchExams(), now);
        _nearestExam = nearestExamIndex(_exams, now);
        _examMetas = [for (final exam in _exams) _examMeta(exam)];
        _examCountdowns = [
          for (final exam in _exams)
            examCountdownLabel(parseExamDateTime(exam.time), now),
        ];
      }
      if ((_isGrades ? _grades.isEmpty : _exams.isEmpty) && mounted) {
        _error =
            '没有查到${_isGrades ? '成绩' : '考试'}记录。'
            '可能尚未公布，或教务页面结构与预期不同（待校园网实测）。';
      }
    } on ScheduleSessionExpiredException {
      _error = '教务登录已失效。请先连校园网同步一次课表刷新登录。';
    } on SchedulePausedException {
      _error = '教务系统暂时不可用，请稍后重试。';
    } on ScheduleException catch (error) {
      _error = '${error.message}。请确认已连接校园网（或校园 VPN）。';
    } catch (_) {
      _error = '查询失败，请确认已连接校园网（或校园 VPN）后重试。';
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
      final summaries = _summaries;
      return ListView.separated(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        itemCount: _grades.length + summaries.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (context, index) {
          if (index < summaries.length) {
            return RepaintBoundary(
              child: _GradeSummaryCard(summary: summaries[index]),
            );
          }
          final gradeIndex = index - summaries.length;
          final grade = _grades[gradeIndex];
          final meta = _gradeMetas[gradeIndex];
          return RepaintBoundary(
            child: Card(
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
            ),
          );
        },
      );
    }
    final nearest = _nearestExam;
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      itemCount: _exams.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final exam = _exams[index];
        final countdown = _examCountdowns[index];
        final ended = countdown == '已结束';
        final meta = _examMetas[index];
        final dim = theme.colorScheme.onSurfaceVariant;
        return RepaintBoundary(
          child: Card(
            color: index == nearest ? theme.colorScheme.primaryContainer : null,
            child: ListTile(
              leading: Icon(
                Icons.assignment_outlined,
                color: ended ? dim : theme.colorScheme.primary,
              ),
              title: Text(
                exam.courseName,
                style: ended ? TextStyle(color: dim) : null,
              ),
              subtitle: meta.isEmpty ? null : Text(meta),
              trailing: countdown == null
                  ? null
                  : Chip(
                      visualDensity: VisualDensity.compact,
                      label: Text(
                        index == nearest && !ended
                            ? '最近一场 · $countdown'
                            : countdown,
                      ),
                      labelStyle: theme.textTheme.labelMedium?.copyWith(
                        color: ended
                            ? dim
                            : theme.colorScheme.onPrimaryContainer,
                        fontWeight: FontWeight.w700,
                      ),
                      backgroundColor: ended
                          ? theme.colorScheme.surfaceContainerHighest
                          : theme.colorScheme.primaryContainer,
                      side: BorderSide.none,
                    ),
            ),
          ),
        );
      },
    );
  }
}

/// 学期成绩汇总：仅统计可解析数值，口径在卡内标注。
class _GradeSummaryCard extends StatelessWidget {
  const _GradeSummaryCard({required this.summary});

  final GradeSummary summary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    String format(double value) => value == value.roundToDouble() && value >= 10
        ? value.toStringAsFixed(0)
        : value.toStringAsFixed(2);
    final metrics = <(String, String)>[
      if (summary.averageScore case final average?)
        (format(average), summary.averageWeighted ? '学分加权平均分' : '平均分'),
      if (summary.gpa case final gpa?)
        (gpa.toStringAsFixed(2), summary.gpaWeighted ? '学分加权绩点' : '平均绩点'),
      if (summary.earnedCredits case final credits?) (format(credits), '已修学分'),
    ];
    return Card(
      color: theme.colorScheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              summary.label,
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.onPrimaryContainer,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                for (final (value, label) in metrics)
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          value,
                          style: theme.textTheme.headlineSmall?.copyWith(
                            color: theme.colorScheme.onPrimaryContainer,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          label,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onPrimaryContainer,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '仅统计可解析的百分制成绩与绩点；已修学分为及格课程学分之和。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onPrimaryContainer,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
