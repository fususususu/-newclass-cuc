import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/widgets/planner_bridge.dart';
import 'calendar_data.dart';
import 'official_calendar.dart';

// TODO(待配置): 协和版校历数据源尚未建立，远程更新已禁用，
// 不再拉取原校 calendar-data。建好协和校历 feed 后填回 URL。
const _feedUrl = '';

Future<String> _download() async {
  if (_feedUrl.isEmpty) throw const FormatException('协和校历数据源尚未配置');
  for (final prefix in ['', 'https://v4.gh-proxy.org/']) {
    final client = http.Client();
    try {
      final response = await client
          .send(http.Request('GET', Uri.parse('$prefix$_feedUrl')))
          .timeout(const Duration(seconds: 6));
      if (response.statusCode != 200) continue;
      final bytes = <int>[];
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 6),
      )) {
        if (bytes.length + chunk.length > 128 * 1024) {
          throw const FormatException();
        }
        bytes.addAll(chunk);
      }
      return utf8.decode(bytes);
    } on Exception {
      continue;
    } finally {
      client.close();
    }
  }
  throw const FormatException('无法下载校历');
}

class CalendarStore extends ChangeNotifier {
  CalendarStore({
    this.download = _download,
    this.publish = publishCountdowns,
    this.clock = DateTime.now,
  });
  static const cacheKey = 'calendar.feed.v1';
  static const customKey = 'calendar.custom.v1';
  static const _attemptKey = 'calendar.attempt.v1';
  static const _successKey = 'calendar.success.v1';
  static const cacheKeys = [cacheKey, _attemptKey, _successKey];
  final Future<String> Function() download;
  final Future<void> Function(List<Map<String, dynamic>>) publish;
  final DateTime Function() clock;
  final years = <int, CalendarYear>{
    builtInYear['year'] as int: CalendarYear.read(builtInYear),
  };
  List<CalendarEvent> _custom = [];
  // 排序后的全量事件缓存：build 里反复 events() 不再重复合并+排序。
  List<CalendarEvent>? _eventsCache;
  int _revision = 0;

  /// 数据版本：页面据此 memoize 分组结果，版本不变不重算。
  int get revision => _revision;

  @override
  void notifyListeners() {
    _revision++;
    _eventsCache = null;
    super.notifyListeners();
  }

  DateTime? updated;
  bool failed = false;
  OfficialCalendarResult? official;
  String get sourceLabel => official != null
      ? '来源：协和官网教务部 · 更新于 ${dateKey(official!.fetchedAt)}'
      : '内置校历（官网暂未更新到）';
  bool _loaded = false;
  Future<void>? _loading;
  Future<void>? _refreshing;
  Future<void>? _publication;
  Timer? _midnight;

  SchoolTerm? term(String semester) {
    for (final entry in years.entries) {
      final prefix = '${entry.key}-${entry.key + 1}';
      if (semester == '$prefix-1') return entry.value.terms.first;
      if (semester == '$prefix-2') return entry.value.terms.last;
    }
    return null;
  }

  bool vacation(DateTime day) => years.values
      .expand((year) => year.events)
      .any((event) => event.kind == EventKind.vacation && event.active(day));

  List<CalendarEvent> events(DateTime day, {bool includePast = false}) {
    final all = _eventsCache ??=
        [for (final year in years.values) ...year.events, ..._custom]
          ..sort((a, b) {
            final order = a.date.compareTo(b.date);
            if (order != 0) return order;
            return b.kind.index.compareTo(a.kind.index);
          });
    if (includePast) return all;
    return [
      for (final event in all)
        if (daysBetween(day, event.end) >= 0) event,
    ];
  }

  void _apply(CalendarFeed feed) {
    updated = feed.updated;
    for (final year in feed.years) {
      years[year.year] = year;
    }
  }

  Future<void> load() {
    if (_loaded) return Future.value();
    return _loading ??= _load().whenComplete(() => _loading = null);
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final cached = prefs.getString(cacheKey);
    if (cached != null) {
      try {
        _apply(CalendarFeed.decode(cached));
      } catch (_) {
        // A damaged feed must never prevent loading personal events.
        failed = true;
      }
    }
    await _readCustom(prefs);
    _loaded = true;
  }

  Future<void> reloadCustom() async {
    await _loading;
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    await _readCustom(prefs);
  }

