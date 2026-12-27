import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/exams/exam_record.dart';
import '../../core/student/audience_matcher.dart';
import '../../core/student/student_numbers.dart';
import '../../core/ui/official_link.dart';
import '../exams/academic_store.dart';
import 'attachment_viewer.dart';
import 'notice_attachments.dart';
import 'notice_insights.dart';
import 'notice_personal_panel.dart';
import 'notice_seed.dart';
import 'notices.dart';

/// 全局附件缓存（文档目录），通知页与详情页共用。
final noticeAttachmentStore = NoticeAttachmentStore();

/// 缓存 JSON 解码+排序放 isolate，进页面/切来源不卡主线程。
({List<NoticeItem> items, DateTime? latest}) _decodeNoticeCache(
  List<String> raws,
) {
  final items = <NoticeItem>[];
  DateTime? latest;
  for (final raw in raws) {
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final at = DateTime.tryParse(decoded['at'] as String? ?? '');
      if (at != null && (latest == null || at.isAfter(latest))) latest = at;
      for (final e in decoded['items'] as List? ?? const []) {
        final item = NoticeItem.fromJson(e as Map<String, dynamic>);
        if (noticeKept(item.date)) items.add(item);
      }
    } catch (_) {
      // 缓存损坏忽略，等网络刷新。
    }
  }
  items.sort(
    (a, b) => (b.date ?? DateTime(2000)).compareTo(a.date ?? DateTime(2000)),
  );
  return (items: items, latest: latest);
}

/// 缓存 JSON 编码放 isolate：更新结束时多来源逐个 jsonEncode 在
/// 主线程会卡一帧。入参/出参均为可发送类型（条目为纯字段对象）。
Map<String, String> _encodeNoticeCaches(
  List<(String, List<NoticeItem>)> entries,
  String at,
) => {
  for (final (sourceId, items) in entries)
    sourceId: jsonEncode({
      'at': at,
      'items': items.map((e) => e.toJson()).toList(),
    }),
};

int _noticeDateDesc(NoticeItem a, NoticeItem b) {
  final da = a.date, db = b.date;
  if (da == null && db == null) return 0;
  if (da == null) return 1;
  if (db == null) return -1;
  return db.compareTo(da);
}

/// 合并两个已按日期降序的列表（旧列表过滤后仍有序、新栏目条目
/// 解析时已排序）：线性归并 + Set 去重，替代全量 sortNotices 重排，
/// 流式更新逐栏目合并时主线程只做 O(n) 扫描。
List<NoticeItem> _mergeSortedNotices(
  List<NoticeItem> kept,
  List<NoticeItem> fresh,
) {
  final seen = <String>{};
  final merged = <NoticeItem>[];
  var i = 0, j = 0;
  while (i < kept.length || j < fresh.length) {
    final NoticeItem next;
    if (j >= fresh.length ||
        (i < kept.length && _noticeDateDesc(kept[i], fresh[j]) <= 0)) {
      next = kept[i++];
    } else {
      next = fresh[j++];
    }
    if (noticeKept(next.date) && seen.add(next.url)) merged.add(next);
  }
  return merged;
}

/// 通知页：教务部 + 各系通知，可切换/订阅来源，未读红点，缓存离线可看。
class NoticesScreen extends StatefulWidget {
  const NoticesScreen({super.key});

  @override
  State<NoticesScreen> createState() => _NoticesScreenState();
}

class _NoticesScreenState extends State<NoticesScreen> {
  static final _sourceById = {for (final s in NoticeSources.all) s.id: s};

  static const _kLastSource = 'notices.last_source';
  static const _kSubscribed = 'notices.subscribed';
  static const _kRead = 'notices.read_ids';
  static const _kPrefetch = 'notices.prefetch_attachments';
  static const _allId = 'all';

  SharedPreferences? _prefs;
  String _selected = 'jw';
  Set<String> _subscribed = {'jw'};
  Set<String> _read = {};
  List<NoticeItem> _items = const [];
  NoticeScope _scope = NoticeScope.all;
  NoticeCategory? _category;
  String _query = '';
  bool _search = false;
  bool _loading = true;
  String? _error;

  /// 上次更新诊断：栏目成功数/解析条数/显示条数，截图即可定位。
  String? _diag;
  DateTime? _cachedAt;
  NoticeCancelToken? _cancelToken;
  int _loadGen = 0;

