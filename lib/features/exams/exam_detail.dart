import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/exams/exam_record.dart';
import '../../core/exams/exam_time.dart';
import '../../core/ui/official_link.dart';
import '../../data/exam_reminders.dart';
import '../campus/campus_map.dart';
import '../campus/campus_places.dart';
import 'academic_store.dart';
import 'exam_edit.dart';

Future<void> showExam(
  BuildContext context,
  PersonalExam exam, {
  List<String>? reviewQueue,
}) => Navigator.push<void>(
  context,
  MaterialPageRoute(
    builder: (_) => ExamDetailPage(
      id: exam.original.id,
      owner: context.read<AcademicStore>().session,
      reviewQueue: reviewQueue,
    ),
  ),
);

/// 复用页面的分钟精度，不启动秒级定时器。离开当前路由时暂停。
mixin ExamMinute<T extends StatefulWidget> on State<T> {
  Timer? _timer;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _timer?.cancel();
    if (ModalRoute.isCurrentOf(context) == true) {
      _timer = Timer.periodic(const Duration(minutes: 1), (_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

class ExamDetailPage extends StatefulWidget {
  const ExamDetailPage({
    super.key,
    required this.id,
    required this.owner,
    this.reviewQueue,
  });
  final String id;
  final AcademicSession owner;

  /// 从“待核对”列表打开时传入的可见队列；决定后自动处理下一条。
  final List<String>? reviewQueue;
  @override
  State<ExamDetailPage> createState() => _ExamDetailPageState();
}

class _ExamDetailPageState extends State<ExamDetailPage> with ExamMinute {
  bool _savingDecision = false;

  Future<void> _remind(PersonalExam exam) async {
    final store = context.read<AcademicStore>();
    final choice = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(
                title: Text('本机考试提醒'),
                subtitle: Text('按北京时间设置，系统省电策略可能延迟送达。'),
              ),
              for (final n in [-1, 15, 30, 60, 120, 1440])
                ListTile(
                  title: Text(
                    n < 0
                        ? '关闭提醒'
                        : n == 1440
                        ? '提前 1 天'
                        : '提前 $n 分钟',
                  ),
                  trailing: (exam.preference.minutes ?? -1) == n
                      ? const Icon(Icons.check)
                      : null,
                  onTap: () => Navigator.pop(ctx, n),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || choice == null || store.session != widget.owner) return;
    if (choice >= 0) {
      final when = campusUtc(exam.record.start!)
          .subtract(Duration(minutes: choice));
      if (!when.isAfter(DateTime.now().toUtc())) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('该提醒时间已过，请选择其他时间')));
        return;
      }
      if (!await store.requestReminder()) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('未获得系统通知权限，未设置提醒')));
        }
        return;
      }
    }
    if (mounted) {
      await saveExamAction(
        context,
        () => store.changeExam(widget.owner, exam, {
          'minutes': choice < 0 ? null : choice,
        }),
      );
    }
  }

  Future<void> _delete(AcademicStore store, PersonalExam item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除手动考试？'),
        content: Text(item.record.course),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      await saveExamAction(
        context,
        () => store.removeManual(widget.owner, item.original),
        close: true,
      );
    }
  }

  void _advanceReview(AcademicStore store) {
    final queue = widget.reviewQueue;
    if (!mounted || queue == null) return;
    final pendingIds = {for (final e in store.review) e.original.id};
    final at = queue.indexOf(widget.id);
    final order = at >= 0
        ? [
            for (var i = 1; i <= queue.length; i++)
              queue[(at + i) % queue.length],
          ]
        : [...queue];
    PersonalExam? next;
    for (final id in order) {
      if (id == widget.id || !pendingIds.contains(id)) continue;
      final candidate = store.find(id);
      if (candidate != null && candidate.needsReview) {
        next = candidate;
        break;
      }
    }
    if (next == null) {
      Navigator.of(context).pop();
      return;
    }
    final target = next;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => ExamDetailPage(
          id: target.original.id,
          owner: widget.owner,
          reviewQueue: queue,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AcademicStore>();
    final item = store.session == widget.owner ? store.find(widget.id) : null;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    if (item == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('考试详情')),
        body: Center(
          child: Text(
            store.session != widget.owner
                ? '教务账号已切换'
                : store.busy
                ? '正在核对…'
                : '当前账号暂无该安排',
          ),
        ),
      );
    }
    final event = item.record, original = item.original;
    final location = event.roomKnown ? matchCampusRoom(event.room) : null;
    final room = RegExp(r'^(?:河西)?([A-Za-z]\d{1,2})[-－](\d{2,4}[A-Za-z]?)$')
        .firstMatch(event.room);
    final floor = RegExp(r'(?<![A-Za-z\d])第?[一二三四五六七八九十\d]+[层楼]')
        .firstMatch(event.room);
    final region = RegExp(r'(?:旗山|河西|仓山)(?:校区)?').firstMatch(event.room)?[0];
    final notes = event.notes;
    final status = original.cancelled
        ? '官方已取消'
        : item.hidden
        ? '已隐藏'
        : item.needsReview
        ? '待核对'
        : item.unresolved
        ? '已确认 · 待完善'
        : event.kindLabel;
    final action = store.busy ? null : () => editExam(context, item: item);
    Future<void> change(
      Map<String, dynamic> values, {
      bool advance = false,
    }) async {
      if (_savingDecision) return;
      final route=ModalRoute.of(context);
      setState(() => _savingDecision = true);
      final saved = await saveExamAction(
        context,
        () => store.changeExam(widget.owner, item, values),
      );
      if (!mounted) return;
      if (!saved) {
        setState(() => _savingDecision = false);
        return;
      }
      if (advance &&
          widget.reviewQueue != null &&
          store.session == widget.owner &&
          route?.isCurrent == true) {
        _advanceReview(store);
        return;
      }
      setState(() => _savingDecision = false);
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('考试详情'),
        actions: [
          if (!original.cancelled)
            IconButton(
              tooltip: '修改个人安排',
              onPressed: action,
              icon: const Icon(Icons.edit_outlined),
            ),
          if (original.manual)
            IconButton(
              tooltip: '删除手动考试',
              onPressed: () => _delete(store, item),
              icon: const Icon(Icons.delete_outline),
            ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 6, 18, 32),
          children: [
            Card(
              color: item.unresolved
                  ? colors.errorContainer
                  : colors.tertiaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$status · ${original.manual
                          ? '手动添加'
                          : original.term.isEmpty
                          ? '学期待核对'
                          : original.term}',
                    ),
                    const SizedBox(height: 8),
                    Text(event.course, style: theme.textTheme.headlineSmall),
                    const SizedBox(height: 10),
                    Text(event.dateLabel),
                    Text(event.timeLabel, style: theme.textTheme.titleLarge),
                    if (!original.cancelled)
                      Text(
                        examCountdown(event.start, event.end, store.clock()),
                      ),
                  ],
                ),
              ),
            ),
            if (item.conflicts.isNotEmpty) ...[
              Text('考场或时间冲突，请核实后排除多余安排', style: TextStyle(color: colors.error)),
              for (final id in item.conflicts)
                if (store.find(id) case final other?)
                  ListTile(
                    leading: const Icon(Icons.warning_amber_rounded),
                    title: Text(other.record.course),
                    subtitle: Text(
                      '${other.record.timeLabel} · ${other.record.roomLabel}\n${other.original.sourceName}',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => showExam(context, other),
                  ),
            ],
            _Block('时间与考场', [
              '考试性质  ${event.kindLabel}',
              '原始场次  ${original.session.isEmpty ? '未注明' : original.session}',
              '考试时长  ${event.time == null ? '待确认' : '${event.time!.end - event.time!.start} 分钟'}',
              '考场原文  ${original.roomLabel}',
              if (item.preference.edit != null && !item.stale)
                '个人地点  ${event.roomLabel}',
              '区域  ${region ?? location?.name ?? '待确认'}',
              '教学楼  ${room?[1]?.toUpperCase() ?? location?.name ?? '待确认'} · 楼层  ${floor?[0] ?? '待确认'}',
              '教室  ${room?[2] ?? (event.roomKnown ? event.room : '待确认')} · 座位  ${item.seat.isEmpty ? '待确认' : item.seat}',
              '备注  ${notes.isEmpty ? '未注明' : notes}',
            ]),
            if (location != null)
              OutlinedButton.icon(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => CampusMapPage(room: event.room),
                  ),
                ),
                icon: const Icon(Icons.map_outlined),
                label: Text('查看${location.name}'),
              ),
            _Block('匹配依据', [
              if (!original.manual)
                '适用对象  ${original.grade} ${original.audienceLabel}',
              ...item.match.reasons,
              if (item.preference.edit != null)
                '个人修改  ${item.preference.edit!.description}',
              if (item.preference.edit != null) '官方安排  ${original.description}',
            ]),
            if (!original.manual && !original.cancelled) ...[
              if (item.confirmed && item.unresolved)
                const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: Text('已确认纳入，但仍有信息待完善或存在冲突，暂不自动加入日程。'),
                ),
              if (item.needsReview ||
                  item.preference.include != null ||
                  item.stale)
                Wrap(
                  spacing: 10,
                  runSpacing: 6,
                  children: [
                    FilledButton(
                      onPressed: store.busy || _savingDecision
                          ? null
                          : () => change({
                              'include': true,
                              'hidden': false,
                              if (item.stale && item.preference.edit != null)
                                'edit': item.preference.edit!.toJson(),
                            }, advance: true),
                      child: Text(
                        item.stale && item.preference.edit != null
                            ? '保留个人安排'
                            : '确认纳入',
                      ),
                    ),
                    OutlinedButton(
                      onPressed: store.busy || _savingDecision
                          ? null
                          : () => change({
                              'include': false,
                              'hidden': false,
                            }, advance: true),
                      child: const Text('排除本条'),
                    ),
                    if (item.preference.version.isNotEmpty)
                      TextButton(
                        onPressed: store.busy || _savingDecision
                            ? null
                            : () => change({
                                'include': null,
                                'hidden': false,
                                'edit': null,
                              }),
                        child: const Text('按官方原表重算'),
                      ),
                  ],
                ),
              if ((event.start == null || event.day == null) && !item.hidden)
                const Text('日期或时间未确认。可核对原文后修改个人安排，补全才能进入日程。'),
            ],
            if (!original.cancelled)
              ListTile(
                leading: const Icon(Icons.visibility_outlined),
                title: Text(item.hidden ? '恢复显示' : '隐藏本条'),
                onTap: store.busy
                    ? null
                    : () => change({
                        'hidden': !item.hidden,
                        if (item.hidden && item.preference.include == false)
                          'include': null,
                      }),
              ),
            if (item.active)
              ListTile(
                leading: const Icon(Icons.notifications_none_rounded),
                title: const Text('考试提醒'),
                subtitle: Text(
                  item.preference.minutes == null
                      ? '未开启'
                      : '提前 ${item.preference.minutes} 分钟 · 系统调度',
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: store.busy ? null : () => _remind(item),
              ),
            if (store.reminderMessage != null)
              Text(
                store.reminderMessage!,
                style: TextStyle(color: colors.error),
              ),
            if (!original.manual) ...[
              _Block('官方来源', [
                original.sourceName,
                '上次成功导入  ${DateFormat('yyyy-MM-dd HH:mm').format(original.updated)}',
                if (original.fileVersion.isNotEmpty)
                  '附件版本  ${original.fileVersion.substring(0, original.fileVersion.length.clamp(0, 12))}',
                original.source,
              ]),
              TextButton.icon(
                onPressed: () => openOfficialLink(context, original.source),
                icon: const Icon(Icons.open_in_new),
                label: const Text('核对官方原文'),
              ),
              _Block(
                '变更记录',
                original.history.isEmpty ? const ['暂无变更'] : original.history,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Block extends StatelessWidget {
  const _Block(this.title, this.lines);
  final String title;
  final List<String> lines;
  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: SelectionArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            for (final line in lines)
              if (line.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 7),
                  child: Text(line),
                ),
          ],
        ),
      ),
    ),
  );
}