  Future<void> _readCustom(SharedPreferences prefs) async {
    _custom = [];
    try {
      final items = jsonDecode(prefs.getString(customKey) ?? '[]') as List;
      for (final item in items) {
        try {
          _custom.add(CalendarEvent.read(item, custom: true));
        } catch (_) {
          continue;
        }
      }
    } catch (_) {
      // Keep the school calendar available even with corrupt local settings.
    }
    await _changed();
  }

  Future<void> _changed() async {
    notifyListeners();
    final items = events(clock()).map((event) => event.toItem()).toList();
    // Preserve publication order when a download completes during an edit.
    final previous = _publication;
    final next = _publication = () async {
      await previous;
      try {
        await publish(items);
      } catch (_) {
        // The projection is retried on resume, independently of data storage.
      }
    }();
    await next;
    if (identical(_publication, next)) _publication = null;
  }

  Future<void> save({
    CalendarEvent? original,
    CalendarEvent? replacement,
  }) async {
    await load();
    final next = [..._custom];
    if (original != null) next.remove(original);
    if (replacement != null) next.add(replacement);
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(
      customKey,
      jsonEncode(next.map((e) => e.toItem()).toList()),
    )) {
      throw StateError('保存失败');
    }
    _custom = next;
    await _changed();
  }

  Future<void> clearCache() async {
    if (_refreshing != null) throw StateError('校历正在刷新');
    await (_refreshing = _clearFeed().whenComplete(() => _refreshing = null));
  }

  Future<void> _clearFeed() async {
    await _loading;
    final prefs = await SharedPreferences.getInstance();
    for (final key in cacheKeys) {
      if (!await prefs.remove(key)) throw StateError('校历缓存清理失败');
    }
    years.clear();
    years[builtInYear['year'] as int] = CalendarYear.read(builtInYear);
    updated = null;
    failed = false;
    // Republish the built-in calendar together with personal countdowns.
    if (_loaded) {
      await _changed();
    } else {
      await load();
    }
  }

  /// 打开校历页时是否该查官网（距上次尝试满 1 天）。
  Future<bool> shouldAutoRefresh() async {
    final prefs = await SharedPreferences.getInstance();
    final attempt = prefs.getInt(_attemptKey);
    if (attempt == null) return true;
    return clock().millisecondsSinceEpoch - attempt >=
        const Duration(days: 1).inMilliseconds;
  }

  Future<void> refresh({bool force = false}) =>
      _refreshing ??= _refresh(force).whenComplete(() => _refreshing = null);

  Future<void> _refresh(bool force) async {
    final loaded = _loaded;
    await load();
    if (loaded) await _changed();
    final prefs = await SharedPreferences.getInstance();
    final now = clock().toLocal();
    if (!force) {
      // The app owns midnight updates. Opening a page or refreshing manually
      // does not start a second clock or keep a disposed page alive.
      _midnight?.cancel();
      _midnight = Timer(
        DateTime(now.year, now.month, now.day + 1).difference(now),
        () async {
          await _refreshing;
          await refresh();
        },
      );
      final attempt = prefs.getInt(_attemptKey);
      final success = prefs.getInt(_successKey);
      if (attempt != null) {
        final elapsed = now.millisecondsSinceEpoch - attempt;
        final days = updated != null && attempt == success ? 7 : 1;
        if (elapsed >= 0 && elapsed < Duration(days: days).inMilliseconds) {
          return;
        }
      }
    }
    try {
      await prefs.setInt(_attemptKey, now.millisecondsSinceEpoch);
      try {
        official = await fetchOfficialCalendar(clock: clock);
        await prefs.setInt(_successKey, now.millisecondsSinceEpoch);
        failed = false;
        await _changed();
        return;
      } catch (_) {
        official = null;
      }
      await prefs.remove(_successKey);
      final raw = await download();
      final feed = CalendarFeed.decode(raw);
      if ((updated != null && feed.updated.isBefore(updated!)) ||
          (years.isNotEmpty && feed.years.last.year < years.keys.last)) {
        throw const FormatException('校历版本回退');
      }
      if (!await prefs.setString(cacheKey, raw)) throw StateError('保存失败');
      _apply(feed);
      await prefs.setInt(_successKey, now.millisecondsSinceEpoch);
      failed = false;
      await _changed();
    } catch (_) {
      failed = true;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _midnight?.cancel();
    super.dispose();
  }
}
