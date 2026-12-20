import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/ios_widgets.dart';
import '../../core/widgets/widget_options.dart';
import '../../theme/appearance.dart';
import '../../theme/palette.dart';
import '../schedule/campus_cat.dart';

class WidgetSettingsPage extends StatefulWidget {
  const WidgetSettingsPage({super.key});

  @override
  State<WidgetSettingsPage> createState() => _WidgetSettingsPageState();
}

class _WidgetSettingsPageState extends State<WidgetSettingsPage>
    with WidgetsBindingObserver {
  List<WidgetInstance>? _instances;
  bool _failed = false;
  IOSWidgetStatus? _ios;
  int _request = 0;

  Future<void> _loadIOS() async {
    final request = ++_request;
    final status = await IOSWidgetBridge.status();
    if (!mounted || request != _request) return;
    setState(() => _ios = status);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    if (IOSWidgetBridge.isIOS) return _loadIOS();
    try {
      final values = await installedCampusWidgets();
      if (!mounted) return;
      setState(() {
        _instances = values;
        _failed = false;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _add(CampusWidget kind) async {
    final ok = await kind.pin();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? '已请求添加${kind.title}，确认后可在上方单独设置'
              : '长按桌面空白处，选择「小部件 → newclass → ${kind.title}」手动添加',
        ),
      ),
    );
    await _refresh();
  }

  Future<void> _edit(WidgetInstance? instance) async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => _WidgetEditor(instance)));
    await _refresh();
  }

  Widget _iosPage(BuildContext context) {
    final status = _ios;
    final title = Theme.of(context).textTheme.titleMedium;
    return Scaffold(
      appBar: AppBar(title: const Text('桌面组件')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            if (status == null)
              const LinearProgressIndicator()
            else if (!status.available) ...[
              Text('当前版本未启用组件扩展', style: title),
              const SizedBox(height: 8),
              const Text('桌面组件需要带有组件扩展及共享容器的版本。应用内功能可继续使用。'),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _refresh,
                  child: const Text('重新检查'),
                ),
              ),
            ] else ...[
              Text('添加到主屏幕', style: title),
              const SizedBox(height: 8),
              const Text(
                '长按主屏幕空白处，点「编辑」或「+」，选择「添加小组件」。搜索 newclass，左右滑动选择尺寸，再点「添加小组件」。',
              ),
              const Divider(height: 32),
              Text('可用组件', style: title),
              for (final kind in CampusWidget.values)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(kind.title),
                  subtitle: Text(switch (kind) {
                    CampusWidget.schedule => '今天剩余的课程，结束后显示明日课程',
                    CampusWidget.nextClass => '下一次上课的日期、时间和教室',
                    CampusWidget.week => '本周七天的课程安排',
                    CampusWidget.cat => '随课表和作息变化，点按进入猫咪小屋',
                    CampusWidget.weather => '协和校园气温、天气和降水概率',
                    CampusWidget.power => '寝室剩余电量和最近一次变化',
                    CampusWidget.combined => '课表与电量，大号组件还显示天气和待办',
                    CampusWidget.tasks => '按截止时间排列的未完成任务',
                    CampusWidget.countdown => '校历事件和自定义倒计时',
                  }),
                ),
              const Text('组件使用应用最近同步的数据，刷新时间由系统决定。天气来自 Open-Meteo，观测超过一天后隐藏。'),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (IOSWidgetBridge.isIOS) return _iosPage(context);
    final style = Theme.of(context).textTheme.titleMedium;
    return Scaffold(
      appBar: AppBar(
        title: const Text('桌面组件'),
        actions: [
          IconButton(
            onPressed: _refresh,
            icon: const Icon(Icons.refresh),
            tooltip: '刷新桌面列表',
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            Card(
              child: ListTile(
                leading: const Icon(Icons.tune_rounded),
                title: const Text('默认外观与内容'),
                subtitle: const Text('用于新组件和未单独设置的组件'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _edit(null),
              ),
            ),
            const SizedBox(height: 20),
            Text('我的桌面', style: style),
            const SizedBox(height: 6),
            if (_failed)
              const Text('暂时无法读取桌面列表，请稍后刷新。仍可设置默认外观。')
            else if (_instances == null)
              const LinearProgressIndicator()
            else if (_instances!.isEmpty)
              const Text('在下方添加组件后，点右上角刷新，即可为每个组件单独设置。')
            else
              for (final instance in _instances!)
                ListTile(
                  title: Text('${instance.kind.title} #${instance.id}'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _edit(instance),
                ),
            const Divider(height: 32),
            Text('添加组件', style: style),
            for (final kind in CampusWidget.values)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(kind.title),
                subtitle: Text(kind.description),
                trailing: IconButton.filledTonal(
                  icon: const Icon(Icons.add),
                  tooltip: '添加${kind.title}',
                  onPressed: () => _add(kind),
                ),
                onTap: () => _add(kind),
              ),
            const Divider(height: 24),
            const Text(
              '默认显示上下课时刻和预计剩余时间。开启秒级倒计时后，若未授权精确闹钟，临近上下课会显示具体时刻。系统省电策略可能延迟刷新。天气来自 Open-Meteo，超过一天的观测不再显示。',
            ),
          ],
        ),
      ),
    );
  }
}

