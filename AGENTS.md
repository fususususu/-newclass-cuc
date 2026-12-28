# 协和 App 开发规矩

本项目由 **Codex、反重力（Antigravity）、DSH** 三家工具共用。工作根目录是 `D:\fusu\桌面\协和APP`（也是 Git 仓库根）。不论用哪一家，都要遵守同一套交接协议：

## 接手与交接（三家共用，强制）

1. **开工前先完整读 `HANDOFF.md`**，再读本文件；以 `HANDOFF.md` 的“当前状态”和“未完成事项”为唯一接续依据。
2. 先运行 `git status --short` 和 `git log -3 --oneline`，确认上一家留下的未提交改动；不得覆盖、回滚或丢弃不属于本次任务的改动。
3. 只把经过实际执行验证的内容写为“已完成”；未完成、未验证或仍待用户确认的，留在“未完成事项”并写清下一步。
4. **结束本轮前必须更新 `HANDOFF.md`**：更新顶部“最后更新”与“当前状态”，补充改动文件、测试/构建/真机结果、未完成事项，并在“交接记录”表格追加一行。只追加记录，不删除上一家的历史条目。
5. 同一时间只安排一家工具修改仓库；交接前先收尾并把结果写进 `HANDOFF.md`。
6. 改版本号、打包发布、推送远端、装主用机、删除/重置数据等动作先问用户。

## 版本号（用户 2026-12-24 定）

- 第 N 版版本号为 `1.0.N`，从第 41 版 `1.0.41` 开始，之后每版递增。
- 每次推送打包前版本号 +1：`pubspec.yaml` 的 `version: 1.0.N+N`
  （versionName `1.0.N`，versionCode 同步为 N），同时改
  `lib/core/app_version.dart` 的 `buildNumber` / `displayName` / `diagTag`，
  两处必须一致（`test/app_version_test.dart` 会校验）。
- 设置页与关于页显示原生版本号（`协和 1.0.N (N)`），同步失败诊断
  尾部带 `[v1.0.N]`，用户截图即可辨认装的是哪一版，避免装错版本。
- 用户 2026-12-28 补充：以后每完成**一整个较大功能**，就递增一个新版本
  （同步 `pubspec.yaml` 与 `app_version.dart`，并更新 CHANGELOG 和 HANDOFF），
  不要攒着多个大功能才升版。打包、推送远端、装主用机仍按上面第 6 条先确认。

## 安卓固定签名（2026-12-24 定）

- CI 每次新生成 debug keystore 会导致每版签名不一致、覆盖安装被拒。
  固定 keystore 以 base64 存 `android/app/xiehe-signing.keystore.b64`
  （仅自签分发用途），workflow 解码后经 `ANDROID_KEYSTORE_PATH` 等
  环境变量传给 `android/app/build.gradle.kts`。
- 不要重新生成 keystore 或改别名/密码，否则所有用户又要卸载重装。
- 仓库 workflow 文件是 `.github/workflows/main.yml`（用户粘贴），
  本地副本 `.github/workflows/build-apk.yml` 须与之同步。
