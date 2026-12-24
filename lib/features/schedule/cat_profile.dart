import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:campus_bridge/campus_bridge.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/schedule/today_agenda.dart';
import '../../core/storage/settings_store.dart';
import '../../core/widgets/ios_widgets.dart';
import '../../core/widgets/widget_bridge.dart';
import '../../core/widgets/widget_options.dart';
import '../calendar/calendar_data.dart';
import '../calendar/calendar_store.dart';
import '../tasks/task_model.dart';
import '../weather/weather_service.dart';
import 'campus_cat.dart';

String _hash(String text) => sha256.convert(utf8.encode(text)).toString();
String catProfileKey(String account) => 'cat.v1.${_hash(account.trim())}';

const _maxName = 12;
bool _validName(String text) =>
    text.trim().isNotEmpty &&
    text.characters.length <= _maxName &&
    !text.contains(RegExp(r'[\x00-\x1f\x7f]'));

@immutable
class CatProfile {
  const CatProfile._({
    this.enabled = true,
    this.nickname = '小橘',
    this.role = CatRole.ginger,
    this.rewarded = const {},
  });

  final bool enabled;
  final String nickname;
  final CatRole role;
  final Set<String> rewarded;
  int get fish => rewarded.length;
  int get level => CatRole.values.where((role) => fish >= role.cost).length;
  CatRole? get nextRole =>
      CatRole.values.where((role) => fish < role.cost).firstOrNull;

  factory CatProfile.fromJson(Map<String, dynamic> json) {
    final nickname = json['nickname'] as String;
    final role = CatRole.values.byName(json['role'] as String);
    final ids = Set<String>.unmodifiable(
      (json['rewarded'] as List).cast<String>(),
    );
    final digest = RegExp(r'^[0-9a-f]{64}$');
    if (!_validName(nickname) ||
        ids.length < role.cost ||
        !ids.every(digest.hasMatch)) {
      throw const FormatException('猫咪档案无效');
    }
    return CatProfile._(
      enabled: json['enabled'] as bool,
      nickname: nickname,
      role: role,
      rewarded: ids,
    );
  }

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'nickname': nickname,
    'role': role.name,
    'rewarded': rewarded.toList(),
  };

  CatProfile _copy({
    bool? enabled,
    String? nickname,
    CatRole? role,
    String? reward,
  }) => CatProfile._(
    enabled: enabled ?? this.enabled,
    nickname: nickname ?? this.nickname,
    role: role ?? this.role,
    rewarded: reward == null
        ? rewarded
        : Set.unmodifiable({...rewarded, reward}),
  );
}

// 解析缓存：猫在今日页头部，每次 build（切页/分钟 tick/天气
// 变化）都 jsonDecode 档案+校历 feed+天气缓存，主线程白付
// 三次 JSON 解析。原文未变直接复用上次结果。
(String, String?, CatProfile)? _readCache;

CatProfile _read(SharedPreferences prefs, String key) {
  final raw = prefs.getString(key);
  final cached = _readCache;
  if (cached != null && cached.$1 == key && cached.$2 == raw) {
    return cached.$3;
  }
  final profile = raw == null
      ? const CatProfile._()
      : CatProfile.fromJson(jsonDecode(raw));
  _readCache = (key, raw, profile);
  return profile;
}

final _changes = ValueNotifier(0);
void refreshCatProfile() => _changes.value++;

typedef _Owner = ({String account, int revision});
_Owner? _owner(SettingsStore settings) => settings.isConfigured
    ? (account: settings.account.trim(), revision: settings.revision)
    : null;

Future<void> _update(
  SettingsStore settings,
  _Owner owner,
  CatProfile Function(CatProfile) change,
) => withCacheLock(() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  if (_owner(settings) != owner ||
      (prefs.getInt('settings.identity_revision') ?? 0) != owner.revision) {
    throw StateError('账号已变化');
  }
  final key = catProfileKey(owner.account);
  final before = _read(prefs, key);
  final after = change(before);
  if (identical(before, after)) return;
  if (!await prefs.setString(key, jsonEncode(after))) throw StateError('保存失败');
  _changes.value++;
  await _publishCat(settings, after);
});

