import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/storage/settings_store.dart';
import '../../theme/app_background.dart';
import '../../theme/appearance.dart';
import '../../theme/background_settings.dart';
import '../../theme/palette.dart';
import '../schedule/schedule_export.dart';
import 'wallpaper_painter.dart';

class WallpaperPage extends StatefulWidget {
  const WallpaperPage({super.key});

  @override
  State<WallpaperPage> createState() => _WallpaperPageState();
}

class _WallpaperPageState extends State<WallpaperPage> {
  BackgroundPhoto? _photo = appBackground.value.photo?.clone();
  BackgroundStyle _style = appBackground.value.style;
  WallpaperTarget? _target;
  int? _week;
  bool _busy = false;
  bool _changed = false;
  final _supported =
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows || defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  void dispose() {
    _photo?.image.dispose();
    super.dispose();
  }

  void _message(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } on MissingPluginException {
      _message('当前设备暂不支持此操作');
    } on PlatformException catch (error) {
      _message(error.message ?? '操作失败，请重试');
    } catch (_) {
      _message('图片处理或保存失败，请重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _update(BackgroundStyle style) => setState(() {
    _style = style;
    _changed = true;
  });

  void _replace(BackgroundPhoto? photo) {
    _photo?.image.dispose();
    _photo = photo;
    _update(_style.copyWith(enabled: photo != null, x: .5, y: .5, zoom: 1));
  }

  Future<void> _pick() => _run(() async {
    final photo = await BackgroundPhoto.pick();
    if (photo == null) return;
    if (!mounted) return photo.image.dispose();
    _replace(photo);
  });

  Future<void> _apply() => _run(() async {
    final cleaned = await saveAppBackground(
      BackgroundSettings(photo: _photo, style: _style),
    );
    if (!mounted) return;
    _photo?.image.dispose();
    _photo = appBackground.value.photo?.clone();
    _changed = false;
    if (!cleaned) return _message('设置已生效，但未能删除旧背景文件');
    _message(
      _photo == null
          ? '已移除应用背景'
          : _style.enabled
          ? '已应用背景'
          : '已停用背景，图片仍保留在应用内',
    );
  });

  Future<void> _export(WallpaperPainter painter, Size size) => _run(() async {
    final bytes = await scheduleWallpaperImage(painter, size);
    if (!mounted) return;
    final name = '第${painter.week}周课表-${painter.target.label}壁纸.png';
    final saved = await saveScheduleExport(name, bytes);
    _message(saved ? '已保存${painter.target.label}壁纸，可在系统设置中使用' : '已取消保存');
  });

