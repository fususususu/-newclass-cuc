import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/models/course.dart';
import '../../data/schedule_api.dart';
import '../../core/schedule/semester_form.dart';
import '../../core/models/schedule_data.dart';
import '../../core/schedule/schedule_archive.dart';
import '../../core/schedule/schedule_lessons.dart';
import '../../core/schedule/schedule_preferences.dart';
import '../../core/storage/settings_store.dart';
import '../report/semester_report.dart';
import 'schedule_adjustments_page.dart';

Future<DateTime?> pickScheduleDate(
  BuildContext context,
  DateTime start,
  int weeks,
  DateTime initial,
) => showDatePicker(
  context: context,
  helpText: '按日期查看课表',
  firstDate: start,
  lastDate: start.add(Duration(days: weeks * 7 - 1)),
  initialDate: initial,
);

class SchedulePreferencesPage extends StatelessWidget {
  const SchedulePreferencesPage({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.watch<SettingsStore>();
    final slots = SchedulePreferences.baseSlots(store.originalSchedule);
    return _PreferencesEditor(
      key: ValueKey((
        store.schedulePreferencesKey,
        store.schedule?.semester,
        slots.map((e) => e.sections.join(',')).join('/'),
      )),
      store: store,
      slots: slots,
    );
  }
}

class _PreferencesEditor extends StatefulWidget {
  const _PreferencesEditor({
    super.key,
    required this.store,
    required this.slots,
  });
  final SettingsStore store;
  final List<ScheduleSlot> slots;
  @override
  State<_PreferencesEditor> createState() => _PreferencesEditorState();
}

class _PreferencesEditorState extends State<_PreferencesEditor> {
  final _form = GlobalKey<FormState>();
  late final _initial = widget.store.schedulePreferences;
  late BellMode _mode = _initial.mode;
  late bool _weekends = _initial.weekends,
      _room = _initial.room,
      _teacher = _initial.teacher,
      _note = _initial.note;
  late double _opacity = _initial.opacity;
  late final _profiles = {
    for (final e in _initial.profiles.entries) e.key: {...e.value},
  };
  bool _saving = false;

