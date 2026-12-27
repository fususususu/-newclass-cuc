# 协和 APP 交接状态（Codex / 反重力 / DSH 共用）

> **这是三家工具唯一的工作交接文件。** 开始任务前先完整读本文件 + `AGENTS.md`；结束本轮前必须更新本文件，并在末尾“交接记录”追加一行。只追加记录，不删除上一家的历史条目。
>
> 最后更新：2026-12-27 16:00（Asia/Shanghai）｜更新者：DSH

## 1. 项目位置与打开方式

- 工作根目录（也是 Git 仓库根）：`D:\fusu\桌面\协和APP`
- 工程形态：Flutter 工程直接在根目录（没有子工程目录）；包名 `com.cuc.newclass`
- 版本：`1.0.55+55`
- Git：分支 `main`；远端 `https://github.com/fususususu/-newclass-cuc.git`；`1.0.55` 源码提交 `c685638` 已同步至 GitHub `main`，此前保留历史提交 `86a0a28`（v1.0.52）
- 迁移记录：2026-12-27 由 DSH 从 `D:\fusu\文档\ChatGPT\软件开发\-newclass-cuc` 原样迁移到本目录（含 `.git`、`build/`）；旧路径已不存在，历史对话中的旧路径只作历史参考。
- 发版归档：`releases\协和-1.0.49`、`releases\协和-1.0.50`、`releases\协和-1.0.52`、`releases\协和-1.0.53`、`releases\协和-1.0.54`、`releases\协和-1.0.55`（已加入 `.gitignore`，不会进 Git）。
- 三家工具都用**本目录**作为 workspace / 工作目录即可：`AGENTS.md` 会被 Codex、Antigravity、DSH 自动读取。Antigravity 规则说明：https://antigravity.google/docs/rules

## 2. 当前状态（2026-12-27 15:57，DSH GitHub 同步完成）

- 最新版本：`1.0.55+55`（`pubspec.yaml` 与 `lib/core/app_version.dart` 已同步）
- 最新签名 APK：`releases\协和-1.0.55\协和-1.0.55.apk`
  - 64.9 MB，构建于 2026-12-27 15:37:17
  - SHA256：`5071540E66A4BC9FE47522610D4308F9AC44BC435ED803E3A4572BA156F00596`
- 手机：
  - 备用机 `6e76b6f7`（PDPM00 / Android 12）：已装 `1.0.55`。DSH 已实机打开校园地图的“旗山教学区”，无崩溃 / 错误日志；截图见 `releases\协和-1.0.55\screenshots\phone-main-campus.png`。
  - 主用机 `3B662501X1C00000`（PLR110）：已于 2026-12-27 15:59 升级到 `1.0.55`（versionCode 55），启动正常，前台为 `com.cuc.newclass/.MainActivity`；使用 `install -r` 保留数据。
  - 备用机当前已解锁并连接；ADB：`C:\Android\platform-tools\adb.exe`