  /// 更新进度（完成栏目/总栏目/已用秒）：只驱动按钮区与空列表提示
  /// 的 ValueListenableBuilder 局部刷新，每秒计时与逐栏目进度不再
  /// setState 重建整页（含列表），滚动时不卡。
  final _progress = ValueNotifier<({int done, int total, int elapsed})>((
    done: 0,
    total: 0,
    elapsed: 0,
  ));
  Timer? _elapsedTimer;
  Timer? _prefetchTimer;

  // 栏目结果节流合并：多栏目几乎同时完成时逐个 setState 会
  // 连续重建整页列表；首个立即显示，300ms 窗口内的后续栏目
  // 先缓冲、到点一次性合并刷新。
  Timer? _columnFlushTimer;
  final _pendingColumns = <(NoticeSource, List<NoticeItem>)>[];
  DateTime? _lastColumnFlush;
  bool _prefetchEnabled = false; // 默认关：保稳定，附件点击时下载。

  @override
  void dispose() {
    _cancelToken?.cancel();
    _elapsedTimer?.cancel();
    _prefetchTimer?.cancel();
    _columnFlushTimer?.cancel();
    _progress.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _prefs = prefs;
      _selected = prefs.getString(_kLastSource) ?? 'jw';
      _subscribed = (prefs.getStringList(_kSubscribed) ?? ['jw']).toSet();
      if (_subscribed.isEmpty) _subscribed = {'jw'};
      _read = (prefs.getStringList(_kRead) ?? []).toSet();
      _prefetchEnabled = prefs.getBool(_kPrefetch) ?? false;
    });
    await _showCache();
    final cachedAt = _cachedAt;
    final fresh =
        cachedAt != null &&
        DateTime.now().difference(cachedAt) < const Duration(minutes: 30);
    if (fresh) {
      // 缓存还新：进页面不自动抓取，避免每次进来都卡/抢网络。
      if (mounted) setState(() => _loading = false);
    } else {
      await _load();
    }
  }

  List<NoticeSource> get _activeSources => _selected == _allId
      ? NoticeSources.all.where((s) => _subscribed.contains(s.id)).toList()
      : [NoticeSources.byId(_selected)];

  int _cacheToken = 0;

  Future<void> _showCache() async {
    final prefs = _prefs;
    if (prefs == null) return;
    final token = ++_cacheToken;
    final raws = [
      for (final source in _activeSources)
        ?prefs.getString('notices.cache.${source.id}'),
    ];
    if (raws.isEmpty) {
      // 无缓存先显示内置种子（官网 12 月通知快照），页面永不空白；
      // 网络更新成功后会被真实数据覆盖。
      final activeIds = _activeSources.map((s) => s.id).toSet();
      final seed = sortNotices([
        for (final e in noticeSeed)
          if (activeIds.contains(e.sourceId)) e,
      ]);
      if (seed.isNotEmpty && mounted && token == _cacheToken) {
        setState(() => _items = seed);
      }
      return;
    }
    final decoded = await Isolate.run(() => _decodeNoticeCache(raws)).timeout(
      const Duration(seconds: 5),
      onTimeout: () => (items: <NoticeItem>[], latest: null),
    );
    // 期间已切来源/已拿到网络数据则丢弃过期缓存结果。
    if (!mounted || token != _cacheToken) return;
    setState(() {
      _items = decoded.items;
      _cachedAt = decoded.latest;
    });
  }

  void _applyColumnItems(NoticeSource source, List<NoticeItem> items) {
    final columns = {for (final n in items) n.columnName};
    final kept = [
      for (final e in _items)
        if (!(e.sourceId == source.id && columns.contains(e.columnName))) e,
    ];
    _items = _mergeSortedNotices(kept, items);
  }

  void _flushPendingColumns(int gen) {
    _columnFlushTimer = null;
    if (!mounted || gen != _loadGen || _pendingColumns.isEmpty) {
      _pendingColumns.clear();
      return;
    }
    _lastColumnFlush = DateTime.now();
    setState(() {
      for (final (source, items) in _pendingColumns) {
        _applyColumnItems(source, items);
      }
      _pendingColumns.clear();
    });
  }

  /// 后台抓取全部来源，完成后一次性刷新列表；前台只显示缓存+进度。
  /// 全程 60 秒总超时、可取消；无论成功/失败/超时/取消，
  /// _loading 都在 finally 复位，不会永远「更新中」。
  Future<({int added, bool cancelled, bool timedOut})> _load() async {
    _prefetchTimer?.cancel();
    _cancelToken?.cancel();
    final gen = ++_loadGen;
    final token = NoticeCancelToken();
    _cancelToken = token;
    await _showCache();
    if (!mounted || gen != _loadGen) {
      return (added: -1, cancelled: true, timedOut: false);
    }
    _columnFlushTimer?.cancel();
    _columnFlushTimer = null;
    _pendingColumns.clear();
    _lastColumnFlush = null;
    final before = _items.map((e) => e.id).toSet();
    final sources = _activeSources;
    _progress.value = (
      done: 0,
      total: sources.fold<int>(0, (n, s) => n + s.columns.length),
      elapsed: 0,
    );
    setState(() {
      _loading = true;
      _error = null;
    });
    _elapsedTimer?.cancel();
    _elapsedTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && gen == _loadGen && _loading) {
        final p = _progress.value;
        _progress.value = (
          done: p.done,
          total: p.total,
          elapsed: p.elapsed + 1,
        );
      }
    });
    try {
      final result = await fetchAllNotices(
        sources,
        cancelToken: token,
        onProgress: (done, total) {
          if (mounted && gen == _loadGen) {
            _progress.value = (
              done: done,
              total: total,
              elapsed: _progress.value.elapsed,
            );
          }
        },
        // 每完成一个栏目合并显示，不等全部抓完；300ms 内连到
        // 的栏目节流合并为一次 setState（见 _pendingColumns）。
        onColumnItems: (source, items) {
          if (!mounted || gen != _loadGen || items.isEmpty) return;
          final last = _lastColumnFlush;
          final elapsed = last == null ? null : DateTime.now().difference(last);
          if (_pendingColumns.isEmpty &&
              (elapsed == null ||
                  elapsed >= const Duration(milliseconds: 300))) {
            _lastColumnFlush = DateTime.now();
            setState(() => _applyColumnItems(source, items));
            return;
          }
          _pendingColumns.add((source, items));
          _columnFlushTimer ??= Timer(
            const Duration(milliseconds: 300) - (elapsed ?? Duration.zero),
            () => _flushPendingColumns(gen),
          );
        },
      );
      // 最终合并 supersede 节流缓冲，避免迟到 flush 覆盖结果。
      _columnFlushTimer?.cancel();
      _columnFlushTimer = null;
      _pendingColumns.clear();
      if (!mounted || gen != _loadGen) {
        return (added: -1, cancelled: true, timedOut: result.timedOut);
      }
      final prefs = _prefs;
      // 只覆盖更新成功的来源缓存；失败/超时/取消的来源保留旧缓存并
      // 继续显示，部分成功不丢数据（已过滤 12 月前）。
      final cachedBySource = <String, List<NoticeItem>>{};
      for (final item in _items) {
        cachedBySource.putIfAbsent(item.sourceId, () => []).add(item);
      }
      final display = <NoticeItem>[];
      final toCache = <(String, List<NoticeItem>)>[];
      for (final r in result.results) {
        if (r.ok && r.items.isNotEmpty) {
          display.addAll(r.items);
          toCache.add((r.source.id, r.items));
        } else {
          display.addAll(cachedBySource[r.source.id] ?? const []);
        }
      }
      // 缓存编码（isolate）+ 写入全部后台进行，不 await 阻塞下面的
      // setState 显示；此前逐来源主线程 jsonEncode 再逐个 await，
      // 更新结束瞬间卡帧。已被新一轮更新取代时跳过，避免旧数据
      // 覆盖新缓存；写失败忽略，旧缓存仍在。
      if (prefs != null && toCache.isNotEmpty) {
        final at = DateTime.now().toIso8601String();
        unawaited(() async {
          try {
            final encoded = await Isolate.run(
              () => _encodeNoticeCaches(toCache, at),
            );
            if (gen != _loadGen) return;
            await Future.wait([
              for (final e in encoded.entries)
                prefs.setString('notices.cache.${e.key}', e.value),
            ]);
          } catch (_) {
            // 缓存写失败不影响显示，下次更新再写。
          }
        }());
      }
      display.sort(
        (a, b) =>
            (b.date ?? DateTime(2000)).compareTo(a.date ?? DateTime(2000)),
      );
      final added = result.items.where((e) => !before.contains(e.id)).length;
      final allFailed = result.failures == sources.length;
      if (!result.cancelled && !allFailed && result.items.isNotEmpty) {
        final academic = context.read<AcademicStore?>();
        if (academic != null) unawaited(academic.refresh(listed: result.items));
      }
      // 附件预下载默认关（曾拖死更新与同步）；开启后也等更新完全结束
      // 延迟 20 秒、单飞低优先级执行，新一轮更新/离开页面即取消。
      _prefetchTimer?.cancel();
      if (_prefetchEnabled && !allFailed && display.isNotEmpty) {
        final snapshot = List<NoticeItem>.of(display);
        _prefetchTimer = Timer(const Duration(seconds: 20), () {
          unawaited(
            noticeAttachmentStore
                .prefetch(snapshot, cancelled: () => !mounted || _loading)
                .catchError((_) => 0),
          );
        });
      }
      setState(() {
        // 结果为空不清空已有列表（种子/缓存），避免越更新越空白。
        if (display.isNotEmpty) _items = display;
        _diag =
            '诊断：栏目 ${result.doneColumns}/${result.totalColumns} 完成 · '
            '解析 ${result.items.length} 条 · 显示 ${display.length} 条 · '
            '失败来源 ${result.failures} 个'
            '${result.errorSummary == null ? '' : ' · ${result.errorSummary}'}';
        if (!allFailed) _cachedAt = DateTime.now();
        _error = result.cancelled
            ? '已取消更新，显示已有通知'
            : result.timedOut
            ? '更新超时（60 秒），已显示更新到的部分，未完成的来源保留旧通知'
            : result.errorSummary == null
            ? null
            : allFailed
            ? '更新失败（${result.errorSummary}），检查网络后点「立即更新」重试'
            : '部分来源更新失败（${result.errorSummary}），其余已更新';
      });
      return (
        added: allFailed && !result.timedOut ? -1 : added,
        cancelled: result.cancelled,
        timedOut: result.timedOut,
      );
    } catch (e) {
      if (!mounted || gen != _loadGen) {
        return (added: -1, cancelled: true, timedOut: false);
      }
      setState(() {
        _error = '更新失败（${classifyNoticeError(e).message}），检查网络后点「立即更新」重试';
      });
      return (added: -1, cancelled: false, timedOut: false);
    } finally {
      if (gen == _loadGen) {
        _elapsedTimer?.cancel();
        if (mounted && _loading) setState(() => _loading = false);
      }
    }
  }

  Future<void> _updateNow() async {
    if (_loading) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('正在更新中，请等本轮结束或点取消')));
      return;
    }
    final result = await _load();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result.cancelled
              ? '已取消更新'
              : result.timedOut
              ? '更新超时，已显示更新到的部分'
              : result.added < 0
              ? '更新失败，请检查网络后重试'
              : result.added == 0
              ? '已是最新，没有新通知'
              : '更新完成，新增 ${result.added} 条通知',
        ),
      ),
    );
  }

  Future<void> _select(String id) async {
    if (_selected == id) return;
    setState(() => _selected = id);
    await _prefs?.setString(_kLastSource, id);
    // 切来源先显示缓存，30 分钟内新鲜就不联网（与进页面一致），
    // 避免每次切换都抓取卡顿；点「立即更新」仍强制刷新。
    await _showCache();
    final cachedAt = _cachedAt;
    final fresh =
        cachedAt != null &&
        DateTime.now().difference(cachedAt) < const Duration(minutes: 30);
    if (!fresh) await _load();
  }

  Future<void> _editSubscriptions() async {
    final result = await showModalBottomSheet<Set<String>>(
      context: context,
      builder: (context) {
        var temp = {..._subscribed};
        return StatefulBuilder(
          builder: (context, setSheetState) => SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const ListTile(
                  title: Text('订阅的通知来源'),
                  subtitle: Text('「全部订阅」里合并显示这些来源'),
                ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final s in NoticeSources.all)
                        CheckboxListTile(
                          title: Text(s.name),
                          subtitle: Text(s.columnName),
                          value: temp.contains(s.id),
                          onChanged: (v) => setSheetState(() {
                            if (v == true) {
                              temp.add(s.id);
                            } else {
                              temp.remove(s.id);
                            }
                          }),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: FilledButton(
                    onPressed: () =>
                        Navigator.pop(context, temp.isEmpty ? {'jw'} : temp),
                    child: const Text('保存'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (result == null || !mounted) return;
    setState(() => _subscribed = result);
    await _prefs?.setStringList(_kSubscribed, result.toList());
    if (_selected == _allId) await _load();
  }

  Future<void> _showAttachmentCache() async {
    final total = await noticeAttachmentStore.totalSize();
    if (!mounted) return;
    final clear = await showDialog<bool>(
      animationStyle: AnimationStyle.noAnimation,
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('附件缓存'),
        content: StatefulBuilder(
          builder: (context, setDialogState) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '已下载附件共 ${formatBytes(total)}。附件点击时下载并在 '
                'App 内打开 Word/Excel/PPT（单个不超过 20 MB）。',
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('后台预下载附件'),
                subtitle: const Text('默认关。开启后更新通知结束 20 秒后低优先级下载，可能占网络'),
                value: _prefetchEnabled,
                onChanged: (v) async {
                  setDialogState(() => _prefetchEnabled = v);
                  await _prefs?.setBool(_kPrefetch, v);
                  if (!v) _prefetchTimer?.cancel();
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('关闭'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('清理附件缓存'),
          ),
        ],
      ),
    );
    if (clear == true) {
      await noticeAttachmentStore.clear();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('附件缓存已清理')));
      }
    }
  }

  Future<void> _open(NoticeItem item) async {
    setState(() => _read = {..._read, item.id});
    // 已读记录封顶，避免无限增长。
    final kept = _read.toList();
    await _prefs?.setStringList(
      _kRead,
      kept.length > 500 ? kept.sublist(kept.length - 500) : kept,
    );
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => NoticeDetailScreen(item: item)),
    );
  }

  String _dateText(DateTime? date) {
    if (date == null) return '';
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final diff = today.difference(DateTime(date.year, date.month, date.day));
    if (diff.inDays == 0) return '今天';
    if (diff.inDays == 1) return '昨天';
    return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
  }

  List<NoticeItem>? _unreadItems;
  Set<String>? _unreadRead;
  int _unreadCount = 0;

  int get _unread {
    if (!identical(_unreadItems, _items) || !identical(_unreadRead, _read)) {
      _unreadItems = _items;
      _unreadRead = _read;
      _unreadCount = _items.where((e) => !_read.contains(e.id)).length;
    }
    return _unreadCount;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final unread = _unread;
    final personal =
        context.watch<AcademicStore?>()?.notices ??
        const <String, PersonalNotice>{};
    final visible = filteredNotices(
      _items,
      personal,
      scope: _scope,
      category: _category,
      query: _query,
    );
    final reviews = _items
        .where(
          (item) =>
              (personal[articleKey(item.url)]?.match.state ??
                  Relevance.review) ==
              Relevance.review,
        )
        .length;
    return Scaffold(
      appBar: AppBar(
        title: Text(unread > 0 ? '通知（$unread）' : '通知'),
        actions: [
          IconButton(
            icon: Icon(
              _search ? Icons.search_off_rounded : Icons.search_rounded,
            ),
            tooltip: _search ? '关闭搜索' : '搜索通知',
            onPressed: () => setState(() {
              _search = !_search;
              _query = '';
            }),
          ),
          IconButton(
            icon: const Icon(Icons.storage_rounded),
            tooltip: '附件缓存',
            onPressed: _showAttachmentCache,
          ),
          IconButton(
            icon: const Icon(Icons.tune_rounded),
            tooltip: '订阅来源',
            onPressed: _editSubscriptions,
          ),
          IconButton(
            icon: const Icon(Icons.done_all_rounded),
            tooltip: '全部已读',
            onPressed: () async {
              setState(() => _read = {..._read, ..._items.map((e) => e.id)});
              await _prefs?.setStringList(_kRead, _read.toList());
            },
          ),
        ],
      ),
      body: Column(
        children: [
          if (_search)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                autofocus: true,
                textInputAction: TextInputAction.search,
                decoration: const InputDecoration(
                  hintText: '标题、来源、对象或已缓存正文',
                  prefixIcon: Icon(Icons.search),
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
          SizedBox(
            height: 52,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              children: [
                ChoiceChip(
                  label: const Text('全部订阅'),
                  selected: _selected == _allId,
                  onSelected: (_) => _select(_allId),
                ),
                for (final s in NoticeSources.all) ...[
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: Text(s.name),
                    selected: _selected == s.id,
                    onSelected: (_) => _select(s.id),
                  ),
                ],
              ],
            ),
          ),
          NoticeFilters(
            scope: _scope,
            category: _category,
            reviews: reviews,
            onScope: (v) => setState(() => _scope = v),
            onCategory: (v) => setState(() => _category = v),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Row(
              children: [
                Expanded(
                  // 只有按钮随进度/秒数局部刷新，整页与列表不重建。
                  child: ValueListenableBuilder(
                    valueListenable: _progress,
                    builder: (context, p, _) => FilledButton.icon(
                      onPressed: _loading ? null : _updateNow,
                      icon: _loading
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.refresh_rounded),
                      label: Text(
                        _loading
                            ? '更新中… ${p.done}/${p.total} 个栏目 · 已用 ${p.elapsed} 秒'
                            : '立即更新',
                      ),
                    ),
                  ),
                ),
                if (_loading) ...[
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: () => _cancelToken?.cancel(),
                    child: const Text('取消'),
                  ),
                ],
              ],
            ),
          ),
          if (_loading && _items.isNotEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text('后台抓取完成后自动刷新，最长 60 秒，可点取消'),
            ),
          if (_diag != null && !_loading)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                _diag!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.outline,
                ),
              ),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Row(
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 16,
                    color: theme.colorScheme.error,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _error!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () async {
                await _load();
              },
              child: _loading && _items.isEmpty
                  ? Center(
                      child: ValueListenableBuilder(
                        valueListenable: _progress,
                        builder: (context, p, _) => Text(
                          '更新中… ${p.done}/${p.total} 个栏目 · 已用 ${p.elapsed} 秒',
                        ),
                      ),
                    )
                  : visible.isEmpty
                  ? ListView(
                      children: [
                        const SizedBox(height: 64),
                        Center(
                          child: Text(
                            _items.isEmpty ? '暂无通知，下拉刷新' : '当前筛选没有通知',
                          ),
                        ),
                      ],
                    )
                  : ListView.separated(
                      scrollCacheExtent: const ScrollCacheExtent.pixels(300),
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                      itemCount: visible.length + 1,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        if (index == visible.length) {
                          return Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Text(
                              _cachedAt == null
                                  ? '来源：协和官网'
                                  : '来源：协和官网 · 更新于 ${_dateText(_cachedAt)}',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.outline,
                              ),
                            ),
                          );
                        }
                        final item = visible[index];
                        final notice = personal[articleKey(item.url)];
                        final badge = notice?.match.state.label ?? '待核对 · 未读正文';
                        final isUnread = !_read.contains(item.id);
                        final source =
                            _sourceById[item.sourceId] ??
                            NoticeSources.all.first;
                        return ListTile(
                          key: ValueKey(item.id),
                          contentPadding: EdgeInsets.zero,
                          leading: isUnread
                              ? Container(
                                  width: 8,
                                  height: 8,
                                  margin: const EdgeInsets.only(top: 8),
                                  decoration: BoxDecoration(
                                    color: theme.colorScheme.error,
                                    shape: BoxShape.circle,
                                  ),
                                )
                              : const SizedBox(width: 8),
                          title: Text(
                            item.title,
                            style: TextStyle(
                              fontWeight: isUnread
                                  ? FontWeight.w700
                                  : FontWeight.w400,
                            ),
                          ),
                          subtitle: Text(
                            '${source.name} · ${_dateText(item.date)}\n${notice?.info.category.label ?? categoryOf(item.title).label} · $badge',
                          ),
                          trailing: const Icon(
                            Icons.chevron_right_rounded,
                            size: 20,
                          ),
                          onTap: () => _open(item),
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class NoticeDetailScreen extends StatefulWidget {
  const NoticeDetailScreen({super.key, required this.item});
  final NoticeItem item;

  @override
  State<NoticeDetailScreen> createState() => _NoticeDetailScreenState();
}

class _NoticeDetailScreenState extends State<NoticeDetailScreen> {
  late final Future<NoticeBody> _future = _body();

  Future<NoticeBody> _body() async {
    final store = context.read<AcademicStore?>();
    final id = articleKey(widget.item.url);
    if (store != null) {
      final cached = store.notices[id]?.info.body;
      if (cached != null) return cached;
      await store.inspect(widget.item);
      final body = store.notices[id]?.info.body;
      if (body != null) return body;
    }
    return fetchNoticeBody(widget.item.url);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final source = NoticeSources.byId(widget.item.sourceId);
    final store = context.watch<AcademicStore?>();
    final notice = store?.notices[articleKey(widget.item.url)];
    return Scaffold(
      appBar: AppBar(
        title: Text('${source.name}通知'),
        actions: [
          IconButton(
            tooltip: '查看官方原文',
            icon: const Icon(Icons.open_in_new),
            onPressed: () => openOfficialLink(context, widget.item.url),
          ),
        ],
      ),
      body: FutureBuilder<NoticeBody>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError || snapshot.data == null) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: SelectableText(
                  '正文加载失败，可复制链接到浏览器查看：\n${widget.item.url}',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          final body = notice?.info.body ?? snapshot.data!;
          // 段落过滤一次；itemBuilder 按需构建，不预先造全部
          // SelectableText/Image（长通知进页面不再卡一帧）。
          final paragraphs = [
            for (final p in body.paragraphs)
              if (p != widget.item.title) StudentNumbers.display(p),
          ];
          final attachmentEntries = body.attachments.entries.toList();
          final linkEntries = body.links.entries.toList();
          // 0 标题 / 1 来源 / 2 空正文提示 / 段落 / 图片 / 附件 / 链接 / 原文
          final emptyHint = body.isEmpty ? 1 : 0;
          final attachHead = attachmentEntries.isEmpty ? 0 : 1;
          final linkHead = linkEntries.isEmpty ? 0 : 1;
          final total =
              2 +
              (notice == null ? 0 : 1) +
              emptyHint +
              paragraphs.length +
              body.images.length +
              attachHead +
              attachmentEntries.length +
              linkHead +
              linkEntries.length +
              1;
          return SelectionArea(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
              itemCount: total,
              itemBuilder: (context, index) {
                var i = index;
                if (i == 0) {
                  return Text(
                    widget.item.title,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  );
                }
                i--;
                if (i == 0) {
                  return Padding(
                    padding: const EdgeInsets.only(top: 8, bottom: 16),
                    child: Text(
                      '${source.name} · ${widget.item.columnName.isEmpty ? source.columnName : widget.item.columnName}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.outline,
                      ),
                    ),
                  );
                }
                i--;
                if (notice != null) {
                  if (i == 0) {
                    return NoticePersonalPanel(
                      key: ValueKey(store?.session),
                      notice: notice,
                    );
                  }
                  i--;
                }
                if (emptyHint == 1) {
                  if (i == 0) {
                    return const Padding(
                      padding: EdgeInsets.only(bottom: 12),
                      child: Text('这条通知正文在官网以附件/链接形式发布，请查看下方附件或原文链接。'),
                    );
                  }
                  i--;
                }
                if (i < paragraphs.length) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(
                      paragraphs[i],
                      style: theme.textTheme.bodyMedium?.copyWith(height: 1.6),
                    ),
                  );
                }
                i -= paragraphs.length;
                if (i < body.images.length) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Image.network(
                      body.images[i],
                      // 720 足够手机屏宽显示，解码/内存比 1080 省约一半。
                      cacheWidth: 720,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  );
                }
                i -= body.images.length;
                if (attachHead == 1) {
                  if (i == 0) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Divider(),
                        Text('附件', style: theme.textTheme.titleMedium),
                      ],
                    );
                  }
                  i--;
                  if (i < attachmentEntries.length) {
                    final entry = attachmentEntries[i];
                    return _AttachmentTile(
                      key: ValueKey(entry.value),
                      attachment: AttachmentRef(
                        name: entry.key,
                        url: entry.value,
                      ),
                    );
                  }
                  i -= attachmentEntries.length;
                }
                if (linkHead == 1) {
                  if (i == 0) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Divider(),
                        Text('相关链接', style: theme.textTheme.titleMedium),
                      ],
                    );
                  }
                  i--;
                  if (i < linkEntries.length) {
                    final entry = linkEntries[i];
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.link_rounded),
                      title: Text(entry.key),
                      subtitle: Text(entry.value),
                    );
                  }
                  i -= linkEntries.length;
                }
                return Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Text(
                    '原文：${widget.item.url}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.outline,
                    ),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}

