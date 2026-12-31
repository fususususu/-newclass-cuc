import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'campus_guide.dart';
import '../../core/storage/settings_store.dart';
import 'campus_map_image.dart';
import 'campus_places.dart';
import 'campus_vector.dart';

class CampusMapPage extends StatelessWidget {
  const CampusMapPage({super.key, this.room = ''});

  final String room;

  @override
  Widget build(BuildContext context) {
    final account = context.watch<SettingsStore?>()?.account ?? '';
    final owner = sha256.convert(utf8.encode(account));
    return _CampusMap(
      key: ValueKey(('$owner', room)),
      favoritesKey: 'campus.map.favorites.$owner',
      room: room.trim(),
    );
  }
}

class _CampusMap extends StatefulWidget {
  const _CampusMap({
    required super.key,
    required this.favoritesKey,
    required this.room,
  });
  final String favoritesKey;
  final String room;

  @override
  State<_CampusMap> createState() => _CampusMapState();
}

class _CampusMapState extends State<_CampusMap> {
  late final _query = TextEditingController(text: widget.room);
  late CampusPlace? _selected = matchCampusRoom(widget.room);
  late bool _searching = widget.room.isNotEmpty && _selected == null;
  bool _onlyFavorites = false;
  PlaceType? _type;
  bool _original = false;
  bool _showMarkers = true;
  SharedPreferences? _prefs;
  Set<String> _favorites = {};
  bool _saving = false;
  int _reset = 0;

