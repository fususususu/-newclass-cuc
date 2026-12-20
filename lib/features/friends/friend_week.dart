import 'package:material_ui/material_ui.dart';

import '../../core/models/schedule_data.dart';
import '../../core/schedule/schedule_lessons.dart';
import 'friend_plan.dart';
import 'friend_share.dart';

typedef Participant = ({String name, Color color, FriendPlan plan});
String _time(LessonTime t) => '${friendClock(t.start)}–${friendClock(t.end)}';

class FriendWeek extends StatefulWidget {
  const FriendWeek(this.people, {super.key});
  final List<Participant> people;
  @override
  State<FriendWeek> createState() => _FriendWeekState();
}

class _FriendWeekState extends State<FriendWeek> {
  late DateTime _monday;
  bool _free = false;
  int _from = 480, _until = 1320, _minimum = 30;

  @override
  void initState() {
    super.initState();
    _monday = _focus();
  }

  @override
  void didUpdateWidget(FriendWeek oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.people.any((p) => p.plan.covers(_monday))) _monday = _focus();
  }

  DateTime _focus() {
    final today = DateTime.now();
    final latest = widget.people
        .map((p) => p.plan.start)
        .reduce((a, b) => a.isAfter(b) ? a : b);
    if (widget.people.every((p) => p.plan.covers(today))) {
      return dayPlus(today, 1 - today.weekday);
    }
    if (widget.people.every((p) => p.plan.covers(latest))) return latest;
    return widget.people.first.plan.start;
  }

  void _go(DateTime date) =>
      setState(() => _monday = dayPlus(date, 1 - date.weekday));

  Future<void> _pickDate() async {
    final value = await showDatePicker(
      context: context,
      initialDate: _monday,
      firstDate: DateTime(1899),
      lastDate: DateTime(2203),
    );
    if (value != null && mounted) _go(value);
  }

  Future<void> _pickTime(bool start) async {
    final t = start ? _from : _until;
    final value = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: t ~/ 60, minute: t % 60),
    );
    if (value == null || !mounted) return;
    final minute = value.hour * 60 + value.minute;
    if (start ? minute >= _until : minute <= _from) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('开始时间要早于结束时间')));
      return;
    }
    setState(() {
      if (start) {
        _from = minute;
      } else {
        _until = minute;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sunday = dayPlus(_monday, 6);
    final plans = widget.people.map((p) => p.plan).toList();
    final today = DateTime.now();
    final common = plans.every(
      (p) => plans.every((q) => !p.start.isAfter(q.end)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          children: [
            ChoiceChip(
              label: const Text('课表叠加'),
              selected: !_free,
              onSelected: (_) => setState(() => _free = false),
            ),
            ChoiceChip(
              label: const Text('共同空闲'),
              selected: _free,
              onSelected: (_) => setState(() => _free = true),
            ),
            TextButton(onPressed: () => _go(today), child: const Text('本周')),
          ],
        ),
        Row(
          children: [
            IconButton(
              tooltip: '上一周',
              onPressed: _monday.year <= 1900
                  ? null
                  : () => _go(dayPlus(_monday, -7)),
              icon: const Icon(Icons.chevron_left),
            ),
            Expanded(
              child: TextButton(
                onPressed: _pickDate,
                child: Text(
                  '${friendDate(_monday)} – ${sunday.month}.${sunday.day}',
                  textAlign: TextAlign.center,
                ),
              ),
            ),
            IconButton(
              tooltip: '下一周',
              onPressed: _monday.year >= 2202
                  ? null
                  : () => _go(dayPlus(_monday, 7)),
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
        if (_free) ...[
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            children: [
              OutlinedButton(
                onPressed: () => _pickTime(true),
                child: Text(friendClock(_from)),
              ),
              const Text('至'),
              OutlinedButton(
                onPressed: () => _pickTime(false),
                child: Text(friendClock(_until)),
              ),
              PopupMenuButton<int>(
                tooltip: '最短时长',
                initialValue: _minimum,
                onSelected: (v) => setState(() => _minimum = v),
                itemBuilder: (_) => [
                  for (final m in [15, 30, 45, 60, 90, 120])
                    PopupMenuItem(value: m, child: Text('至少 $m 分钟')),
                ],
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Text('至少 $_minimum 分钟 ▾'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '按所选 ${plans.length} 人的实际上课日期计算，仅代表课表中无课。',
            style: theme.textTheme.bodySmall,
          ),
          if (!common) const Text('所选课表的学期没有交集，请调整参与人。'),
        ],
        const SizedBox(height: 8),
        for (var i = 0; i < 7; i++)
          _day(
            dayPlus(_monday, i),
            plans,
            DateUtils.isSameDay(dayPlus(_monday, i), today),
          ),
      ],
    );
  }

  Widget _day(DateTime date, List<FriendPlan> plans, bool today) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    final missing = widget.people
        .where((p) => !p.plan.covers(date))
        .map((p) => p.name)
        .join('、');
    final entries =
        [
          for (final p in widget.people)
            for (final e in p.plan.on(date)) (person: p, meeting: e),
        ]..sort(
          (a, b) => (a.meeting.time?.start ?? 1440 + a.meeting.first).compareTo(
            b.meeting.time?.start ?? 1440 + b.meeting.first,
          ),
        );
    final free = _free
        ? commonFree(plans, date, from: _from, until: _until, minimum: _minimum)
        : null;
    final unknown = entries
        .where((e) => e.meeting.time == null)
        .map((e) => e.person.name)
        .toSet()
        .join('、');
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      color: colors.surfaceContainerLowest,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 6,
          children: [
            Text(
              '${ScheduleData.weekdayNames[date.weekday - 1]}  ${date.month}/${date.day}${today ? ' · 今天' : ''}',
              style: theme.textTheme.titleSmall?.copyWith(
                color: today ? colors.primary : null,
              ),
            ),
            if (missing.isNotEmpty)
              Text('$missing 的课表未覆盖当天', style: theme.textTheme.bodySmall),
            if (free != null) ...[
              if (free.status == FreeStatus.unknownTime)
                Text('$unknown 有课程时间未知，无法确认空闲'),
              if (free.status == FreeStatus.known && free.windows.isEmpty)
                const Text('没有符合条件的空闲时段'),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final slot in free.windows)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.secondaryContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        child: Text(
                          _time(slot),
                          style: TextStyle(color: colors.onSecondaryContainer),
                        ),
                      ),
                    ),
                ],
              ),
            ] else ...[
              if (entries.isEmpty && missing.isEmpty) const Text('全天无课'),
              for (final e in entries) _meeting(e.person, e.meeting),
            ],
          ],
        ),
      ),
    );
  }

  Widget _meeting(Participant person, FriendMeeting e) {
    final theme = Theme.of(context);
    final details = [
      e.time == null ? '时间未知' : _time(e.time!),
      e.period,
      if (e.room.isNotEmpty) e.room,
      if (e.teacher.isNotEmpty) e.teacher,
    ];
    return Container(
      decoration: BoxDecoration(
        color: person.color.withValues(alpha: .10),
        borderRadius: BorderRadius.circular(12),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Row(
        children: [
          Icon(Icons.circle, size: 12, color: person.color),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${person.name} · ${e.title.isEmpty ? '有课' : e.title}',
                  style: theme.textTheme.titleSmall,
                ),
                Text(details.join(' · '), style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
