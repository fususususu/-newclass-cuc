import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/features/campus/campus_screen.dart';
import 'package:newclass/features/services/xiehe_services.dart';

void main() {
  test('协和服务只保留 App 内能直接用的功能', () {
    expect(XieheServices.jiaowu.map((e) => e.title), [
      '本周课表',
      '成绩查询',
      '考试安排',
      '通知',
      '校历',
    ]);
    expect(XieheServices.all.map((e) => e.title), [
      '本周课表',
      '成绩查询',
      '考试安排',
      '通知',
      '校历',
    ]);
    // 只能去微信小程序的功能不再列入口
    final titles = XieheServices.all.map((e) => e.title).toSet();
    for (final removed in [
      '我的课程 / 学习进度',
      '课程签到',
      '课堂评价',
      '学业预警',
      '消息订阅',
      '学术讲座',
      '打印电子成绩单 / 在学证明',
      '空教室',
      '请假 / 销假',
      '宿舍水电',
      '宿舍报修',
      '节假日去向',
      '学生证补办',
    ]) {
      expect(titles, isNot(contains(removed)), reason: removed);
    }
    expect(
      XieheServices.all.map((e) => e.action).toSet(),
      XieheServiceAction.values.toSet(),
    );
  });

  test('校园页有协和服务标签', () {
    expect(CampusTab.values.map((e) => e.label), contains('协和服务'));
  });
}
