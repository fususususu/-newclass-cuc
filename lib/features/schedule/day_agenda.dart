part of 'schedule_screen.dart';

bool _weatherInHeader(HomeLayout layout) =>
    layout.visible.firstOrNull == HomeModule.weather;

/// 可见性只驱动天气/简报/猫等小部件启停，切 tab 不重建整页。
Widget _visibilityBuilder(
  ValueListenable<bool>? visibility,
  Widget Function(bool active) builder,
) {
  if (visibility == null) return builder(true);
  return ValueListenableBuilder<bool>(
    valueListenable: visibility,
    builder: (_, active, _) => builder(active),
  );
}

class _TodayHeader extends StatelessWidget {
  const _TodayHeader({
    required this.now,
    required this.agenda,
    required this.sync,
    required this.tools,
    this.visibility,
  });

  final DateTime now;
  final TodayAgenda? agenda;
  final Widget sync;
  final Widget tools;
  final ValueListenable<bool>? visibility;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final week = agenda?.week;
    final courses = agenda?.today ?? const <AgendaLesson>[];
    final counts = <LessonStatus, int>{};
    for (final lesson in courses) {
      counts.update(lesson.status, (count) => count + 1, ifAbsent: () => 1);
    }
    final remaining = courses.length - (counts[LessonStatus.ended] ?? 0);
    final greeting = switch (now.hour) {
      < 6 => '凌晨好！',
      < 12 => '上午好！',
      < 14 => '中午好！',
      < 18 => '下午好！',
      _ => '晚上好！',
    };
    final date = Text(
      "${DateFormat('M月d日').format(now)} 周${_days[now.weekday - 1]}${week != null ? ' · 第 $week 周' : ''}",
      style: theme.textTheme.titleSmall?.copyWith(
        color: colors.onSurfaceVariant,
      ),
    );
    final welcome = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          greeting,
          style: theme.textTheme.headlineMedium?.copyWith(
            color: colors.onSurface,
            fontSize: 30,
            height: 1.2,
            fontWeight: FontWeight.bold,
          ),
        ),
        if (courses.isNotEmpty) ...[
          const SizedBox(height: 5),
          Text(
            counts.containsKey(LessonStatus.unknown)
                ? '今天共 ${courses.length} 节课'
                : remaining == 0
                ? '今天的课都上完了'
                : '今天还有 $remaining 节课',
            semanticsLabel: [
              '今日共 ${courses.length} 节课',
              for (final (status, label) in [
                (LessonStatus.active, '进行中'),
                (LessonStatus.upcoming, '未开始'),
                (LessonStatus.ended, '已结束'),
                (LessonStatus.unknown, '时间待确认'),
              ])
                if (counts[status] case final int count) '$label $count 节',
            ].join('，'),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
              fontSize: 15,
              height: 1.4,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(left: 24, right: 12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final scale = MediaQuery.textScalerOf(context);
          final narrow = constraints.maxWidth < 196 + scale.scale(30) * 4;
          final cat = _visibilityBuilder(
            visibility,
            (active) => CatEntry(
              CatScene.forDay(now, agenda, vacation: isVacation(now)),
              active: active,
              now: now,
              size: 84,
            ),
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ValueListenableBuilder<HomeLayout>(
                valueListenable: homeLayout,
                builder: (context, layout, _) {
                  final weather = _weatherInHeader(layout);
                  final actions = [
                    if (narrow) tools,
                    if (weather)
                      _visibilityBuilder(
                        visibility,
                        (active) => CampusWeather(
                          key: const ValueKey('home-weather'),
                          now: now,
                          agenda: agenda,
                          active: active,
                          compact: true,
                        ),
                      ),
                    Stack(
                      alignment: Alignment.center,
                      children: [
                        DecoratedBox(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: colors.surfaceContainerLowest.withValues(
                              alpha: .85,
                            ),
                          ),
                          child: const SizedBox.square(dimension: 32),
                        ),
                        SizedBox.square(dimension: 48, child: sync),
                      ],
                    ),
                  ];
                  if (narrow ||
                      constraints.maxWidth <
                          scale.scale(14) * 13 + (weather ? 132 : 48)) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SizedBox(height: 8),
                        date,
                        Wrap(
                          alignment: WrapAlignment.end,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: actions,
                        ),
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(child: date),
                      ...actions,
                    ],
                  );
                },
              ),
              Row(
                children: [
                  Expanded(child: welcome),
                  if (!narrow) tools,
                  cat,
                  if (constraints.maxWidth >= 232 + scale.scale(30) * 4)
                    const SizedBox(width: 36),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _DayAgenda extends StatelessWidget {
  const _DayAgenda({
    super.key,
    required this.agenda,
    required this.onOpen,
    this.visibility,
    required this.now,
    this.empty,
  });
  final TodayAgenda? agenda;
  final void Function(Course, int) onOpen;
  final ValueListenable<bool>? visibility;
  final DateTime now;
  final Widget? empty;

  @override
  Widget build(BuildContext context) {
    final a = agenda;
    return ValueListenableBuilder<HomeLayout>(
      valueListenable: homeLayout,
      builder: (context, layout, _) {
        final hidden = layout.hidden;
        final items = layout.visible
            .skip(_weatherInHeader(layout) ? 1 : 0)
            .where(
              (m) =>
                  !(a == null &&
                      m == HomeModule.timer &&
                      !hidden.contains(HomeModule.agenda)),
            );
        final modules = items.toList();
        Widget moduleCard(HomeModule module) => Padding(
          key: ValueKey('home-${module.name}'),
          padding: const EdgeInsets.only(bottom: 12),
          child: switch (module) {
            HomeModule.timer => a == null ? empty! : _countdown(context, a),
            HomeModule.agenda => a == null ? empty! : _lessons(context, a),
            HomeModule.weather => _visibilityBuilder(
              visibility,
              (active) => CampusWeather(now: now, agenda: a, active: active),
            ),
            HomeModule.briefing => _visibilityBuilder(
              visibility,
              (active) => BriefingCard(now: now, active: active),
            ),
            HomeModule.tasks => TasksCard(now: now),
            HomeModule.calendar => CalendarCard(now: now),
          },
        );
        final choose = layout.visible.isEmpty
            ? FilledButton.tonalIcon(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const HomeLayoutPage(),
                  ),
                ),
                icon: const Icon(Icons.dashboard_customize_outlined),
                label: const Text('选择主页内容'),
              )
            : null;
        // 窄屏按模块懒构建：此前整页 SingleChildScrollView 把全部
        // 模块（天气/简报/任务/校历/课表）一次 build+layout+paint
        // 成数千像素高的一整层，滚动每帧合成整层、切页首帧也要
        // 全量布局。ListView.builder 只建视口+250px 预取内的模块，
        // 屏外模块零成本。宽屏双列保持原样。
        return LayoutBuilder(
          builder: (context, bounds) {
            final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
            final twoColumns =
                modules.length >= 2 &&
                bounds.maxWidth - 40 >= math.max(330.0, 265 * scale) * 2 + 16;
            if (twoColumns) {
              return SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 6, 20, 24),
                child: _HomeColumns(
                  children: [
                    for (final module in modules) moduleCard(module),
                    ?choose,
                  ],
                ),
              );
            }
            return ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 24),
              scrollCacheExtent: const ScrollCacheExtent.pixels(250),
              itemCount: modules.length + (choose == null ? 0 : 1),
              itemBuilder: (context, index) =>
                  index < modules.length ? moduleCard(modules[index]) : choose!,
            );
          },
        );
      },
    );
  }

  Widget _countdown(BuildContext context, TodayAgenda agenda) {
    final lesson = agenda.focus;
    if (lesson != null) {
      return _LessonCountdown(
        lesson: lesson,
        week: agenda.week!,
        onTap: () => onOpen(lesson.course, agenda.week!),
      );
    }
    return Text(
      agenda.beforeTerm
          ? '本学期尚未开始'
          : agenda.week == null
          ? '本学期已结束'
          : agenda.finished
          ? '今日课程已全部结束'
          : agenda.today.isEmpty
          ? '今天没有课程'
          : '部分课程时间待确认',
      style: Theme.of(context).textTheme.titleMedium,
    );
  }

  Widget _lessons(BuildContext context, TodayAgenda agenda) {
    final theme = Theme.of(context);
    final focus = agenda.focus;
    final next = agenda.nextClassDate;
    final finished = agenda.finished;
    final afterTerm = agenda.week == null && !agenda.beforeTerm;
    final today = agenda.today;
    final tomorrow = agenda.tomorrow;
    Widget timeline({required bool preview}) {
      final lessons = preview ? tomorrow : today;
      final week = (preview ? agenda.tomorrowWeek : agenda.week)!;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(3, 10, 5, 12),
            child: SectionLabel(
              text: preview
                  ? '明日课表'
                  : finished
                  ? '今日回顾'
                  : '今日日程',
              trailing: preview
                  ? StatusBadge(
                      label: switch (agenda.earlyTomorrow) {
                        true => '明天有早八',
                        false => '明天没有早八',
                        null => '早八时间待确认',
                      },
                      background: theme.colorScheme.secondaryContainer,
                      foreground: theme.colorScheme.onSecondaryContainer,
                    )
                  : Text(
                      '共 ${lessons.length} 节课',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 13,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
            ),
          ),
          Card(
            clipBehavior: Clip.hardEdge,
            color: theme.colorScheme.surfaceContainerLowest,
            child: Column(
              children: [
                for (final (i, lesson) in lessons.indexed) ...[
                  if (i > 0)
                    Divider(
                      height: 1,
                      thickness: 1,
                      indent: 19,
                      endIndent: 19,
                      color: theme.brightness == Brightness.dark
                          ? theme.colorScheme.outlineVariant
                          : const Color(0xFFE9EEF5),
                    ),
                  _AgendaEntry(
                    key: ValueKey((week, lesson.course)),
                    lesson: lesson,
                    week: week,
                    preview: preview,
                    next:
                        lesson == focus &&
                        lesson.status == LessonStatus.upcoming,
                    onTap: () => onOpen(lesson.course, week),
                  ),
                ],
              ],
            ),
          ),
        ],
      );
    }

    final todayChanges = [
      for (final lesson in today)
        if (changeMark(lesson.course) != null) lesson,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (todayChanges.isNotEmpty) ...[
          _TodayChangeCard(
            lessons: todayChanges,
            onOpen: (course) => onOpen(course, agenda.week!),
          ),
          const SizedBox(height: 4),
        ],
        // Unknown times must not push today's classes below tomorrow's preview.
        if (!finished && today.isNotEmpty) timeline(preview: false),
        if (focus == null && !afterTerm) ...[
          if (tomorrow.isNotEmpty) ...[
            timeline(preview: true),
          ] else ...[
            if (agenda.tomorrowWeek != null) const SectionLabel(text: '明天没有课程'),
            if (next != null)
              Text(
                '下次有课 · ${DateFormat('M月d日').format(next)} 周${_days[next.weekday - 1]}',
              )
            else
              const Text('本学期暂无后续课程'),
          ],
          const SizedBox(height: 16),
        ],
        if (finished) timeline(preview: false),
      ],
    );
  }
}

