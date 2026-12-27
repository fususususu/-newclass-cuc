import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/exams/academic_data.dart';
import 'package:newclass/core/exams/exam_ledger.dart';
import 'package:newclass/core/exams/exam_record.dart';
import 'package:newclass/core/student/student_profile.dart';
import 'package:newclass/data/academic_sync.dart';
import 'package:newclass/features/notices/notices.dart';

/// 显式启用的官网回归，只读取公开页面，不触碰真实账号。输出仅限统计数。
void main(){
  test('协和官网 · 当前考表、考试工作安排、体育与公选课',()async{
    final random=Random.secure();
    final key=List<int>.generate(32,(_)=>random.nextInt(256));
    final source=AcademicSync();
    final notices=[
      const NoticeItem(sourceId:'jw',title:'关于2026-2027学年第一学期期末考试工作安排的通知',url:'https://cuc.fjnu.edu.cn/jw/2026/1118/c777a46241/page.htm'),
      const NoticeItem(sourceId:'jw',title:'2026-2027学年第一学期期末考试安排表',url:'https://cuc.fjnu.edu.cn/jw/2026/1216/c777a46901/page.htm'),
      NoticeItem(sourceId:'jw',title:'2026级大学体育网上选课通知',url:'https://cuc.fjnu.edu.cn/jw/2026/1221/c777a47034/page.htm',date:DateTime(2026,12,21)),
      NoticeItem(sourceId:'jw',title:'院公共选修课选课通知',url:'https://cuc.fjnu.edu.cn/jw/2026/1211/c777a46796/page.htm',date:DateTime(2026,12,11)),
    ];
    final outcome=await source.check(const AcademicCatalog(),key,manual:true,listed:notices,now:DateTime.now());
    final catalog=outcome.data;
    final rows=catalog.exams.where((e)=>articleKey(e.source)=='46901').toList();
    final result=matchExams((records:rows,manual:const [],preferences:const {},profile:
      const StudentProfile(year:2026,training:Training.regular,department:'国际商学系',major:'国际经济与贸易',classNo:2),
      account:'105'.padLeft(12,'0'),localKey:key,courses:const {}));
    final active=result.where((e)=>e.active);
    final checks=catalog.notices.map((id,n)=>MapEntry(id,(n['windows'] as List).length));
    debugPrint('有效公告及时间窗口数 $checks，学生对象 ${rows.length}，确认 ${active.length}，待核对 ${result.where((e)=>e.needsReview).length}，请求诊断 ${source.diagnostics}');
    expect(catalog.notices.length,4,reason:outcome.warning);
    expect(rows.length,greaterThan(850));
    expect(rows.where((e)=>e.day==null),isEmpty);
    expect(rows.any((e)=>e.sourceName.contains('送卷')||e.sourceName.contains('押卷')),isFalse);
    expect(active.any((e)=>e.record.course=='应用写作' && e.record.room=='A2-102' &&
      e.record.start==DateTime(2026,12,23,14)),isTrue);
    expect(active.any((e)=>e.record.course=='市场营销学' && e.record.room=='A2-401' &&
      e.record.start==DateTime(2027,1,11,9,30)),isTrue);
    expect(active.any((e)=>e.record.kind==ExamKind.retake),isFalse);
    expect(checks['47034'],greaterThanOrEqualTo(2));
    expect(checks['46796'],greaterThanOrEqualTo(2));
    final safe=rows.map((e)=>[e.audience,e.notes,e.grade,e.seat,e.course,e.room]).toList();
    expect(RegExp(r'\d{12}').hasMatch(jsonEncode(safe)),isFalse);
  },skip:!const bool.fromEnvironment('VERIFY_CUC'),timeout:const Timeout(Duration(minutes:2)));
}
