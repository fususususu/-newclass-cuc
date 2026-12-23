part of 'schedule_screen.dart';

class _WeekPicker extends StatelessWidget {
  const _WeekPicker({
    required this.week,
    required this.currentWeek,
    required this.count,
  });
  final int week;
  final int Function() currentWeek;
  final int count;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final current = currentWeek();
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PageHeader(
              title: '选择周次',
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, currentWeek()),
                  child: const Text('回到本周'),
                ),
              ],
            ),
            const SizedBox(height: 18),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (var i = 1; i <= count; i++)
                  Semantics(
                    selected: i == week,
                    label: '第 $i 周',
                    child: Material(
                      color: i == week ? c.primary : c.surfaceContainer,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                        side: i == current
                            ? BorderSide(color: c.primary)
                            : BorderSide.none,
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => Navigator.pop(context, i),
                        child: SizedBox.square(
                          dimension: 48,
                          child: Center(
                            child: Text(
                              '$i',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                color: i == week ? c.onPrimary : c.onSurface,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> showCourseDetails(BuildContext context, Course course, int week) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      sheetAnimationStyle: _sheetMotion(context),
      builder: (_) => _CourseDetails(course: course, week: week),
    );

AnimationStyle _sheetMotion(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context)
    ? AnimationStyle.noAnimation
    : const AnimationStyle(
        duration: Duration(milliseconds: 180),
        reverseDuration: Duration(milliseconds: 140),
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );

Future<void> _courseMenu(BuildContext context, Course course, int week) async {
  final details = await showModalBottomSheet<bool>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    sheetAnimationStyle: _sheetMotion(context),
    builder: (context) {
      final current = context.watch<SettingsStore>().schedule?.courses;
      return SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PageHeader(title: course.name, actions: const [CloseButton()]),
              Text(
                '第 $week 周 · 周${_days[course.day - 1]} ${course.periodLabel}',
              ),
              if (current?.contains(course) == true) ...[
                ListTile(
                  leading: const Icon(Icons.info_outline_rounded),
                  title: const Text('课程详情'),
                  onTap: () => Navigator.pop(context, true),
                ),
                ListTile(
                  leading: const Icon(Icons.add_task_rounded),
                  title: const Text('添加作业'),
                  onTap: () => openCourseTask(context, course),
                ),
              ],
              CourseActions(course: course, week: week),
            ],
          ),
        ),
      );
    },
  );
  if (details == true && context.mounted) {
    await showCourseDetails(context, course, week);
  }
}

class _CourseDetails extends StatelessWidget {
  const _CourseDetails({required this.course, required this.week});
  final Course course;
  final int week;
  String get _weeks {
    final w = [...course.weeks]..sort();
    if (w.isEmpty) return '每周';
    if (w.length > 1 && w.last - w.first + 1 == w.length) {
      return '第 ${w.first}–${w.last} 周';
    }
    return '第 ${w.join('、')} 周';
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final tone = _courseColors(context, course);
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(22, 0, 22, 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      StatusBadge(
                        label:
                            '周${_days[course.day - 1]}  ${course.periodLabel}',
                        background: tone.paper,
                        foreground: tone.ink,
                      ),
                      if (changeMark(course) case final mark?)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: ShapeDecoration(
                            color: changeMarkColors(
                              mark.kind,
                              dark:
                                  Theme.of(context).brightness ==
                                  Brightness.dark,
                            ).accent,
                            shape: const StadiumBorder(),
                          ),
                          child: Text(
                            mark.title,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const CloseButton(),
              ],
            ),
            const SizedBox(height: 10),
            Text(course.name, style: Theme.of(context).textTheme.headlineSmall),
            if (changeMark(course) case final mark?) ...[
              const SizedBox(height: 14),
              Builder(
                builder: (context) {
                  final dark = Theme.of(context).brightness == Brightness.dark;
                  final tone = changeMarkColors(mark.kind, dark: dark);
                  return Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: tone.paper,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: tone.accent, width: 1.5),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 23,
                              height: 23,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: tone.accent,
                                shape: BoxShape.circle,
                              ),
                              child: Text(
                                mark.badge,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                  height: 1,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Text(
                                mark.label,
                                style: TextStyle(
                                  color: tone.ink,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w900,
                                  height: 1.35,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (course.note.trim().isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text(
                            course.note.trim(),
                            style: TextStyle(color: tone.ink, height: 1.5),
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ],
            const SizedBox(height: 24),
            const Divider(),
            for (final (label, value) in [
              (
                '时间',
                [
                  course.timeLabel,
                  course.timeRange,
                ].where((e) => e.isNotEmpty).join(' · '),
              ),
              ('教室', course.room),
              ('教师', course.teacher),
              ('周次', _weeks),
              if (course.movedFromWeek case final int source)
                ('原周次', '第 $source 周'),
              if (changeMark(course) == null) ('备注', course.note),
            ])
              if (value.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 76,
                        child: Text(
                          label,
                          style: TextStyle(color: c.onSurfaceVariant),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          value,
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                      ),
                      // 教室跳转校园地图定位。
                      if (label == '教室' &&
                          campusPlaces.isNotEmpty &&
                          value.trim().isNotEmpty &&
                          value.trim() != '停课')
                        IconButton(
                          tooltip: '在校园地图中查看',
                          icon: const Icon(Icons.map_outlined),
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => CampusMapPage(room: value),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
            const SizedBox(height: 22),
            if (context.watch<SettingsStore>().schedule?.courses.contains(
                  course,
                ) ==
                true) ...[
              FilledButton.icon(
                onPressed: () => openCourseTask(context, course),
                icon: const Icon(Icons.add_task_rounded),
                label: const Text('添加作业'),
              ),
              const SizedBox(height: 12),
            ],
            CourseActions(course: course, week: week),
          ],
        ),
      ),
    );
  }
}
