import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'orbit_painter.dart';
import 'orbit_period.dart';

const orbitPreference = 'appearance.launchOrbit.v1';
const orbitDuration = Duration(milliseconds: 2800);
const _space = Color(0xff030d1b);

/// 仅在进程入口包一次。设置、账号、课表重建和前后台切换都不会重播。
class OrbitBootstrap extends StatefulWidget {
  const OrbitBootstrap({super.key, required this.app, required this.period});
  final Future<Widget> app;
  final OrbitPeriod period;

  @override
  State<OrbitBootstrap> createState() => _OrbitBootstrapState();
}

class _OrbitBootstrapState extends State<OrbitBootstrap> {
  bool _finished = false;

  void _close() {
    if (mounted && !_finished) setState(() => _finished = true);
  }

  @override
  Widget build(BuildContext context) {
    final skip =
        _finished ||
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.accessibleNavigationOf(context);
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ExcludeSemantics(
            excluding: !skip,
            child: IgnorePointer(
              ignoring: !skip,
              child: FutureBuilder<Widget>(
                future: widget.app,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return const ColoredBox(
                      color: _space,
                      child: Center(
                        child: Text(
                          '应用启动失败，请重新打开',
                          style: TextStyle(
                            inherit: false,
                            fontSize: 16,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    );
                  }
                  return snapshot.data ??
                      const ColoredBox(
                        color: _space,
                        child: Center(
                          child: SizedBox.square(
                            dimension: 24,
                            child: CircularProgressIndicator(
                              color: Color(0xff98efff),
                              strokeWidth: 2,
                            ),
                          ),
                        ),
                      );
                },
              ),
            ),
          ),
          if (!skip) OrbitOpening(period: widget.period, onFinish: _close),
        ],
      ),
    );
  }
}

/// 预览和正式开屏共用同一套画面、时间轴和资源。结束后销毁 ticker 和解码图。
class OrbitOpening extends StatefulWidget {
  const OrbitOpening({
    super.key,
    required this.period,
    required this.onFinish,
    this.preview = false,
  });
  final OrbitPeriod period;
  final VoidCallback onFinish;
  final bool preview;
  @override
  State<OrbitOpening> createState() => _OrbitOpeningState();
}

class _OrbitOpeningState extends State<OrbitOpening>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final _motion = AnimationController(
    vsync: this,
    duration: orbitDuration,
  );
  late final Animation<double> _opacity = Tween<double>(begin: 1, end: 0)
      .animate(
        CurvedAnimation(
          parent: _motion,
          curve: const Interval(.885, 1, curve: Curves.easeInOut),
        ),
      );
  bool _started = false, _done = false;
  Timer? _limit;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _motion.addStatusListener(_status);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final reduced =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.accessibleNavigationOf(context);
    if (reduced && widget.preview) {
      _motion.value = .72;
      return;
    }
    if (reduced) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _finish();
      });
      return;
    }
    _motion.forward();
    // 即便系统临时停掉逐帧回调也不能把用户锁在开屏里。
    _limit = Timer(orbitDuration + const Duration(milliseconds: 500), _finish);
  }

  void _status(AnimationStatus status) {
    if (status == AnimationStatus.completed) _finish();
  }

  void _finish() {
    if (_done || !mounted) return;
    _done = true;
    _limit?.cancel();
    _motion.stop();
    widget.onFinish();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _finish();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _limit?.cancel();
    _motion.removeStatusListener(_status);
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
    value: const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      statusBarBrightness: Brightness.dark,
      systemNavigationBarColor: _space,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
    child: Semantics(
      button: true,
      label: widget.preview ? '关闭开屏预览' : '跳过开屏',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _finish,
        child: FadeTransition(
          opacity: _opacity,
          child: OrbitScene(
            period: widget.period,
            time: _motion,
            preview: widget.preview,
          ),
        ),
      ),
    ),
  );
}

