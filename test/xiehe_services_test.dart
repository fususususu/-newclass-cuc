import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/features/campus/campus_screen.dart';
import 'package:newclass/features/services/xiehe_services.dart';

void main() {
  test('协和服务聚合两小程序功能，App 内直达与小程序办理分明', () {
    final jiaowuTitles = XieheServices.jiaowu.map((e) => e.title).toList();
    expect(
      jiaowuTitles,
      containsAll(<String>[
        '本周课表',
        '成绩查询',
        '考试安排',
        '校历',
        '课程签到',
        '课堂评价',
        '学业预警',
        '学术讲座',
        '打印电子成绩单 / 在学证明',
        '空教室',
      ]),
    );
    final xuegongTitles = XieheServices.xuegong.map((e) => e.title).toList();
    expect(
      xuegongTitles,
      containsAll(<String>['河西宿舍水电', '请假 / 销假', '宿舍报修', '节假日去向', '学生证补办']),
    );

    final all = [...XieheServices.jiaowu, ...XieheServices.xuegong];
    for (final item in all) {
      if (item.inApp) {
        expect(item.miniProgram, isEmpty, reason: item.title);
      } else {
        expect(
          item.miniProgram,
          anyOf('协和学院智慧教务', '协和智慧学工'),
          reason: item.title,
        );
      }
    }
    // 成绩/考试/课表/校历/水电说明在 App 内直达
    final inApp = all.where((e) => e.inApp).map((e) => e.action).toSet();
    expect(
      inApp,
      containsAll(
        XieheServiceAction.values.where(
          (a) => a != XieheServiceAction.miniProgram,
        ),
      ),
    );
  });

  test('校园页有协和服务标签', () {
    expect(CampusTab.values.map((e) => e.label), contains('协和服务'));
  });
}
