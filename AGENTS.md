# 协和 App 开发规矩

## 版本号（用户 2026-12-24 定）

- 第 N 版版本号为 `1.0.N`，从第 41 版 `1.0.41` 开始，之后每版递增。
- 每次推送打包前版本号 +1：`pubspec.yaml` 的 `version: 1.0.N+N`
  （versionName `1.0.N`，versionCode 同步为 N），同时改
  `lib/core/app_version.dart` 的 `buildNumber` / `displayName` / `diagTag`，
  两处必须一致（`test/app_version_test.dart` 会校验）。
- 设置页与关于页显示原生版本号（`协和 1.0.N (N)`），同步失败诊断
  尾部带 `[v1.0.N]`，用户截图即可辨认装的是哪一版，避免装错版本。
