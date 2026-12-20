import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/ios_widgets.dart';
import '../../core/widgets/widget_bridge.dart';
import '../../core/widgets/widget_data.dart';
import '../../theme/appearance.dart';
import '../../theme/palette.dart';
import 'widget_settings_page.dart';

const _combined = 'CombinedWidgetProvider';
const _prefix = '${WidgetPublisher.androidPackage}.widget';
const _paletteKey = 'widget_palette';
const _opacityKey = 'widget_opacity';
const _tomorrowKey = 'widget_show_tomorrow';
const _secondsKey = 'widget_countdown_seconds';

// Store color and mode together so a launcher refresh never sees a partial
// selection. Legacy unprefixed names are fixed light colors, 'dark' is cream.
({AppPalette? palette, ThemeMode mode}) _readPalette(String? key) {
  if (key == 'dark') return (palette: AppPalette.cream, mode: ThemeMode.dark);
  final parts = key?.split(':');
  return switch (parts) {
    ['auto', final name] => (
      palette: AppPalette.lookup(name),
      mode: ThemeMode.system,
    ),
    ['dark', final name] => (
      palette: AppPalette.lookup(name),
      mode: ThemeMode.dark,
    ),
    _ => (palette: AppPalette.lookup(key), mode: ThemeMode.light),
  };
}

typedef WidgetPreviewColors = ({
  Color paper,
  Color header,
  Color ink,
  Color accent,
  Color muted,
  String label,
  Brightness brightness,
  int opacity,
  bool original,
});

extension WidgetWallpaper on WidgetPreviewColors {
  LinearGradient get wallpaper => LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: brightness == Brightness.dark
        ? const [Color(0xff304355), Color(0xff56435c)]
        : const [Color(0xffb4d4dc), Color(0xffead5c5)],
  );
}

typedef _Look = ({AppPalette? palette, ThemeMode mode, int opacity});
final _look = ValueNotifier<_Look>((
  palette: null,
  mode: ThemeMode.light,
  opacity: 100,
));

Brightness _brightness(BuildContext context, _Look look) =>
    switch (look.palette == null ? ThemeMode.system : look.mode) {
      ThemeMode.system => MediaQuery.platformBrightnessOf(context),
      ThemeMode.light => Brightness.light,
      ThemeMode.dark => Brightness.dark,
    };

Future<void>? _loading;
Future<void> _loadLook() =>
    _loading ??= _readLook().whenComplete(() => _loading = null);

Future<void> _readLook() async {
  final previous = _look.value;
  try {
    final (key, opacity) = await (
      HomeWidget.getWidgetData<String>(_paletteKey),
      HomeWidget.getWidgetData<int>(_opacityKey),
    ).wait;
    if (_look.value != previous) return;
    final saved = _readPalette(key);
    _look.value = (
      palette: saved.palette,
      mode: saved.mode,
      opacity: (opacity ?? 100).clamp(0, 100),
    );
  } catch (_) {
    // Preview the default when the launcher plugin is unavailable.
  }
}

/// The individual previews can enter the viewport before WidgetPreferences.
class WidgetPreviewBuilder extends StatefulWidget {
  const WidgetPreviewBuilder({super.key, required this.builder});
  final Widget Function(BuildContext context, WidgetPreviewColors colors)
  builder;

  @override
  State<WidgetPreviewBuilder> createState() => _WidgetPreviewBuilderState();
}

class _WidgetPreviewBuilderState extends State<WidgetPreviewBuilder> {
  @override
  void initState() {
    super.initState();
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) _loadLook();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_look, appPalette]),
    builder: (context, _) {
      final look = _look.value;
      final brightness = _brightness(context, look);
      final palette =
          look.palette ??
          AppPalette.lookup(appPalette.value) ??
          AppPalette.cream;
      final colors = palette.colors(brightness);
      final alpha = look.opacity * 255 ~/ 100;
      return widget.builder(context, (
        paper: colors.paper.withAlpha(alpha),
        header: colors.header.withAlpha(alpha),
        ink: colors.ink,
        muted: colors.muted,
        accent: colors.accent,
        label: palette.label,
        brightness: brightness,
        opacity: look.opacity,
        original:
            look.palette == null &&
            palette == AppPalette.cream &&
            look.opacity == 100,
      ));
    },
  );
}

class WidgetPreferences extends StatefulWidget {
  const WidgetPreferences({super.key});

  @override
  State<WidgetPreferences> createState() => _WidgetPreferencesState();
}

