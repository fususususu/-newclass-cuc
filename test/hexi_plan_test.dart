import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/features/campus/campus_places.dart';
import 'package:newclass/features/campus/hexi_plan.dart';

Offset at(String name)=>HexiPlan.anchor(HexiPlan.places[name]!);
Offset rotated(Offset origin,double angle)=>Offset(
    math.cos(angle)*origin.dx+math.sin(angle)*origin.dy,
    -math.sin(angle)*origin.dx+math.cos(angle)*origin.dy);

Iterable<Offset> sample(List<double> route)sync*{
  for(int i=2;i<route.length;i+=2){
    final start=Offset(route[i-2],route[i-1]);
    final end=Offset(route[i],route[i+1]);
    final n=(end-start).distance.ceil().clamp(1,5000);
    for(int j=0;j<=n;j++){yield Offset.lerp(start,end,j/n)!;}
  }
}

double edge(Offset p,Offset center,double angle,Size size){
  final d=rotated(p-center,angle);
  return Offset(math.max(0,d.dx.abs()-size.width/2),math.max(0,d.dy.abs()-size.height/2)).distance;
}
void main(){
 test('学院总图 · 河西田径场在学府南路以东、溪源江西岸，西看台与创新创业园分开',(){
   final field=at('协和田径场'),road=at('学府南路'),river=at('溪源江');
   expect(field.dx,greaterThan(road.dx));
   expect(field.dx,lessThan(river.dx));
   expect(field.dy,greaterThan(at('实验幼儿园').dy));
   expect(field.dy+HexiPlan.trackLength/2,lessThan(at('创新创业园').dy));
   expect(at('协和田径场看台').dx,lessThan(field.dx));
   expect(at('协和田径场看台').dx,greaterThan(road.dx));
   expect(at('河西篮球场').dx,lessThan(road.dx));
   expect(at('河西篮球场').dy,greaterThan(at('河西D2楼').dy));
   expect(at('河西篮球场').dx,greaterThan(at('星魁楼').dx));
   expect(at('星渚广场').dy,lessThan(field.dy));
   expect(searchCampusPlaces('协和操场').single.name,'协和田径场');
   expect(searchCampusPlaces('西田').single.name,'西区田径场');
   expect(searchCampusPlaces('小白停车点'),isEmpty);
   expect(matchCampusRoom('河西C1-301')?.name,'河西C1楼');
   expect(matchCampusRoom('河西C3-101'),isNull);
   expect(matchCampusRoom('河西D1-101'),isNull);
   for(final group in ['A','B','C','D']){
     final nums=HexiPlan.places.keys.where((n)=>n.startsWith('河西$group')).toList()..sort();
     for(int i=1;i<nums.length;i++){
       expect(at(nums[i]).dy,lessThan(at(nums[i-1]).dy),reason:nums[i]);
     }
   }
   for(int i=1;i<=3;i++){
     expect(at('河西A$i楼').dx,greaterThan(at('河西B$i楼').dx));
   }
 });
 test('主路、校内步道和球场周围小径不穿过跑道、看台与楼栋',(){
   final failures=<String>[];
   for(final (index,entry) in [
     for(final r in HexiPlan.campusRoads)(r,HexiPlan.roadWidth/2),
     (HexiPlan.boulevard,13.5),(HexiPlan.fieldWalk,3.0),(HexiPlan.bridge,7.5),
     for(final r in HexiPlan.paths)(r,2.0),
   ].indexed){
     final points=sample(entry.$1).toList();
     for(final b in {...HexiPlan.buildings,'协和田径场看台':const Size(18,142)}.entries){
       final angle=b.key=='协和田径场看台'?HexiPlan.fieldAngle:HexiPlan.blockAngle;
       final closest=points.map((p)=>edge(p,at(b.key),angle,b.value)).reduce(math.min);
       if(closest<entry.$2)failures.add('$index / ${b.key} / ${closest.toStringAsFixed(1)}');
     }
     for(final p in points){
       final d=rotated(p-at('协和田径场'),HexiPlan.fieldAngle);
       final dist=Offset(d.dx,math.max(0,d.dy.abs()-(HexiPlan.trackLength-HexiPlan.trackWidth)/2)).distance;
       if(dist<HexiPlan.trackWidth/2+entry.$2){failures.add('$index / 跑道');break;}
     }
   }
   expect(failures,isEmpty);
 });
}