- Git：提交 `c685638` 把 `86a0a28` 之后的 `1.0.53`/`1.0.54`/`1.0.55` 全部源码、测试、文档和交接记录一起提交并推送 `main`；GitHub Actions `Build APK` #52077569206 成功（5m39s，artifact 已上传）。接手不要回滚或覆盖。
- DSH 收尾（15:00–15:10）已完成 Codex 未竟事项：
  - 修复 `hexi_plan.dart` 的路网 / 步道碰撞（`southRoad` 与 `paths` 若干控制点），`hexi_plan_test.dart` 全部通过；
  - 补 `docs/campus-map.md`（OSM 来源、坐标换算、布局约定、更新流程）；
  - 复看 `build\probe54\show0..9.png`：标签不再被屏幕边缘截断；总览按楼区显示，放大显示栋号；
  - 版本升到 `1.0.54+54`，签名打包，仅安装到备用机；备用机实机截图已存 `releases\协和-1.0.54\screenshots\`；
  - 移除 `campus_vector.dart` 与 `test/academic_store_test.dart` 中未使用的 import（不改变行为）。
- DSH 主校区核对与修正（15:17–15:32；15:37 随 `1.0.55+55` 打包并安装备用机）：
  - 补上缺失宿舍楼：`李苑10号楼`、`李苑11号楼`、`兰苑11号楼`（校方 2024 年新建公寓公开信息：李苑 9-11 号楼；兰苑 11 号楼已在当前宿舍/快递信息中出现）。图上位置按生活区示意落位（李苑 9 号楼附近、兰苑 10 号楼附近），不是实测坐标，见 `docs/campus-map.md`。
  - 补生活区别名：`A区`＝榕苑、`B区`＝桂苑、`C区`＝桃苑、`D区`＝李苑、`南区宿舍`＝兰苑。
  - 为避免“D区”重名，河西 `实验楼` 的 `D区` 别名改为 `河西D区`，主校区 `D区` 指向李苑。
  - 新增/补充地点与别名：`宝琛广场`（别名钟楼、钟楼广场、名贤园；知明/笃行/立诚/致广四栋中间）、`传播学院` 的 `星雨剧场` 别名、`体科楼`、`体训馆`、`佘明培楼`、`索莱达大楼`/`国际教育学院`、`计算机与网络空间安全学院`/`计网学院`、`文化旅游与公共管理学院`、`老团委楼`/`素拓中心`、校医院位置说明、东区/西区网球场称呼、室外游泳馆称呼。
  - 更新 `docs/campus-map.md` 与 `test/campus_map_test.dart`；地图地点 189→193，搜索词 807→863。
  - 验证：`flutter test test/campus_map_test.dart test/hexi_plan_test.dart test/app_version_test.dart` 全部通过（8 项）。`build\probe55\main*.png` / `detail*.png` 重新渲染并目检，新宿舍块、宝琛广场位置正常。
  - **15:37 已升级为 `1.0.55+55` 并打包，只安装到备用机；本轮的 193 个地点版本已进入 1.0.55 APK，主用机未动。**
- DSH GitHub 同步与文档整理（15:43）：
  - 按用户要求把源码同步 GitHub 的 `main`，由 `.github/workflows/main.yml` 自动构建 Actions artifact；**不创建 GitHub Releases**，不上传本地 APK。
  - 修复 13 条 analyzer info：补大括号、去掉多余字符串插值、官方测试里的 `print` 改为 `debugPrint`。
  - `README.md` 重写为协和学院适配版说明，去掉上游 newclass 的南京理工地址、旧下载链接、官网和统计部署等模板内容；`CHANGELOG.md` 改为记录协和分支的 1.0.48–1.0.55。
  - 文档/README 不改变功能；版本仍为 `1.0.55+55`，未创建标签或 Release。
  - `flutter test --no-pub test/campus_map_test.dart test/hexi_plan_test.dart test/app_version_test.dart test/zhengfang_parser_test.dart test/campus_calendar_test.dart`：19 项全部通过。
  - 已推送提交 `c685638`；GitHub Actions `Build APK` #52077569206 在 5m39s 内成功完成，Analyze、测试和 APK artifact 上传均通过。
- 验证：
  - `test/hexi_plan_test.dart` 2/2、`test/campus_map_test.dart` 5/5、`test/app_version_test.dart` 1/1 通过。
  - 相关回归（15 个测试文件）136 通过 / 2 失败：`ui_smoke_test.dart` 的 `campus screens 360-dark` / `360-light`（第 315–325 行周课表 `week-days` 横滑拖动未命中）。这 2 项在 14:24 Codex 接手前已存在，**不是地图改动回归**。
  - `flutter analyze --no-pub`：0 issues（13 条 info 已修复）。
  - 全量 90+ 测试文件尚未全部跑完。
- 历史：
  - 反重力 12:33 完成 1.0.53 河西地图细化并打包安装备用机；12:45 用户反馈“又乱了”。
  - Codex 14:24–14:41 重写河西地图（新增 `hexi_plan.dart`、`hexi_plan_test.dart`；改动 `campus_places.dart`、`campus_vector.dart`、`campus_map.dart`、`test/campus_map_test.dart`），14:41 因额度用尽中断；详见第 5 节与 Codex 会话日志。
  - 13:32 的 DSH 迁移轮与 14:55 的 DSH 分析轮记录保留在第 5 节；旧迁移轮的 `1.0.53` 描述为历史状态。

## 3. 未完成事项（按顺序）

1. 用户确认 `1.0.55` 地图布局（备用机已装：含主校区新宿舍/生活区别名/宝琛广场等修正，以及河西地图）；如仍有问题，继续按反馈微调。GitHub Actions #52077569206 已成功构建，产物看 Actions artifact；不创建 Releases。
2. 处理 2 个既有窄屏 UI 测试失败：`ui_smoke_test.dart` 的 `campus screens 360-dark` / `360-light`（周课表 `week-days` 横滑拖动未命中，见 test 第 315–325 行）。这 2 项是历史失败，不是本轮地图回归；是否修复需用户确认。
3. 主用机和备用机均已是 1.0.55；以后装主用机仍须先得到用户确认，不要自动安装。
4. GitHub 源码同步已完成（main，1.0.55）；以后每个版本仍按“版本号 +1、测试、提交并在用户要求时推送”的流程，Actions 只保存 artifact，不自动创建 Releases。主用机仍待用户确认后再更新。
5. 全量回归（90+ 测试文件）尚未全部跑完；目前完成了 15 个相关测试文件。
6. 尚未补充（缺少可靠点位，暂不硬加）：`建明76游泳馆`（室内游泳馆）、`校工会`、2011 年道路命名中的多数校内道路（如仓山大道、龙江路、桃李路、桂榕路等）。另外查到协和学院宿舍官方名称为“荷苑 1-7”，当前河西地图仍是“协和公寓 1-5”，属河西范围，本轮未处理。
7. 收尾：本文件已更新；后续每轮继续在“交接记录”追加一行。

## 4. 构建 / 测试环境（2026-12-27 上次可用）

- Flutter SDK（临时目录）：`C:\Users\fususususu\AppData\Local\Temp\xiehe-flutter-3501\flutter\bin\flutter.bat`
- 构建环境目录：`C:\Users\fususususu\AppData\Local\Temp\xiehe-flutter-3501\local53\`
  - 含 `jdk\`、`sdk\`、`gradle-cache\`、`gradle-9.5.0-bin.zip`、`xiehe.keystore`
- 注意：这些都在 `%TEMP%`，可能被系统清理；若缺失，需要重新准备 Flutter / Android SDK，或改用其他可用环境。目前未迁移到稳定目录。
- 签名：固定 keystore 的 base64 在 `android\app\xiehe-signing.keystore.b64`，不要重新生成。本地解码后使用：
  - `ANDROID_KEYSTORE_PATH=<解码后的 keystore 路径>`
  - `ANDROID_KEY_ALIAS=xiehe`
  - `ANDROID_STORE_PASSWORD=xiehe-signing`
  - `ANDROID_KEY_PASSWORD=xiehe-signing`
- 打包辅助框：[build/probe53/project.py](build/probe53/project.py)
  - 作用：把 Git 收录文件同步到 `%TEMP%\xiehe-flutter-3501\local53\validation`，并从前一版 APK（目前是 `releases\协和-1.0.52`）提取缺失的 captcha / 图标资源。
  - 版本号已从 `pubspec.yaml` 自动读取；前一版资源目录目前仍是 `1.0.52`，以后需要时手动改脚本。
  - 例（工作根目录、PowerShell）：
    ```powershell
    python -X utf8 build\probe53\project.py
    $base = "$env:TEMP\xiehe-flutter-3501\local53"
    $env:ANDROID_KEYSTORE_PATH = "$base\xiehe.keystore"
    $env:ANDROID_KEY_ALIAS = "xiehe"
    $env:ANDROID_STORE_PASSWORD = "xiehe-signing"
    $env:ANDROID_KEY_PASSWORD = "xiehe-signing"
    $sdk = "$env:TEMP\xiehe-flutter-3501\flutter"
    $flutter = "$sdk\bin\flutter.bat"
    $env:JAVA_HOME = "$base\jdk"
    $env:ANDROID_HOME = "$base\sdk"
    $env:ANDROID_SDK_ROOT = $env:ANDROID_HOME
    $env:GRADLE_USER_HOME = "$base\gradle-cache"
    $env:PATH = "$base\jdk\bin;$base\gradle\bin;$sdk\bin;$env:PATH"
    Set-Location "$base\validation"
    & $flutter build apk --release
    ```
- 主校区本地渲染：`build\probe55\main_render_test.dart`、`main_detail_test.dart`（输出 `build\probe55\main*.png` / `detail*.png`，均为本地忽略文件）
- 测试（工作根目录）：
  ```powershell
  & "$env:TEMP\xiehe-flutter-3501\flutter\bin\flutter.bat" test test\campus_map_test.dart
  ```
- 安装 / 核对版本：
  ```powershell
  adb -s 6e76b6f7 install -r <apk 路径>
  adb -s 6e76b6f7 shell dumpsys package com.cuc.newclass | Select-String "versionName=|versionCode="
  ```
- 参考图：`build\probe53\reference0.png`、`reference12.jpeg`、`reference15.jpeg`、`reference16.png`
- 反重力完整过程（查历史）：`C:\Users\fususususu\.gemini\antigravity\brain\2b9964be-94a7-48c2-b409-c3372b4824ce\.system_generated\logs\transcript_full.jsonl`
- 反重力会话数据库：`C:\Users\fususususu\.gemini\antigravity\conversations\2b9964be-94a7-48c2-b409-c3372b4824ce.db`
- 最后截图：`releases\协和-1.0.53\screenshots\`、`releases\协和-1.0.54\screenshots\`（历史）与 `releases\协和-1.0.55\screenshots\`（1.0.55 主校区渲染图 `main*.png` / `detail*.png`、备用机实机截图 `phone-main-campus.png`）
- 1.0.54 构建日志：`%TEMP%\xiehe-build-1054.log`；1.0.55 构建日志：`%TEMP%\xiehe-build-1055.log`
- Codex 本轮会话日志：`C:\Users\fususususu\.codex\sessions\2026\12\26\rollout-2026-12-26T07-24-21-01a2af85-0ba8-7d00-b693-fd64a1adfb75.jsonl`（记录到 14:41，结束原因 usage_limit_exceeded）
- Codex 渲染产物：`build\probe54\show0.png`…`show9.png`（0=协和田径场，1=协和学院，2=A、B楼，3=C楼，4=河西篮球场，5=创新创业园，6=星渚广场，7=D5-501，8=默认，9=学府南路）

## 5. 交接记录（只追加）

| 时间（Asia/Shanghai） | 工具 | 已完成 | 下一步 / 备注 |
|---|---|---|---|
| 2026-12-27 12:33 | 反重力 Antigravity | 河西地图细化；签名打包 1.0.53；安装到备用机 | 12:45 用户反馈“又乱了”，未开始修复 |
| 2026-12-27 13:32 | DSH | 迁到桌面 `协和APP`；归档 1.0.49 / 1.0.50 / 1.0.52 / 1.0.53 APK；建立共享 `AGENTS.md` + `HANDOFF.md` | 未改业务代码；待用户说明地图问题后继续 |
| 2026-12-27 14:24–14:41 | Codex | 重写河西地图数据/绘制（`hexi_plan.dart` + 新测试）；重排协和田径场、球场、创新创业园、广场等并接入校园地图；测试 `hexi_plan_test` 1 过 1 败、`campus_map_test` 5/5 | 额度用尽中断；未升版、未打包、未装手机、未更新 HANDOFF；下一步先修几何碰撞测试再复核渲染 |
| 2026-12-27 14:55 | DSH | 只读分析 Codex 改动并复跑两组测试；定位到 `hexi_plan_test` 的碰撞失败；更新本交接文件 | 未改业务代码、未打包；等待决定后续接手方式 |
| 2026-12-27 15:00–15:10 | DSH | 修完 `hexi_plan.dart` 路径碰撞；补 `docs/campus-map.md`；版本升 `1.0.54+54`；签名打包，仅安装备用机；实机验证校园地图 / 协和全图 / 协和田径场；相关测试 136 通过 / 2 既有窄屏失败 | 未提交、未推送；主用机未动；待用户确认 1.0.54 地图布局 |
| 2026-12-27 15:17–15:32 | DSH | 主校区核对：补李苑 10/11、兰苑 11；补 A-D/南区生活区别名；补宝琛广场/钟楼等名称与别名、校医院说明等；更新 docs 与测试；地点 189→193 | 之后随 1.0.55 打包安装；未提交/未推送 |
| 2026-12-27 15:37–15:38 | DSH | 升级 `1.0.55+55`；签名打包；只安装到备用机 `6e76b6f7` 并核对 versionName/versionCode；实机打开校园地图旗山教学区 | 主用机未动；未提交、未推送；待用户确认 1.0.55 地图布局 |
| 2026-12-27 15:43 | DSH | 把 1.0.53–1.0.55 源码和文档提交并同步 GitHub `main`；重写 README / CHANGELOG；修复 analyzer info；测试 19 项通过 | GitHub Actions 自动构建 artifact；不创建 Releases；主用机未动 |
| 2026-12-27 15:57 | DSH | 确认提交 `c685638` 已推送；GitHub Actions `Build APK` #52077569206 成功（5m39s，artifact 已上传）；更新交接记录 | 只追加文档记录；主用机未动；无 Releases |
| 2026-12-27 16:00 | DSH | 用户确认后，将主用机 `3B662501X1C00000` 从 1.0.53 覆盖升级到 1.0.55；核对 versionCode=55 并启动正常 | 两台手机均已 1.0.55；主用机后续升级仍先问用户 |

## 6. 给下一家的最短指引

1. 读 `AGENTS.md` 和本文件；
2. 运行 `git status --short`、`git log -3 --oneline`，看清未提交改动；
3. 从“未完成事项”接着做；每步验证后再写结果；
4. 收工前更新本文件并追加上表一行。