class _WidgetPreferencesState extends State<WidgetPreferences> {
  AppPalette? get _palette => _look.value.palette;
  ThemeMode get _mode => _look.value.mode;
  int get _opacity => _look.value.opacity;
  bool _tomorrow = true;
  bool _seconds = false;
  bool _ready = false;

  bool get _android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    if (_android) _load();
  }

  Future<void> _load() async {
    try {
      final (_, tomorrow, seconds) = await (
        _loadLook(),
        HomeWidget.getWidgetData<bool>(_tomorrowKey),
        HomeWidget.getWidgetData<bool>(_secondsKey),
      ).wait;
      if (!mounted) return;
      setState(() {
        _tomorrow = tomorrow ?? true;
        _seconds = seconds ?? false;
        _ready = true;
      });
    } catch (_) {
      // An unavailable widget plugin must not prevent opening Settings.
      if (mounted) setState(() => _ready = true);
    }
  }

  Future<void> _save<T>(String key, T value) async {
    try {
      if (await HomeWidget.saveWidgetData<T>(key, value) != true) {
        throw StateError('无法保存桌面组件设置');
      }
      await refreshAppearanceWidgets();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('组件设置未能生效，请重试')));
      await _load();
    }
  }

  void _select(AppPalette? palette, ThemeMode mode) {
    setState(() {
      _look.value = (palette: palette, mode: mode, opacity: _opacity);
    });
    final key = palette == null
        ? 'system'
        : switch (mode) {
            ThemeMode.light => palette.name,
            ThemeMode.dark => 'dark:${palette.name}',
            ThemeMode.system => 'auto:${palette.name}',
          };
    _save(_paletteKey, key);
  }

  Future<void> _pin() async {
    final requested = await requestWidgetPin(
      provider: _combined,
      qualifiedProvider: '$_prefix.$_combined',
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          requested
              ? '已请求添加校园综合组件，若未弹窗请检查桌面快捷方式权限'
              : '长按桌面空白处，选择「小部件 → newclass → 校园综合」手动添加',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (IOSWidgetBridge.isIOS) {
      return Card(
        child: ListTile(
          leading: const Icon(Icons.widgets_outlined),
          title: const Text('桌面组件'),
          subtitle: const Text('查看添加方法和可用组件'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const WidgetSettingsPage()),
          ),
        ),
      );
    }
    if (!_android) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final brightness = _brightness(context, _look.value);
    return Material(
      color: scheme.surfaceContainerLowest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: scheme.onSurface.withValues(alpha: 0.10)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('校园综合 · 4×2', style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            WidgetPreviewBuilder(
              builder: (context, colors) =>
                  _CombinedPreview(colors: colors, tomorrow: _tomorrow),
            ),
            const SizedBox(height: 6),
            FilledButton.tonalIcon(
              onPressed: _pin,
              icon: const Icon(Icons.add_rounded),
              label: const Text('添加校园综合组件'),
            ),
            const Divider(height: 24),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.widgets_outlined),
              title: const Text('更多组件与单独设置'),
              subtitle: const Text('下一节课、完整周课表、校园天气、字号、圆角和图片'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const WidgetSettingsPage(),
                  ),
                );
                if (mounted) await _load();
              },
            ),
            const Divider(height: 24),
            Text('桌面组件的默认外观', style: theme.textTheme.titleSmall),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              children: [
                ChoiceChip(
                  selected: _palette == null,
                  label: const Text('跟随应用'),
                  avatar: const Icon(Icons.palette_outlined, size: 18),
                  onSelected: !_ready ? null : (_) => _select(null, _mode),
                ),
                for (final p in AppPalette.values)
                  ChoiceChip(
                    selected: _palette == p,
                    label: Text(p.shortLabel),
                    avatar: CircleAvatar(
                      backgroundColor: p.colors(brightness).accent,
                    ),
                    onSelected: !_ready ? null : (_) => _select(p, _mode),
                  ),
              ],
            ),
            if (_palette != null)
              Wrap(
                spacing: 6,
                children: [
                  for (final (mode, label) in const [
                    (ThemeMode.light, '浅色'),
                    (ThemeMode.dark, '深色'),
                    (ThemeMode.system, '跟随系统'),
                  ])
                    ChoiceChip(
                      selected: _mode == mode,
                      label: Text(label),
                      onSelected: !_ready
                          ? null
                          : (_) => _select(_palette, mode),
                    ),
                ],
              ),
            const SizedBox(height: 6),
            Text('背景透明度 · ${100 - _opacity}%'),
            Slider(
              value: (100 - _opacity).toDouble(),
              max: 100,
              divisions: 20,
              label: '${100 - _opacity}%',
              onChanged: !_ready
                  ? null
                  : (value) {
                      setState(() {
                        _look.value = (
                          palette: _palette,
                          mode: _mode,
                          opacity: 100 - value.round(),
                        );
                      });
                    },
              onChangeEnd: (value) => _save(_opacityKey, 100 - value.round()),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('自动切换到明日课表'),
              subtitle: const Text('今天没有剩余课程且明天有课时显示'),
              value: _tomorrow,
              onChanged: !_ready
                  ? null
                  : (value) {
                      setState(() => _tomorrow = value);
                      _save(_tomorrowKey, value);
                    },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('秒级倒计时'),
              subtitle: Text(
                _seconds ? '由手机桌面计时，若剩余时间异常请关闭' : '显示上下课时刻和预计剩余时间，省电模式下刷新可能延迟',
              ),
              value: _seconds,
              onChanged: !_ready
                  ? null
                  : (value) {
                      setState(() => _seconds = value);
                      _save(_secondsKey, value);
                    },
            ),
          ],
        ),
      ),
    );
  }
}

