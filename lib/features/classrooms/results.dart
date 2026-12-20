part of 'classrooms.dart';

class _Results extends StatefulWidget {
  const _Results({
    super.key,
    required this.rooms,
    required this.updated,
    required this.favorites,
    required this.toggle,
  });
  final List<IdleClassroom> rooms;
  final String updated;
  final Set<String> favorites;
  final ValueChanged<String>? toggle;

  @override
  State<_Results> createState() => _ResultsState();
}

class _ResultsState extends State<_Results> {
  final _search = TextEditingController();
  String? _building, _period;
  int? _floor, _minSeats;
  bool _savedOnly = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _reset() => setState(() {
    _search.clear();
    _building = _period = null;
    _floor = _minSeats = null;
    _savedOnly = false;
  });

  Widget _menu<T extends Object>(
    String title,
    T? selected,
    List<T> options,
    String Function(T) label,
    ValueChanged<T?> change,
  ) {
    return PopupMenuButton<int>(
      tooltip: title,
      initialValue: selected == null ? -1 : options.indexOf(selected),
      onSelected: (index) =>
          setState(() => change(index < 0 ? null : options[index])),
      itemBuilder: (_) => [
        PopupMenuItem(value: -1, child: Text('全部$title')),
        for (final (i, value) in options.indexed)
          PopupMenuItem(value: i, child: Text(label(value))),
      ],
      child: Chip(
        label: Text(
          selected == null ? title : label(selected),
          overflow: TextOverflow.ellipsis,
        ),
        avatar: const Icon(Icons.expand_more, size: 18),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rooms = widget.rooms;
    final buildings = rooms.map((r) => r.building).toSet().toList();
    final floors =
        rooms
            .where((r) => _building == null || r.building == _building)
            .map((r) => r.floor)
            .whereType<int>()
            .toSet()
            .toList()
          ..sort();
    final periods =
        rooms.map((r) => r.period).where((p) => p.isNotEmpty).toSet().toList()
          ..sort();
    final filtered = filterClassrooms(
      rooms,
      search: _search.text,
      building: _building,
      floor: _floor,
      minSeats: _minSeats ?? 0,
      period: _period,
      favorites: widget.favorites,
      favoritesOnly: _savedOnly,
    );
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      sliver: SliverMainAxisGroup(
        slivers: [
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (rooms.isEmpty)
                  const Text('所选时段没有空教室，试试其他时段。')
                else ...[
                  SectionLabel(
                    text:
                        '${widget.updated} 查询 · ${filtered.map((r) => r.id).toSet().length} 间空教室',
                    trailing: TextButton(
                      onPressed: _reset,
                      child: const Text('重置筛选'),
                    ),
                  ),
                  TextField(
                    controller: _search,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      hintText: '搜索教学楼、教室名或编号',
                      prefixIcon: Icon(Icons.search),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _menu('教学楼', _building, buildings, (v) => v, (v) {
                        _building = v;
                        _floor = null;
                      }),
                      if (floors.isNotEmpty)
                        _menu(
                          '楼层',
                          _floor,
                          floors,
                          (v) => '$v 层',
                          (v) => _floor = v,
                        ),
                      _menu(
                        '容量',
                        _minSeats,
                        [20, 50, 80, 100, 150, 200],
                        (v) => '≥ $v 座',
                        (v) => _minSeats = v,
                      ),
                      if (periods.isNotEmpty)
                        _menu(
                          '时段',
                          _period,
                          periods,
                          classroomPeriodLabel,
                          (v) => _period = v,
                        ),
                      FilterChip(
                        label: const Text('只看收藏'),
                        selected: _savedOnly,
                        onSelected: (v) => setState(() => _savedOnly = v),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (filtered.isEmpty)
                    Text(_savedOnly ? '当前条件下没有收藏的空教室' : '没有符合筛选条件的教室')
                  else
                    Text(
                      '推荐顺序为收藏、空闲时长、容量。楼层按名称推算，时长按返回时间或课表节次估算。以现场为准。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  const SizedBox(height: 8),
                ],
              ],
            ),
          ),
          SliverList.builder(
            itemCount: filtered.length,
            itemBuilder: (context, index) {
              final room = filtered[index];
              final favorite = widget.favorites.contains(room.id);
              final period = room.period.isEmpty
                  ? '时段未注明'
                  : classroomPeriodLabel(room.period);
              return Card(
                margin: const EdgeInsets.symmetric(vertical: 5),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 6, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  room.name,
                                  style: theme.textTheme.titleMedium,
                                ),
                                if (index == 0)
                                  StatusBadge(
                                    label: '推荐',
                                    background:
                                        theme.colorScheme.primaryContainer,
                                    foreground:
                                        theme.colorScheme.onPrimaryContainer,
                                  ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              [
                                room.building,
                                if (room.floor != null) '${room.floor} 层',
                                room.seats == null ? '容量未知' : '${room.seats} 座',
                              ].join(' · '),
                            ),
                            Text(
                              room.minutes == null
                                  ? period
                                  : '$period · 约 ${room.minutes} 分钟',
                              style: TextStyle(
                                color: theme.colorScheme.primary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: favorite ? '取消收藏' : '收藏教室',
                        onPressed: widget.toggle == null
                            ? null
                            : () => widget.toggle!(room.id),
                        icon: Icon(favorite ? Icons.star : Icons.star_outline),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
