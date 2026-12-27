import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/exams/exam_record.dart';
import '../../core/storage/settings_store.dart';
import '../../core/student/audience_matcher.dart';
import '../../core/student/student_numbers.dart';
import '../exams/academic_store.dart';
import '../exams/exam_center.dart';
import '../tasks/tasks.dart';
import 'notice_insights.dart';
import 'notices.dart';

enum NoticeScope {
  related('与你有关'),
  review('待核对'),
  all('全部通知');

  const NoticeScope(this.label);
  final String label;
}

List<NoticeItem> filteredNotices(
  List<NoticeItem> items,
  Map<String, PersonalNotice> personal, {
  required NoticeScope scope,
  NoticeCategory? category,
  String query = '',
}) {
  final term = query.trim().toLowerCase();
  if (term.isEmpty && scope == NoticeScope.all && category == null) {
    return items;
  }
  return items
      .where((item) {
        final notice = personal[articleKey(item.url)];
        final state = notice?.match.state ?? Relevance.review;
        if (scope == NoticeScope.related && state != Relevance.related) {
          return false;
        }
        if (scope == NoticeScope.review && state != Relevance.review) {
          return false;
        }
        final info = notice?.info;
        if (category != null &&
            (info?.category ?? categoryOf(item.title)) != category) {
          return false;
        }
        if (term.isEmpty) return true;
        return item.title.toLowerCase().contains(term) ||
            NoticeSources.byId(item.sourceId).name
                .toLowerCase()
                .contains(term) ||
            item.columnName.toLowerCase().contains(term) ||
            info != null &&
                (info.targetLabel.toLowerCase().contains(term) ||
                    info.body.paragraphs.any(
                      (p) => p.toLowerCase().contains(term),
                    ));
      })
      .toList(growable: false);
}