class _CombinedPreview extends StatelessWidget {
  const _CombinedPreview({required this.colors, required this.tomorrow});

  final WidgetPreviewColors colors;
  final bool tomorrow;

  @override
  Widget build(BuildContext context) {
    final paper = colors.paper;
    final header = colors.header;
    final accent = colors.accent;
    final ink = colors.ink;
    final muted = TextStyle(color: colors.muted);
    final dark = colors.brightness == Brightness.dark;
    Widget panel(List<Widget> children) => Material(
      color: paper,
      borderRadius: BorderRadius.circular(22),
      clipBehavior: Clip.antiAlias,
      child: DefaultTextStyle(
        style: TextStyle(color: ink, fontSize: 12, height: 1.25),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
    const bold = TextStyle(fontWeight: FontWeight.bold, fontSize: 15);
    return Semantics(
      label:
          '校园综合组件示例，${colors.label}配色，${dark ? '深色' : '浅色'}，背景透明度 ${100 - colors.opacity}%',
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          gradient: colors.wallpaper,
        ),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: FittedBox(
            child: MediaQuery.withNoTextScaling(
              child: SizedBox(
                width: 322,
                height: 138,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      flex: 11,
                      child: panel([
                        Container(
                          color: header,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      tomorrow ? '明日课表' : '今日课表',
                                      style: bold,
                                    ),
                                    Text(
                                      tomorrow ? '周二 · 共 2 节' : '周一 · 余 1 节',
                                    ),
                                  ],
                                ),
                              ),
                              Icon(Icons.menu_book_rounded, color: accent),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 5, 10, 4),
                          child: Text(
                            tomorrow ? '距上课 10:34:12' : '距下课 24:12',
                            style: TextStyle(color: accent),
                          ),
                        ),
                        Container(
                          margin: const EdgeInsets.symmetric(horizontal: 9),
                          padding: const EdgeInsets.all(4),
                          color: tomorrow ? null : header,
                          child: Row(
                            children: [
                              Text(tomorrow ? '08:00\n09:40' : '14:00\n15:40'),
                              Container(
                                width: 3,
                                height: 25,
                                margin: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                ),
                                color: accent,
                              ),
                              const Flexible(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text('高等数学\n教学楼 302'),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 4, 0, 0),
                          child: Text('12:10 同步', style: muted),
                        ),
                      ]),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      flex: 9,
                      child: panel([
                        Padding(
                          padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
                          child: Row(
                            children: [
                              Icon(Icons.bolt_rounded, color: accent, size: 18),
                              const Text('宿舍电量', style: bold),
                              const Spacer(),
                              Icon(
                                Icons.refresh_rounded,
                                size: 16,
                                color: accent,
                              ),
                            ],
                          ),
                        ),
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 12),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text.rich(
                              TextSpan(
                                children: [
                                  TextSpan(
                                    text: '38.62 ',
                                    style: TextStyle(
                                      fontSize: 31,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  TextSpan(text: '度'),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 2, 0, 5),
                          child: Text('12:10 查询', style: muted),
                        ),
                        const Padding(
                          padding: EdgeInsets.only(left: 12),
                          child: Text('学生公寓\n3 楼 · 305'),
                        ),
                      ]),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
