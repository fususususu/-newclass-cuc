import 'dart:async';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../../core/schedule/today_agenda.dart';
import '../../core/ui/app_ui.dart';
import 'weather_advice.dart';
import 'weather_service.dart';

class CampusWeather extends StatefulWidget {
  const CampusWeather({
    super.key,
    required this.now,
    required this.agenda,
    required this.active,
    this.compact = false,
    this.createClient,
  });

  final DateTime now;
  final TodayAgenda? agenda;
  final bool active;
  final bool compact;
  final http.Client Function()? createClient;

  @override
  State<CampusWeather> createState() => _CampusWeatherState();
}

class _CampusWeatherState extends State<CampusWeather>
    with WidgetsBindingObserver {
  late final _service = widget.createClient == null
      ? WeatherService.shared
      : WeatherService(createClient: () => widget.createClient!());
  final _details = ValueNotifier<int>(0);
  bool _foreground = true;
  bool _visible = true;
  bool _sheetOpen = false;
  bool _scheduled = false;
  bool get _active =>
      mounted && widget.active && _foreground && (_visible || _sheetOpen);

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    _foreground =
        binding.lifecycleState == null ||
        binding.lifecycleState == AppLifecycleState.resumed;
    binding.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = ModalRoute.isCurrentOf(context) ?? true;
    _sync();
  }

  @override
  void didUpdateWidget(CampusWeather oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active != oldWidget.active ||
        widget.now != oldWidget.now ||
        widget.agenda != oldWidget.agenda) {
      _sync();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _sync();
  }

  void _sync() {
    _service.setActive(this, _active);
    if (_scheduled) return;
    _scheduled = true;
    // Let the parent refresh its clock first on resume and only update the
    // open sheet once the underlying route has finished building.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted) return;
      if (_sheetOpen) _details.value++;
      if (_active) unawaited(_service.update(widget.now));
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _service.setActive(this, false);
    if (!identical(_service, WeatherService.shared)) _service.dispose();
    _details.dispose();
    super.dispose();
  }

  Future<void> _showDetails() async {
    if (_sheetOpen) return;
    _sheetOpen = true;
    await showModalBottomSheet<void>(
      sheetAnimationStyle: AnimationStyle.noAnimation,
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => ListenableBuilder(
        listenable: Listenable.merge([_service, _details]),
        builder: (context, _) {
          if (!mounted) return const SizedBox.shrink();
          return _ForecastSheet(
            forecast: _service.forecastAt(widget.now),
            now: widget.now,
            agenda: widget.agenda,
            busy: _service.busy,
            failed: _service.failed,
            refresh: !_active || _service.busy
                ? null
                : () {
                    if (_active) {
                      unawaited(_service.update(widget.now, force: true));
                    }
                  },
          );
        },
      ),
    );
    _sheetOpen = false;
  }

  Widget _compact(BuildContext context, Widget? _) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final forecast = _service.forecastAt(widget.now);
    final fresh = forecast?.freshAt(widget.now) == true;
    final day = forecast?.days.first;
    final label = forecast == null
        ? (_service.busy ? '正在更新' : '暂不可用，点按重试')
        : fresh
        ? '福州 · ${forecast.sky.label} ${forecast.temperature.round()}°，${_range(day!)}${_rain(day.rain)}'
        : '缓存已过期 · ${_stamp(forecast)}';
    final sunny =
        fresh &&
        forecast!.daylight &&
        (forecast.sky == Sky.clear || forecast.sky == Sky.mostlyClear);
    final summary = '校园天气，$label${forecast == null ? '' : ' · Open-Meteo.com'}';
    return Semantics(
      button: true,
      label: summary,
      child: Tooltip(
        excludeFromSemantics: true,
        message: summary,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: _showDetails,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Ink(
                decoration: ShapeDecoration(
                  color: colors.surfaceContainerLowest.withValues(alpha: .85),
                  shape: const StadiumBorder(),
                ),
                child: ExcludeSemantics(
                  child: Container(
                    constraints: const BoxConstraints(
                      minHeight: 32,
                      minWidth: 64,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          sunny
                              ? Icons.wb_sunny_rounded
                              : fresh
                              ? _icon(
                                  forecast!.sky,
                                  daylight: forecast.daylight,
                                )
                              : Icons.cloud_outlined,
                          size: 20,
                          color: sunny
                              ? const Color(0xFFFFB54C)
                              : colors.primary,
                        ),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            fresh
                                ? '${forecast!.temperature.round()}°'
                                : forecast == null
                                ? '天气'
                                : '过期',
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: colors.onSurface,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    if (widget.compact) {
      return ListenableBuilder(listenable: _service, builder: _compact);
    }
    return Material(
      color: colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: _showDetails,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 9, 10, 9),
          child: ListenableBuilder(
            listenable: _service,
            builder: (context, _) {
              final forecast = _service.forecastAt(widget.now);
              final fresh = forecast?.freshAt(widget.now) == true;
              final day = forecast?.days.first;
              final summary = forecast == null
                  ? '校园天气'
                  : '${fresh ? '福州' : '已过期'} · ${forecast.sky.label} ${forecast.temperature.round()}°';
              return LayoutBuilder(
                builder: (context, constraints) {
                  final large =
                      constraints.maxWidth <
                      235 * MediaQuery.textScalerOf(context).scale(12) / 12;
                  return Row(
                    children: [
                      IconBadge(
                        icon: _icon(
                          forecast?.sky,
                          daylight: forecast?.daylight ?? true,
                        ),
                        size: 36,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              summary,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall,
                            ),
                            Text(
                              forecast == null
                                  ? (_service.busy ? '正在更新…' : '暂不可用，点按重试')
                                  : fresh
                                  ? '${_range(day!)}${_rain(day.rain)}'
                                  : '${_stamp(forecast)} · 缓存',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                            if (large && forecast != null)
                              const WeatherSourceLink(),
                          ],
                        ),
                      ),
                      if (!large && forecast != null)
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: constraints.maxWidth * .4,
                          ),
                          child: const WeatherSourceLink(),
                        ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 20,
                        color: colors.onSurfaceVariant,
                      ),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }
}

String _range(ForecastDay day) => '${day.low.round()}°–${day.high.round()}°';
String _rain(int? value) => value == null ? '' : ' · 降水 $value%';
String _stamp(CampusForecast data) =>
    '${data.observedAt.month}/${data.observedAt.day} ${weatherTime(data.observedAt)}';
IconData _icon(Sky? sky, {bool daylight = true}) => switch (sky) {
  Sky.clear || Sky.mostlyClear =>
    daylight ? Icons.wb_sunny_outlined : Icons.nightlight_outlined,
  Sky.fog => Icons.foggy,
  Sky.rain ||
  Sky.showers ||
  Sky.drizzle ||
  Sky.heavyRain => Icons.umbrella_outlined,
  Sky.freezingRain || Sky.snow => Icons.ac_unit_rounded,
  Sky.storm => Icons.thunderstorm_outlined,
  _ => Icons.cloud_outlined,
};

class _ForecastSheet extends StatelessWidget {
  const _ForecastSheet({
    required this.forecast,
    required this.now,
    required this.agenda,
    required this.busy,
    required this.failed,
    required this.refresh,
  });
  final CampusForecast? forecast;
  final DateTime now;
  final TodayAgenda? agenda;
  final bool busy;
  final bool failed;
  final VoidCallback? refresh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final data = forecast;
    final fresh = data?.freshAt(now) == true;
    final tips = data == null
        ? const <String>[]
        : weatherAdvice(data, now, agenda);
    final hours = data?.hours.where((h) => h.time.isAfter(now)).take(6);
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PageHeader(
              title: '校园天气',
              actions: [
                IconButton(
                  tooltip: '刷新天气',
                  onPressed: refresh,
                  icon: const Icon(Icons.refresh_rounded),
                ),
                const CloseButton(),
              ],
            ),
            Text('福州 · 闽侯上街大学城学府南路 68 号附近', style: theme.textTheme.bodySmall),
            const SizedBox(height: 12),
            if (data == null) ...[
              Text(busy ? '正在更新天气…' : '天气暂不可用，请检查网络后重试。'),
              if (!busy)
                TextButton(onPressed: refresh, child: const Text('重试')),
            ] else ...[
              Text(
                '${data.temperature.round()}°C  ${data.sky.label}',
                style: theme.textTheme.headlineMedium,
              ),
              if (!fresh) Text('缓存已过期 · ${_stamp(data)}\n更新后再查看预报和课程建议。'),
              if (busy)
                const Text('正在更新天气…')
              else if (failed)
                const Text('更新失败，已保留上次天气。'),
              if (fresh) ...[
                Text(
                  '${_stamp(data)} 实况 · 北京时间',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 14,
                  runSpacing: 4,
                  children: [
                    if (data.feelsLike != null)
                      Text('体感 ${data.feelsLike!.round()}°'),
                    if (data.humidity != null) Text('湿度 ${data.humidity}%'),
                    if (data.wind != null)
                      Text('风速 ${data.wind!.round()} km/h'),
                  ],
                ),
                const Divider(height: 28),
                for (final (index, day) in data.days.indexed)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Icon(_icon(day.sky), size: 18),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            '${index == 0 ? '今天' : '明天'} · ${day.sky.label}   ${_range(day)}${_rain(day.rain)}',
                          ),
                        ),
                      ],
                    ),
                  ),
                if (hours != null && hours.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final hour in hours)
                          Padding(
                            padding: const EdgeInsets.only(right: 16),
                            child: Column(
                              children: [
                                Text(
                                  '${hour.time.day != now.day ? '明' : ''}${weatherTime(hour.time)}',
                                  style: theme.textTheme.bodySmall,
                                ),
                                const SizedBox(height: 4),
                                Icon(
                                  _icon(
                                    hour.sky,
                                    daylight:
                                        hour.time.hour >= 6 &&
                                        hour.time.hour < 18,
                                  ),
                                  size: 20,
                                  semanticLabel: hour.sky.label,
                                ),
                                Text('${hour.temperature.round()}°'),
                                Text(
                                  hour.rain == null ? '—' : '${hour.rain}%',
                                  style: theme.textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                if (tips.isNotEmpty) ...[
                  const Divider(height: 28),
                  const SectionLabel(text: '课程与出行建议'),
                  for (final tip in tips)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(tip),
                    ),
                ],
              ],
            ],
            const SizedBox(height: 12),
            const Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('天气数据来自'),
                WeatherSourceLink(),
                WeatherSourceLink(license: true),
              ],
            ),
            Text('温度取整，建议由本机结合课表生成。', style: theme.textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}

class WeatherSourceLink extends StatelessWidget {
  const WeatherSourceLink({super.key, this.license = false});
  final bool license;

  Future<void> _open(BuildContext context) async {
    const channel = MethodChannel('newclass/native');
    final url = license
        ? 'https://creativecommons.org/licenses/by/4.0/'
        : 'https://open-meteo.com/';
    try {
      if (await channel.invokeMethod<bool>('openWeatherSource', {
            'license': license,
          }) ==
          true) {
        return;
      }
    } on PlatformException {
      // Fall back to a copyable URL on platforms without an external browser.
    } on MissingPluginException {
      // Portable builds can still show the attribution.
    }
    var message = url;
    try {
      await Clipboard.setData(ClipboardData(text: url));
      message = '已复制 $url';
    } catch (_) {}
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: () => _open(context),
    style: TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      minimumSize: const Size(0, 40),
      textStyle: Theme.of(context).textTheme.labelSmall,
    ),
    child: Text(license ? 'CC BY 4.0' : 'Open-Meteo.com'),
  );
}