class _HomeColumns extends StatelessWidget {
  const _HomeColumns({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    Widget column(List<Widget> cards) =>
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: cards);
    return LayoutBuilder(
      builder: (context, bounds) {
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final minWidth = math.max(330.0, 265 * scale);
        if (children.length < 2 || bounds.maxWidth < minWidth * 2 + 16) {
          return column(children);
        }
        // Keep the user's module order, reading down each column.
        final split = (children.length + 1) ~/ 2;
        return Row(
          key: const ValueKey('home-columns'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: column(children.sublist(0, split))),
            const SizedBox(width: 16),
            Expanded(child: column(children.sublist(split))),
          ],
        );
      },
    );
  }
}

void _holdCourse(BuildContext context, Course course, int week) {
  unawaited(AppHaptics.tap());
  unawaited(_courseMenu(context, course, week));
}

class _LessonCountdown extends StatelessWidget {
  const _LessonCountdown({
    required this.lesson,
    required this.week,
    required this.onTap,
  });
  final int week;

  final AgendaLesson lesson;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final primary = theme.colorScheme.primary;
    final sky =
        primary == (dark ? const Color(0xFFAFC7FF) : const Color(0xFF3463DB));
    final gradient = sky
        ? dark
              ? const [Color(0xFF203F83), Color(0xFF456BB8)]
              : const [Color(0xFF3365D9), Color(0xFF7299F5)]
        : [
            Color.lerp(primary, Colors.black, dark ? .65 : .1)!,
            dark
                ? Color.lerp(primary, Colors.black, .5)!
                : Color.lerp(primary, Colors.white, .24)!,
          ];
    final course = lesson.course;
    final active = lesson.status == LessonStatus.active;
    final minutes = lesson.minutesLeft!;
    final remaining = [
      if (minutes >= 60) '${minutes ~/ 60} 小时',
      if (minutes % 60 != 0) '${minutes % 60} 分钟',
    ].join(' ');
    final scaler = MediaQuery.textScalerOf(context);
    final time = course.timeRange
        .split('-')
        .map((part) => part.trim())
        .join(' – ');
    final radius = BorderRadius.circular(25);
    Widget detail(IconData icon, String label, {bool room = false}) => Row(
      children: [
        Icon(icon, size: 18, color: const Color(0xFFEBF4FF)),
        const SizedBox(width: 9),
        Flexible(
          child: Text(
            label,
            style: TextStyle(
              fontSize: room ? 15 : 16,
              height: room ? 1.4 : 1.375,
              fontWeight: FontWeight.w500,
              color: Colors.white,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
        if (room)
          const Icon(
            Icons.chevron_right_rounded,
            size: 16,
            color: Colors.white,
          ),
      ],
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        // 纯色无阴影：大面积渐变+模糊阴影滚动时每帧栅格化。
        color: gradient.first,
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: LayoutBuilder(
          builder: (context, bounds) {
            final wideText = bounds.maxWidth < scaler.scale(16) * 17;
            return Stack(
              children: [
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: SizedBox(
                    width: bounds.maxWidth * .5,
                    height: 144,
                    child: ClocktowerArt(
                      alpha: wideText
                          ? .16
                          : dark
                          ? .62
                          : 1,
                    ),
                  ),
                ),
                if (wideText)
                  const Positioned.fill(
                    child: ColoredBox(color: Color(0x52000000)),
                  ),
                Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    onTap: onTap,
                    enableFeedback: false,
                    onLongPress: () => _holdCourse(context, course, week),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 17, 20, 22),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                decoration: const ShapeDecoration(
                                  color: Color(0x422047A9),
                                  shape: StadiumBorder(),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.circle,
                                      size: 6,
                                      color: Color(0xFFFFDA88),
                                    ),
                                    const SizedBox(width: 6),
                                    Flexible(
                                      child: Text(
                                        active ? '进行中' : '下一节',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 12,
                                          height: 4 / 3,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: ShapeDecoration(
                                  color: sky
                                      ? const Color(0x8018357B)
                                      : const Color(0x66000000),
                                  shape: const StadiumBorder(),
                                ),
                                child: Text(
                                  '$remaining后${active ? '下课' : '上课'}',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 14,
                                    height: 9 / 7,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          Padding(
                            padding: EdgeInsets.only(
                              top: 11,
                              right: wideText ? 0 : bounds.maxWidth * .32,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                RichText(
                                  textScaler: scaler,
                                  text: TextSpan(
                                    text: course.name,
                                    style: theme.textTheme.headlineSmall
                                        ?.copyWith(
                                          color: Colors.white,
                                          fontSize: 24,
                                          height: 4 / 3,
                                          fontWeight: FontWeight.bold,
                                        ),
                                  ),
                                ),
                                const SizedBox(height: 14),
                                detail(Icons.schedule_rounded, time),
                                const SizedBox(height: 8),
                                detail(
                                  course.room.isEmpty
                                      ? Icons.class_outlined
                                      : Icons.location_on_outlined,
                                  course.room.isEmpty
                                      ? course.periodLabel
                                      : course.room,
                                  room: true,
                                ),
                              ],
                            ),
                          ),
                          if (lesson.progress case final double progress) ...[
                            const SizedBox(height: 12),
                            LinearProgressIndicator(
                              value: progress,
                              color: Colors.white,
                              backgroundColor: const Color(0x55203F83),
                              semanticsLabel: '课程进度',
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _AgendaEntry extends StatefulWidget {
  const _AgendaEntry({
    super.key,
    required this.week,
    required this.lesson,
    required this.preview,
    required this.next,
    required this.onTap,
  });
  final AgendaLesson lesson;
  final int week;
  final bool preview;
  final bool next;
  final VoidCallback onTap;

  @override
  State<_AgendaEntry> createState() => _AgendaEntryState();
}

class _AgendaEntryState extends State<_AgendaEntry> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final lesson = widget.lesson;
    final course = lesson.course;
    // 展开即时落定，不做尺寸/旋转动画（滑动重影来源之一）。
    const duration = Duration.zero;
    final times = course.timeRange.split('-');
    final hasTime = lesson.time != null;
    final ended = lesson.status == LessonStatus.ended;
    final status = widget.next
        ? '下一节'
        : switch (lesson.status) {
            LessonStatus.active => '进行中',
            LessonStatus.ended => '已结束',
            _ => null,
          };
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: c.onSurfaceVariant,
      fontSize: 13,
      height: 1.4,
    );
    final title = theme.textTheme.titleMedium?.copyWith(
      color: ended ? c.onSurfaceVariant : c.onSurface,
      fontSize: 16,
      fontWeight: FontWeight.bold,
      height: 1.35,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final details = [
      if (hasTime && course.periodLabel.isNotEmpty)
        (Icons.schedule_rounded, course.periodLabel),
      if (course.teacher.isNotEmpty)
        (Icons.person_outline_rounded, course.teacher),
      if (course.note.trim().isNotEmpty)
        (Icons.notes_rounded, course.note.trim()),
    ];
    final arrow = AnimatedRotation(
      turns: _expanded ? .25 : 0,
      duration: duration,
      child: Icon(
        Icons.chevron_right_rounded,
        size: 20,
        color: c.onSurfaceVariant,
      ),
    );
    final badge = status == null
        ? arrow
        : Container(
            decoration: ShapeDecoration(
              color: ended
                  ? c.surfaceContainerHigh
                  : dark
                  ? c.primaryContainer
                  : const Color(0xFFEAF1FF),
              shape: const StadiumBorder(),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            child: Text(
              status,
              style: TextStyle(
                fontSize: 12,
                height: 4 / 3,
                fontWeight: FontWeight.w500,
                color: ended
                    ? c.onSurfaceVariant
                    : dark
                    ? c.onPrimaryContainer
                    : const Color(0xFF3463DB),
              ),
            ),
          );
    final trailing = details.isEmpty
        ? badge
        : Semantics(
            expanded: _expanded,
            child: IconButton(
              tooltip: _expanded ? '收起课程信息' : '展开课程信息',
              onPressed: () {
                unawaited(AppHaptics.tap());
                setState(() => _expanded = !_expanded);
              },
              padding: EdgeInsets.zero,
              icon: badge,
            ),
          );
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.preview ? '明日 · ${course.name}' : course.name,
          style: title,
        ),
        if (course.room.isNotEmpty) ...[
          const SizedBox(height: 3),
          Text(course.room, style: muted),
        ],
        if (!hasTime) Text('时间待确认', style: muted),
        if (changeMark(course) case final mark?) ...[
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 19,
                height: 19,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: changeMarkColors(mark.kind, dark: dark).accent,
                  shape: BoxShape.circle,
                ),
                child: Text(
                  mark.badge,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    height: 1,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  mark.label,
                  style: muted?.copyWith(
                    color: changeMarkColors(mark.kind, dark: dark).ink,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
    final accent = Container(
      width: 4,
      height: 38,
      decoration: BoxDecoration(
        color: scheduleCourseAccent(course, dark: dark),
        borderRadius: BorderRadius.circular(2),
      ),
    );
    final content = !_expanded
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(top: 9),
            child: Wrap(
              spacing: 12,
              runSpacing: 6,
              children: [
                for (final (icon, label) in details)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon, color: c.onSurfaceVariant, size: 16),
                      const SizedBox(width: 4),
                      Flexible(child: Text(label, style: muted)),
                    ],
                  ),
              ],
            ),
          );
    return InkWell(
      enableFeedback: false,
      onTap: widget.onTap,
      onLongPress: () => _holdCourse(context, course, widget.week),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(19, 14, 12, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LayoutBuilder(
              builder: (context, bounds) {
                final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
                final compact = bounds.maxWidth < 240 * scale;
                final clock = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      hasTime ? times.first.trim() : course.periodLabel,
                      style: title,
                    ),
                    if (hasTime) ...[
                      const SizedBox(height: 3),
                      Text(times.last.trim(), style: muted),
                    ],
                  ],
                );
                if (compact) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(child: clock),
                          Flexible(
                            child: Align(
                              alignment: Alignment.centerRight,
                              child: trailing,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          accent,
                          const SizedBox(width: 12),
                          Expanded(child: heading),
                        ],
                      ),
                    ],
                  );
                }
                return Row(
                  children: [
                    SizedBox(width: 63 * scale, child: clock),
                    accent,
                    const SizedBox(width: 16),
                    Expanded(child: heading),
                    const SizedBox(width: 6),
                    trailing,
                  ],
                );
              },
            ),
            if (details.isNotEmpty)
              duration == Duration.zero
                  ? content
                  : AnimatedSize(
                      alignment: Alignment.topLeft,
                      duration: duration,
                      curve: Curves.easeOutCubic,
                      child: content,
                    ),
          ],
        ),
      ),
    );
  }
}