/// 附件行：显示已下载标记与大小；点击秒开（未下载先下载再开），
/// docx/xlsx/pptx/txt/csv 在 App 内打开，其余交系统应用。
class _AttachmentTile extends StatefulWidget {
  const _AttachmentTile({super.key, required this.attachment});
  final AttachmentRef attachment;

  @override
  State<_AttachmentTile> createState() => _AttachmentTileState();
}

class _AttachmentTileState extends State<_AttachmentTile> {
  CachedAttachment? _cached;
  bool _downloading = false;
  double? _progress;

  @override
  void initState() {
    super.initState();
    noticeAttachmentStore.cached(widget.attachment).then((c) {
      if (mounted && c != null) setState(() => _cached = c);
    });
  }

  IconData get _icon => switch (widget.attachment.kind) {
    AttachmentKind.word => Icons.description_rounded,
    AttachmentKind.excel => Icons.table_chart_rounded,
    AttachmentKind.ppt => Icons.slideshow_rounded,
    AttachmentKind.pdf => Icons.picture_as_pdf_rounded,
    AttachmentKind.image => Icons.image_rounded,
    AttachmentKind.archive => Icons.folder_zip_rounded,
    _ => Icons.attach_file_rounded,
  };

  Future<CachedAttachment?> _ensureDownloaded() async {
    if (_cached != null) return _cached;
    setState(() {
      _downloading = true;
      _progress = null;
    });
    try {
      final cached = await noticeAttachmentStore.download(
        widget.attachment,
        onProgress: (received, total) {
          if (!mounted || total == null || total <= 0) return;
          final next = received / total;
          // 只在百分比变化时重建，避免下载流每块都刷界面。
          if (_progress == null ||
              (next * 100).round() != (_progress! * 100).round()) {
            setState(() => _progress = next);
          }
        },
      );
      if (mounted) setState(() => _cached = cached);
      return cached;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('附件下载失败：$e')));
      }
      return null;
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  Future<void> _open() async {
    final ref = widget.attachment;
    if (ref.privateTable) {
      final rows =
          context.read<AcademicStore?>()?.publicRows(ref.url) ??
          const <ExamRecord>[];
      await Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => PrivateTableViewer(ref: ref, records: rows),
        ),
      );
      return;
    }
    final cached = await _ensureDownloaded();
    if (cached == null || !mounted) return;
    if (widget.attachment.viewableInApp) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => AttachmentViewerScreen(cached: cached),
        ),
      );
    } else {
      final ok = await openAttachmentExternally(cached);
      if (!ok && mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('没有可打开这个附件的应用')));
      }
    }
  }

  Future<void> _menu() async {
    final action = await showModalBottomSheet<String>(
      sheetAnimationStyle: AnimationStyle.noAnimation,
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.open_in_new_rounded),
              title: const Text('用其他应用打开'),
              onTap: () => Navigator.pop(context, 'external'),
            ),
            if (_cached != null)
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded),
                title: const Text('删除已下载附件'),
                onTap: () => Navigator.pop(context, 'delete'),
              ),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'delete') {
      await noticeAttachmentStore.remove(widget.attachment);
      if (mounted) setState(() => _cached = null);
    } else if (action == 'external') {
      final cached = await _ensureDownloaded();
      if (cached != null && mounted) {
        final ok = await openAttachmentExternally(cached);
        if (!ok && mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('没有可打开这个附件的应用')));
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ref = widget.attachment;
    final subtitle = ref.privateTable
        ? '本机脱敏预览 · 不缓存原文件'
        : _downloading
        ? '下载中…${_progress == null ? '' : ' ${(_progress! * 100).round()}%'}'
        : _cached != null
        ? '已下载 · ${formatBytes(_cached!.size)} · '
              '${ref.viewableInApp ? '点击在 App 内打开' : '点击用其他应用打开'}'
        : ref.viewableInApp
        ? '点击下载并在 App 内打开'
        : '点击下载并用其他应用打开';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(_icon),
      title: Text(StudentNumbers.display(ref.name)),
      subtitle: Text(
        subtitle,
        style: _cached != null
            ? TextStyle(color: theme.colorScheme.primary)
            : null,
      ),
      trailing: _downloading
          ? SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                value: _progress,
              ),
            )
          : _cached != null
          ? Icon(
              Icons.check_circle_rounded,
              size: 20,
              color: theme.colorScheme.primary,
            )
          : const Icon(Icons.download_rounded, size: 20),
      onTap: _downloading ? null : _open,
      onLongPress: _downloading || ref.privateTable ? null : _menu,
    );
  }
}
