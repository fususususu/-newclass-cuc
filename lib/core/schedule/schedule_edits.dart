import 'dart:convert';
import 'dart:math' as math;

import '../models/course.dart';
import '../models/schedule_data.dart';
import 'schedule_adjustments.dart';

typedef _Patch = Map<String, dynamic>;

/// Local changes are applied to the latest server copy, never to a previous
/// merged result. A note or colour change must not freeze the room or weeks.
class ScheduleEdits {
  const ScheduleEdits() : this._();

  const ScheduleEdits._({
    this.added = const {},
    this.hidden = const {},
    this._changes = const {},
    this._moves = const {},
    this.adjustments = const {},
  });

  final Map<DateTime, ScheduleAdjustment> adjustments;
  final Map<String, Course> added;
  final Set<String> hidden;
  final Map<String, _Patch> _changes;
  // Series -> original week -> overrides for that occurrence only.
  final Map<String, Map<int, _Patch>> _moves;

  bool get isEmpty =>
      added.isEmpty &&
      hidden.isEmpty &&
      _changes.isEmpty &&
      _moves.isEmpty &&
      adjustments.isEmpty;
  bool modified(String id) =>
      _changes.containsKey(id) || _moves.containsKey(id);

  Map<String, dynamic> toJson() => {
    'added': added.map((id, c) => MapEntry(id, c.toJson())),
    'hidden': hidden.toList(),
    'changes': _changes,
    if (adjustments.isNotEmpty)
      'adjustments': [for (final rule in adjustments.values) rule.toJson()],
    'moves': _moves.map(
      (id, weeks) =>
          MapEntry(id, weeks.map((w, patch) => MapEntry('$w', patch))),
    ),
  };

  factory ScheduleEdits.fromJson(Map<String, dynamic> json) {
    Map<String, dynamic> values(Object? object) =>
        object is Map ? Map<String, dynamic>.from(object) : {};
    _Patch validatedPatch(Object? object, {bool move = false}) {
      final patch = values(object);
      // Validate persisted fields at the storage boundary. The store can then
      // discard a damaged override before applying it to the school timetable.
      final parsed = Course.fromJson(patch);
      if (patch.containsKey('day') && (parsed.day < 1 || parsed.day > 7)) {
        throw const FormatException('无效的课程时间');
      }
      if (move && (parsed.weeks.length != 1 || parsed.weeks.single < 1)) {
        throw const FormatException('无效的调课周次');
      }
      if (patch.containsKey('weeks')) patch['weeks'] = parsed.weeks;
      return patch;
    }

    return ScheduleEdits._(
      adjustments: ScheduleAdjustment.decode(json['adjustments']),
      added: values(json['added'])
          .map((id, c) => MapEntry(id, Course.fromJson(values(c)))),
      hidden: (json['hidden'] as List? ?? const []).whereType<String>().toSet(),
      changes: values(json['changes'])
          .map((id, patch) => MapEntry(id, validatedPatch(patch))),
      moves: values(json['moves']).map(
        (id, weeks) => MapEntry(id, {
          for (final entry in values(weeks).entries)
            if (int.tryParse(entry.key) case final int w when w > 0)
              w: validatedPatch(entry.value, move: true),
        }),
      ),
    );
  }

  ScheduleEdits _copy({
    Map<String, Course>? added,
    Set<String>? hidden,
    Map<String, _Patch>? changes,
    Map<String, Map<int, _Patch>>? moves,
    Map<DateTime, ScheduleAdjustment>? adjustments,
  }) => ScheduleEdits._(
    adjustments: adjustments ?? this.adjustments,
    added: added ?? this.added,
    hidden: hidden ?? this.hidden,
    changes: changes ?? _changes,
    moves: moves ?? _moves,
  );

  ScheduleEdits adjust(ScheduleAdjustment rule) =>
      _copy(adjustments: Map.unmodifiable({...adjustments, rule.target: rule}));

  ScheduleEdits undoAdjustment(DateTime target) => _copy(
    adjustments: Map.unmodifiable(
      {...adjustments}..remove(DateTime(target.year, target.month, target.day)),
    ),
  );

  bool dayAdjusted(DateTime start, int weeks, int week, int day) {
    final date = DateTime(
      start.year,
      start.month,
      start.day + (week - 1) * 7 + day - 1,
    );
    return adjustments[date]?.inTerm(start, weeks) ?? false;
  }

  ScheduleEdits add(Course course) {
    var n = DateTime.now().microsecondsSinceEpoch;
    while (added.containsKey('local:$n')) {
      n++;
    }
    final id = 'local:$n';
    return _copy(
      added: {
        ...added,
        id: course.copyWith(editId: id),
      },
    );
  }

  ScheduleEdits hide(String id) => _copy(hidden: {...hidden, id});
  ScheduleEdits restore(String id) => _copy(hidden: {...hidden}..remove(id));
  ScheduleEdits reset(String id) => _copy(
    changes: {..._changes}..remove(id),
    moves: {..._moves}..remove(id),
    hidden: {...hidden}..remove(id),
  );

  ScheduleEdits delete(String id) {
    if (!added.containsKey(id)) return hide(id);
    return reset(id)._copy(added: {...added}..remove(id));
  }

  /// Pass the whole series (including any weeks moved out of the grid).
  ScheduleEdits update(ScheduleData? raw, Course course) {
    final id = course.editId;
    if (added.containsKey(id)) return _copy(added: {...added, id: course});
    final original = _sources(raw)[id];
    if (original == null) throw StateError('课程已更新，请重新打开');
    final patch = _diff(original, course);
    final changes = {..._changes}..remove(id);
    if (patch.isNotEmpty) changes[id] = patch;
    return _copy(changes: changes);
  }