class OrbitScene extends StatelessWidget {
  const OrbitScene({
    super.key,
    required this.period,
    required this.time,
    this.preview = false,
    this.showActions = true,
  });
  final OrbitPeriod period;
  final Animation<double> time;
  final bool preview, showActions;

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    return MediaQuery.withNoTextScaling(
      child: DefaultTextStyle(
        style: const TextStyle(
          inherit: false,
          fontFamily: 'OrbitLaunch',
          color: Colors.white,
          fontSize: 14,
          height: 1.15,
          decoration: TextDecoration.none,
          fontWeight: FontWeight.w400,
        ),
        child: ColoredBox(
          color: _space,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final size = constraints.biggest;
              final frame = OrbitLayout(size);
              final rect = frame.art;
              final r = frame.radius;
              final small = size.height < 480;
              final caption = math.min(15.0, size.width / 25);
              final fadeArtwork = time.drive(
                CurveTween(
                  curve: const Interval(0, .16, curve: Curves.easeOut),
                ),
              );
              final lettering = time.drive(
                CurveTween(
                  curve: const Interval(.26, .50, curve: Curves.easeOutCubic),
                ),
              );
              final footer = time.drive(
                CurveTween(
                  curve: const Interval(.37, .62, curve: Curves.easeOutCubic),
                ),
              );
              final tint = period.primary;
              return Stack(
                fit: StackFit.expand,
                clipBehavior: Clip.hardEdge,
                children: [
                  Positioned.fromRect(
                    rect: rect,
                    child: FadeTransition(
                      opacity: fadeArtwork,
                      child: RepaintBoundary(
                        child: _OrbitArt(
                          period: period,
                          softEdges: rect.width < size.width - 1,
                        ),
                      ),
                    ),
                  ),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: [0, .16, .67, .75, .91, 1],
                        colors: [
                          Color(0x65010817),
                          Color(0x00010817),
                          Color(0x00010817),
                          Color(0x1a010817),
                          Color(0xe0020a1b),
                          Color(0xfa020913),
                        ],
                      ),
                    ),
                  ),
                  RepaintBoundary(
                    child: CustomPaint(
                      painter: OrbitPainter(time, period),
                      willChange: true,
                    ),
                  ),
                  Positioned.fromRect(
                    rect: Rect.fromCenter(
                      center: frame.center,
                      width: r * 1.38,
                      height: r * 1.15,
                    ),
                    child: FadeTransition(
                      opacity: lettering,
                      child: ScaleTransition(
                        scale: lettering.drive(
                          Tween<double>(begin: .76, end: 1),
                        ),
                        child: RepaintBoundary(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                '协和',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: r * .425,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: r * .056,
                                  height: 1.18,
                                  shadows: [
                                    Shadow(
                                      color: tint.withValues(alpha: .43),
                                      blurRadius: 15,
                                    ),
                                  ],
                                ),
                              ),
                              SizedBox(height: r * .055),
                              Text(
                                'X I E H E',
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: r * .096,
                                  letterSpacing: r * .026,
                                  color: tint,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (showActions) ...[
                    Positioned(
                      left: 22,
                      top: padding.top + 18,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: tint,
                              boxShadow: [
                                BoxShadow(color: tint, blurRadius: 8),
                              ],
                            ),
                          ),
                          const SizedBox(width: 9),
                          Text(
                            period.greeting,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              letterSpacing: 2,
                              shadows: [
                                Shadow(color: Color(0xff03162b), blurRadius: 5),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    Positioned(
                      right: 16,
                      top: padding.top + 8,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(20),
                          color: const Color(0x59000b1e),
                          border: Border.all(
                            color: const Color(0x58ffffff),
                            width: .7,
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 15,
                            vertical: 8,
                          ),
                          child: Text(
                            preview ? '关闭' : '跳过',
                            style: const TextStyle(
                              fontSize: 13,
                              letterSpacing: 1,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                  Positioned(
                    left: 16,
                    right: 16,
                    bottom: padding.bottom + (small ? 8 : size.height * .052),
                    child: FadeTransition(
                      opacity: footer,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (!small) ...[
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (int i = 0; i < 7; i++)
                                  Container(
                                    width: i == period.index ? 21 : 5,
                                    height: 2,
                                    margin: const EdgeInsets.symmetric(
                                      horizontal: 2.5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: i == period.index
                                          ? tint
                                          : Colors.white.withValues(alpha: .38),
                                      borderRadius: BorderRadius.circular(2),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 14),
                          ],
                          Text(
                            '福建师范大学协和学院',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: caption,
                              fontWeight: FontWeight.w500,
                              letterSpacing: 2.9,
                              shadows: const [
                                Shadow(color: Colors.black, blurRadius: 7),
                              ],
                            ),
                          ),
                          if (!small) ...[
                            const SizedBox(height: 7),
                            Text(
                              '旗山  /  河西',
                              style: TextStyle(
                                fontSize: 10,
                                letterSpacing: 2.8,
                                color: tint,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _OrbitArt extends StatefulWidget {
  const _OrbitArt({required this.period, required this.softEdges});
  final OrbitPeriod period;
  final bool softEdges;
  @override
  State<_OrbitArt> createState() => _OrbitArtState();
}

class _OrbitArtState extends State<_OrbitArt> {
  late final AssetImage _image = AssetImage(widget.period.image);
  @override
  void dispose() {
    // 七个时段不能常驻七份位图。下次预览或启动按需重新解码。
    unawaited(_image.evict().catchError((_) => false));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final picture = Image(
      image: _image,
      fit: BoxFit.contain,
      excludeFromSemantics: true,
      filterQuality: FilterQuality.medium,
      errorBuilder: (_, _, _) => ColoredBox(color: widget.period.sky),
    );
    if (!widget.softEdges) return picture;
    return Stack(
      fit: StackFit.expand,
      children: [
        picture,
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [_space, Color(0x00030d1b), Color(0x00030d1b), _space],
              stops: [0, .14, .86, 1],
            ),
          ),
        ),
      ],
    );
  }
}

/// 首次在普通入口启用。通过快捷入口或分享唤起时不额外遮挡目标页面。
Future<bool> skipDirectLaunch() async {
  try {
    return await const MethodChannel('newclass/native')
            .invokeMethod<bool>('directLaunch')
            .timeout(const Duration(milliseconds: 350)) ??
        false;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  } on TimeoutException {
    return false;
  }
}

Future<bool> orbitEnabled() async =>
    (await SharedPreferences.getInstance()).getBool(orbitPreference) ?? true;
