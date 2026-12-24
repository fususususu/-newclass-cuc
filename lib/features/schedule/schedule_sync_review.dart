import 'package:material_ui/material_ui.dart';

import '../../core/models/course.dart';
import '../../core/schedule/schedule_changes.dart';
import '../../core/storage/settings_store.dart';

String _lesson(Course c) => [
  c.name,
  if (c.weeks.isNotEmpty) '第${c.weeks.join('、')}周',
  '周${'一二三四五六日'[c.day - 1]}${c.periodLabel}',
  c.room,
  c.flag,
].where((s) => s.isNotEmpty).join(' ');

Future<bool> reviewSchedule(
  BuildContext context,
  ScheduleReviewRequired review,
) async {
  final old = review.previous;
  final fresh = review.incoming;
  final changes = scheduleChanges(old, fresh);
  final details = changes.isEmpty
      ? [
          for (final c in old.courses) '原课表　${_lesson(c)}',
          for (final c in fresh.courses) '新课表　${_lesson(c)}',
        ]
      : [
          for (final change in changes)
            if (change.after == null)
              '移除　${_lesson(change.before!)}'
            else if (change.before == null)
              '新增　${_lesson(change.after!)}'
            else
              '变更　${_lesson(change.before!)}\n改为　${_lesson(change.after!)}',
        ];
  return await showDialog<bool>(
        animationStyle: AnimationStyle.noAnimation,
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(fresh.courses.isEmpty ? '教务返回空课表' : '教务课表大幅减少'),
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('原课表　${old.semester}　${old.courses.length} 条'),
              Text('新课表　${fresh.semester}　${fresh.courses.length} 条'),
              const SizedBox(height: 12),
              const Text('教务数据可能不完整。确认覆盖后将使用新课表，取消可保留原课表。'),
              const Divider(height: 24),
              for (final detail in details)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(detail),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('保留原课表'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('确认覆盖'),
            ),
          ],
        ),
      ) ??
      false;
}