  @override
  void initState() {
    super.initState();
    _loadFavorites();
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _loadFavorites() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      final saved = prefs.get(widget.favoritesKey);
      setState(() {
        _prefs = prefs;
        if (saved is List) {
          _favorites = saved
              .whereType<String>()
              .map(
                (s) => switch (s) {
                  '图书馆' => '又玄图书馆',
                  '协和运动区' => '协和田径场',
                  '协和西门' => '协和西南门',
                  '河西D1楼' => '实验中心',
                  '河西C3楼' => 'C楼',
                  _ => s,
                },
              )
              .toSet();
        }
      });
    } catch (_) {
      if (mounted) _notice('本地收藏暂不可用');
    }
  }

  void _notice(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  Future<void> _toggleFavorite(String name) async {
    final updated = {..._favorites};
    if (!updated.remove(name)) updated.add(name);
    setState(() => _saving = true);
    try {
      final saved = await _prefs!.setStringList(
        widget.favoritesKey,
        updated.toList(),
      );
      if (!saved) throw StateError('保存失败');
      if (mounted) setState(() => _favorites = updated);
    } catch (_) {
      if (mounted) _notice('收藏保存失败');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _star(CampusPlace place) {
    final saved = _favorites.contains(place.name);
    return IconButton(
      tooltip: saved ? '取消收藏${place.name}' : '收藏${place.name}',
      icon: Icon(saved ? Icons.star_rounded : Icons.star_outline_rounded),
      onPressed: _prefs == null || _saving
          ? null
          : () => _toggleFavorite(place.name),
    );
  }

  void _showMap(CampusPlace? place) {
    FocusScope.of(context).unfocus();
    setState(() {
      _selected = place;
      _original = false;
      _type = null;
      _query.clear();
      _searching = _onlyFavorites = false;
      _reset++;
    });
  }

  Widget _results() {
    final results = searchCampusPlaces(_query.text)
        .where(
          (p) =>
              (!_onlyFavorites || _favorites.contains(p.name)) &&
              (_type == null ||
                  p.type == _type ||
                  (_type == PlaceType.service && p.name == "星魁楼")),
        )
        .toList();
    final title = _onlyFavorites
        ? '我的收藏'
        : _query.text.isEmpty
        ? '全部地点'
        : results.length > 1
        ? '请从候选地点中选择'
        : '请选择地点';
    return Column(
      children: [
        SizedBox(
          height: 48,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            children: [
              for (final type in <PlaceType?>[null, ...PlaceType.values])
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(type?.title ?? '全部'),
                    selected: _type == type,
                    showCheckmark: false,
                    onSelected: (_) => setState(() => _type = type),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: results.isEmpty
              ? Center(
                  child: Text(
                    _onlyFavorites && _query.text.isEmpty
                        ? '还没有收藏的地点'
                        : '未找到匹配地点，请尝试楼名或别名',
                  ),
                )
              : ListView.builder(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  itemCount: results.length + 1,
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      return Padding(
                        padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
                        child: Text(
                          '$title · ${results.length}',
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                      );
                    }
                    final place = results[index - 1];
                    return ListTile(
                      leading: Icon(
                        Icons.place_outlined,
                        color: mapColor(place.type),
                      ),
                      title: Text(place.name),
                      subtitle: Text(
                        [
                          place.detail,
                          if (GuideTopic.forPlace(place.name) == null)
                            ...place.aliases.take(3),
                        ].join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: _star(place),
                      onTap: () => _showMap(place),
                    );
                  },
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('校园地图'),
      actions: [
        if (!_original && !_searching)
          IconButton(
            tooltip: _showMarkers ? '隐藏标记' : '显示标记',
            icon: Icon(
              _showMarkers ? Icons.location_on : Icons.location_off_outlined,
            ),
            onPressed: () => setState(() => _showMarkers = !_showMarkers),
          ),
        IconButton(
          tooltip: _original ? '精细地图' : '原手绘图',
          icon: Icon(_original ? Icons.map_outlined : Icons.layers_outlined),
          onPressed: () => setState(() {
            _original = !_original;
            _searching = false;
            _selected = null;
            _query.clear();
            _type = null;
            _onlyFavorites = false;
          }),
        ),
        IconButton(
          tooltip: _onlyFavorites ? '全部地点' : '我的收藏',
          icon: Icon(
            _onlyFavorites ? Icons.star_rounded : Icons.star_outline_rounded,
          ),
          onPressed: () {
            FocusScope.of(context).unfocus();
            setState(() {
              _query.clear();
              _onlyFavorites = !_onlyFavorites;
              _type = null;
              _searching = true;
            });
          },
        ),
        IconButton(
          tooltip: '复位',
          icon: const Icon(Icons.zoom_out_map),
          onPressed: () => _showMap(null),
        ),
      ],
    ),
    body: SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: TextField(
              controller: _query,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: _onlyFavorites ? '搜索收藏' : '搜索地点、别名或教室',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _searching
                    ? IconButton(
                        tooltip: '返回地图',
                        icon: const Icon(Icons.close),
                        onPressed: () => _showMap(_selected),
                      )
                    : null,
              ),
              onTap: () => setState(() => _searching = true),
              onChanged: (_) => setState(() => _searching = true),
              onSubmitted: (text) {
                final place = matchCampusRoom(text);
                if (place != null &&
                    (!_onlyFavorites || _favorites.contains(place.name))) {
                  _showMap(place);
                }
              },
            ),
          ),
          if (!_searching && _selected == null && !_original)
            SizedBox(
              height: 50,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  for (final item in const [
                    ('协和全图', '协和学院'),
                    ('协和田径场', '协和田径场'),
                    ('河西教学区', 'A、B楼'),
                    ('旗山教学区', '笃行楼'),
                    ('北区宿舍', '桂苑'),
                    ('南区宿舍', '兰苑'),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ActionChip(
                        label: Text(item.$1),
                        onPressed: () => _showMap(matchCampusRoom(item.$2)),
                      ),
                    ),
                  ActionChip(
                    label: const Text('找餐厅'),
                    onPressed: () => setState(() {
                      _type = PlaceType.food;
                      _searching = true;
                    }),
                  ),
                ],
              ),
            ),
          if (_selected case final place? when !_searching)
            ListTile(
              leading: const Icon(Icons.place),
              title: Text(place.mapLabel),
              subtitle: Text(
                place.detail,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: _star(place),
            ),
          if (_selected case final place? when !_searching)
            if (GuideTopic.forPlace(place.name) case final topic?)
              TextButton.icon(
                icon: Icon(topic.icon),
                label: Text(
                  topic == GuideTopic.food
                      ? '查看本楼餐厅与营业时间'
                      : '查看${topic.title}指南',
                ),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => CampusGuide(topic, fromPlace: place.name),
                  ),
                ),
              ),
          Expanded(
            child: _searching
                ? _results()
                : _original
                ? InteractiveViewer(
                    maxScale: 10,
                    child: Image.memory(
                      campusMapImageBytes,
                      fit: BoxFit.contain,
                      cacheWidth: 1080,
                    ),
                  )
                : LayoutBuilder(
                    builder: (context, constraints) => _MapView(
                      key: ValueKey((constraints.biggest, _reset)),
                      size: constraints.biggest,
                      place: _selected,
                      onSelect: _showMap,
                      showMarkers: _showMarkers,
                    ),
                  ),
          ),
          if (!_searching)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
              child: Text(
                _original
                    ? '原手绘图 · 搜索可切回精细地图'
                    : _showMarkers
                    ? '点圆点定位，点数字选择附近地点 · 离线示意图'
                    : '旗山 · 河西　${campusPlaces.length} 个地点　离线示意图，非实景导航',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
        ],
      ),
    ),
  );
}

