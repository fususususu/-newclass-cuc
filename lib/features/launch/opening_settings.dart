import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'orbit_opening.dart';
import 'orbit_period.dart';

class OpeningSettingsPage extends StatefulWidget {
  const OpeningSettingsPage({super.key});
  @override
  State<OpeningSettingsPage> createState() => _OpeningSettingsPageState();
}

class _OpeningSettingsPageState extends State<OpeningSettingsPage> {
  bool? _enabled;
  bool _saving = false;
  late final _current = OrbitPeriod.at(DateTime.now());
  @override
  void initState() {
    super.initState();
    _read();
  }

  Future<void> _read() async {
    try {
      final enabled = await orbitEnabled();
      if (mounted) setState(() => _enabled = enabled);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('无法读取开屏偏好')));
      }
    }
  }

  Future<void> _change(bool value) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setBool(orbitPreference, value)) {
        throw StateError('偏好写入失败');
      }
      if (mounted) setState(() => _enabled = value);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('未能保存，请重试')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _preview(OrbitPeriod p) {
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        opaque: false,
        barrierDismissible: false,
        pageBuilder: (context, _, _) => OrbitOpening(
          period: p,
          preview: true,
          onFinish: () {
            if (context.mounted && ModalRoute.isCurrentOf(context) == true) {
              Navigator.pop(context);
            }
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('启动动画')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 6, 18, 32),
          children: [
            Card(
              child: SwitchListTile(
                title: const Text('星门开屏'),
                subtitle: const Text('随本地时间切换，轻触画面可跳过。'),
                value: _enabled ?? true,
                onChanged: _saving || _enabled == null ? null : _change,
              ),
            ),
            const SizedBox(height: 22),
            Text('七时段预览', style: theme.textTheme.titleMedium),
            const SizedBox(height: 5),
            Text('点击画面预览，预览不会改变当前时段。', style: theme.textTheme.bodySmall),
            const SizedBox(height: 14),
            _PeriodCard(
              period: _current,
              current: true,
              onTap: () => _preview(_current),
            ),
            const SizedBox(height: 10),
            LayoutBuilder(
              builder: (context, bounds) {
                final width = (bounds.maxWidth - 20) / 3;
                return Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final p in OrbitPeriod.values)
                      if (p != _current)
                        SizedBox(
                          width: width,
                          child: _PeriodCard(
                            period: p,
                            onTap: () => _preview(p),
                          ),
                        ),
                  ],
                );
              },
            ),
            const SizedBox(height: 16),
            Text(
              '仅普通冷启动时播放，静音约 3 秒。回到前台、打开桌面组件或系统开启减少动态效果时直接进入应用。',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

class _PeriodCard extends StatelessWidget {
  const _PeriodCard({
    required this.period,
    required this.onTap,
    this.current = false,
  });
  final OrbitPeriod period;
  final bool current;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.textScalerOf(context).scale(14) > 18;
    return Semantics(
      button: true,
      label: '预览${period.label}',
      child: Material(
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        color: period.sky,
        child: SizedBox(
          height: current
              ? 165
              : compact
              ? 185
              : 156,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image.asset(
                period.image,
                cacheWidth: current ? 460 : 210,
                fit: BoxFit.cover,
                alignment: const Alignment(0, .45),
                errorBuilder: (_, _, _) => ColoredBox(color: period.sky),
              ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0x1200040b),
                      Color(0x0000040b),
                      Color(0xe9000c21),
                    ],
                    stops: [0, .40, 1],
                  ),
                ),
              ),
              Positioned(
                left: current ? 18 : 10,
                right: 9,
                bottom: 13,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      current ? '${period.label}  ·  当前' : period.label,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: current ? 18 : 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        period.range,
                        style: TextStyle(
                          fontSize: current ? 13 : 11,
                          color: const Color(0xffe6eff9),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Positioned(
                right: 10,
                top: 10,
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: Color(0x6b071328),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(
                      Icons.play_arrow_rounded,
                      size: current ? 26 : 19,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
              Material(
                type: MaterialType.transparency,
                child: InkWell(onTap: onTap),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