class _WidgetEditor extends StatefulWidget {
  const _WidgetEditor(this.instance);
  final WidgetInstance? instance;
  @override
  State<_WidgetEditor> createState() => _WidgetEditorState();
}

class _WidgetEditorState extends State<_WidgetEditor> {
  WidgetOptions? _options;
  bool _failed = false;
  bool _busy = false;
  CampusWidget? get _kind => widget.instance?.kind;
  bool _supports(CampusWidget kind) => _kind == null || _kind == kind;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final options = await WidgetOptions.load(widget.instance?.id);
      if (!mounted) return;
      setState(() {
        _options = options;
        _failed = false;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _save({bool reset = false}) async {
    setState(() => _busy = true);
    try {
      await _options!.save(widget.instance, reset: reset);
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('未能应用设置，请检查组件是否还在桌面上并重试')));
    }
  }

  Future<void> _image() async {
    setState(() => _busy = true);
    try {
      await _options!.pickImage();
    } catch (error) {
      if (!mounted) return;
      final message = error is PlatformException ? error.message : null;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message ?? '无法选择图片，请重试')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final options = _options;
    final instance = widget.instance;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          instance == null
              ? '默认外观与内容'
              : '${instance.kind.title} #${instance.id}',
        ),
        actions: [
          TextButton(
            onPressed: _busy || options == null ? null : () => _save(),
            child: const Text('保存'),
          ),
        ],
      ),
      body: SafeArea(
        child: _failed
            ? Center(
                child: TextButton(
                  onPressed: _load,
                  child: const Text('读取失败，点此重试'),
                ),
              )
            : options == null
            ? const Center(child: CircularProgressIndicator())
            : AbsorbPointer(
                absorbing: _busy,
                child: _controls(context, options),
              ),
      ),
    );
  }

  Widget _controls(BuildContext context, WidgetOptions options) {
    final title = Theme.of(context).textTheme.titleSmall;
    final key = options.palette == 'dark' ? 'dark:cream' : options.palette;
    final palette = AppPalette.lookup(key.split(':').last);
    final prefix = key.startsWith('auto:')
        ? 'auto:'
        : key.startsWith('dark:')
        ? 'dark:'
        : '';
    final brightness = palette == null || prefix == 'auto:'
        ? MediaQuery.platformBrightnessOf(context)
        : prefix == 'dark:'
        ? Brightness.dark
        : Brightness.light;
    final colors =
        (palette ?? AppPalette.lookup(appPalette.value) ?? AppPalette.cream)
            .colors(brightness);
    Widget toggle(String name, bool value, ValueChanged<bool> change) =>
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(name),
          value: value,
          onChanged: (next) => setState(() => change(next)),
        );
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 36),
      children: [
        if (widget.instance != null) ...[
          Text(
            options.independent
                ? '已单独设置，默认外观的调整不会影响此组件。'
                : '当前跟随默认设置，保存后将单独设置此组件。',
          ),
          if (options.independent)
            TextButton(
              onPressed: () => _save(reset: true),
              child: const Text('恢复跟随默认设置'),
            ),
          const SizedBox(height: 8),
        ],
        _Preview(options, colors, _kind),
        const SizedBox(height: 18),
        Text('背景样式', style: title),
        Wrap(
          spacing: 6,
          children: [
            for (final (mode, name) in [
              ('card', '卡片'),
              ('text', '纯文字'),
              ('image', '图片'),
            ])
              ChoiceChip(
                label: Text(name),
                selected: mode == options.mode,
                onSelected: (_) {
                  if (mode == 'image' && options.image == null) {
                    _image();
                    return;
                  }
                  setState(() => options.mode = mode);
                },
              ),
          ],
        ),
        if (options.image != null)
          Wrap(
            children: [
              TextButton(onPressed: _image, child: const Text('更换图片')),
              TextButton(
                onPressed: () => setState(() {
                  options.image = null;
                  if (options.mode == 'image') options.mode = 'card';
                }),
                child: const Text('移除图片'),
              ),
            ],
          ),
        if (options.mode == 'image') const Text('只在本机保存缩略图。图片会居中裁切并叠加浅色或深色遮罩。'),
        if (options.mode == 'text') const Text('隐藏背景和装饰，建议选择与桌面壁纸对比明显的配色。'),
        const Divider(height: 24),
        Text('配色', style: title),
        Wrap(
          spacing: 6,
          children: [
            ChoiceChip(
              label: const Text('跟随应用'),
              selected: palette == null,
              onSelected: (_) => setState(() => options.palette = 'system'),
            ),
            for (final p in AppPalette.values)
              ChoiceChip(
                label: Text(p.shortLabel),
                selected: palette == p,
                onSelected: (_) =>
                    setState(() => options.palette = '$prefix${p.name}'),
              ),
          ],
        ),
        if (palette != null)
          Wrap(
            spacing: 6,
            children: [
              for (final (mode, name) in [
                ('', '浅色'),
                ('dark:', '深色'),
                ('auto:', '跟随系统'),
              ])
                ChoiceChip(
                  label: Text(name),
                  selected: mode == prefix,
                  onSelected: (_) =>
                      setState(() => options.palette = '$mode${palette.name}'),
                ),
            ],
          ),
        const SizedBox(height: 12),
        Text('字号 · ${options.font}%'),
        Slider(
          value: options.font.toDouble(),
          min: 80,
          max: 130,
          divisions: 10,
          label: '${options.font}%',
          onChanged: (v) => setState(() => options.font = v.round()),
        ),
        if (options.mode != 'text') ...[
          Text('背景透明度 · ${100 - options.opacity}%'),
          Slider(
            value: 100 - options.opacity.toDouble(),
            max: 100,
            divisions: 20,
            onChanged: (v) => setState(() => options.opacity = 100 - v.round()),
          ),
          Text('圆角', style: title),
          Wrap(
            spacing: 6,
            children: [
              for (final r in WidgetOptions.radii)
                ChoiceChip(
                  label: Text('$r dp'),
                  selected: r == options.radius,
                  onSelected: (_) => setState(() => options.radius = r),
                ),
            ],
          ),
        ],
        if (_supports(CampusWidget.schedule) ||
            _supports(CampusWidget.combined))
          toggle('自动切换到明日课表', options.tomorrow, (v) => options.tomorrow = v),
        if (_supports(CampusWidget.power) || _supports(CampusWidget.combined))
          toggle('显示电量趋势', options.trend, (v) => options.trend = v),
        if (_supports(CampusWidget.combined)) ...[
          const Divider(height: 24),
          Text('校园综合 · 大布局', style: title),
          toggle('显示校园天气', options.weather, (v) => options.weather = v),
          toggle('显示待办', options.tasks, (v) => options.tasks = v),
        ],
      ],
    );
  }
}