  ScheduleEdits move(Course series, int fromWeek, Course target) {
    if (series.makeupFrom != null || target.makeupFrom != null) {
      throw ArgumentError('补课请在课表设置中修改');
    }
    if (target.weeks.length != 1 ||
        target.weeks.single < 1 ||
        fromWeek < 1 ||
        (series.weeks.isNotEmpty && !series.weeks.contains(fromWeek))) {
      throw ArgumentError('单次调课需要有效的原周次和目标周次');
    }
    final id = series.editId;
    return _copy(
      moves: {
        ..._moves,
        id: {
          ...?_moves[id],
          fromWeek: {..._diff(series, target), 'weeks': target.weeks},
        },
      },
    );
  }

  ScheduleEdits undoMove(String id, int fromWeek) {
    final remaining = {...?_moves[id]}..remove(fromWeek);
    final moves = {..._moves}..remove(id);
    if (remaining.isNotEmpty) moves[id] = remaining;
    return _copy(moves: moves);
  }

  static _Patch _diff(Course original, Course course) {
    final before = original.toJson();
    final after = course.toJson();
    return {
      for (final field in [
        'name',
        'room',
        'teacher',
        'day',
        'weeks',
        'sections',
        'timeRange',
        'timeLabel',
        'note',
        'colorValue',
      ])
        if (jsonEncode(before[field]) != jsonEncode(after[field]))
          field: after[field],
    };
  }

  static Course _patch(Course source, _Patch? patch, List<ScheduleSlot> slots) {
    if (patch == null) return source;
    final result = Course.fromJson({
      ...source.toJson(),
      ...patch,
      if (patch.containsKey('weeks') || patch.containsKey('sections'))
        'rawWeeks': '',
      if (patch.containsKey('sections')) 'rawPeriod': '',
    });
    if (!patch.containsKey('sections') || patch.containsKey('timeRange')) {
      return result;
    }
    return result.copyWith(
      timeRange: ScheduleSlot.rangeFor(slots, result.sections),
      timeLabel: result.periodLabel,
    );
  }

  /// The timetable HTML has no course ID. Use the original timetable position
  /// and name and only add disambiguating fields for parallel series.
  Map<String, Course> _sources(ScheduleData? raw) {
    final groups = <String, List<Course>>{};
    for (final c in raw?.courses ?? const <Course>[]) {
      final key = jsonEncode([c.name, c.day, c.sections]);
      (groups[key] ??= []).add(c);
    }
    final result = <String, Course>{};
    final slots = raw?.slots ?? const <ScheduleSlot>[];
    for (final group in groups.entries) {
      for (final c in group.value) {
        final key = group.value.length == 1
            ? group.key
            : jsonEncode([group.key, c.weeks, c.teacher, c.room]);
        var id = key;
        var i = 1;
        while (result.containsKey(id)) {
          id = '$key#${i++}';
        }
        final range = ScheduleSlot.rangeFor(slots, c.sections);
        final first = slots
            .where((s) => s.sections.contains(c.startSection))
            .firstOrNull;
        final correct =
            range.isNotEmpty &&
            range != c.timeRange &&
            (c.timeRange.isEmpty || first?.timeRange == c.timeRange);
        result[id] = c.copyWith(
          editId: id,
          timeRange: correct ? range : null,
          timeLabel: correct ? c.periodLabel : null,
        );
      }
    }
    return result;
  }

  /// Includes hidden entries and returns original weeks before one-off moves.
  Map<String, Course> series(ScheduleData? raw) {
    final slots = raw?.slots ?? const <ScheduleSlot>[];
    return {
      for (final e in _sources(raw).entries)
        e.key: _patch(e.value, _changes[e.key], slots),
      for (final e in added.entries) e.key: e.value.copyWith(editId: e.key),
    };
  }

  ScheduleData apply(ScheduleData raw, {DateTime? semesterStart}) {
    final all = series(raw);
    var count = raw.maxWeek;
    for (final c in all.values) {
      for (final w in c.weeks) {
        count = math.max(count, w);
      }
      for (final move
          in _moves[c.editId]?.entries ?? const <MapEntry<int, _Patch>>[]) {
        if (c.weeks.isEmpty || c.weeks.contains(move.key)) {
          count = math.max(count, (move.value['weeks'] as List).single as int);
        }
      }
    }
    final courses = <Course>[];
    for (final c in all.values) {
      final id = c.editId;
      if (hidden.contains(id)) continue;
      final moves = _moves[id];
      if (moves == null || moves.isEmpty) {
        courses.add(c);
        continue;
      }
      final weeks = c.weeks.isEmpty
          ? List.generate(count, (i) => i + 1)
          : c.weeks;
      final remaining = weeks.where((w) => !moves.containsKey(w)).toList();
      // An empty list means every week. Never emit it after moving the last one.
      if (remaining.isNotEmpty) courses.add(c.copyWith(weeks: remaining));
      for (final w in weeks) {
        if (moves[w] case final patch?) {
          courses.add(
            _patch(c, patch, raw.slots).copyWith(flag: 'P', movedFromWeek: w),
          );
        }
      }
    }
    final merged = ScheduleData(
      semester: raw.semester,
      timeModeId: raw.timeModeId,
      weekdays: raw.weekdays,
      slots: raw.slots,
      courses: courses,
      notes: raw.notes,
      fetchedAt: raw.fetchedAt,
      currentWeekHint: raw.currentWeekHint,
      weekCount: count,
    );
    if (adjustments.isEmpty) return merged;
    return adjustSchedule(
      merged,
      semesterStart ?? SemesterCalendar.defaultStart(raw.semester),
      adjustments.values,
    );
  }
}
