import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/schedule/today_agenda.dart';
import '../launch/orbit_period.dart';

/// Uses the agenda's clock so resuming the app and minute ticks stay in sync.
class LessonCountdown extends StatelessWidget {
  const LessonCountdown({
    super.key,
    required this.lesson,
    required this.now,
    required this.onTap,
    required this.onLongPress,
  });

  final AgendaLesson lesson;
  final DateTime now;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final course = lesson.course;
    final active = lesson.status == LessonStatus.active;
    final minutes = lesson.minutesLeft!;
    final remaining = [
      if (minutes >= 60) '${minutes ~/ 60} 小时',
      if (minutes % 60 != 0) '${minutes % 60} 分钟',
    ].join(' ');
    final time = course.timeRange
        .split('-')
        .map((part) => part.trim())
        .join(' – ');
    final scaler = MediaQuery.textScalerOf(context);

    return LayoutBuilder(
      builder: (context, bounds) {
        final width = bounds.maxWidth;
        final compact = width < scaler.scale(16) * 19;
        final inset = compact ? 14.0 : 18.0;
        // Reserve clear sky when the room label may reach the lit windows.
        final longRoom =
            course.room.length * scaler.scale(15) + 42 > width * .60;
        final largeText = scaler.scale(16) > 19;
        return _LakePanel(
          now: now,
          width: width,
          moreSky:
              longRoom ||
              largeText ||
              course.name.length * scaler.scale(24) > width * .74,
          child: InkWell(
            onTap: onTap,
            onLongPress: onLongPress,
            enableFeedback: false,
            child: Padding(
              padding: EdgeInsets.fromLTRB(inset, 15, inset, 17),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _header(active, remaining),
                  const SizedBox(height: 10),
                  RichText(
                    textScaler: scaler,
                    text: TextSpan(
                      text: course.name,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        color: Colors.white,
                        fontSize: compact ? 21 : 24,
                        height: 1.25,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  _detail(Icons.schedule_rounded, time),
                  const SizedBox(height: 5),
                  _detail(
                    course.room.isEmpty
                        ? Icons.class_outlined
                        : Icons.location_on_outlined,
                    course.room.isEmpty ? course.periodLabel : course.room,
                    room: true,
                  ),
                  // Reserve the same strip of lake before and during class.
                  SizedBox(
                    height: longRoom
                        ? 78
                        : largeText
                        ? 62
                        : 46,
                  ),
                  SizedBox(
                    height: 6,
                    width: math.min(220.0, width * .44),
                    child: lesson.progress == null
                        ? null
                        : LinearProgressIndicator(
                            value: lesson.progress,
                            minHeight: 6,
                            borderRadius: BorderRadius.circular(6),
                            color: Colors.white,
                            backgroundColor: const Color(0x66FFFFFF),
                            semanticsLabel: '课程进度',
                          ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _header(bool active, String remaining) => SizedBox(
    width: double.infinity,
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 6,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.circle, size: 10, color: Color(0xFFFFD447)),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                active ? '进行中' : '下一节',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                ),
              ),
            ),
          ],
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: const ShapeDecoration(
            color: Color(0x66102C62),
            shape: StadiumBorder(side: BorderSide(color: Color(0xD9FFFFFF))),
          ),
          child: Text(
            '$remaining后${active ? '下课' : '上课'}',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14,
              height: 9 / 7,
              fontWeight: FontWeight.w600,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    ),
  );

  Widget _detail(IconData icon, String label, {bool room = false}) => Row(
    children: [
      Icon(icon, size: 18, color: Colors.white),
      const SizedBox(width: 7),
      Flexible(
        child: Text(
          label,
          style: TextStyle(
            fontSize: room ? 15 : 16,
            height: 1.375,
            fontWeight: FontWeight.w500,
            color: Colors.white,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
      if (room)
        const Icon(Icons.chevron_right_rounded, size: 16, color: Colors.white),
    ],
  );
}

/// Remains visible without inventing a countdown when there is no focus lesson.
class CampusDaySummary extends StatelessWidget {
  const CampusDaySummary({
    super.key,
    required this.now,
    required this.title,
    this.detail,
    this.onTap,
  });

  final DateTime now;
  final String title;
  final String? detail;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final scale = MediaQuery.textScalerOf(context);
      final narrow = bounds.maxWidth < 310;
      final fontSize = narrow ? 18.0 : 21.0;
      final large =
          scale.scale(fontSize) * title.length + 36 > bounds.maxWidth * .8;
      final content = Padding(
        padding: EdgeInsets.fromLTRB(18, 18, 18, detail == null ? 100 : 76),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: TextStyle(
                color: Colors.white,
                fontSize: fontSize,
                height: 1.3,
                fontWeight: FontWeight.bold,
              ),
            ),
            if (detail case final label?) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  const Icon(
                    Icons.event_outlined,
                    size: 17,
                    color: Colors.white,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      label,
                      style: const TextStyle(
                        color: Colors.white,
                        height: 1.4,
                        fontWeight: FontWeight.w500,
                        fontSize: 14,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  if (onTap != null)
                    const Icon(
                      Icons.chevron_right_rounded,
                      size: 17,
                      color: Colors.white,
                    ),
                ],
              ),
            ],
          ],
        ),
      );
      return _LakePanel(
        now: now,
        width: bounds.maxWidth,
        moreSky: large,
        summary: true,
        child: onTap == null
            ? content
            : InkWell(onTap: onTap, enableFeedback: false, child: content),
      );
    },
  );
}

class _LakePanel extends StatelessWidget {
  const _LakePanel({
    required this.now,
    required this.width,
    required this.moreSky,
    required this.child,
    this.summary = false,
  });

