# 课业手记 Flutter 应用

主入口 `lib/main.dart`。页面在 `lib/src/features`，领域控制器与 `JournalScope` 在 `lib/src/domain`，`SharedPreferences` 仓储与多账号切号恢复状态机在 `lib/src/local`，四个零 Flutter 纯 Dart 包位于上层 `../packages/`（`journal_core`、`chaoxing_client`、`campus_client`、`journal_data`），Pigeon 通道与 Android 原生宿主/提醒库/小组件位于 `pigeons/` 与 `android/app/src/main`。

查阅[仓库首页](../../README.md)、[当前工程状态](../../docs/ai-workflow/PROJECT_STATE.md)、[正式发布验收](../../docs/验收.md)和[文档索引](../../docs/README.md)。

```sh
flutter pub get --enforce-lockfile
dart analyze lib test # 含中文路径时勿在本地直接跑 flutter analyze
flutter test --no-pub
flutter build apk --debug --no-pub --target-platform android-arm64,android-x64
python tool/check_apk_abis.py build/app/outputs/flutter-apk/app-debug.apk --abi arm64-v8a --abi x86_64
```

当前 `debug` 与 `release` 构建均使用 `.journal` 包名后缀（`com.example.studyassistant.journal`）；公开正式包为非 debuggable 的 Release 构建，但证书沿用既有 Android Debug 体验证书，覆盖升级依赖同一包名与签名。ABI 检查要求 APK 不得声明 `armeabi-v7a`，且 ARM64/x86_64 都必须包含 `libflutter.so`。完整环境、签名与发布约定见[开发与贡献](../../docs/guides/开发与贡献.md#安装身份与发布)。
