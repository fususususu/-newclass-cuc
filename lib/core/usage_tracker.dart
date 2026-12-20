import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

const _offset = Duration(hours: 8);
const _dayMs = Duration.millisecondsPerDay;
const _consent = 'usage.optIn.v1';
const _history = 'usage.days.v1';

String _date(int day) => DateTime.fromMillisecondsSinceEpoch(
  day * _dayMs,
  isUtc: true,
).toIso8601String().substring(0, 10);

String _newId() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

class _Day {
  _Day(this.id, this.millis, this.acknowledged);
  final String id;
  int millis;
  int acknowledged;
  int get seconds => millis ~/ 1000;
}

/// One random ID per Beijing calendar day. No account or device ID is used.
/// Only the foreground application owns an instance, never the background engine.
class UsageTracker extends ChangeNotifier {
  UsageTracker(
    this._prefs, {
    DateTime Function()? clock,
    int Function()? elapsedMs,
    http.Client Function()? clientFactory,
    this.available = const bool.fromEnvironment('NEWCLASS_USAGE'),
  }) : _clock = clock ?? DateTime.now,
       _elapsedMs = elapsedMs ?? _monotonicClock(),
       _clientFactory = clientFactory ?? http.Client.new {
    if (!available || _prefs.get(_consent) != true) {
      // A build without reporting must not leave hidden consent or a retry queue.
      if (_prefs.containsKey(_consent) || _prefs.containsKey(_history)) {
        _writes = _clearPreferences().catchError((_) {});
      }
      return;
    }
    _enabled = true;
    final value = _prefs.get(_history);
    if (value is! String) return;
    try {
      final days = jsonDecode(value) as Map<String, dynamic>;
      final today = _now ~/ _dayMs;
      for (var day = today - 2; day <= today; day++) {
        final data = days[_date(day)];
        if (data case [String id, int ms, int sent]) {
          if (RegExp(r'^[0-9a-f]{32}$').hasMatch(id) &&
              ms >= 0 &&
              ms <= _dayMs &&
              sent >= -1 &&
              sent <= ms ~/ 1000) {
            _days[day] = _Day(id, ms, sent);
          }
        }
      }
    } catch (_) {
      // A damaged local counter must not prevent startup.
    }
  }

  static int Function() _monotonicClock() {
    final watch = Stopwatch()..start();
    return () => watch.elapsedMilliseconds;
  }

  final bool available;
  final SharedPreferences _prefs;
  final DateTime Function() _clock;
  final int Function() _elapsedMs;
  final http.Client Function() _clientFactory;
  final _days = <int, _Day>{};
  int get _now => _clock().millisecondsSinceEpoch + _offset.inMilliseconds;
  bool _enabled = false;
  bool get enabled => _enabled;

  // A zero-second acknowledgement already counts as one active installation.
  bool? get todayConfirmed {
    final day = _days[_now ~/ _dayMs];
    if (!enabled || day == null) return null;
    if (day.acknowledged >= 0) return true;
    return _attempt != null && _sending == null ? false : null;
  }

  bool _foreground = false;
  int? _started;
  int? _attempt;
  Timer? _timer;
  http.Client? _client;
  Future<void>? _sending;
  Future<void>? _writes;
  bool _flushAgain = false;

  Future<void> _clearPreferences() async {
    final removed = await Future.wait([
      for (final key in [_consent, _history])
        if (_prefs.containsKey(key)) _prefs.remove(key),
    ]);
    if (removed.contains(false)) throw StateError('无法清除统计偏好');
  }

  Future<void> setEnabled(bool value) async {
    if (value == enabled || !available) return;
    if (!value) {
      _stop();
      _enabled = false;
      _days.clear();
      _attempt = null;
      _client?.close();
      notifyListeners();
      _flushAgain = false;
      await _writes;
      await _clearPreferences();
      return;
    }
    await _writes;
    if (!await _prefs.setBool(_consent, true)) throw StateError('无法保存统计偏好');
    _enabled = true;
    notifyListeners();
    if (_foreground) _start();
  }