/// 今日调停补课显著提醒卡：当天有变动时置于今日日程上方，
/// 逐条列课程、原→新标签与完整说明（原/现时间地点、提前/推迟）。
class _TodayChangeCard extends StatelessWidget {
  const _TodayChangeCard({required this.lessons, required this.onOpen});
  final List<AgendaLesson> lessons;
  final ValueChanged<Course> onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    return Card(
      clipBehavior: Clip.hardEdge,
      color: dark ? const Color(0xFF3A2A14) : const Color(0xFFFFF3D6),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFF08C00), width: 1.4),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.campaign_rounded,
                  color: Color(0xFFF08C00),
                  size: 20,
                ),
                const SizedBox(width: 8),
                Text(
                  '今日课表变动 · ${lessons.length} 处',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
            ),
            for (final lesson in lessons)
              Builder(
                builder: (context) {
                  final course = lesson.course;
                  final mark = changeMark(course)!;
                  final tone = changeMarkColors(mark.kind, dark: dark);
                  return InkWell(
                    onTap: () => onOpen(course),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 21,
                            height: 21,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: tone.accent,
                              shape: BoxShape.circle,
                            ),
                            child: Text(
                              mark.badge,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                height: 1,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${course.name} · ${mark.label}',
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: tone.ink,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                if (course.note.trim().isNotEmpty)
                                  Text(
                                    course.note.trim(),
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant,
                                      height: 1.4,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 18,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}
