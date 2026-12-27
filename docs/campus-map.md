# 校园地图：旗山主校区与河西（协和学院）数据说明

本文说明 `lib/features/campus/hexi_plan.dart` 与 `campus_places.dart` 的校园简化图数据、坐标对齐与更新约定。地图仅用于校内示意与搜索定位，**不是测绘数据，也不用于导航或测距**。

## 数据来源

- **OpenStreetMap 贡献者**（ODbL 1.0）：河西路网、水系（星波湖、溪源江）、田径场、篮球场、楼栋轮廓等，用于几何落位。署名与许可：<https://www.openstreetmap.org/copyright>
- **协和学院发布的地图资料**：《协和路，协和星，协和梦》中的道路图、地标图和楼号图，用于核对 A/B/C/D 教学楼、公寓、广场和校门。
- **校方地图 / 导览图 / 卫星图参考**：本地研究资料（`build/probe53/reference*.png` 与 `build/probe54/source*.png`、`official*.jpeg`，均为本地资料，不随仓库分发），用于交叉核对田径场、东门和创新创业园的朝向与相对位置。
- **旗山主校区公开资料**：福建师范大学校方平面图、FJNU Wiki（<https://fjnu.nekoark.com/>，含[住宿](https://fjnu.nekoark.com/live/living/)、[校园设施](https://fjnu.nekoark.com/service/facilities/)、[校园导航](https://fjnu.nekoark.com/service/safari/)）与学校公开的通知/公示，用于核对生活区、楼名、道路和近年新建公寓。
  - 福建师范大学基建处：[关于河东南区 1-3 号学生公寓楼工程施工的通告](https://jjc.fjnu.edu.cn/ae/0c/c2420a372236/page.htm)（李苑 9-11 号楼）
  - 福建师范大学财务处：[关于旗山校区新建学生公寓住宿费收费标准的公示](https://cwc.fjnu.edu.cn/32/07/c15751a406023/page.htm)
  - 福建师范大学：[旗山校区部分道路、湖、桥、学生生活区命名方案公示](https://www.fjnu.edu.cn/01/02/c18a258/page.htm)

## 坐标与对齐

- 地图画布为 `campusMapWidth × campusMapHeight`（见 `campus_places.dart` / `campus_vector.dart`）。
- 河西使用独立局部平面坐标 `(east, south)`，单位为示意图面单位，不是经纬度。
- `CampusPlace.hexi` 把局部坐标换算到校园画布：
  - `x = (hexiLeft + east * hexiScale) / campusMapWidth`
  - `y = (hexiTop + south * hexiScale) / campusMapHeight`
  - 常量：`hexiLeft = 20`、`hexiTop = 1270`、`hexiScale = 0.62`
- 搜索、点击热区、标签位置和 `HexiPlan.draw` 使用同一组局部坐标，避免“图上位置”和“搜索定位”各用一套数据。

## 本轮布局约定（v1.0.53 / v1.0.54）

- **协和田径场**：位于学府南路以东、溪源江西岸、创新创业园以北；长轴约西北—东南走向，西侧看台单独绘制。
- **河西篮球场**：位于学府南路西侧、实验楼南侧、星魁/星樵公寓东侧。
- **创新创业园**：位于田径场南侧、学府南路与溪源江之间；不猜测单栋楼座。
- **教学楼**：A/B 各 3 栋，西侧 B、东侧 A，均由南向北 1→3 号；C1 在南、C2 在北。C3、D1 无独立图示位置，保留楼区/搜索提示，不猜测具体教室。
- 旧名称兼容：`协和运动区 → 协和田径场`、`协和西门 → 协和西南门`、`河西D1楼 → 实验楼`、`河西C3楼 → C楼`；`小白停车点` 已移除。
- 道路/步道不得穿过楼栋、跑道和看台，由 `test/hexi_plan_test.dart` 做几何校验；修坐标时不要删除或弱化这项检查。

## 旗山主校区补充（2026-12-27）

- 生活区别名：A 区＝榕苑、B 区＝桂苑、C 区＝桃苑、D 区＝李苑、南区＝兰苑（宿舍区，网页常用简称）。
- 补充近年来校方公开信息中的新宿舍：**李苑 10、11 号楼**（李苑 9-11 号楼为新建学生公寓）与 **兰苑 11 号楼**。图上位置按生活区范围示意落位，未做实测坐标校准。
- 补充/更正名称与别名：
  - 宝琛广场：知明、笃行、立诚、致广四栋教学楼中间，别名为钟楼 / 钟楼广场 / 名贤园。
  - 传播学院：星雨剧场位于传播学院旁，近兰苑 5-6 号楼。
  - 体育楼（体科楼）、室内体育馆（体训馆）、行政楼（佘明培楼）。
  - 海外教育学院（索莱达大楼、国际教育学院）、软件学院（计算机与网络空间安全学院、计网学院）、旅游学院（文化旅游与公共管理学院）。
  - 校团委（校团委楼、老团委楼、素拓中心）、校医院位置说明、网球场的东区/西区称呼、室外游泳池的游泳馆称呼。
- 参考来源包括福建师范大学基建处 2023 年新建公寓施工通告（李苑 9-11 号楼）、2024 年新建公寓收费公示、FJNU Wiki 住宿/校园设施页，以及校医院位置公开说明。

## 更新流程

1. 修改 `lib/features/campus/hexi_plan.dart`（路网、水系、运动场与绘制）、`campus_places.dart`（地点、别名、坐标）和/或相关绘制逻辑。
2. 跑 `flutter test test/hexi_plan_test.dart test/campus_map_test.dart`。
3. 可用 `build/probe54/map_render_test.dart` 或 `build/probe55/main_render_test.dart` / `main_detail_test.dart` 生成本地渲染图做人工目检；`build/` 不进入 Git。
4. 地图属于示意用途；涉及真实地点的改动需对照上述来源交叉核实，不能凭目测移动图标。新建宿舍没有精确点位时宁可按生活区示意落位，并在文档中注明。
