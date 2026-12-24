import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/storage/settings_store.dart';
import 'campus_map_image.dart';
import 'campus_places.dart';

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
        if (saved is List) _favorites = saved.whereType<String>().toSet();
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
      _query.clear();
      _searching = _onlyFavorites = false;
      _reset++;
    });
  }

  Widget _results() {
    final results = searchCampusPlaces(_query.text)
        .where((p) => !_onlyFavorites || _favorites.contains(p.name))
        .toList();
    if (results.isEmpty) {
      return Center(
        child: Text(
          _onlyFavorites && _query.text.isEmpty
              ? '还没有收藏的地点'
              : '未找到匹配地点，请尝试楼名或别名',
        ),
      );
    }
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
          child: Text(
            _onlyFavorites
                ? '我的收藏'
                : _query.text.isEmpty
                ? '全部地点'
                : results.length > 1
                ? '请从候选地点中选择'
                : '请选择地点',
            style: Theme.of(context).textTheme.labelLarge,
          ),
        ),
        for (final place in results)
          ListTile(
            leading: const Icon(Icons.place_outlined),
            title: Text(place.name),
            subtitle: Text(place.aliases.join(' · ')),
            trailing: _star(place),
            onTap: () => _showMap(place),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('校园地图'),
      actions: [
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
          if (_selected case final place? when !_searching)
            ListTile(
              leading: const Icon(Icons.place),
              title: Text(place.name),
              trailing: _star(place),
            ),
          Expanded(
            child: _searching
                ? _results()
                : LayoutBuilder(
                    builder: (context, constraints) => _MapView(
                      key: ValueKey((constraints.biggest, _reset)),
                      size: constraints.biggest,
                      place: _selected,
                    ),
                  ),
          ),
        ],
      ),
    ),
  );
}

class _MapView extends StatefulWidget {
  const _MapView({required super.key, required this.size, this.place});
  final Size size;
  final CampusPlace? place;

  @override
  State<_MapView> createState() => _MapViewState();
}

class _MapViewState extends State<_MapView> {
  final _transform = TransformationController();
  Offset? _anchor;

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
    _anchor = point;
    const zoom = 4.0;
    final shift = size.center(Offset.zero) - point * zoom;
    _transform.value = Matrix4.identity()
      ..translateByDouble(
        shift.dx.clamp(size.width * (1 - zoom), 0.0),
        shift.dy.clamp(size.height * (1 - zoom), 0.0),
        0,
        1,
      )
      ..scaleByDouble(zoom, zoom, 1, 1);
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
      InteractiveViewer(
        transformationController: _transform,
        minScale: 1,
        maxScale: 6,
        child: Image.memory(campusMapImageBytes, fit: BoxFit.contain, cacheWidth: 1080),
      ),
      if (_anchor case final point?)
        ValueListenableBuilder(
          valueListenable: _transform,
          builder: (context, matrix, child) {
            final position = MatrixUtils.transformPoint(matrix, point);
            return Positioned(
              left: position.dx - 22,
              top: position.dy - 22,
              child: child!,
            );
          },
          child: IgnorePointer(
            child: Container(
              key: const ValueKey('campus-marker'),
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: Theme.of(context).colorScheme.primary,
                  width: 3,
                ),
                boxShadow: const [
                  BoxShadow(
                    color: Colors.white,
                    spreadRadius: 2,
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