/// Call after the task write releases withCacheLock. For a weekly series pass
/// the detached occurrence (before completion), so reopening keeps its ID.
Future<void> rewardTask(SettingsStore settings, TaskItem original) async {
  final owner = _owner(settings);
  if (owner == null || original.done) return;
  final token = _hash(
    jsonEncode([
      original.id,
      if (original.weekly) original.due.millisecondsSinceEpoch,
    ]),
  );
  try {
    await _update(
      settings,
      owner,
      (profile) => !profile.enabled || profile.rewarded.contains(token)
          ? profile
          : profile._copy(reward: token),
    );
  } catch (_) {
    // Never undo a saved task or overwrite an unreadable reward ledger.
  }
}

(String, CampusForecast)? _forecastCache;

CatWeather? _weather(SharedPreferences prefs, DateTime now) {
  try {
    var forecast = WeatherService.shared.forecastAt(now);
    if (forecast == null || !forecast.freshAt(now)) {
      final raw = prefs.getString(WeatherService.cacheKey);
      if (raw == null) return null;
      final cached = _forecastCache;
      if (cached != null && cached.$1 == raw) {
        forecast = cached.$2;
      } else {
        final cache = jsonDecode(raw);
        forecast = CampusForecast.parse(
          cache['data'],
          DateTime.parse(cache['fetchedAt']),
        );
        _forecastCache = (raw, forecast);
      }
      if (!forecast.freshAt(now)) return null;
    }
    return switch (forecast.sky) {
      Sky.rain ||
      Sky.heavyRain ||
      Sky.drizzle ||
      Sky.storm ||
      Sky.showers => CatWeather.umbrella,
      Sky.snow || Sky.freezingRain => CatWeather.scarf,
      _ when forecast.temperature <= 5 => CatWeather.scarf,
      _ when forecast.temperature >= 30 => CatWeather.fan,
      Sky.clear when forecast.daylight => CatWeather.sun,
      _ => null,
    };
  } catch (_) {
    return null;
  }
}

final _schoolYear = CalendarYear.read(builtInYear);
(String?, List<CalendarEvent>)? _eventsCache;

List<CalendarEvent> _events(SharedPreferences prefs) {
  final feed = prefs.getString(CalendarStore.cacheKey);
  final cached = _eventsCache;
  if (cached != null && cached.$1 == feed) return cached.$2;
  Iterable<CalendarYear> years = [_schoolYear];
  try {
    if (feed != null) {
      final decoded = CalendarFeed.decode(feed).years;
      years = [
        ...decoded,
        if (!decoded.any((year) => year.year == _schoolYear.year)) _schoolYear,
      ];
    }
  } catch (_) {
    // Keep using the bundled school dates.
  }
  final events = years.expand((year) => year.events).toList();
  _eventsCache = (feed, events);
  return events;
}

CatFestival? _festival(Iterable<CalendarEvent> events, DateTime now) {
  for (final event in events) {
    if (event.kind != EventKind.holiday || !event.active(now)) continue;
    return switch (event.title) {
      '元旦' || '春节' => CatFestival.lantern,
      '中秋节' => CatFestival.moon,
      '端午节' => CatFestival.leaf,
      '清明节' => null,
      _ => CatFestival.ribbon,
    };
  }
  return switch ((now.month, now.day)) {
    (1, 1) => CatFestival.lantern,
    (9, 10) => CatFestival.flower,
    (5, 1) || (10, 1) => CatFestival.ribbon,
    _ => null,
  };
}

const catWidgetKey = 'campus_cat_v1';

// Deliberately omit the account key, reward ledger and personal calendar.
Map<String, Object> catWidgetData(
  CatProfile? profile,
  SharedPreferences prefs,
) {
  if (profile == null) return {'state': 'unavailable'};
  if (!profile.enabled) return {'state': 'disabled'};
  final events = _events(prefs).toList();
  return {
    'state': 'ready',
    'nickname': profile.nickname,
    'role': profile.role.label,
    'fish': profile.fish,
    'level': profile.level,
    'labels': {for (final scene in widgetCatScenes) scene.name: scene.label},
    'vacations': [
      for (final event in events)
        if (event.kind == EventKind.vacation)
          [dateKey(event.date), dateKey(event.end)],
    ],
    'festivals': {
      for (final event in events)
        if (event.kind == EventKind.holiday)
          for (var i = 0; i < event.duration; i++)
            dateKey(
              DateTime(event.date.year, event.date.month, event.date.day + i),
            ): _festival([event], event.date)?.label ?? '',
    },
  };
}

