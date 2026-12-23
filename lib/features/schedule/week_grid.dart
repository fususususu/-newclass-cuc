part of 'schedule_screen.dart';

class _WeekGrid extends StatefulWidget {
  const _WeekGrid({
    required this.start,
    required this.week,
    required this.selectedDate,
    required this.slots,
    required this.courses,
    required this.onOpen,
    required this.now,
  });
  final int week;
  final DateTime? selectedDate;
  final DateTime start;
  final List<ScheduleSlot> slots;
  final List<Course> courses;
  final ValueChanged<Course> onOpen;
  final DateTime now;

  @override
  State<_WeekGrid> createState() => _WeekGridState();
}

class _WeekGridState extends State<_WeekGrid> {
  final _daysScroll = ScrollController(keepScrollOffset: false);
  final _header = ScrollController(keepScrollOffset: false);
  (DateTime, double, int, int)? _positioned;
  final _grid = GlobalKey();
  final _periods = ScrollController(keepScrollOffset: false);
  Timer? _autoScroll;
  Offset? _holdOrigin;

  void _endDrag() {
    _holdOrigin = null;
    _autoScroll?.cancel();
    _hover.value = null;
  }

  void _track(Offset pointer, (int, int)? Function(Offset) cell) {
    // The drag target also receives a move at the initial hold position.
    // Wait for intentional movement before highlighting or scrolling edges.
    if (_holdOrigin case final origin?) {
      if ((pointer - origin).distance <= 12) return;
      _holdOrigin = null;
    }
    _autoScroll?.cancel();
    void highlight() {
      // 只刷新高亮覆盖层，不重建整个网格（拖拽时每帧触发）。
      final next = cell(pointer);
      if (_hover.value != next) _hover.value = next;
    }

    highlight();
    final box = _grid.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final at = box.globalToLocal(pointer);
    double speed(ScrollController controller, double coordinate) {
      final local = coordinate - controller.offset;
      if (local < 30) return -7;
      if (local > controller.position.viewportDimension - 30) return 7;
      return 0;
    }

    final dx = speed(_daysScroll, at.dx), dy = speed(_periods, at.dy);
    if (dx == 0 && dy == 0) return;
    _autoScroll = Timer.periodic(const Duration(milliseconds: 24), (timer) {
      var moved = false;
      for (final (controller, delta) in [(_daysScroll, dx), (_periods, dy)]) {
        if (!controller.hasClients || delta == 0) continue;
        final next = (controller.offset + delta).clamp(
          0.0,
          controller.position.maxScrollExtent,
        );
        if (next == controller.offset) continue;
        controller.jumpTo(next);
        moved = true;
      }
      if (!moved) timer.cancel();
      highlight();
    });
  }

  final _hover = ValueNotifier<(int, int)?>(null);

