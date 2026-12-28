<p align="center">
  <img src="assets/xiehe_day.webp" width="720" alt="协和 · 旗山校园插画">
</p>

<h1 align="center">协和</h1>
<p align="center">福建师范大学协和学院学生的课表与校园生活助手</p>
<p align="center">
  <a href="https://github.com/fususususu/-newclass-cuc/releases/latest/download/newclass.apk"><strong>下载 Android 安装包</strong></a>　·　
  <a href="https://github.com/fususususu/-newclass-cuc/releases/tag/v1.0.59">1.0.59 发布说明</a>　·　
  <a href="CHANGELOG.md">更新记录</a>
</p>

协和由学生独立开发，基于 [newclass](https://github.com/adnogpu/newclass) 适配协和学院，供同学们查课表、核对考试、看通知和找校园服务。**本项目为非官方应用。**

## 1.0.59 新增校园生活指南

打开底部 **校园 → 总览**，可以直接选服务，也可以先在地图上找到楼栋，再看楼内的餐厅或办事信息。

| 校园总览 | 餐厅与楼层 | 地图联动 | 索书号查询 |
| :---: | :---: | :---: | :---: |
| ![校园总览的五个入口](docs/screenshots/1.0.59/campus59.png) | ![和熙园分楼层营业时间](docs/screenshots/1.0.59/food59.png) | ![榕苑餐饮楼位置与楼层](docs/screenshots/1.0.59/map59.png) | ![TP311 对应二楼综合书库](docs/screenshots/1.0.59/lookup59.png) |

- **校园餐厅**　查旗山校区 14 家餐厅的楼层、方位和营业时间。和熙园一楼与二楼分别列出，随园餐厅按早、中、晚餐分时段显示。
- **校医院**　区分旗山与仓山急诊电话，查看冬夏急诊时间、常用科室和就诊步骤。
- **心理咨询**　查星魁楼一楼心理健康教育中心的值班时间、免费咨询预约方式和心理援助热线。
- **协和图书馆**　输入索书号首字母查楼层。比如输入 TP311，就能看到二楼综合书库。周三中午闭馆单独提示。

指南参考学生手册第 143–148 页。营业、开馆和接诊时间可能调整，请以校方最新通知为准。

## 安装与更新

支持 Android 8.0 及以上版本。打开 [最新发布页](https://github.com/fususususu/-newclass-cuc/releases/latest)，在 Assets 下下载 **newclass.apk**。已安装同签名旧版的同学可直接覆盖升级，无需先卸载。若要校验下载文件，请使用同一版本的 SHA256SUMS.txt。

应用内「GitHub 更新」可打开项目页面，目前需手动下载安装包。

## 课表、考试与校园服务

- **课表**：从协和教务同步本人课表，提供今日课表与周课表；支持本地缓存、上下课倒计时、调休/补课、学期归档、桌面组件等。
- **考试中心**：聚合学院教务部公开的考试总表和通知，结合个人年级、专业、班级匹配考试；支持手动添加考试、个人考试清单和本地提醒。
- **通知**：读取教务部及各院系官网通知，可订阅来源、搜索、标记未读，支持附件在应用内查看和离线缓存。
- **校园地图**：覆盖旗山主校区与河西（协和学院）校区，支持地点搜索、别名查找、收藏和课程教室定位。地图为离线示意图，**不用于导航或测距**；坐标、数据来源和维护约定见 [docs/campus-map.md](docs/campus-map.md)。
- **学习与校园**：作业与待办、空教室查询、校历与倒计时、学期回顾、校园天气等；部分教务接口需要连接校园网或校园 VPN，页面会给出对应提示。

## 首次使用

1. 在首次设置中填写本人教务账号和密码，点击“开始使用”。
2. 在校园网环境下同步课表；若周次不准，在设置里调整开学日期。
3. 考试对象、培养类型和班级信息以本人确认为准；选课、报名、缴费等仍需通过学院官方渠道办理。
4. 应用中的成绩、考试查询等教务页面依赖学院系统结构，部分功能仍在校园网环境中验证，请以页面提示和学院通知为准。

## 使用技巧

在「设置 → 个性化与课表 → 启动动画」可预览七个时段的星门动画，或关闭开屏。开屏使用本地资源，静音播放，轻触可跳过。普通冷启动时长约 2.8 秒，切回应用不重复播放。

在「学习 → 个人考试中心 → 待核对」确认或排除一条后，会自动进入下一条。已确认但时间、考场待补齐或存在冲突的考试保留在待考列表，完善后再进入日程。

请遵守学院教务系统和校园网络的使用规定。本应用不代表学校立场，也不替代学院官方通知。

## 数据与隐私

- 教务账号和密码保存在本机的系统安全存储中；课表请求直连学院教务系统。
- 通知、考试总表和校历来自学院官网公开页面。地图和校园生活指南可离线查看。
- 作业与待办、个人考试、收藏、主题等数据保存在本机，换机时可通过应用内备份码迁移。
- 默认构建不开启使用统计，没有广告。

## 开发与构建

环境：Flutter 3.50.1、Dart 3.14、JDK 17、Android SDK 36。当前主要验证 Android。

```powershell
flutter pub get
flutter analyze
flutter test test/campus_guide_test.dart test/campus_map_test.dart test/hexi_plan_test.dart test/app_version_test.dart
flutter build apk --release
```

- GitHub Actions：`.github/workflows/main.yml` 在 push 到 `main` 时执行分析、适配测试并构建 release APK，构建产物以 Actions artifact 保存。
- 仓库不提交生成式图标和验证码模型等大体积资源；CI 会在构建前生成占位图标并下载 ddddocr 模型。本地构建若缺少这些资源，请参照 workflow 准备。
- 固定签名使用 `android/app/xiehe-signing.keystore.b64`（仅自签分发用途）。不要重新生成 keystore 或修改别名、密码，否则已安装用户无法覆盖升级。
- 发布新版本时，同时修改 `pubspec.yaml` 的 `version: 1.0.N+N` 与 `lib/core/app_version.dart` 的 `buildNumber`、`displayName`、`diagTag`；`test/app_version_test.dart` 会检查一致性。

## 项目结构

- `lib/features/`：课表、通知、考试、校园地图、校历、待办等功能
- `lib/data/`、`lib/core/`：教务同步、数据模型、存储与网络
- `test/`：单元测试和界面冒烟测试
- `docs/`：地图数据等维护文档
- `.github/workflows/`：Android APK 与 iOS 构建流程

## 来源与许可

- 原项目：[adnogpu/newclass](https://github.com/adnogpu/newclass)，MIT 许可；本仓库保留其许可证与版权声明，见 [LICENSE](LICENSE)。
- 河西校区部分地图几何来自 OpenStreetMap 贡献者（ODbL 1.0），详见 [docs/campus-map.md](docs/campus-map.md)。
- 本地验证码识别使用 ddddocr 模型与 ONNX Runtime；相关许可说明见 [third_party/ddddocr-LICENSE](third_party/ddddocr-LICENSE) 和上游项目。