// All reads and publications are serialized with account changes and rewards.
Future<void> syncCatWidget(SettingsStore settings) => withCacheLock(() async {
  if (settings.widgets?.enabled != true) return;
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  if ((prefs.getInt('settings.identity_revision') ?? 0) != settings.revision) {
    return;
  }
  final owner = _owner(settings);
  CatProfile? profile;
  if (owner != null) {
    try {
      profile = _read(prefs, catProfileKey(owner.account));
    } catch (_) {
      // Replace a stale projection, keeping the damaged profile intact.
    }
  }
  await _publishCat(settings, profile);
});

Future<void> _publishCat(SettingsStore settings, CatProfile? profile) async {
  if (settings.widgets?.enabled != true ||
      kIsWeb ||
      (!Platform.isAndroid && !IOSWidgetBridge.isIOS)) {
    return;
  }
  const kind = CampusWidget.cat;
  try {
    final data = catWidgetData(profile, await SharedPreferences.getInstance());
    if (profile != null && profile.enabled) {
      try {
        data['art'] = await widgetCatArt(profile.role);
      } catch (_) {
        // A text snapshot still works if rasterization is unavailable.
      }
    }
    await publishWidgetData(
      key: catWidgetKey,
      data: jsonEncode(data),
      provider: kind.provider,
      qualifiedProvider: kind.qualified,
    );
  } catch (_) {
    // Widget failures must never affect task, profile or account writes.
  }
}

class CatEntry extends StatelessWidget {
  const CatEntry(
    this.scene, {
    super.key,
    this.now,
    this.active = true,
    this.size = 62,
    this.fallback,
  });
  final CatScene scene;
  final DateTime? now;
  final bool active;
  final double size;
  // Decorative cats inside tappable cards keep the card's action.
  final Widget? fallback;

  @override
  Widget build(BuildContext context) => _CatView(entry: this);
}

class CatProfilePage extends StatelessWidget {
  const CatProfilePage({super.key, this.now});
  final DateTime? now;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('猫咪小屋')),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: _CatView(now: now),
        ),
      ),
    ),
  );
}

class _CatView extends StatefulWidget {
  const _CatView({this.entry, this.now});
  final CatEntry? entry;
  final DateTime? now;

  @override
  State<_CatView> createState() => _CatViewState();
}

