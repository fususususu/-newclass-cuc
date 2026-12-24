# 协和 App 开发规矩

## 版本号（用户 2026-12-24 定）

- 第 N 版版本号为 `1.0.N`，从第 41 版 `1.0.41` 开始，之后每版递增。
- 每次推送打包前版本号 +1：`pubspec.yaml` 的 `version: 1.0.N+N`
  （versionName `1.0.N`，versionCode 同步为 N），同时改
  `lib/core/app_version.dart` 的 `buildNumber` / `displayName` / `diagTag`，
  两处必须一致（`test/app_version_test.dart` 会校验）。
- 设置页与关于页显示原生版本号（`协和 1.0.N (N)`），同步失败诊断
  尾部带 `[v1.0.N]`，用户截图即可辨认装的是哪一版，避免装错版本。

## 安卓固定签名（2026-12-24 定）

- CI 每次新生成 debug keystore 会导致每版签名不一致、覆盖安装被拒。
  固定 keystore 以 base64 存 `android/app/xiehe-signing.keystore.b64`
  （仅自签分发用途），workflow 解码后经 `ANDROID_KEYSTORE_PATH` 等
  环境变量传给 `android/app/build.gradle.kts`。
- 不要重新生成 keystore 或改别名/密码，否则所有用户又要卸载重装。
- 仓库 workflow 文件是 `.github/workflows/main.yml`（用户粘贴），
  本地副本 `.github/workflows/build-apk.yml` 须与之同步。
