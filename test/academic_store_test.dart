import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:newclass/core/exams/academic_data.dart';
import 'package:newclass/core/exams/exam_record.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/core/student/audience_matcher.dart';
import 'package:newclass/core/student/student_profile.dart';
import 'package:newclass/data/academic_cache.dart';
import 'package:newclass/data/academic_sync.dart';
import 'package:newclass/data/exam_reminders.dart';
import 'package:newclass/data/official_requests.dart';
import 'package:newclass/features/exams/academic_store.dart';
import 'package:newclass/features/notices/notices.dart';
import 'package:newclass/features/notices/notice_insights.dart';
import 'package:newclass/features/notices/notice_personal_panel.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'fakes.dart';

class TestAlerts implements ExamReminders{
  final calls=<(int,int,bool)>[];
  @override
  Future<bool> request()async=>true;
  @override
  Future<void> reconcile(SettingsStore s,int revision,List<PersonalExam> exams,{bool switching=false})async{
    calls.add((revision,exams.where((e)=>e.active).length,switching));
  }
}

const timetable=NoticeItem(sourceId:'jw',title:'2026-2027学年第一学期期末考试安排表',
  url:'https://cuc.fjnu.edu.cn/jw/2026/1216/c777a46901/page.htm');
const listing=NoticeItem(sourceId:'jw',title:'选课通知',url:'https://cuc.fjnu.edu.cn/jw/2026/1216/c777a481/page.htm');
const profile=StudentProfile(year:2026,training:Training.regular,department:'国际商学系',major:'国际经济与贸易',classNo:2);
final account='105'.padLeft(12,'0');
final now=DateTime(2026,12,20,9);
final secret=List.filled(32,18);
const page='<div class="wp_articlecontent"><p>请点击附件</p><a href="/_upload/article/files/test.xls">学生考试安排表.xls</a></div>';
http.Response html(String source)=>http.Response(source,200,headers:{'content-type':'text/html; charset=utf-8'});
ExamRecord myExam(String course)=>ExamRecord(course:course,term:'手动安排',kind:ExamKind.normal,day:DateTime(2027,1,20),
  time:(start:570,end:690),room:'B2-301',audience:'本人',source:'',updated:now,manual:true);