class _Preview extends StatelessWidget {
  const _Preview(this.options, this.colors, this.kind);
  final WidgetOptions options;
  final PaletteColors colors;
  final CampusWidget? kind;

  @override
  Widget build(BuildContext context) {
    final text = options.mode == 'text';
    final photo = options.mode == 'image' ? options.image : null;
    final sample = switch (kind) {
      CampusWidget.cat => '小橘 · Lv.2\n自习中 · 记笔记 · 小鱼干 × 4',
      CampusWidget.weather => '23°C · 多云\n今日 16~25°C · 降水 20%',
      CampusWidget.power => '38.62 度${options.trend ? '\n较上次 -1.25 度' : ''}',
      CampusWidget.tasks => '提交实验报告\n今天 18:00 截止',
      CampusWidget.countdown => '寒假\n还有 21 天',
      CampusWidget.week => '周一　周二　周三　周四　周五　周六　周日\n数学　　　　英语　　　　物理',
      CampusWidget.nextClass => '高等数学 · 教学楼 302\n距上课 24:12',
      CampusWidget.schedule =>
        '${options.tomorrow ? '明天' : '今天'} 08:00 · 高等数学\n教学楼 302',
      _ => [
        '08:00 高等数学 · 38.62 度',
        if (options.weather) '23°C · 多云',
        if (options.tasks) '待办 · 实验报告',
      ].join('\n'),
    };
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.muted.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(18),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(options.radius.toDouble()),
        child: Stack(
          children: [
            if (!text)
              Positioned.fill(
                child: Opacity(
                  opacity: options.opacity / 100,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (photo != null)
                        Image.memory(
                          photo,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) =>
                              ColoredBox(color: colors.paper),
                        ),
                      ColoredBox(
                        color: colors.paper.withValues(
                          alpha: photo == null ? 1 : 0.56,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '${kind?.title ?? '校园综合'} · 示例',
                    style: TextStyle(
                      color: colors.accent,
                      fontSize: 12 * options.font / 100,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  if (kind == CampusWidget.cat && !text)
                    const Center(child: CampusCat(CatScene.study, active: false)),
                  Text(
                    sample,
                    style: TextStyle(
                      color: colors.ink,
                      fontSize: 14 * options.font / 100,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