  String _time(ScheduleSlot s) =>
      _profiles[_mode]?[s.sections.join(',')] ??
      SchedulePreferences.example(_mode, s);

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final profiles = {..._initial.profiles};
    for (final mode in BellMode.values.skip(1)) {
      if (_mode != mode && !_profiles.containsKey(mode)) continue;
      final times = {
        for (final s in widget.slots)
          s.sections.join(','):
              (_profiles[mode]?[s.sections.join(',')] ??
                      SchedulePreferences.example(mode, s))
                  .replaceAll(RegExp(r'\s'), ''),
      };
      if (!SchedulePreferences.ordered(times.values)) {
        _message('${mode.label}作息需按节次先后填写，时间不能重叠');
        setState(() => _mode = mode);
        return;
      }
      profiles[mode] = times;
    }
    setState(() => _saving = true);
    try {
      await widget.store.saveSchedulePreferences(
        SchedulePreferences(
          mode: _mode,
          profiles: profiles,
          weekends: _weekends,
          room: _room,
          teacher: _teacher,
          note: _note,
          opacity: _opacity,
        ),
      );
      if (mounted) Navigator.maybePop(context);
    } catch (_) {
      if (mounted) _message('保存失败，请重新打开课表设置');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final store = widget.store;
    final termKey = store.scheduleEditsKey;
    Widget heading(String title) => Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 8),
      child: Text(
        title,
        style: theme.textTheme.titleMedium?.copyWith(
          color: theme.colorScheme.primary,
        ),
      ),
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text('课表设置'),
        actions: [
          TextButton(
            onPressed: _saving ? null : _save,
            child: const Text('保存'),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
          child: Form(
            key: _form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                heading('学期存档'),
                ListTile(
                  title: const Text('多学期课表'),
                  subtitle: const Text('查询上学期和下学期，不改变当前课表'),
                  trailing: const Icon(Icons.date_range_outlined),
                  onTap:()=>Navigator.push(context,MaterialPageRoute<void>(builder:(_)=>const SemesterBrowser())),
                ),
                if (store.scheduleArchives.isEmpty)
                  const Text('同步到新学期时，自动保留原课表、开学日和修改记录。')
                else ...[
                  const Text('历史课表仅供查看，不影响当前学期的桌面组件。'),
                  for (final archive in store.scheduleArchives)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(archive.semester),
                      subtitle: Text(
                        '开学日 ${DateFormat('yyyy.M.d').format(archive.semesterStart)} · ${archive.schedule.maxWeek} 周',
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              _HistoryPage(archive, store.scheduleArchivesKey),
                        ),
                      ),
                    ),
                ],
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('调休与补课'),
                  subtitle: Text(
                    store.schedule == null
                        ? '请先同步课表或添加课程'
                        : '按日期停课或补课 · 已设置 ${store.edits.adjustments.length} 天',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  enabled: store.schedule != null && !_saving,
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => ScheduleAdjustmentsPage(termKey),
                    ),
                  ),
                ),
                heading('上课作息'),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final mode in BellMode.values)
                      ChoiceChip(
                        label: Text(mode.label),
                        selected: _mode == mode,
                        onSelected: (_) => setState(() => _mode = mode),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                if (_mode == BellMode.school)
                  const Text('使用教务课表的节次时间。')
                else ...[
                  const Text(
                    '请核对时间后保存。冬夏模板仅供参考，可分别修改。单独设置的课程时间优先。保存后同步到桌面组件。',
                  ),
                  for (final slot in widget.slots)
                    Padding(
                      padding: const EdgeInsets.only(top: 14),
                      child: TextFormField(
                        key: ValueKey((_mode, slot.sections.join(','))),
                        initialValue: _time(slot),
                        decoration: InputDecoration(
                          labelText: slot.label,
                          hintText: '08:00-09:40',
                        ),
                        onChanged: (v) =>
                            (_profiles[_mode] ??= {})[slot.sections.join(',')] =
                                v,
                        validator: (v) => lessonTime(v ?? '') == null
                            ? '请填写有效时段，如 08:00-09:40'
                            : null,
                      ),
                    ),
                ],
                heading('周课表显示'),
                for (final (title, value, change)
                    in <(String, bool, ValueChanged<bool>)>[
                      ('显示周末', _weekends, (v) => _weekends = v),
                      ('显示教室', _room, (v) => _room = v),
                      ('显示教师', _teacher, (v) => _teacher = v),
                      ('显示备注', _note, (v) => _note = v),
                    ])
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: Text(title),
                    value: value,
                    onChanged: (v) => setState(() => change(v)),
                  ),
                Text('课程底色不透明度 ${(_opacity * 100).round()}%'),
                Slider(
                  value: _opacity,
                  min: .2,
                  max: 1,
                  divisions: 16,
                  onChanged: (v) => setState(() => _opacity = v),
                ),
                const Text('点按课程可编辑颜色。长按课程并拖到新节次可单次调课，长按空白处可新增课程。'),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HistoryPage extends StatefulWidget {
  const _HistoryPage(this.archive, this.owner);
  final ScheduleArchive archive;
  final String owner;
  @override
  State<_HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<_HistoryPage> {
  int _week = 1;
  String _summary(Course c) => [
    c.name,
    ScheduleData.weekdayNames[c.day - 1],
    c.periodLabel,
    c.timeRange,
    c.room,
    c.teacher,
    c.note,
  ].where((s) => s.isNotEmpty).join(' · ');

  @override
  Widget build(BuildContext context) {
    final store = context.watch<SettingsStore>();
    if (store.scheduleArchivesKey != widget.owner ||
        !store.scheduleArchives.any(
          (a) => a.semester == widget.archive.semester,
        )) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('存档已变更，请重新打开')),
      );
    }
    final archive = widget.archive;
    final start = archive.semesterStart;
    final schedule = archive.schedule;
    final first = SemesterCalendar.startOfWeek(start, _week);
    final courses = schedule.coursesFor(week: _week).toList()
      ..sort(
        (a, b) => a.day == b.day
            ? a.startSection.compareTo(b.startSection)
            : a.day.compareTo(b.day),
      );
    return Scaffold(
      appBar: AppBar(
        title: const Text('学期课表'),
        actions: [
          IconButton(
            tooltip: '按日期浏览',
            icon: const Icon(Icons.calendar_month_outlined),
            onPressed: () async {
              final date = await pickScheduleDate(
                context,
                start,
                schedule.maxWeek,
                first,
              );
              if (mounted && date != null) {
                setState(
                  () => _week = SemesterCalendar.weekForDate(date, start),
                );
              }
            },
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              '${archive.semester} · 只读',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(
              '开学日 ${DateFormat('yyyy.M.d').format(start)} · ${archive.preferences.mode.label}作息',
            ),
            Row(
              children: [
                IconButton(
                  tooltip: '上一周',
                  onPressed: _week > 1 ? () => setState(() => _week--) : null,
                  icon: const Icon(Icons.chevron_left_rounded),
                ),
                Expanded(
                  child: Text(
                    '第 $_week 周 · ${DateFormat('M.d').format(first)} – ${DateFormat('M.d').format(first.add(const Duration(days: 6)))}',
                    textAlign: TextAlign.center,
                  ),
                ),
                IconButton(
                  tooltip: '下一周',
                  onPressed: _week < schedule.maxWeek
                      ? () => setState(() => _week++)
                      : null,
                  icon: const Icon(Icons.chevron_right_rounded),
                ),
              ],
            ),
            if (courses.isEmpty) const ListTile(title: Text('本周没有课程')),
            for (final course in courses)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  '${DateFormat('M.d').format(first.add(Duration(days: course.day - 1)))}  ${course.flag == 'P' ? '调 · ' : ''}${course.name}',
                ),
                subtitle: Text(
                  _summary(course).replaceFirst('${course.name} · ', ''),
                ),
              ),
            if (archive.changes.isNotEmpty)
              ExpansionTile(
                expansionAnimationStyle: AnimationStyle.noAnimation,
                title: const Text('教务变动记录'),
                children: [
                  for (final batch in archive.changes)
                    for (final change in batch.changes)
                      ListTile(
                        title: Text(
                          DateFormat('yyyy.M.d').format(batch.fetchedAt),
                        ),
                        subtitle: Text(
                          [
                            if (change.before case final c?)
                              '原 · ${_summary(c)}',
                            if (change.after case final c?)
                              '新 · ${_summary(c)}',
                          ].join('\n'),
                        ),
                      ),
                ],
              ),
            const SizedBox(height: 16),
            FilledButton.tonal(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => SemesterReportPage(
                    schedule: archive.schedule,
                    semesterStart: archive.semesterStart,
                  ),
                ),
              ),
              child: const Text('学期回顾'),
            ),
          ],
        ),
      ),
    );
  }
}