  Widget _slider(
    String title,
    String value,
    double position,
    double min,
    double max,
    ValueChanged<double> onChanged,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text('$title · $value'),
      Slider(
        value: position,
        min: min,
        max: max,
        label: value,
        divisions: ((max - min) * (max == 20 ? 1 : 100)).round(),
        semanticFormatterCallback: (_) => value,
        onChanged: onChanged,
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final store = context.watch<SettingsStore>();
    final data = store.schedule;
    final week = (_week ?? store.currentWeek(DateTime.now())).clamp(
      1,
      store.maxWeek,
    );
    final size = wallpaperSize(MediaQuery.sizeOf(context));
    final theme = Theme.of(context);
    final palette = AppPalette.lookup(appPalette.value) ?? AppPalette.cream;
    final target = _target;
    final photo = _photo;
    final painter = target == null || data == null
        ? null
        : WallpaperPainter(
            target: target,
            data: data,
            start: store.editingSemesterStart,
            week: week,
            palette: palette,
            mode: theme.brightness,
            photo: photo,
            style: _style,
          );
    final crop = photo?.contrast(_style, size);
    final previewTheme = crop == null
        ? theme
        : backgroundTheme(theme, crop.mode, _style.opacity);
    final canExport =
        painter != null && data!.coursesFor(week: week).isNotEmpty;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('背景与课表壁纸')),
        body: SafeArea(
          child: AbsorbPointer(
            absorbing: _busy,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 620),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 6, 20, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 8,
                        children: [
                          ChoiceChip(
                            label: const Text('应用背景'),
                            selected: target == null,
                            onSelected: (_) => setState(() => _target = null),
                          ),
                          for (final mode in WallpaperTarget.values)
                            ChoiceChip(
                              label: Text(mode.label),
                              selected: target == mode,
                              onSelected: (_) => setState(() => _target = mode),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Center(
                        child: SizedBox(
                          height: (MediaQuery.sizeOf(context).height * .43)
                              .clamp(238.0, 460.0),
                          child: AspectRatio(
                            aspectRatio: size.aspectRatio,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(20),
                              child: _CropPreview(
                                photo: photo,
                                style: _style,
                                onChanged: _update,
                                child: painter != null
                                    ? CustomPaint(painter: painter)
                                    : ColoredBox(
                                        color: theme
                                            .colorScheme
                                            .surfaceContainerHigh,
                                        child: CustomPaint(
                                          painter: photo == null
                                              ? null
                                              : PhotoPainter(
                                                  photo,
                                                  _style,
                                                  crop!.veil,
                                                ),
                                          child: _AppSample(
                                            theme: previewTheme,
                                            hasSchedule: target == null,
                                          ),
                                        ),
                                      ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        target == null
                            ? '${palette.label} · ${crop?.mode == Brightness.dark
                                  ? '浅色文字'
                                  : crop == null
                                  ? '跟随系统'
                                  : '深色文字'}'
                            : '${size.width.toInt()} × ${size.height.toInt()} · ${target == WallpaperTarget.lock ? '顶部为时钟留白' : '底部为桌面图标留白'}',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall,
                      ),
                      if (target != null) ...[
                        if (data != null)
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              IconButton(
                                tooltip: '上一周',
                                onPressed: week > 1
                                    ? () => setState(() => _week = week - 1)
                                    : null,
                                icon: const Icon(Icons.chevron_left),
                              ),
                              Flexible(
                                child: Text(
                                  '第 $week 周',
                                  style: theme.textTheme.titleMedium,
                                ),
                              ),
                              IconButton(
                                tooltip: '下一周',
                                onPressed: week < store.maxWeek
                                    ? () => setState(() => _week = week + 1)
                                    : null,
                                icon: const Icon(Icons.chevron_right),
                              ),
                            ],
                          ),
                        Text(
                          data == null
                              ? '请先同步课表或添加课程'
                              : !canExport
                              ? '这周没有课程，请切换周次'
                              : '仅导出课名、地点和节次时间，长文字可能省略。',
                          textAlign: TextAlign.center,
                        ),
                      ],
                      const SizedBox(height: 10),
                      if (!_supported)
                        const Text('系统选图和保存壁纸仅在 Android 和 iOS 上可用。'),
                      Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: _supported ? _pick : null,
                            icon: const Icon(Icons.photo_outlined),
                            label: Text(photo == null ? '选择图片' : '更换图片'),
                          ),
                          if (photo != null)
                            TextButton(
                              onPressed: () => _replace(null),
                              child: const Text('移除图片'),
                            ),
                        ],
                      ),
                      if (photo != null) ...[
                        if (target == null)
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('启用应用背景'),
                            subtitle: const Text('关闭后保留私有图片，仍可用于制作壁纸。'),
                            value: _style.enabled,
                            onChanged: (v) =>
                                _update(_style.copyWith(enabled: v)),
                          ),
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            const Text('拖动或双指缩放预览以裁剪'),
                            TextButton(
                              onPressed: () => _update(
                                _style.copyWith(x: .5, y: .5, zoom: 1),
                              ),
                              child: const Text('重置裁剪'),
                            ),
                          ],
                        ),
                        _slider(
                          '缩放',
                          '${_style.zoom.toStringAsFixed(2)} 倍',
                          _style.zoom,
                          1,
                          4,
                          (v) => _update(_style.copyWith(zoom: v)),
                        ),
                        _slider(
                          '背景亮度',
                          '${(_style.brightness * 100).round()}%',
                          _style.brightness,
                          -1,
                          1,
                          (v) => _update(_style.copyWith(brightness: v)),
                        ),
                        _slider(
                          '背景模糊',
                          '${_style.blur.round()}',
                          _style.blur,
                          0,
                          20,
                          (v) => _update(_style.copyWith(blur: v)),
                        ),
                      ],
                      if (photo != null || target != null)
                        _slider(
                          '卡片透明度',
                          '${((1 - _style.opacity) * 100).round()}%',
                          1 - _style.opacity,
                          0,
                          1,
                          (v) => _update(_style.copyWith(opacity: 1 - v)),
                        ),
                      Text(
                        target == null
                            ? '图片仅保存在应用内，文字颜色随背景明暗自动调整。点击应用后生效。'
                            : '导出使用当前预览，不会更改应用背景。',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        bottomNavigationBar: SafeArea(
          top: false,
          minimum: const EdgeInsets.fromLTRB(20, 8, 20, 12),
          child: _busy
              ? const SizedBox(
                  height: 50,
                  child: Center(child: CircularProgressIndicator()),
                )
              : target == null
              ? FilledButton(
                  onPressed: _changed ? _apply : null,
                  child: const Text('应用背景设置'),
                )
              : FilledButton.icon(
                  onPressed: _supported && canExport
                      ? () => _export(painter, size)
                      : null,
                  icon: const Icon(Icons.download_rounded),
                  label: Text('导出${target.label}壁纸'),
                ),
        ),
      ),
    );
  }
}

class _CropPreview extends StatefulWidget {
  const _CropPreview({
    required this.photo,
    required this.style,
    required this.onChanged,
    required this.child,
  });
  final BackgroundPhoto? photo;
  final BackgroundStyle style;
  final ValueChanged<BackgroundStyle> onChanged;
  final Widget child;
  @override
  State<_CropPreview> createState() => _CropPreviewState();
}

class _CropPreviewState extends State<_CropPreview> {
  late BackgroundStyle _start;
  late Offset _origin;
  @override
  Widget build(BuildContext context) {
    final photo = widget.photo;
    if (photo == null) return widget.child;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onScaleStart: (details) {
        _start = widget.style;
        _origin = details.localFocalPoint;
      },
      onScaleUpdate: (details) => widget.onChanged(
        _start.transform(
          photo.size,
          context.size!,
          _origin,
          details.localFocalPoint,
          details.scale,
        ),
      ),
      child: widget.child,
    );
  }
}

class _AppSample extends StatelessWidget {
  const _AppSample({required this.theme, required this.hasSchedule});
  final ThemeData theme;
  final bool hasSchedule;
  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.contain,
    child: MediaQuery.withNoTextScaling(
      child: SizedBox(
        width: 340,
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                hasSchedule ? '今日课表' : '尚无课表',
                style: theme.textTheme.headlineSmall,
              ),
              const SizedBox(height: 16),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerLowest,
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(22),
                  child: Text(
                    hasSchedule ? '课程示例\n08:00 – 09:40' : '同步课表后预览',
                    style: theme.textTheme.titleLarge,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
