import '../../core/schedule/today_agenda.dart';
import 'weather_service.dart';

String weatherTime(DateTime time) =>
    '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';

final _sports = RegExp('体育|体能|篮球|足球|排球|网球|乒乓球|羽毛球|游泳|健美操|田径|武术|太极拳|瑜伽');

/// Summarise a full day, including tomorrow when there is no early lesson.
String? briefingWeather(
  CampusForecast? forecast,
  DateTime now, {
  required bool tomorrow,
}) {
  if (forecast == null || !forecast.freshAt(now)) return null;
  final day = tomorrow ? forecast.days.last : forecast.days.first;
  final tip = switch (day.sky) {
    Sky.storm => '留意雷雨',
    Sky.freezingRain || Sky.snow => '注意防滑保暖',
    Sky.fog => '有雾，提前出门',
    Sky.rain || Sky.heavyRain || Sky.drizzle || Sky.showers => '记得带伞',
    _ when (day.rain ?? 0) >= 50 => '记得带伞',
    _ when day.high >= 30 => '注意防晒补水',
    _ when day.low <= 10 => '出门多穿一层',
    _ => '留意天气变化',
  };
  return '${day.sky.label} ${day.low.round()}°–${day.high.round()}° · $tip';
}

/// Match campus hours locally. No course details are sent to Open-Meteo.
List<String> weatherAdvice(
  CampusForecast forecast,
  DateTime now,
  TodayAgenda? agenda,
) {
  if (!forecast.freshAt(now)) return const [];
  final tips = <String>[];
  final today = forecast.days.first;
  final tomorrow = forecast.days.last;
  final remaining =
      (agenda?.today ?? const <AgendaLesson>[])
          .where(
            (lesson) =>
                lesson.time != null &&
                lesson.time!.end > now.hour * 60 + now.minute,
          )
          .toList()
        ..sort((a, b) => a.time!.start.compareTo(b.time!.start));

  void suggest(String label, DateTime date, int minute, {bool sport = false}) {
    final at = date.add(Duration(minutes: minute));
    final hour = forecast.hours
        .where((h) => h.time == DateTime(at.year, at.month, at.day, at.hour))
        .firstOrNull;
    if (hour == null) return;
    final wet =
        (hour.rain ?? 0) >= 50 ||
        switch (hour.sky) {
          Sky.rain || Sky.heavyRain || Sky.drizzle || Sky.showers => true,
          _ => false,
        };
    final action = switch (hour.sky) {
      Sky.storm => '留意雷雨，避免户外活动',
      Sky.freezingRain || Sky.snow => '路面可能湿滑，注意防滑保暖',
      Sky.fog => '有雾，路上留出更多时间',
      _ when wet => sport ? '可能有雨，留意场地调整' : '可能有雨，记得带伞',
      _ when hour.temperature >= 30 => sport ? '运动前后记得补水，注意防暑' : '注意防晒补水',
      _ when hour.temperature <= 10 => sport ? '天冷，运动前充分热身' : '出门多穿一层',
      _ when sport => '运动前做好热身，带上水杯',
      _ when hour.temperature <= forecast.temperature - 5 => '比现在凉，带件外套',
      _ => '预计${hour.sky.label}',
    };
    final rain = hour.rain == null ? '' : ' · 降水 ${hour.rain}%';
    tips.add(
      '$label ${weatherTime(at)} · ${hour.temperature.round()}°$rain\n$action',
    );
  }

  final first = remaining
      .where((l) => l.time!.start > now.hour * 60 + now.minute)
      .firstOrNull;
  final sport = remaining
      .where((l) => _sports.hasMatch(l.course.name))
      .firstOrNull;
  if (first != null) {
    final isFirst = agenda!.today.every(
      (l) => l.time != null && l.time!.start >= first.time!.start,
    );
    final label = isFirst ? '今日首课' : '下节课';
    suggest(
      first == sport ? '$label · 体育课' : label,
      today.date,
      first.time!.start,
      sport: first == sport,
    );
  }
  if (sport != null && sport != first) {
    suggest('体育课', today.date, sport.time!.start, sport: true);
  }
  if (remaining.isNotEmpty) {
    final end = remaining
        .map((l) => l.time!.end)
        .reduce((a, b) => a > b ? a : b);
    if (end >= 18 * 60) suggest('晚课结束', today.date, end);
  }
  if (agenda?.earlyTomorrow == true) {
    final early = agenda!.tomorrow
        .map((l) => l.time?.start ?? 1440)
        .reduce((a, b) => a < b ? a : b);
    suggest('明天早八', tomorrow.date, early);
  }
  final drop = today.high - tomorrow.high;
  if (drop >= 5) tips.add('明天降温 · 最高温下降约 ${drop.round()}°\n今晚备好外套');
  return tips;
}