class SemesterBrowser extends StatefulWidget {
 const SemesterBrowser({super.key});
 @override State<SemesterBrowser> createState()=>_SemesterBrowserState();
}
class _SemesterBrowserState extends State<SemesterBrowser>{
 String? loading;
 String? notice;
 Future<void> query(SettingsStore store,String term)async{
  if(loading!=null)return;
  final revision=store.revision;
  final live=store.schedule?.semester;
  setState((){loading=term;notice=null;});
  final api=ScheduleApi();
  try{
    final cookies=await store.readScheduleCookies();
    if(cookies==null||cookies.isEmpty)throw const ScheduleSessionExpiredException();
    api.importCookiesJson(cookies);
    if(!api.sessionMatches(store.account))throw const ScheduleSessionExpiredException();
    final data=await api.fetchSemester(term);
    if(!mounted||revision!=store.revision||live!=store.schedule?.semester)return;
    final archive=await store.cacheSemesterPreview(data,revision);
    if(mounted)open(archive,store);
  }on ScheduleSessionExpiredException{
    notice='请在今日课表中登录并同步后，再查询其他学期。';
  }on ScheduleException catch(e){notice=e.message;}
  on FormatException catch(e){notice=e.message;}
  catch(_){notice='查询未完成，原课表保持不变。请确认校园网连接。';}
  finally{api.close();if(mounted)setState(()=>loading=null);}
 }
 void open(ScheduleArchive archive,SettingsStore store){
  Navigator.push(context,MaterialPageRoute<void>(builder:(_)=>_HistoryPage(archive,store.scheduleArchivesKey)));
 }
 @override Widget build(BuildContext context){
  final store=context.watch<SettingsStore>();
  final live=store.schedule?.semester??'';
  final known=validSemester(live);
  final terms=<String>{if(known)...[adjacentSemester(live,1),live,adjacentSemester(live,-1)],for(final a in store.scheduleArchives)a.semester}.toList()..sort((a,b)=>b.compareTo(a));
  return Scaffold(appBar:AppBar(title:const Text('多学期课表')),body:SafeArea(child:ListView(padding:const EdgeInsets.all(18),children:[
    Text(known?'当前课表 · $live':'学期未识别，请先同步教务课表',style:Theme.of(context).textTheme.titleLarge),
    const SizedBox(height:10),
    const Text('查看其他学期不会改变当前周次、桌面组件或云备份。查询新课表需要连接校园网。'),
    if(loading!=null)const LinearProgressIndicator(),
    if(notice!=null)Padding(padding:const EdgeInsets.symmetric(vertical:12),child:Text(notice!,style:TextStyle(color:Theme.of(context).colorScheme.error))),
    for(final term in terms)Builder(builder:(context){
      final archive=store.scheduleArchives.where((e)=>e.semester==term).firstOrNull;
      final current=term==live;
      final schedule=current?store.schedule:archive?.schedule;
      final title=current?'当前学期':known&&term==adjacentSemester(live,1)?'下学期':known&&term==adjacentSemester(live,-1)?'上学期':'其他学期';
      return Card(child:ListTile(
        title:Text('$title · $term'),
        subtitle:Text(schedule==null?'点击查询教务课表':'${schedule.courses.map((c)=>c.name).toSet().length} 门课 · ${schedule.maxWeek} 周${current?'':' · 只读'}'),
        onTap:current?()=>Navigator.pop(context):archive!=null?()=>open(archive,store):loading==null?()=>query(store,term):null,
        trailing:current?const Icon(Icons.check_circle_outline):IconButton(tooltip:archive==null?'查询该学期':'更新该学期',onPressed:loading==null?()=>query(store,term):null,icon:Icon(archive==null?Icons.cloud_download_outlined:Icons.refresh))
      ));
    }),
  ])));
 }
}