void main(){
 TestWidgetsFlutterBinding.ensureInitialized();
 late Directory temp;
 late AcademicCache cache;
 late SettingsStore settings;
 late FakeCredentialStore credentials;
 late TestAlerts alerts;

 setUp(()async{
   temp=await Directory.systemTemp.createTemp('cuc-53-test-');
   cache=AcademicCache(directory:temp,secret:secret);
   SharedPreferences.setMockInitialValues({});
   credentials=FakeCredentialStore();
   settings=SettingsStore(await SharedPreferences.getInstance(),credentials);
   await settings.load();
   await settings.saveSetup(account:account,password:'sample',student:profile);
   alerts=TestAlerts();
 });
 tearDown(()async{settings.dispose();await temp.delete(recursive:true);});

 test('启动合并在途检查，离线修改仅本地重算，手动日程、提醒与上一账号隔离',()async{
   final calls=<String>[];
   final sync=AcademicSync(client:MockClient((req)async{
     expect(req.url.host,'cuc.fjnu.edu.cn');expect(req.headers.containsKey('cookie'),isFalse);
     expect(req.url.toString(),isNot(contains(account)));expect(req.body,isEmpty);
     calls.add(req.url.path);
     if(req.url.path.endsWith('test.xls'))return http.Response.bytes(File('test/fixtures/cuc_public_sample.xls').readAsBytesSync(),200);
     return html(page);
   }));
   final store=AcademicStore(settings,cache:cache,reminders:alerts,sync:sync,clock:()=>now,background:true);
   addTearDown(store.dispose);
   await Future.wait(List.generate(12,(_)=>store.refresh(listed:const [timetable])));
   expect(store.message,isNull);expect(calls,hasLength(2));
   expect(store.active,hasLength(3));
   final owner=store.session;
   final current=store.active.first;
   await store.changeExam(owner,current,{'minutes':30});
   final plans=examReminderPlan(store.exams,owner.owner,DateTime.utc(2026,12,1));
   expect(plans.single.at,DateTime.utc(2026,12,23,5,30));
   await store.saveManual(owner,myExam('本地课'));
   await settings.saveStudent(const StudentProfile(year:2026,training:Training.regular,
     department:'国际商学系',major:'电子商务'),ownerRevision:settings.revision);
   final rematched=Completer<void>();
   void listen(){if(!store.busy && !rematched.isCompleted)rematched.complete();}
   store.addListener(listen);listen();await rematched.future.timeout(const Duration(seconds:10));store.removeListener(listen);
   expect(store.active.single.original.course,'本地课');
   expect(calls,hasLength(2));
   await settings.saveSetup(account:'005'.padLeft(12,'0'),password:'demo',
     student:const StudentProfile(year:2026,training:Training.regular,department:'国际商学系',major:'国际经济与贸易',classNo:1));
   expect(store.exams,isEmpty);await store.ensureLoaded();
   expect(alerts.calls.any((e)=>e.$3),isTrue);
   expect(store.exams.any((e)=>e.original.manual),isFalse);
   expect(store.exams.any((e)=>e.preference.minutes!=null),isFalse);
   await expectLater(store.saveManual(owner,myExam('过期页面')),throwsStateError);
   await settings.saveSetup(account:account,password:'sample');
   await store.ensureLoaded();
   expect(store.active.single.original.course,'本地课');
   expect(calls,hasLength(2));
   final cold=AcademicStore(settings,cache:cache,reminders:alerts,background:true);
   addTearDown(cold.dispose);
   await cold.ensureLoaded();
   expect(cold.lastSuccess,now);expect(cold.active.single.record.course,'本地课');
   final files=temp.listSync().whereType<File>();
   for(final f in files){expect(f.readAsStringSync().contains(account),isFalse);}
 });

 test('重启可恢复最后好版本，前后台租约过期与失败退避有界',()async{
   await cache.saveCatalog(AcademicCatalog(exams:[myExam('版本一')],generation:1));
   await cache.saveCatalog(const AcademicCatalog(generation:2));
   await File('${temp.path}/catalog.json').writeAsString('{');
   expect((await cache.loadCatalog()).exams.single.course,'版本一');
   expect(await cache.claim(now,manual:false),isNotNull);
   expect(await cache.claim(now,manual:true),isNull);
   final later=now.add(const Duration(minutes:4));
   final lease=await cache.claim(later,manual:false);
   expect(lease,isNotNull);await cache.release(lease!,later,success:false);
   expect(await cache.claim(later.add(const Duration(minutes:14)),manual:false),isNull);
   final retry=await cache.claim(later.add(const Duration(minutes:16)),manual:false);
   expect(retry,isNotNull);await cache.release(retry!,later,success:true);
   expect(await cache.claim(later.add(const Duration(hours:5)),manual:false),isNull);
   expect(await cache.claim(later.add(const Duration(hours:6)),manual:false),isNotNull);
 });

 test('未改动返回304，附件替换、失效或空表保留可用版本',()async{
   var mode=0,htmlCalls=0,binaryCalls=0;
   final sync=AcademicSync(client:MockClient((req)async{
     if(req.url.path.endsWith('.xls')){
       binaryCalls++;
       if(mode==1){
         expect(req.headers['if-none-match'],'"e1"');return http.Response('',304);
       }
       if(mode==2)return http.Response('none',404);
       if(mode==3)return http.Response.bytes([1,2,3],200);
       if(mode==4)return http.Response.bytes(File('test/fixtures/cuc_public_sample.xlsx').readAsBytesSync(),200,headers:{'etag':'"e2"'});
       return http.Response.bytes(File('test/fixtures/cuc_public_sample.xls').readAsBytesSync(),200,headers:{'etag':'"e1"'});
     }
     htmlCalls++;
     return mode==0?html(page):http.Response('',304);
   }));
   Future<AcademicUpdate> run(AcademicCatalog old,{bool manual=true})=>sync.check(old,secret,
     manual:manual,listed:const [timetable],now:now.add(Duration(minutes:mode)));
   final initial=(await run(const AcademicCatalog())).data;
   expect(initial.exams,isNotEmpty);
   final quiet=await run(initial,manual:false);
   expect(quiet.data,same(initial));expect(htmlCalls,1);
   mode=1;final fresh=await run(initial);
   expect(fresh.ok,isTrue);expect(fresh.data.exams.length,initial.exams.length);
   expect(fresh.data.exams.first.id,initial.exams.first.id);
   for(mode=2;mode<4;mode++){
     final failed=await run(fresh.data);
     expect(failed.ok,isFalse);expect(failed.data.exams,same(fresh.data.exams));
   }
   final replacement=await run(fresh.data);
   expect(replacement.ok,isTrue);expect(replacement.data.exams.length,initial.exams.length);
   expect(replacement.data.exams.first.fileVersion,isNot(initial.exams.first.fileVersion));
   expect(binaryCalls,5);
 });

 test('永久错误只请求一次，临时错误只重试一次，拒绝非官网或超限内容',()async{
   for(final code in [400,401,403,404,429,503]){
     var count=0;
     final client=OfficialRequests(MockClient((_)async{count++;return http.Response('error',code);}),backoff:Duration.zero);
     await expectLater(client.fetch(timetable.url),throwsA(isA<OfficialFailure>()));
     expect(count,(code==429 || code==503)?2:1);
     expect(client.diagnostics.last,contains('HTTP $code'));
   }
   var calls=0;
   final client=OfficialRequests(MockClient((_)async{calls++;return http.Response('large',200);}));
   await expectLater(client.fetch('https://cuc.fjnu.edu.cn.other.invalid/xls'),throwsA(isA<OfficialFailure>()));
   await expectLater(client.fetch(timetable.url,limit:4),throwsA(isA<OfficialFailure>()));
   expect(calls,1);
 });

 test('相关、待核对与全部检索独立，修改原文使个人决定过期',()async{
   var text='选课对象：26国贸';
   final sync=AcademicSync(client:MockClient((_)async=>html('<div class="wp_articlecontent"><p>$text</p></div>')));
   final store=AcademicStore(settings,cache:cache,reminders:alerts,sync:sync,background:true);
   addTearDown(store.dispose);
   await store.refresh(listed:const [listing]);
   List<NoticeItem> shown(NoticeScope scope,{String query=''})=>filteredNotices([listing],store.notices,scope:scope,query:query,category:NoticeCategory.selection);
   expect(shown(NoticeScope.related),hasLength(1));
   await store.decideNotice(store.session,'481',store.notices['481']!.info.version,false);
   expect(shown(NoticeScope.related),isEmpty);expect(shown(NoticeScope.all,query:'国贸'),hasLength(1));
   text='选课对象：26国贸2班';await store.refresh(listed:const [listing],manual:true);
   expect(shown(NoticeScope.review),hasLength(1));expect(store.notices['481']?.match.state,Relevance.review);
 });
}