  Future<void> _drop(Course course, int day, int row) async {
    final store = context.read<SettingsStore>();
    if (!widget.courses.contains(course)) return;
    if (course.makeupFrom != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('补课请在课表设置的“调休与补课”中修改')));
      return;
    }
    if (store.edits.dayAdjusted(
      store.editingSemesterStart,
      store.maxWeek,
      widget.week,
      day,
    )) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('目标日期已有调休安排，请先撤销调休或选择其他日期')));
      return;
    }
    final series = store.edits.series(store.originalSchedule)[course.editId];
    if (series == null) return;
    final rawSlots = store.originalSchedule?.slots;
    final slots = rawSlots == null || rawSlots.isEmpty
        ? ScheduleSlot.fallback
        : rawSlots;
    var target = dragScheduleCourse(
      course,
      week: widget.week,
      day: day,
      row: row,
      slots: slots,
    );
    if (target == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('目标时段不足，无法容纳这门课')));
      return;
    }
    if (target.startSection == course.startSection) {
      if (day == course.day) return;
      if (target.timeRange ==
          ScheduleSlot.rangeFor(widget.slots, target.sections)) {
        target = target.copyWith(
          timeRange: ScheduleSlot.rangeFor(slots, target.sections),
        );
      }
    }
    final next = store.edits.move(
      series,
      course.movedFromWeek ?? widget.week,
      target,
    );
    final date = widget.start.add(Duration(days: day - 1));
    final time = store.schedulePreferences
        .effectiveCourse(target, store.originalSchedule)
        .timeRange;
    final saved = await saveScheduleEdits(
      context,
      next,
      move:
          '''${course.name}
调至 ${DateFormat('M月d日').format(date)} 周${_days[day - 1]} ${target.periodLabel} $time
仅修改本次课程，其他周次不变。''',
    );
    if (saved && mounted) {
      final expected = store.edits;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('已调课'),
          action: SnackBarAction(
            label: '撤销',
            onPressed: () async {
              if (expected != store.edits) return;
              try {
                await store.undoScheduleEdit();
              } catch (_) {
                if (mounted) {
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(const SnackBar(content: Text('撤销失败，请重新打开课表')));
                }
              }
            },
          ),
        ),
      );
    }
  }

  @override
  void initState() {
    super.initState();
    _daysScroll.addListener(_follow);
  }

  void _follow() {
    if (_header.hasClients && _header.offset != _daysScroll.offset) {
      _header.jumpTo(_daysScroll.offset);
    }
  }

  @override
  void dispose() {
    _autoScroll?.cancel();
    _hover.dispose();
    _periods.dispose();
    _daysScroll.dispose();
    _header.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final slots = widget.slots;
    final preferences = context.select<SettingsStore, SchedulePreferences>(
      (store) => store.schedulePreferences,
    );
    final selected = widget.selectedDate;
    final count = preferences.weekends || (selected?.weekday ?? 0) > 5 ? 7 : 5;
    final today =
        DateUtils.isSameDay(SemesterCalendar.mondayOf(widget.now), widget.start)
        ? widget.now.weekday - 1
        : -1;
    final byDay = [
      for (var day = 1; day <= count; day++)
        layoutScheduleDay(
          day,
          widget.courses.where((course) => course.day == day).toList(),
          slots,
        ),
    ];
    List<String> details(Course course) => [
      if (preferences.room && course.room.isNotEmpty) course.room,
      if (preferences.teacher && course.teacher.isNotEmpty) course.teacher,
      if (preferences.note && course.note.isNotEmpty) course.note,
    ];
    final scale = math.max(
      1.0,
      MediaQuery.textScalerOf(context).scale(12) / 12,
    );
    final axis = 40.0 * scale.clamp(1.0, 1.7);
    final dark = colors.brightness == Brightness.dark;
    final highlight = colors.primary.withValues(alpha: dark ? .13 : .075);
    final line = dark
        ? colors.outlineVariant.withValues(alpha: .55)
        : const Color(0xFFE8EEF6);
    return Container(
      margin: const EdgeInsets.fromLTRB(11, 4, 11, 10),
      padding: const EdgeInsets.only(top: 5, right: 3, bottom: 7),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        color: colors.surfaceContainerLowest,
        // 大面积 blur 阴影改描边：整表容器阴影在滚动合成时
        // 每帧付模糊成本。
        border: Border.all(color: line),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxHeight < 150 * scale;
          final headerHeight = math.min(
            (compact ? 32.0 : 58.0) * scale,
            constraints.maxHeight * .5,
          );
          final viewport = constraints.maxWidth - axis;
          final rows = ScheduleRows(
            slots,
            viewport: constraints.maxHeight - headerHeight,
            scale: scale,
            courses: byDay.expand((day) => day),
            detailCount: (course) => details(course).length,
          );
          // A phone opens Monday–Friday. Leave space for enlarged text and
          // simultaneous classes, and use the full week on wide screens.
          final visibleDays = viewport >= 7 * 88 * scale
              ? count
              : (viewport / (50 * scale)).floor().clamp(1, 5);
          final dayWidth = viewport / visibleDays;
          final widths = [
            for (final items in byDay)
              items.fold(
                dayWidth,
                (w, item) => item.columns == 1
                    ? w
                    : math.max(w, item.columns * 64.0 * scale),
              ),
          ];
          final starts = <double>[0];
          for (final width in widths) {
            starts.add(starts.last + width);
          }
          final focus = selected != null
              ? selected.weekday - 1
              : today < count
              ? today
              : -1;
          final key = (widget.start, viewport, focus, Object.hashAll(widths));
          if (_positioned != key) {
            _positioned = key;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted || !_daysScroll.hasClients || _positioned != key) {
                return;
              }
              // Start on a day boundary and keep today visible even if earlier
              // days expanded to accommodate simultaneous courses.
              var leading = 0;
              while (leading < focus &&
                  starts[focus + 1] - starts[leading] > viewport + .01) {
                leading++;
              }
              final target = starts[leading];
              _daysScroll.jumpTo(
                target.clamp(0.0, _daysScroll.position.maxScrollExtent),
              );
              _follow();
            });
          }
          Widget header(int i) {
            final active = i == focus || i == today;
            final day = widget.start.add(Duration(days: i));
            return Container(
              width: widths[i],
              height: headerHeight,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: i == focus ? highlight : null,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(17),
                ),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: compact
                    ? Text(
                        '周${_days[i]} ${day.day}',
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 12,
                          color: active
                              ? colors.primary
                              : colors.onSurfaceVariant,
                          fontWeight: active ? FontWeight.bold : null,
                        ),
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            '周${_days[i]}',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: active
                                  ? colors.primary
                                  : colors.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Container(
                            alignment: Alignment.center,
                            width: 28 * scale,
                            height: 28 * scale,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: i == today ? colors.primary : null,
                              border: active && i != today
                                  ? Border.all(color: colors.primary)
                                  : null,
                            ),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                '${day.day}',
                                style: TextStyle(
                                  color: i == today
                                      ? colors.onPrimary
                                      : colors.onSurface,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
            );
          }

          Widget timeCell(int i, ScheduleSlot slot) => Container(
            height: rows.bottoms[i] - rows.tops[i],
            width: axis,
            padding: const EdgeInsets.symmetric(horizontal: 3),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: line, width: .8)),
            ),
            alignment: Alignment.center,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    slot.sections.isEmpty
                        ? slot.label
                        : slot.sections.join('·'),
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  if (slot.timeRange.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    for (final time in slot.timeRange.split('-'))
                      Text(
                        time.trim(),
                        style: TextStyle(
                          fontSize: 10,
                          height: 1.25,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                  ],
                ],
              ),
            ),
          );
          (int, int)? cell(Offset global) {
            final box = _grid.currentContext?.findRenderObject() as RenderBox?;
            if (box == null) return null;
            final local = box.globalToLocal(global);
            final day = starts.indexWhere((x) => x > local.dx);
            final index = rows.rowAt(local.dy);
            return day > 0 && index != null ? (day, index) : null;
          }

          final cells = Stack(
            children: [
              for (var i = 0; i < count; i++)
                Positioned(
                  left: starts[i],
                  top: 0,
                  bottom: 0,
                  width: widths[i],
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onLongPressStart: (details) {
                      final index = rows.rowAt(details.localPosition.dy);
                      if (index == null) return;
                      final start =
                          context.read<SettingsStore>().semesterStart ??
                          widget.start;
                      openScheduleEditor(
                        context,
                        week: SemesterCalendar.weekForDate(widget.start, start),
                        day: i + 1,
                        slot: slots[index],
                      );
                    },
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: i == focus ? highlight : null,
                        border: i == 0
                            ? null
                            : Border(left: BorderSide(color: line, width: .7)),
                      ),
                    ),
                  ),
                ),
              for (var i = 0; i < slots.length; i++)
                Positioned(
                  top: rows.tops[i],
                  left: 0,
                  right: 0,
                  child: IgnorePointer(
                    child: SizedBox(height: .8, child: ColoredBox(color: line)),
                  ),
                ),
              for (var i = 0; i < count; i++)
                for (final item in byDay[i])
                  Positioned(
                    left:
                        starts[i] +
                        scheduleCourseLeft(
                          day: 1,
                          dayWidth: widths[i],
                          column: item.column,
                          columns: item.columns,
                        ),
                    top: rows.tops[item.start] + 3,
                    width: widths[i] / item.columns - 4,
                    height: rows.bottoms[item.end] - rows.tops[item.start] - 6,
                    child: _CourseBlock(
                      course: item.course,
                      details: details(item.course),
                      onHold: (origin) => _holdOrigin = origin,
                      onTap: () => widget.onOpen(item.course),
                    ),
                  ),
              ValueListenableBuilder<(int, int)?>(
                valueListenable: _hover,
                builder: (context, hover, _) {
                  if (hover case (final day, final index)
                      when day <= count && index < slots.length) {
                    return Positioned(
                      left: starts[day - 1],
                      top: rows.tops[index],
                      width: widths[day - 1],
                      height: rows.bottoms[index] - rows.tops[index],
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: colors.primary.withValues(alpha: .14),
                            border: Border.all(color: colors.primary, width: 2),
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                    );
                  }
                  return const SizedBox.shrink();
                },
              ),
            ],
          );

          final days = Scrollbar(
            controller: _daysScroll,
            child: SingleChildScrollView(
              key: const ValueKey('week-days'),
              controller: _daysScroll,
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: starts.last,
                height: rows.height,
                key: _grid,
                child: DragTarget<Course>(
                  onWillAcceptWithDetails: (d) =>
                      widget.courses.contains(d.data),
                  onMove: (d) => _track(d.offset, cell),
                  onLeave: (_) => _endDrag(),
                  onAcceptWithDetails: (d) {
                    final held = _holdOrigin != null;
                    _endDrag();
                    if (held) {
                      _courseMenu(context, d.data, widget.week);
                      return;
                    }
                    if (cell(d.offset) case (final day, final index)) {
                      _drop(d.data, day, index);
                    }
                  },
                  // 整表栅格缓存：横向滑动只平移图层，不逐帧重绘
                  // 全部课程块/网格线（此前无边界，滑动掉帧）。
                  builder: (context, candidates, rejected) =>
                      RepaintBoundary(child: cells),
                ),
              ),
            ),
          );

          return Column(
            children: [
              SizedBox(
                height: headerHeight,
                child: Row(
                  children: [
                    SizedBox(
                      width: axis,
                      child: Center(
                        child: Text(
                          '${widget.start.month}月',
                          style: TextStyle(
                            fontSize: 11,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: SingleChildScrollView(
                        key: const ValueKey('week-dates'),
                        controller: _header,
                        scrollDirection: Axis.horizontal,
                        physics: const NeverScrollableScrollPhysics(),
                        child: RepaintBoundary(
                          child: Row(
                            children: [
                              for (var i = 0; i < count; i++) header(i),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  controller: _periods,
                  physics: const AlwaysScrollableScrollPhysics(),
                  child: Stack(
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: axis,
                            child: RepaintBoundary(
                              child: Column(
                                children: [
                                  for (final (i, slot) in slots.indexed) ...[
                                    if (rows.breaks.containsKey(i))
                                      SizedBox(height: rows.breakHeight),
                                    timeCell(i, slot),
                                  ],
                                ],
                              ),
                            ),
                          ),
                          Expanded(child: days),
                        ],
                      ),
                      for (final entry in rows.breaks.entries)
                        Positioned(
                          top: rows.tops[entry.key] - rows.breakHeight,
                          left: 5,
                          right: 2,
                          height: rows.breakHeight,
                          child: IgnorePointer(
                            child: Container(
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: dark
                                    ? colors.surfaceContainer
                                    : const Color(0xFFF6F8FC),
                                borderRadius: BorderRadius.circular(7),
                              ),
                              child: Text(
                                entry.value,
                                style: TextStyle(
                                  fontSize: 11,
                                  letterSpacing: 4,
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _CourseBlock extends StatelessWidget {
  const _CourseBlock({
    required this.course,
    required this.onTap,
    required this.onHold,
    required this.details,
  });
  final ValueChanged<Offset> onHold;
  final List<String> details;
  final Course course;
  final VoidCallback onTap;

  static final _fourHan = RegExp(r'^[\u3400-\u9fff]{4}$');
  static final _roomNumber = RegExp(r'([a-zA-Z]*\d+[a-zA-Z0-9-]*)室?$');

  // Only shorten the displayed location. Keep the original for accessibility,
  // course details, editing and exports.
  String _shortRoom(double available, double Function(String) measure) {
    final room = course.room;
    if (measure(room) <= available) return room;
    final compact = room.replaceAll(RegExp(r'\s+'), '');
    final match = _roomNumber.firstMatch(compact);
    if (match == null) return room;
    final number = match[1]!;
    final building = compact.substring(0, match.start);
    if (building == '教学楼' || building == '教室') return number;
    final short = '${building.replaceFirst(RegExp(r'楼$'), '')}$number';
    return measure(short) <= available * 1.15 ? short : number;
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final mark = changeMark(course);
    final markTone = mark == null
        ? null
        : changeMarkColors(mark.kind, dark: dark);
    final tone = markTone == null
        ? _courseColors(context, course)
        : (paper: markTone.paper, ink: markTone.ink);
    final prefs = context.select<SettingsStore, SchedulePreferences>(
      (store) => store.schedulePreferences,
    );
    final block = Material(
      color: tone.paper.withValues(alpha: prefs.opacity),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: markTone == null
            ? BorderSide.none
            : BorderSide(color: markTone.accent, width: 1.6),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: LayoutBuilder(
          builder: (context, bounds) {
            final scaler = MediaQuery.textScalerOf(context);
            final name = course.name;
            final inset = bounds.maxWidth < 58 || name.length > 6 ? 4.0 : 7.0;
            final available = bounds.maxWidth - inset * 2;
            final titleHeight =
                bounds.maxHeight -
                21 -
                (mark == null ? 0 : scaler.scale(11) * 1.25 * 2 + 2) -
                details.length * scaler.scale(11.5) * 1.25;
            // Use the space above the location for as many full lines as fit.
            final fontSize = name.length > 6 && available < scaler.scale(13) * 5
                ? 12.0
                : 13.2;
            final lines = math.max(
              1,
              (titleHeight / (scaler.scale(fontSize) * 1.25)).floor(),
            );
            final titleStyle = TextStyle(
              color: tone.ink,
              fontSize: fontSize,
              height: 1.25,
              fontWeight: FontWeight.w700,
              decoration: mark?.kind == ChangeMarkKind.cancelled
                  ? TextDecoration.lineThrough
                  : null,
              decorationColor: markTone?.accent,
              decorationThickness: 2,
            );
            final detailStyle = TextStyle(
              color: tone.ink,
              fontSize: 11.5,
              height: 1.25,
              fontWeight: FontWeight.w500,
            );
            double measure(String text, TextStyle style) =>
                TextPainter.computeWidth(
                  text: TextSpan(
                    text: text,
                    style: DefaultTextStyle.of(context).style.merge(style),
                  ),
                  textDirection: Directionality.of(context),
                  textScaler: scaler,
                );
            // Constrain the title instead of inserting a newline into its name.
            final balance =
                lines >= 2 &&
                _fourHan.hasMatch(name) &&
                measure(name, titleStyle) > available;
            final room = prefs.room && course.room.isNotEmpty
                ? _shortRoom(available, (s) => measure(s, detailStyle))
                : null;
            return Padding(
              padding: EdgeInsets.fromLTRB(inset, 8, inset, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 15,
                    height: 3,
                    decoration: BoxDecoration(
                      color:
                          markTone?.accent ??
                          scheduleCourseAccent(course, dark: dark),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Expanded(
                    child: SizedBox(
                      width: balance ? scaler.scale(fontSize) * 2.5 : available,
                      child: Text(
                        name,
                        overflow: TextOverflow.ellipsis,
                        maxLines: lines,
                        style: titleStyle,
                      ),
                    ),
                  ),
                  if (mark != null)
                    Text(
                      mark.label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: markTone!.ink,
                        fontSize: 11,
                        height: 1.25,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  if (room != null)
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        room,
                        maxLines: 1,
                        style: detailStyle,
                        semanticsLabel: course.room,
                      ),
                    ),
                  for (final text in details.skip(room != null ? 1 : 0))
                    Text(
                      text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: detailStyle,
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
    return LongPressDraggable<Course>(
      data: course,
      maxSimultaneousDrags: 1,
      hapticFeedbackOnStart: false,
      onDragStarted: AppHaptics.tap,
      dragAnchorStrategy: (draggable, context, position) {
        onHold(position);
        return Offset.zero;
      },
      feedback: Transform.translate(
        offset: const Offset(-54, -60),
        child: Material(
          color: tone.paper,
          elevation: 5,
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            width: 108,
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Text(
                course.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: tone.ink, fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ),
      ),
      childWhenDragging: Opacity(opacity: .35, child: block),
      child: mark == null
          ? block
          : Stack(
              children: [
                Positioned.fill(child: block),
                Positioned(
                  top: 3,
                  right: 3,
                  child: Container(
                    width: 19,
                    height: 19,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: markTone!.accent,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: Theme.of(context).colorScheme.surface,
                        width: 1.2,
                      ),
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
                ),
              ],
            ),
    );
  }
}
