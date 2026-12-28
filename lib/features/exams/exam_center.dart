import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/exams/exam_record.dart';
import '../../core/exams/exam_time.dart';
import '../../core/ui/official_link.dart';
import '../student/profile_page.dart';
import 'academic_store.dart';
import 'exam_detail.dart';
import 'exam_edit.dart';

Future<void> showExams(BuildContext context, {bool review = false}) =>
    Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => ExamCenter(initialReview: review)),
    );

enum _View {
  upcoming('待考'),
  review('待核对'),
  history('已结束'),
  hidden('已隐藏');

  const _View(this.label);
  final String label;
}

class ExamCenter extends StatefulWidget {
  const ExamCenter({super.key, this.initialReview = false});
  final bool initialReview;
  @override
  State<ExamCenter> createState() => _ExamCenterState();
}

class _ExamCenterState extends State<ExamCenter> with ExamMinute {
  late _View _view = widget.initialReview ? _View.review : _View.upcoming;
  ExamKind? _kind;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(context.read<AcademicStore>().refresh());
    });
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AcademicStore>();
    final now = store.clock();
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final groups = {for (final tab in _View.values) tab: <PersonalExam>[]};
    for (final e in store.exams) {
      final tab = e.hidden
          ? _View.hidden
          : e.original.cancelled
          ? _View.history
          : e.needsReview
          ? _View.review
          : (e.record.end?.isAfter(now) == true ||
                (e.confirmed && e.unresolved && e.record.end == null))
          ? _View.upcoming
          : _View.history;
      groups[tab]!.add(e);
    }
    final review = groups[_View.review]!;
    final recent = groups[_View.upcoming]!.where((e) => e.active).firstOrNull;
    final shown = groups[_view]!
        .where(
          (e) =>
              _kind == null ||
              e.record.kind == _kind ||
              e.record.combinedSupplement &&
                  (_kind == ExamKind.makeup || _kind == ExamKind.deferred),
        )
        .toList();
    if (_view == _View.history) {
      shown.sort(
        (a, b) => (b.record.start ?? DateTime(0)).compareTo(
          a.record.start ?? DateTime(0),
        ),
      );
    }
    final updated = store.lastSuccess;
    final changed = store.exams
        .where((e) => !e.hidden && e.original.history.isNotEmpty)
        .toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('个人考试中心'),
        actions: [
          IconButton(
            tooltip: '学生个人信息',
            onPressed: () => editStudent(context),
            icon: const Icon(Icons.badge_outlined),
          ),
          IconButton(
            tooltip: '更新考表',
            onPressed: store.busy ? null : () => store.refresh(manual: true),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: store.ready ? () => editExam(context) : null,
        icon: const Icon(Icons.add),
        label: const Text('添加考试'),
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () => store.refresh(manual: true),
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (store.busy || !store.ready && store.message == null)
                        const LinearProgressIndicator(),
                      const StudentPrompt(),
                      if (recent != null) ExamBanner(item: recent, now: now),
                      if (review.isNotEmpty)
                        Card(
                          color: colors.errorContainer,
                          child: ListTile(
                            leading: Icon(
                              Icons.report_problem_outlined,
                              color: colors.onErrorContainer,
                            ),
                            title: Text(
                              '${review.length} 条待核对',
                              style: TextStyle(
                                color: colors.onErrorContainer,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle: const Text('未自动加入日程。请核实资格、时间或考场。'),
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap: () => setState(() {
                              _view = _View.review;
                              _kind = null;
                            }),
                          ),
                        ),
                      if (changed.isNotEmpty)
                        ExpansionTile(
                          title: Text('${changed.length} 条安排有变动'),
                          children: [
                            for (final item in changed)
                              ListTile(
                                title: Text(item.original.course),
                                subtitle: Text(item.original.history.first),
                                onTap: () => showExam(context, item),
                              ),
                          ],
                        ),
                      if (store.message != null ||
                          store.reminderMessage != null)
                        Text(
                          [?store.message, ?store.reminderMessage].join('\n'),
                          style: TextStyle(color: colors.error),
                        ),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: 10,
                          horizontal: 4,
                        ),
                        child: Text(
                          '${updated == null ? '暂未成功导入考表' : '上次成功更新 ${DateFormat('yyyy-MM-dd HH:mm').format(updated)}'} · 本机缓存\n系统定期检查，非实时提醒。请以教务部正式安排为准。',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          spacing: 7,
                          children: [
                            for (final tab in _View.values)
                              ChoiceChip(
                                label: Text(
                                  '${tab.label} ${groups[tab]!.length}',
                                ),
                                showCheckmark: false,
                                selected: _view == tab,
                                onSelected: (_) => setState(() {
                                  _view = tab;
                                  _kind = null;
                                }),
                              ),
                          ],
                        ),
                      ),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          spacing: 8,
                          children: [
                            for (final k in <ExamKind?>[
                              null,
                              ...ExamKind.values,
                            ])
                              FilterChip(
                                selected: _kind == k,
                                label: Text(k?.label ?? '全部类型'),
                                onSelected: (_) => setState(() => _kind = k),
                              ),
                          ],
                        ),
                      ),
                      if (_view == _View.review)
                        const Text('仅列人数的重修、补考或缓考不代表本人必须参加。可按类型筛选，点开核对依据。'),
                    ],
                  ),
                ),
              ),
              if (store.ready && shown.isEmpty)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 36),
                    child: Center(child: Text('当前分类没有考试记录')),
                  ),
                ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: SliverList.builder(
                  itemCount: shown.length,
                  itemBuilder: (context, index) {
                    final item = shown[index];
                    final e = item.record;
                    final marked = item.original.cancelled
                        ? '已取消'
                        : item.original.missing
                        ? '新表未列出'
                        : item.conflicts.isNotEmpty
                        ? (item.confirmed ? '已确认 · 有冲突' : '考场冲突')
                        : item.needsReview
                        ? '待核对'
                        : item.unresolved && item.confirmed
                        ? '已确认 · 待完善'
                        : e.manual
                        ? '个人添加'
                        : '';
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (index == 0 || shown[index - 1].record.day != e.day)
                          Padding(
                            padding: const EdgeInsets.only(
                              top: 12,
                              bottom: 4,
                              left: 6,
                            ),
                            child: Text(
                              e.dateLabel,
                              style: theme.textTheme.titleSmall,
                            ),
                          ),
                        Card(
                          child: ListTile(
                            leading: Icon(
                              item.unresolved
                                  ? Icons.warning_amber_rounded
                                  : Icons.assignment_outlined,
                              color: item.unresolved
                                  ? colors.error
                                  : colors.tertiary,
                            ),
                            title: Text(e.course),
                            subtitle: Text(
                              '${e.kindLabel}${marked.isEmpty ? '' : ' · $marked'}\n${e.timeLabel} · ${e.roomLabel}'
                              '${item.unresolved && item.match.reasons.isNotEmpty ? '\n${item.match.reasons.last}' : ''}',
                            ),
                            trailing: Icon(
                              item.preference.minutes != null && item.active
                                  ? Icons.notifications_active_outlined
                                  : Icons.chevron_right,
                            ),
                            onTap: () => showExam(
                              context,
                              item,
                              reviewQueue: _view == _View.review
                                  ? [
                                      for (final entry in shown)
                                        entry.original.id,
                                    ]
                                  : null,
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 18, 16, 105),
                  child: Wrap(
                    children: [
                      for (final link in const {
                        '期末考试安排表': 'https://cuc.fjnu.edu.cn/jw/2026/1216/c777a46901/page.htm',
                        '考试工作安排': 'https://cuc.fjnu.edu.cn/jw/2026/1118/c777a46241/page.htm',
                        '学生考试用表': 'https://cuc.fjnu.edu.cn/jw/812/list.htm',
                      }.entries)
                        TextButton(
                          onPressed: () =>
                              openOfficialLink(context, link.value),
                          child: Text(link.key),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ExamBanner extends StatelessWidget {
  const ExamBanner({super.key, required this.item, required this.now});
  final PersonalExam item;
  final DateTime now;
  @override
  Widget build(BuildContext context) {
    final e = item.record;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      color: colors.tertiaryContainer,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => showExam(context, item),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.assignment_rounded, size: 19),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${e.kindLabel} · ${examCountdown(e.start, e.end, now)}',
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                e.course,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(e.dateLabel),
              Text(
                '${e.timeLabel} · ${e.roomLabel}',
                style: theme.textTheme.titleMedium,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class StudyExamEntry extends StatelessWidget {
  const StudyExamEntry({super.key, required this.now});
  final DateTime now;
  @override
  Widget build(BuildContext context) {
    final store = context.watch<AcademicStore?>();
    if (store == null) return const SizedBox.shrink();
    final pending = store.active
        .where((e) => e.record.end!.isAfter(now))
        .toList();
    final first = pending.firstOrNull?.record;
    final count = store.review.length;
    final colors = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      color: colors.tertiaryContainer,
      child: ListTile(
        leading: Icon(
          Icons.assignment_rounded,
          color: colors.onTertiaryContainer,
        ),
        title: Text('个人考试中心 · ${pending.length} 场待考'),
        subtitle: Text(
          '${first == null ? '查看考试和提醒' : '${first.course} · ${examCountdown(first.start, first.end, now)}'}'
          '${count == 0 ? '' : '\n$count 条待核对'}',
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => showExams(context),
      ),
    );
  }
}

class ExamAgendaStrip extends StatelessWidget {
  const ExamAgendaStrip({super.key, required this.now, this.weekStart});
  final DateTime now;
  final DateTime? weekStart;
  @override
  Widget build(BuildContext context) {
    final store = context.watch<AcademicStore?>();
    if (store == null || !store.ready) return const SizedBox.shrink();
    final day = DateUtils.dateOnly(weekStart ?? now);
    final until = day.add(Duration(days: weekStart == null ? 1 : 7));
    final changes =
        store.notices.values
            .map((n) => n.adjustment)
            .nonNulls
            .where((c) => !c.start.isBefore(day) && c.start.isBefore(until))
            .toList()
          ..sort((a, b) => a.start.compareTo(b.start));
    Widget changeCard(int index) {
      final change = changes[index];
      final fmt = DateFormat('HH:mm');
      return Card(
        color: Theme.of(context).colorScheme.secondaryContainer,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              '调课 · ${change.course} · ${change.start.month}月${change.start.day}日\n'
              '${fmt.format(change.start)}–${fmt.format(change.end)} · ${change.room}',
            ),
          ),
        ),
      );
    }

    final items = store.active.where(
      (e) => !e.record.day!.isBefore(day) && e.record.day!.isBefore(until),
    );
    if (weekStart == null) {
      final today = items.where((e) => e.record.end!.isAfter(now));
      final upcoming = store.active.where((e) {
        final examDay = e.record.day;
        final end = e.record.end;
        return examDay != null &&
            end != null &&
            examDay.isAfter(day) &&
            end.isAfter(now);
      }).toList()..sort((a, b) => a.record.start!.compareTo(b.record.start!));
      final shown = upcoming.take(3).toList();
      final colors = Theme.of(context).colorScheme;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final item in today) ExamBanner(item: item, now: now),
          for (int i = 0; i < changes.length; i++) changeCard(i),
          if (store.review.any(
            (e) => e.record.day == day && e.record.kind != ExamKind.retake,
          ))
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.warning_amber_rounded),
              title: const Text('今天有待核对的考试安排'),
              onTap: () => showExams(context, review: true),
            ),
          if (shown.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 8, 0, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '近期考试',
                      style: Theme.of(context).textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  TextButton(
                    onPressed: () => showExams(context),
                    child: const Text('全部'),
                  ),
                ],
              ),
            ),
            for (final item in shown) ...[
              Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: InkWell(
                  onTap: () => showExam(context, item),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 11, 10, 11),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.assignment_outlined, color: colors.tertiary),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.record.course,
                                style: Theme.of(context).textTheme.titleSmall
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${item.record.dateLabel} · ${item.record.kindLabel}',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                              Text(
                                '${item.record.timeLabel} · ${item.record.roomLabel}',
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(color: colors.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Icon(
                            Icons.chevron_right_rounded,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ],
        ],
      );
    }
    if (items.isEmpty && changes.isEmpty) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      height: 66,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        children: [
          for (int i = 0; i < changes.length; i++) changeCard(i),
          for (final item in items)
            Card(
              color: colors.tertiaryContainer,
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => showExam(context, item),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 5,
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '周${'一二三四五六日'[item.record.day!.weekday - 1]} · ${item.record.kindLabel} · ${item.record.course}',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        Text(
                          '${item.record.timeLabel} · ${item.record.roomLabel}',
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