  final DateTime now;
  final double width;
  final bool moreSky;
  final bool summary;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final night =
        Theme.of(context).brightness == Brightness.dark ||
        OrbitPeriod.useNightScene(now);
    return ClipRRect(
      // 硬边裁剪免 AA 遮罩层，滚动时不逐帧走离屏合成。
      clipBehavior: Clip.hardEdge,
      borderRadius: BorderRadius.circular(22),
      child: Stack(
        children: [
          Positioned.fill(
            child: RepaintBoundary(
              child: _CampusLake(
                night: night,
                width: width,
                moreSky: moreSky,
                summary: summary,
              ),
            ),
          ),
          Material(type: MaterialType.transparency, child: child),
        ],
      ),
    );
  }
}

class _CampusLake extends StatelessWidget {
  const _CampusLake({
    required this.night,
    required this.summary,
    required this.width,
    required this.moreSky,
  });

  final bool night;
  final bool summary;
  final double width;
  final bool moreSky;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    final sky =
        primary == const Color(0xFF3463DB) ||
        primary == const Color(0xFFAFC7FF);
    final blue = night ? const Color(0xFF051E59) : const Color(0xFF075ECC);
    final top = sky ? blue : Color.lerp(blue, primary, night ? .2 : .38)!;
    final ink = Color.lerp(top, const Color(0xFF021438), .62)!;
    // Anchor the shore to the bottom. Extra height from wrapping text becomes
    // sky, so the campus never stretches vertically with accessibility fonts.
    final artWidth = math.min(width, summary ? 340.0 : 390.0);
    final clear = top.withValues(alpha: 0);
    return Container(
      color: top,
      alignment: Alignment.bottomRight,
      padding: EdgeInsets.only(top: summary ? 0 : 30),
      foregroundDecoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            ink.withValues(alpha: night ? .32 : .48),
            ink.withValues(alpha: night ? .28 : .52),
            ink.withValues(alpha: 0),
          ],
          stops: const [0, .46, .91],
        ),
      ),
      child: Container(
        width: artWidth,
        height: artWidth / 2,
        foregroundDecoration: width <= artWidth
            ? null
            : BoxDecoration(
                gradient: LinearGradient(
                  colors: [top, clear],
                  end: const Alignment(-.4, 0),
                ),
              ),
        child: Container(
          decoration: BoxDecoration(
            image: DecorationImage(
              // 卡片最宽约 390dp，780px 解码足够，省老机型内存与栅格。
              image: ResizeImage(
                AssetImage(
                  night ? 'assets/xiehe_night.webp' : 'assets/xiehe_day.webp',
                ),
                width: 780,
              ),
              fit: BoxFit.fill,
              filterQuality: FilterQuality.low,
            ),
          ),
          foregroundDecoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                top,
                top.withValues(alpha: moreSky ? .8 : 0),
                clear,
              ],
              stops: moreSky ? const [0, .47, .68] : const [0, .14, 1],
            ),
          ),
        ),
      ),
    );
  }
}
