import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/schedule/schedule_change_marks.dart';
import 'package:newclass/core/schedule/schedule_lessons.dart';

Course _course(String flag, {int day = 4, List<int> weeks = const [17]}) =>
    Course(
      name: '中国近现代史纲要',
      day: day,
      sections: const [5, 6],
      weeks: weeks,
      flag: flag,
    );

void main() {
  test('新旧标签都识别分类与角标', () {
    expect(
      changeMark(_course('停·原周四第5-6节·待补'))!.kind,
      ChangeMarkKind.cancelled,
    );
    expect(changeMark(_course('停课'))!.badge, '停');
    expect(changeMark(_course('调·推迟至周五第7-8节'))!.kind, ChangeMarkKind.movedAway);
    expect(changeMark(_course('调·提前至周三第5-6节'))!.badge, '调');
    expect(changeMark(_course('调·改至第7-8节'))!.kind, ChangeMarkKind.movedAway);
    expect(changeMark(_course('调·原周四第5-6节'))!.kind, ChangeMarkKind.movedIn);
    expect(changeMark(_course('P'))!.kind, ChangeMarkKind.movedIn);
    expect(
      changeMark(_course('补·原周四第5-6节补到周六第5-6节'))!.kind,
      ChangeMarkKind.makeup,
    );
    expect(changeMark(_course('补·原周四第5-6节补到周六第5-6节'))!.badge, '补');
    expect(changeMark(_course('')), isNull);
    expect(changeMark(_course('调112A')), isNull);
  });

  test('新停课标签仍判定为停课', () {
    expect(lessonCancelled(_course('停·原周四第5-6节→补到周六第5-6节')), isTrue);
    expect(lessonCancelled(_course('调·推迟至周五第7-8节')), isFalse);
  });

  test('本周变动只含受影响周并按星期节次排序', () {
    final courses = [
      _course('补·原周四第5-6节补到周六第5-6节', day: 6),
      _course('停·原周四第5-6节→补到周六第5-6节'),
      _course('调·推迟至周五第7-8节', weeks: const [16]),
      _course('', day: 1),
      _course('停课', day: 2, weeks: const []),
    ];
    final changes = weekChangeCourses(courses, 17);
    expect(changes.map((c) => c.day), [4, 6]);
    expect(weekChangeCourses(courses, 16).single.day, 4);
    expect(weekChangeCourses(courses, 18), isEmpty);
  });
}
