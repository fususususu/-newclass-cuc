<p align="center">
  <img src="assets/xiehe_day.webp" width="720" alt="协和 · 旗山校园插画">
</p>

<h1 align="center">协和</h1>
<p align="center">福建师范大学协和学院学生的课表与校园生活助手</p>
<p align="center">
  <a href="https://github.com/fususususu/-newclass-cuc/releases/latest/download/newclass.apk"><strong>下载 Android 安装包</strong></a>　·　
  <a href="https://github.com/fususususu/-newclass-cuc/releases/latest">全部平台下载</a>　·　
  <a href="https://fususususu.github.io/-newclass-cuc/">网页版</a>　·　
  <a href="https://github.com/fususususu/-newclass-cuc/releases/tag/v1.0.66">1.0.66 发布说明</a>　·　
  <a href="CHANGELOG.md">更新记录</a>
</p>

协和由学生独立开发，基于 [newclass](https://github.com/adnogpu/newclass) 适配协和学院。支持 Android、iPhone、Windows 和网页版：查课表、核对考试、看通知、找校园服务、查看校园地图，并在自己的设备之间同步课表。**本项目为非官方应用。**

## 最新版本：1.0.66

| 平台 | 获取方式 | 主要功能 |
| --- | --- | --- |
| Android 8.0+ | [newclass.apk](https://github.com/fususususu/-newclass-cuc/releases/latest/download/newclass.apk) | 教务同步、应用内更新、课表云备份、校园地图 196 个地点标记、桌面组件、星门开屏 |
| iPhone | [xiehe-unsigned.ipa](https://github.com/fususususu/-newclass-cuc/releases/latest/download/xiehe-unsigned.ipa) | 未签名标准版，需要自行签名安装；应用内只检查版本并打开发布页。也可以使用网页版或苹果快捷指令取课 |
| Windows x64 | [发布页](https://github.com/fususususu/-newclass-cuc/releases/latest) 中的 `Xiehe-Windows-x64-<版本>.zip` | 解压后运行 `Xiehe.exe`；教务同步与手机扫码授权、自动云备份、课表图片/日历导出、待办附件、好友课表、壁纸、设置文件备份 |
| 网页版 / PWA | [fususususu.github.io/-newclass-cuc](https://fususususu.github.io/-newclass-cuc/) | 免安装，可添加到主屏幕；离线课表与地图、书签/网页归档导入、苹果快捷指令取课、校园地图 196 个地点标记 |

**近期更新**（完整见 [CHANGELOG](CHANGELOG.md)）

- **1.0.66**：更正 1.0.65 的两处地图问题——实验幼儿园移到主校区立诚楼南侧、音乐楼西侧（原手绘图实训中心位置），实训中心回到河西创新创业园；西区田径场摆正，地点标记不再盖住跑道；四端同步并刷新网页缓存。
- **1.0.65**：校正校园地图——实训中心移回主校区立诚楼南侧，河西保留创新创业园；校园范围边界改为同一轮廓包住主校区与河西；四端地图同步并重新生成网页版地图资源。
- **1.0.64**：Android、iPhone、Windows 和网页版校园地图均支持 196 个地点。点击圆点定位，点击数字选择附近地点，可隐藏标记查看底图。
- **1.0.63**：Windows 自动备份按学号和北京时间归档；升级后首次同步补传一次，后续课表没有变化时不重复上传。网页可选填备份学号。
- **1.0.62**：新增原生 Windows 桌面版，支持侧栏导航、课表同步与手机授权、课表图片及日历导出、待办附件、好友课表文件、壁纸选择及个人设置文件备份。
- **1.0.61**：Android 新增按教务账号隔离的课表云备份，用户主动绑定后加密上传，支持暂停、手动备份和授权网页只读登录；网页新增安卓扫码确认，校园网电脑本地版可登录教务并读取课表。
- **1.0.60**：启动时自动检查协和 GitHub 正式版，支持手动检查、关闭提醒和跳过指定版本；Android 按版本下载并校验 APK，安装由用户确认；iOS 检查未签名 IPA 并提供发布页入口。
- **1.0.59**：校园总览新增餐厅、校医院、心理咨询和协和图书馆指南；地图按楼关联 14 家餐厅。

## 安装与更新

- **Android**：下载 `newclass.apk` 安装；已安装同签名旧版可以直接覆盖升级，无需卸载。Android 版启动时会自动检查 GitHub 正式版，也可以在“设置 → 检查更新”手动检查；下载会校验 SHA256，安装由系统确认。下载失败时可从发布页手动下载。
- **iPhone**：发布页提供的是未签名标准版 `xiehe-unsigned.ipa`，无法直接安装，需要自行签名后安装。应用内更新只会检查版本并打开 GitHub 发布页，不会在应用内下载安装。需要免签使用时，请用网页版或苹果快捷指令。
- **Windows**：下载 `Xiehe-Windows-x64-<版本>.zip`，完整解压后运行 `Xiehe.exe`，无需安装。Windows 没有应用内自动更新，请从发布页下载新版本。
- **网页版 / PWA**：直接打开 [网页版](https://fususususu.github.io/-newclass-cuc/)。在浏览器菜单中选择“添加到主屏幕”可获得接近应用的入口；首次打开后支持离线使用，网页缓存版本会随发布自动更新。
- 各发布附件旁提供 `SHA256SUMS.txt`，可用于核对下载完整性。

## 课表与多端同步

- **Android**：从协和教务同步本人课表，提供今日课表与周课表，支持本地缓存、上下课倒计时、调休/补课、学期归档和桌面组件。课表云备份按教务账号隔离；在“设置 → 课表云备份”中主动绑定后，课表会加密上传，支持暂停、手动备份，并可授权网页只读查看。
- **Windows**：原生桌面版支持在校园网内登录教务同步课表，也可以由手机扫码授权；开启后自动备份，升级后首次同步会补传一次，内容相同则不重复上传。另支持课表图片和日历导出、待办附件、好友课表文件、壁纸及个人设置文件备份。
- **网页版与 iPhone**：网页版提供“从学校教务导入”。在可信校园网内打开学校原页登录后，可复制课表粘贴、用 Safari 书签取课，或导入 Safari 的 `.webarchive` 网页归档；解析在浏览器本地进行，不会自动上传，调课或课表变化后需要重新导入。校园网 Windows 电脑还可以使用网页版的本地取课助手直接登录教务，详见 [tool/campus_web/README.md](tool/campus_web/README.md)。
- **苹果快捷指令**：`协和取课` 可在 Safari 登录教务后，通过分享菜单直接读取并预览、保存课表；首次使用请按[快捷指令设置页](https://fususususu.github.io/-newclass-cuc/shortcut.html)操作。另有[校园网直登取课页](https://fususususu.github.io/-newclass-cuc/direct.html)（V3），在可信校园网内输入学号、密码和验证码取课。学校登录接口使用 HTTP 明文传输，密码在传输途中可能可见；请只在本人设备和可信校园网使用，不要录屏或转发登录码。该直登流程的 iPhone 真机兼容性仍在验证，使用前请阅读页面内说明。
- **只读同步到网页**：在已绑定云备份的 Android App 中，可打开“设置 → 课表云备份 → 授权网页登录”，用网页扫码或粘贴登录码；网页保存只读配对信息后，会在打开、回到前台和联网时读取最近的云端课表。只读权限可在网页“我的数据”中清除。
- **云备份说明**：云备份使用私有空间保存加密快照，仅备份课程名、日期、时间、节次和地点，不包含教务账号、密码、登录状态和备注；教务密码、验证码和会话不参与备份。学号仅作为备份目录标签，未经校方认证。快照不会自动删除；Android 与 Windows 的备份彼此独立，请不要混用邀请码或配对码，网页可按对应入口连接其中一端。部署、配对、恢复和配额说明见 [cloud/README.md](cloud/README.md)。

## 考试、通知与校园服务

- **考试中心**：聚合学院教务部公开的考试总表和通知，结合个人年级、专业、班级匹配考试；支持手动添加考试、个人考试清单和本地提醒。
- **通知**：读取教务部及各院系官网通知，可订阅来源、搜索、标记未读，支持附件在应用内查看和离线缓存。
- **学习与校园**：作业与待办、空教室查询、校历与倒计时、学期回顾、校园天气等；部分教务接口需要连接校园网或校园 VPN，页面会给出对应提示。各平台的可用页面以实际版本为准。

## 校园地图与生活指南

校园地图覆盖旗山主校区与河西（协和学院）校区，四个平台都支持 196 个地点：支持地点搜索、别名查找、收藏、课程教室定位，以及 1.0.64 新增的地点标记。点击圆点定位，点击密集处的数字选择附近地点，也可以隐藏标记查看底图。地图数据已按校方资料校正荷苑 1-7、星槎门、建明76游泳馆等名称，并修正星槎桥/立诚楼片区、实验幼儿园与实训中心位置、西区田径场和校园范围边界（含河西）；地图仍是离线示意图，**不用于导航或测距**，坐标、数据来源和维护约定见 [docs/campus-map.md](docs/campus-map.md)。

“校园 → 总览”提供校园生活指南：可以直接选服务，也可以先在地图上找到楼栋，再看楼内的餐厅或办事信息。

| 校园总览 | 餐厅与楼层 | 地图联动 | 索书号查询 |
| :---: | :---: | :---: | :---: |
| ![校园总览的五个入口](docs/screenshots/1.0.59/campus59.png) | ![和熙园分楼层营业时间](docs/screenshots/1.0.59/food59.png) | ![榕苑餐饮楼位置与楼层](docs/screenshots/1.0.59/map59.png) | ![TP311 对应二楼综合书库](docs/screenshots/1.0.59/lookup59.png) |

- **校园餐厅**：查旗山校区 14 家餐厅的楼层、方位和营业时间。和熙园一楼与二楼分别列出，随园餐厅按早、中、晚餐分时段显示。
- **校医院**：区分旗山与仓山急诊电话，查看冬夏急诊时间、常用科室和就诊步骤。
- **心理咨询**：查星魁楼一楼心理健康教育中心的值班时间、免费咨询预约方式和心理援助热线。
- **协和图书馆**：输入索书号首字母查楼层。比如输入 TP311，就能看到二楼综合书库。周三中午闭馆单独提示。

指南参考学生手册第 143–148 页。营业、开馆和接诊时间可能调整，请以校方最新通知为准。

## 首次使用

1. 按自己的设备选择安装方式：Android 安装 APK，Windows 解压运行；iPhone 的 IPA 需要自行签名，也可以先用网页版或快捷指令。使用 Android/Windows App 时，在首次设置中填写本人教务账号和密码；网页版和 iPhone 快捷指令则在学校原页登录。
2. 在可信校园网环境下同步课表。Android/Windows 可直接登录教务；网页版和 iPhone 可通过学校页面导入、书签、网页归档或快捷指令取课。若周次不准，在设置里调整开学日期。
3. 核对第一周周一、课程和调课信息；考试对象、培养类型和班级信息以本人确认为准。选课、报名、缴费等仍需通过学院官方渠道办理。
4. 如使用云备份，请先在 Android 或 Windows 端完成绑定，并把完整配对码保存在自己的密码管理器中。不要转发邀请码、配对码、登录二维码或只读码。
5. 成绩、考试查询等教务页面依赖学院系统结构，部分功能仍在校园网环境中验证；遇到异常请以页面提示和学院通知为准。

## 使用技巧

- 在“设置 → 个性化与课表 → 启动动画”可预览七个时段的星门动画，或关闭开屏。开屏使用本地资源，静音播放，轻触可跳过；普通冷启动约 2.8 秒，切回应用不重复播放。
- 在“学习 → 个人考试中心 → 待核对”确认或排除一条后，会自动进入下一条。已确认但时间、考场待补齐或存在冲突的考试保留在待考列表，完善后再进入日程。
- Android 的自动更新可以在设置中调整提醒；需要手动检查时进入“设置 → 检查更新”。iOS 在检查到新版本后会打开发布页。
- 网页版建议先“添加到主屏幕”。离线地图和课表可离线查看；校园网登录、快捷指令和云端同步首次使用仍需联网。
- 地图上点击圆点会定位到对应地点；密集区域的数字表示该处有多个地点，点击数字可展开选择。

请遵守学院教务系统和校园网络的使用规定。本应用不代表学校立场，也不替代学院官方通知。

## 数据与隐私

- 教务账号和密码保存在本机的系统安全存储中；Android/Windows 的课表请求直连学院教务系统。
- 网页版的导入方式与 iPhone 快捷指令取课均在本地解析课表；学校原页面的登录信息只在学校页面或快捷指令中输入。苹果快捷指令直登方式会把学号、密码和验证码提交给学校登录接口，学校接口使用 HTTP 明文传输，存在被旁观或截获的风险；请只在可信校园网使用，不要分享临时网址、学号、密码、验证码或未打码截图。
- 云备份是可选功能，需要在绑定后主动开启。上传的是加密后的课程名、日期、时间、节次和地点；教务密码、验证码、登录会话和备注不会进入备份。学号仅作为备份目录标签。快照保留在私有空间，不会自动删除；配对码和只读码包含解密所需信息，恢复凭证用于取回快照，请在密码管理器中保存；丢失全部配对码且没有可用设备时，无法解密取回。
- 通知、考试总表和校历来自学院官网公开页面。地图和校园生活指南可离线查看。
- 作业与待办、个人考试、收藏、主题、个人设置等数据默认保存在本机，可通过应用内备份码或设置文件迁移。云备份由 Worker 和七牛私有空间承载，具体隐私边界和部署方式见 [cloud/README.md](cloud/README.md)。
- 默认构建不开启使用统计，没有广告。iOS 的 IPA 未签名，签名证书与工具由使用者自行选择并承担风险。
- 本项目与福建师范大学、福建师范大学协和学院无隶属关系，不代表学校立场；信息以学校官方通知为准。

## 已知限制

- Windows 不提供应用内自动安装，请从 GitHub 发布页下载新版本；网页版由 Service Worker 自动更新，页面打开时可能提示刷新。
- iOS 的 IPA 未签名，应用内更新只做版本提示；iPhone 直登、快捷指令和部分浏览器回跳流程的真机兼容性仍在验证，建议先在测试入口小范围确认。
- 学校教务接口依赖校园网/VPN，且可能随学校系统调整变化；遇到接口变化时，部分功能需要等适配更新。
- 校园地图为离线示意图，不是测绘底图，不用于导航或测距；楼栋位置和比例仍属示意，可能与现场存在差异。
- 云备份需要可用的 Worker 和七牛私有空间，存在存储、流量和并发配额；快照不会自动删除，请留意用量。
- 不同平台的功能并非完全一致，以各自页面显示为准。

## 开发与构建

环境：Flutter 3.50.1、Dart 3.14、JDK 17、Android SDK 36。Windows 构建需要 Visual Studio 的 C++ 桌面工具链；iOS 构建需要 macOS 和 Xcode；云备份测试需要 Node 24。

```powershell
flutter pub get
flutter analyze
flutter test test/campus_guide_test.dart test/campus_map_test.dart test/hexi_plan_test.dart test/app_version_test.dart
flutter build apk --release
```

- Android 的 CI 在 `.github/workflows/main.yml`：push 到 `main` 时执行分析、适配测试并构建 release APK，产物以 Actions artifact 保存。
- iOS 的 `.github/workflows/build-ipa.yml` 为手动触发，构建未签名 IPA；网页版位于 `pwa/`，发布在 GitHub Pages（`gh-pages` 分支）。
- 仓库不提交生成式图标和验证码模型等大体积资源；CI 会在构建前生成占位图标并下载 ddddocr 模型。本地构建若缺少这些资源，请参照 workflow 准备。
- 固定签名使用 `android/app/xiehe-signing.keystore.b64`（仅自签分发用途）。不要重新生成 keystore 或修改别名、密码，否则已安装用户无法覆盖升级。
- 发布新版本时，同时修改 `pubspec.yaml` 的 `version: 1.0.N+N` 与 `lib/core/app_version.dart` 的 `buildNumber`、`displayName`、`diagTag`；`test/app_version_test.dart` 会检查一致性。Android APK、iOS 未签名 IPA、Windows x64 zip 和 `SHA256SUMS.txt` 一并放入 GitHub Release。
- Windows 网页取课助手、iPhone 书签/归档/扫码授权的详细步骤见 [tool/campus_web/README.md](tool/campus_web/README.md)；云备份的 Worker、数据库、七牛空间和管理操作见 [cloud/README.md](cloud/README.md)。

## 项目结构

- `lib/features/`：课表、通知、考试、校园地图与生活指南、校历、待办、桌面同步等功能
- `lib/data/`、`lib/core/`：教务同步、数据模型、存储、网络、更新与云备份
- `android/`、`ios/`、`windows/`：Android、iPhone 和 Windows 原生工程
- `pwa/`：网页版/PWA、苹果快捷指令取课页和直登取课页
- `cloud/`：课表云备份 Worker、D1 schema、部署与恢复说明
- `tool/`：网页版取课助手和校园地图等工具
- `test/`：单元测试、适配回归和界面冒烟测试
- `docs/`：校园地图等维护文档
- `.github/workflows/`：Android APK 与 iOS 构建流程

## 来源与许可

- 原项目：[adnogpu/newclass](https://github.com/adnogpu/newclass)，MIT 许可；本仓库保留其许可证与版权声明，见 [LICENSE](LICENSE)。
- 河西校区部分地图几何来自 OpenStreetMap 贡献者（ODbL 1.0），详见 [docs/campus-map.md](docs/campus-map.md)。
- 本地验证码识别使用 ddddocr 模型与 ONNX Runtime；相关许可说明见 [third_party/ddddocr-LICENSE](third_party/ddddocr-LICENSE) 和上游项目。
- 网页版使用的日历解析 `ical.js` 及二维码、plist 等第三方组件，其许可随对应文件保留（如 `pwa/ICAL-LICENSE.txt`、`pwa/qrcode.js` 头部说明）。
- 苹果快捷指令直登取课是独立研究的非官方入口，不代表学校官方登录方式；使用前请阅读页面内的风险提示。