class NoticeFilters extends StatelessWidget {
  const NoticeFilters({
    super.key,
    required this.scope,
    required this.category,
    required this.onScope,
    required this.onCategory,
    required this.reviews,
  });
  final NoticeScope scope;
  final NoticeCategory? category;
  final ValueChanged<NoticeScope> onScope;
  final ValueChanged<NoticeCategory?> onCategory;
  final int reviews;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      height: 48,
      child: Row(
        children: [
          Expanded(
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(left: 12),
              children: [
                for (final value in NoticeScope.values)
                  TextButton(
                    style: TextButton.styleFrom(
                      backgroundColor: scope == value
                          ? colors.secondaryContainer
                          : null,
                      foregroundColor: scope == value
                          ? colors.onSecondaryContainer
                          : colors.onSurfaceVariant,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      minimumSize: const Size(44, 40),
                    ),
                    onPressed: () => onScope(value),
                    child: Text(
                      value == NoticeScope.review && reviews > 0
                          ? '${value.label} $reviews'
                          : value.label,
                    ),
                  ),
              ],
            ),
          ),
          PopupMenuButton<int>(
            tooltip: '通知分类',
            initialValue: category?.index ?? -1,
            onSelected: (index) =>
                onCategory(index < 0 ? null : NoticeCategory.values[index]),
            itemBuilder: (_) => [
              const PopupMenuItem(value: -1, child: Text('全部分类')),
              for (final c in NoticeCategory.values)
                PopupMenuItem(value: c.index, child: Text(c.label)),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    category?.label ?? '分类',
                    style: TextStyle(color: colors.primary),
                  ),
                  Icon(Icons.arrow_drop_down, color: colors.primary),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 只显示本机匹配结果。操作绑定账号和本版来源，旧页面不能提交到另一个账号。
class NoticePersonalPanel extends StatefulWidget {
  const NoticePersonalPanel({super.key, required this.notice});
  final PersonalNotice notice;
  @override
  State<NoticePersonalPanel> createState() => _NoticePersonalPanelState();
}

class _NoticePersonalPanelState extends State<NoticePersonalPanel> {
  bool _saving = false;
  Future<void> _decide(bool? value) async {
    if (_saving) return;
    final store = context.read<AcademicStore>();
    final info = widget.notice.info;
    setState(() => _saving = true);
    try {
      await store.decideNotice(
        store.session,
        articleKey(info.item.url),
        info.version,
        value,
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('未保存，请检查当前账号和最新公告')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _when(DateTime date, bool timed) =>
      DateFormat(timed ? 'yyyy-MM-dd HH:mm' : 'yyyy-MM-dd').format(date);

  Future<void> _task(NoticeWindow? window) async {
    final info = widget.notice.info;
    final title = [
      info.item.title,
      if (window != null && window.round.isNotEmpty) window.round,
    ].join(' · ');
    await draftNoticeTask(
      context,
      title: StudentNumbers.display(title),
      note: [
        if (window != null) window.text,
        '${NoticeSources.byId(info.item.sourceId).name} · ${info.category.label}',
        info.item.url,
      ].join('\n'),
      personalDeadline: window?.personalDeadline,
    );
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.notice;
    final info = n.info;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final review = n.match.state == Relevance.review;
    final course = info.category == NoticeCategory.change;
    final change = info.change;
    final eligible = course && change != null && n.onSchedule;
    final canTask = context.read<SettingsStore?>()?.isConfigured == true;
    final canSave = !_saving;
    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${info.category.label} · ${n.match.state.label}',
              style: theme.textTheme.titleMedium?.copyWith(
                color: review ? colors.error : colors.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (info.semester.isNotEmpty) Text(info.semester),
            Text(
              '本机缓存 · 更新于 ${_when(info.checked, true)}',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            Text('面向对象  ${info.targetLabel}'),
            if (info.exclusions.isNotEmpty)
              Text('排除对象  ${StudentNumbers.display(info.exclusions)}'),
            if (n.match.reasons.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text('匹配依据  ${n.match.reasons.join('，')}'),
            ],
            if (course && change != null) ...[
              const Divider(),
              Text(
                '${change.course} · ${change.room}',
                style: theme.textTheme.titleSmall,
              ),
              Text(
                '${_when(change.start, true)} 至 ${DateFormat('HH:mm').format(change.end)}',
              ),
            ],
            if (course)
              Text(
                !eligible
                    ? '时间、地点或对应课程尚未核实，未加入日程'
                    : n.adjustment != null
                    ? '本人已确认，调课已加入日程'
                    : '核对后可确认调课并加入日程',
              ),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                if (n.decision != true)
                  FilledButton.tonal(
                    onPressed: canSave ? () => _decide(true) : null,
                    child: Text(eligible ? '确认调课并加入日程' : '确认相关'),
                  ),
                if (n.decision != false)
                  TextButton(
                    onPressed: canSave ? () => _decide(false) : null,
                    child: const Text('排除本条'),
                  ),
                if (n.decision != null)
                  TextButton(
                    onPressed: canSave ? () => _decide(null) : null,
                    child: const Text('恢复自动匹配'),
                  ),
              ],
            ),
            if (info.category == NoticeCategory.exam)
              OutlinedButton.icon(
                onPressed: () => showExams(context),
                icon: const Icon(Icons.assignment_outlined),
                label: const Text('打开考试中心'),
              ),
            for (final w in info.windows) ...[
              const Divider(),
              Text(
                [w.role.label, if (w.round.isNotEmpty) w.round].join(' · '),
                style: theme.textTheme.titleSmall,
              ),
              if (w.start != null)
                Text('开始  ${_when(w.start!, w.startHasTime)}'),
              if (w.end != null)
                Text(
                  '${w.role == WindowRole.activity ? '结束' : '截止'}  ${_when(w.end!, w.endHasTime)}',
                ),
              if (w.end != null && !w.endHasTime) const Text('原文未注明截止时刻'),
              Text(w.text, style: theme.textTheme.bodySmall),
              if (canTask && w.personalDeadline != null)
                OutlinedButton.icon(
                  onPressed: () => _task(w),
                  icon: const Icon(Icons.playlist_add_rounded),
                  label: Text(
                    w.round.isEmpty ? '按个人截止时间创建待办' : '为${w.round}创建待办',
                  ),
                ),
            ],
            if (canTask &&
                info.category != NoticeCategory.exam &&
                !eligible) ...[
              if (!info.windows.any((w) => w.personalDeadline != null))
                OutlinedButton.icon(
                  onPressed: () => _task(null),
                  icon: const Icon(Icons.playlist_add_rounded),
                  label: const Text('创建待办，自选时间'),
                ),
              Text('仅保存个人待办，报名、选课须本人另行办理。', style: theme.textTheme.bodySmall),
            ],
          ],
        ),
      ),
    );
  }
}