class _CatViewState extends State<_CatView> {
  late final prefs = SharedPreferences.getInstance();
  final updates = Listenable.merge([_changes, WeatherService.shared]);
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    if (widget.entry == null && widget.now == null) _nextMinute();
  }

  void _nextMinute() {
    final now = DateTime.now();
    final next = DateTime(
      now.year,
      now.month,
      now.day,
      now.hour,
      now.minute + 1,
    );
    _tick = Timer(next.difference(now), () {
      setState(() {});
      _nextMinute();
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsStore>();
    final owner = _owner(settings);
    final entry = widget.entry;
    Widget unavailable(String message) => entry == null
        ? Text(message)
        : entry.fallback ?? const SizedBox.shrink();
    if (owner == null) return unavailable('请先完成账号设置');
    final key = catProfileKey(owner.account);
    return FutureBuilder(
      future: prefs,
      builder: (context, snapshot) {
        if (snapshot.hasError) return unavailable('无法读取猫咪档案');
        final store = snapshot.data;
        if (store == null) return const SizedBox.shrink();
        return ListenableBuilder(
          listenable: updates,
          builder: (context, _) {
            final CatProfile profile;
            try {
              profile = _read(store, key);
            } catch (_) {
              return unavailable('无法读取猫咪档案，已保留原数据');
            }
            if (!profile.enabled && entry != null) {
              return entry.fallback ?? const SizedBox.shrink();
            }
            final now = entry?.now ?? widget.now ?? DateTime.now();
            final weather = profile.enabled ? _weather(store, now) : null;
            final events = profile.enabled
                ? _events(store)
                : const <CalendarEvent>[];
            final festival = _festival(events, now);
            if (entry == null) {
              final data = settings.schedule;
              final start = settings.semesterStart;
              final agenda = !profile.enabled || data == null || start == null
                  ? null
                  : TodayAgenda(schedule: data, semesterStart: start, now: now);
              return _ProfileBody(
                key: ValueKey(owner),
                owner: owner,
                profile: profile,
                scene: CatScene.forDay(
                  now,
                  agenda,
                  vacation: events.any(
                    (event) =>
                        event.kind == EventKind.vacation && event.active(now),
                  ),
                ),
                weather: weather,
                festival: festival,
              );
            }
            final cat = CampusCat(
              entry.scene,
              size: entry.size,
              active: entry.active,
              role: profile.role,
              weather: weather,
              festival: festival,
            );
            if (entry.fallback != null) return cat;
            return Semantics(
              key: ValueKey(owner),
              button: true,
              label: '${profile.nickname}，打开猫咪小屋',
              child: InkResponse(
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const CatProfilePage(),
                  ),
                ),
                child: SizedBox.square(
                  dimension: math.max(48, entry.size),
                  child: Center(child: cat),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _ProfileBody extends StatefulWidget {
  const _ProfileBody({
    super.key,
    required this.owner,
    required this.profile,
    required this.scene,
    required this.weather,
    required this.festival,
  });
  final _Owner owner;
  final CatProfile profile;
  final CatScene scene;
  final CatWeather? weather;
  final CatFestival? festival;

  @override
  State<_ProfileBody> createState() => _ProfileBodyState();
}

class _ProfileBodyState extends State<_ProfileBody> {
  int pets = 0;
  CatScene? action;
  Timer? _reset;

  void _interact([CatScene? scene]) {
    _reset?.cancel();
    setState(() {
      action = scene;
      pets++;
    });
    _reset = Timer(const Duration(seconds: 3), () {
      setState(() {
        action = null;
        pets = 0;
      });
    });
  }

  @override
  void dispose() {
    _reset?.cancel();
    super.dispose();
  }

  bool saving = false;

  Future<void> _save(CatProfile Function(CatProfile) change) async {
    if (saving) return;
    setState(() => saving = true);
    try {
      await _update(context.read<SettingsStore>(), widget.owner, change);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('保存失败，请重试')));
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> _rename() async {
    var name = widget.profile.nickname;
    final owner = widget.owner;
    final result = await showDialog<String>(
      animationStyle: AnimationStyle.noAnimation,
      context: context,
      builder: (context) {
        if (_owner(context.watch<SettingsStore>()) != owner) {
          return AlertDialog(
            content: const Text('账号已变化，请重新编辑'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('关闭'),
              ),
            ],
          );
        }
        return StatefulBuilder(
          builder: (context, refresh) => AlertDialog(
            scrollable: true,
            title: const Text('猫咪昵称'),
            content: TextFormField(
              initialValue: name,
              autofocus: true,
              maxLength: _maxName,
              decoration: const InputDecoration(labelText: '昵称'),
              onChanged: (value) => refresh(() => name = value.trim()),
              onFieldSubmitted: (_) {
                if (_validName(name)) Navigator.pop(context, name);
              },
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: _validName(name)
                    ? () => Navigator.pop(context, name)
                    : null,
                child: const Text('保存'),
              ),
            ],
          ),
        );
      },
    );
    if (result != null && mounted) {
      await _save((profile) => profile._copy(nickname: result));
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = widget.profile;
    final colors = Theme.of(context).colorScheme;
    final motion =
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled;
    final cat = CampusCat(
      action ?? widget.scene,
      size: 144,
      role: profile.role,
      weather: widget.weather,
      festival: widget.festival,
      petted: action == null && pets.isOdd,
    );
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        SwitchListTile(
          title: const Text('开启猫咪养成'),
          subtitle: const Text('关闭后隐藏今日入口和组件中的猫咪，暂停互动和奖励，保留进度。'),
          value: profile.enabled,
          onChanged: saving
              ? null
              : (value) => _save((profile) => profile._copy(enabled: value)),
        ),
        if (profile.enabled) ...[
          Card(
            color: colors.primaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  TextButton.icon(
                    onPressed: saving ? null : _rename,
                    style: TextButton.styleFrom(
                      foregroundColor: colors.onPrimaryContainer,
                    ),
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: Text(profile.nickname, textAlign: TextAlign.center),
                  ),
                  Semantics(
                    button: true,
                    label: '摸摸${profile.nickname}',
                    child: InkResponse(
                      onTap: () => _interact(),
                      child: !motion || pets == 0
                          ? cat
                          : TweenAnimationBuilder<double>(
                              key: ValueKey(pets),
                              tween: Tween(begin: 0, end: 1),
                              duration: const Duration(milliseconds: 420),
                              builder: (context, t, child) =>
                                  Transform.translate(
                                    offset: Offset(
                                      0,
                                      -10 * math.sin(math.pi * t),
                                    ),
                                    child: Transform.rotate(
                                      angle: .1 * math.sin(2 * math.pi * t),
                                      child: child,
                                    ),
                                  ),
                              child: cat,
                            ),
                    ),
                  ),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      action?.label ??
                          (pets == 0
                              ? '${widget.scene.label} · 点点猫咪，摸摸头'
                              : pets.isOdd
                              ? '呼噜噜，好舒服'
                              : '喵，再摸一下吧'),
                      style: TextStyle(color: colors.onPrimaryContainer),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    children: [
                      for (final (scene, title, cost) in [
                        (CatScene.stretch, '伸懒腰', 0),
                        (CatScene.wave, '招招手', 3),
                        (CatScene.play, '玩毛线', 7),
                      ])
                        ActionChip(
                          label: Text(
                            profile.fish >= cost ? title : '$title · $cost 条',
                          ),
                          avatar: profile.fish >= cost
                              ? null
                              : const Icon(Icons.lock_outline, size: 16),
                          onPressed: profile.fish >= cost
                              ? () => _interact(scene)
                              : null,
                        ),
                    ],
                  ),
                  if (widget.weather != null || widget.festival != null)
                    Text(
                      [
                        ?widget.weather?.label,
                        ?widget.festival?.label,
                      ].join(' · '),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: colors.onPrimaryContainer),
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '小鱼干 × ${profile.fish}',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 6),
                if (profile.nextRole case final next?) ...[
                  Text(
                    '成长 Lv.${profile.level} · 再攒 ${next.cost - profile.fish} 条解锁${next.label}',
                  ),
                  LinearProgressIndicator(value: profile.fish / next.cost),
                ] else
                  Text('成长 Lv.${profile.level} · 已解锁全部角色和动作'),
                const SizedBox(height: 6),
                const Text('每完成一项作业或待办得 1 条，每周任务每期可领一次。累计解锁角色和动作，互动和切换不消耗小鱼干。'),
              ],
            ),
          ),
          for (final role in CatRole.values)
            ListTile(
              leading: ExcludeSemantics(
                child: CampusCat(
                  CatScene.bag,
                  size: 48,
                  role: role,
                  active: false,
                ),
              ),
              title: Text(role.label),
              selected: role == profile.role,
              subtitle: Text(
                role == profile.role
                    ? '使用中'
                    : profile.fish >= role.cost
                    ? '点击切换'
                    : '还差 ${role.cost - profile.fish} 条小鱼干',
              ),
              trailing: Icon(
                role == profile.role
                    ? Icons.check_circle
                    : profile.fish >= role.cost
                    ? Icons.chevron_right
                    : Icons.lock_outline,
              ),
              enabled: !saving && profile.fish >= role.cost,
              onTap: role == profile.role
                  ? null
                  : () => _save(
                      (p) => p.fish >= role.cost ? p._copy(role: role) : p,
                    ),
            ),
        ],
      ],
    );
  }
}