class _MapView extends StatefulWidget {
  const _MapView({
    required super.key,
    required this.size,
    required this.onSelect,
    required this.showMarkers,
    this.place,
  });
  final Size size;
  final bool showMarkers;
  final ValueChanged<CampusPlace> onSelect;
  final CampusPlace? place;

  @override
  State<_MapView> createState() => _MapViewState();
}

class _MapViewState extends State<_MapView> {
  final _transform = TransformationController();
  Offset? _anchor;
  final _hits = <CampusPlace, Rect>{};
  final _markers = <Offset, List<CampusPlace>>{};
  Future<void> _pick(List<CampusPlace> group) async {
    if (group.length == 1) {
      widget.onSelect(group.first);
      return;
    }
    final choice = await showModalBottomSheet<CampusPlace>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text('附近的 ${group.length} 个地点'),
              trailing: IconButton(
                tooltip: '关闭',
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(context),
              ),
            ),
            for (final place in group)
              ListTile(
                title: Text(place.name),
                selected: place == widget.place,
                onTap: () => Navigator.pop(context, place),
              ),
          ],
        ),
      ),
    );
    if (mounted && choice != null) widget.onSelect(choice);
  }

  void _zoom(double ratio, [Offset? focus]) {
    final center = focus ?? widget.size.center(Offset.zero);
    final point = _transform.toScene(center);
    final factor = (_transform.value.getMaxScaleOnAxis() * ratio).clamp(
      1.0,
      16.0,
    );
    final delta = center - point * factor;
    _transform.value = Matrix4.identity()
      ..translateByDouble(
        delta.dx.clamp(widget.size.width * (1 - factor), 0.0),
        delta.dy.clamp(widget.size.height * (1 - factor), 0.0),
        0,
        1,
      )
      ..scaleByDouble(factor, factor, 1, 1);
  }

  @override
  void initState() {
    super.initState();
    final place = widget.place;
    if (place == null) return;
    final size = widget.size;
    // BoxFit.contain can leave space on either axis. Only the painted
    // rectangle is in the same coordinate space as the map labels.
    final fitted = applyBoxFit(
      BoxFit.contain,
      const Size(campusMapWidth, campusMapHeight),
      size,
    );
    final rect = Alignment.center.inscribe(
      fitted.destination,
      Offset.zero & size,
    );
    final point =
        rect.topLeft + Offset(place.x * rect.width, place.y * rect.height);
    // “协和全图”只调整视野，中心位置不表示具体建筑。
    if (place.name != '协和学院') _anchor = point;
    final unit = rect.width / campusMapWidth;
    final zoom = switch (place.name) {
      '协和学院' =>
        (size.width / (1070 * hexiScale)).clamp(
              0.0,
              size.height / (790 * hexiScale),
            ) /
            unit,
      '协和田径场' || '协和田径场看台' || '创新创业园' =>
        (size.width / (346 * hexiScale)).clamp(
              0.0,
              size.height / (415 * hexiScale),
            ) /
            unit,
      'A、B楼' || 'C楼' || '实验楼' || '荷苑' => 1.94 / unit,
      _ when place.hexi => 2.23 / unit,
      _ =>
        (place.level == 3
                ? 2.35
                : place.area
                ? 1.0
                : 1.45) /
            unit,
    };
    final scale = zoom.clamp(1.0, 16.0);
    final shift = size.center(Offset.zero) - point * scale;
    _transform.value = Matrix4.identity()
      ..translateByDouble(
        shift.dx.clamp(size.width * (1 - scale), 0.0),
        shift.dy.clamp(size.height * (1 - scale), 0.0),
        0,
        1,
      )
      ..scaleByDouble(scale, scale, 1, 1);
  }

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      const ColoredBox(color: Color(0xffeff5ed)),
      InteractiveViewer(
        transformationController: _transform,
        minScale: 1,
        maxScale: 16,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) {
            if (widget.showMarkers) {
              final radius = 16 / _transform.value.getMaxScaleOnAxis();
              for (final entry in _markers.entries) {
                if ((entry.key - d.localPosition).distance <= radius) {
                  _pick(entry.value);
                  return;
                }
              }
            }
            for (final entry in _hits.entries) {
              if (entry.value.contains(d.localPosition)) {
                widget.onSelect(entry.key);
                return;
              }
            }
          },
          onDoubleTapDown: (e) => _zoom(
            1.8,
            MatrixUtils.transformPoint(_transform.value, e.localPosition),
          ),
          child: CustomPaint(
            key: const ValueKey('campus-vector'),
            painter: CampusVector(
              _transform,
              widget.place,
              _hits,
              Theme.of(context).textTheme.bodyMedium?.fontFamily,
              markers: widget.showMarkers ? _markers : null,
            ),
            willChange: true,
            child: const SizedBox.expand(),
          ),
        ),
      ),
      Positioned(
        left: 12,
        top: 12,
        child: IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              color: const Color(0xf5ffffff),
            ),
            child: const Padding(
              padding: EdgeInsets.fromLTRB(12, 8, 12, 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.navigation_rounded,
                    color: Color(0xffb03d34),
                    size: 19,
                  ),
                  SizedBox(width: 6),
                  Text(
                    '北   旗山 · 河西',
                    style: TextStyle(
                      fontSize: 12,
                      color: Color(0xff1e503e),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      Positioned(
        right: 8,
        bottom: 12,
        child: Card(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: '放大',
                onPressed: () => _zoom(1.65),
                icon: const Icon(Icons.add),
              ),
              IconButton(
                tooltip: '缩小',
                onPressed: () => _zoom(1 / 1.65),
                icon: const Icon(Icons.remove),
              ),
            ],
          ),
        ),
      ),
      if (_anchor case final point?)
        ValueListenableBuilder(
          valueListenable: _transform,
          builder: (context, matrix, child) {
            final position = MatrixUtils.transformPoint(matrix, point);
            return Positioned(
              left: position.dx - 8,
              top: position.dy - 8,
              child: child!,
            );
          },
          child: IgnorePointer(
            child: Container(
              key: const ValueKey('campus-marker'),
              width: 16,
              height: 16,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: Theme.of(context).colorScheme.primary,
                  width: 3,
                ),
                boxShadow: const [
                  BoxShadow(
                    color: Colors.white,
                    spreadRadius: 1.5,
                    blurStyle: BlurStyle.outer,
                  ),
                ],
              ),
            ),
          ),
        ),
    ],
  );
}