  void foreground(bool visible) {
    if (_foreground == visible) return;
    _foreground = visible;
    if (!enabled) return;
    if (visible) {
      _start();
    } else {
      _sample();
      _stop();
      // A periodic upload can still be sending an earlier foreground total.
      if (_client != null) _flushAgain = true;
      unawaited(flush());
    }
  }

  void _start() {
    _started = _elapsedMs();
    _sample();
    _timer = Timer.periodic(const Duration(seconds: 30), (timer) {
      final previousDay = _days.keys.last;
      _sample();
      final last = _attempt;
      final day = _now ~/ _dayMs;
      if (last == null ||
          day != previousDay ||
          (timer.tick == 1 && _days[day]?.acknowledged == 0) ||
          _elapsedMs() - last >= 300000) {
        unawaited(flush());
      }
    });
    // Register the first foreground visit without waiting for the 30 s sample.
    // On subsequent visits only retry totals that the server has not received.
    if (_days.values.any((day) => day.seconds > day.acknowledged)) {
      unawaited(flush());
    }
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
    _started = null;
  }

  void _sample() {
    final start = _started;
    if (!enabled || start == null) return;
    final elapsed = _elapsedMs();
    _started = elapsed;
    final now = _now;
    final day = now ~/ _dayMs;
    _days.removeWhere((key, _) => key < day - 2 || key > day);
    // Split at midnight using elapsed time so a manual clock change adds no hours.
    var from = max<int>(now - max<int>(0, elapsed - start), (day - 2) * _dayMs);
    for (var key = from ~/ _dayMs; key <= day; key++) {
      final end = min(now, (key + 1) * _dayMs);
      final item = _days.putIfAbsent(key, () => _Day(_newId(), 0, -1));
      item.millis = min(_dayMs, item.millis + end - from);
      from = end;
    }
    _save();
  }

  void _save() {
    _writes = (_writes ?? Future<void>.value())
        .then((_) async {
          if (!enabled) return;
          await _prefs.setString(
            _history,
            jsonEncode({
              for (final entry in _days.entries)
                _date(entry.key): [
                  entry.value.id,
                  entry.value.millis,
                  entry.value.acknowledged,
                ],
            }),
          );
        })
        .catchError((_) {});
  }

  Future<void> flush() {
    if (!enabled) return Future.value();
    return _sending ??= _drain();
  }

  Future<void> _drain() async {
    try {
      do {
        _flushAgain = false;
        await _send();
      } while (enabled && _flushAgain);
    } finally {
      _sending = null;
      if (enabled) notifyListeners();
    }
  }

  Future<void> _send() async {
    await _writes;
    if (!enabled) return;
    final pending = _days.entries
        .where((e) => e.value.seconds > e.value.acknowledged)
        .toList();
    if (pending.isEmpty) return;
    _attempt = _elapsedMs();
    final client = _client = _clientFactory();
    try {
      for (final entry in pending) {
        final item = entry.value;
        if (!enabled || !identical(_days[entry.key], item)) break;
        final seconds = item.seconds;
        final request =
            http.Request('POST', Uri.https('newclass.afsmc.cn', '/api/usage'))
              ..followRedirects = false
              ..headers['Content-Type'] = 'application/json'
              ..body = jsonEncode({
                'day': _date(entry.key),
                'id': item.id,
                'seconds': seconds,
              });
        final response = await client
            .send(request)
            .timeout(const Duration(seconds: 6));
        await response.stream.drain<void>().timeout(const Duration(seconds: 4));
        if (response.statusCode != 204 || !identical(_days[entry.key], item)) {
          break;
        }
        item.acknowledged = seconds;
        _save();
      }
    } catch (_) {
      // Re-send the cumulative total on a later visit, never a delta.
    } finally {
      client.close();
      _client = null;
    }
    await _writes;
  }

  @override
  void dispose() {
    _stop();
    _client?.close();
    _enabled = false;
    super.dispose();
  }
}
