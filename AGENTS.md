# 学习台开发说明

- 仓库 `I:/projects/Alarm` 是 Flutter 学习台，支持 Android 和 Windows x64。
- `lib/` 是应用代码，`android/` 和 `windows/` 是原生宿主，`test/` 和 `integration_test/` 分别存放单元测试和集成测试。
- 构建产物统一收集到 `dist/`。Windows 发布包包含完整的 Release 目录内容。当前 Android APK 使用本机调试签名，覆盖升级需要沿用原签名。
- 本机执行 Python 脚本走 `uv run python`。OpenList 发布凭据由环境变量或 `~/.trae-cn/secrets/openlist.env` 提供。

## 构建与验证

- 依次执行 `flutter pub get --offline`、`flutter analyze --no-pub`、`flutter test --no-pub`。本机 Flutter SDK 位于 `D:/flutter`，Windows 构建使用 Visual Studio 的 C++ 桌面工具和 Windows SDK。
- Windows 使用 `flutter build windows --release --no-pub`，将 `build/windows/x64/runner/Release/` 的内容打包为 ZIP，ZIP 根目录直接包含程序、DLL 和 `data/`。用 `study_alarm.exe` 的 `ProductVersion` 核对成品版本。运行 `flutter test integration_test/app_update_native_test.dart -d windows` 验证原生版本读取。
- Android 使用 `flutter build apk --release`，APK 在 `build/app/outputs/flutter-apk/app-release.apk`。单测后避免紧接着用 `--no-pub` 构建 APK，测试插件注册可能残留在生成文件里。用 SDK 的 `aapt2 dump badging` 和 `apksigner verify --print-certs` 核对版本、ABI 与证书，再用 `adb install -r` 在模拟器验证覆盖安装。

## OpenList 更新

- 顶栏「检查更新」匿名查找 `/releases/StudyAlarm/stable.json`，再从 `fs/get` 返回的 `raw_url` 读取清单。`ALARM_UPDATE_SITE` 和 `ALARM_UPDATE_PATH` 是 Flutter 构建变量。
- 发布规格使用 `app: StudyAlarm` 和 `channel: stable`。Windows 便携包使用 `windows/x86_64`，Android 多 ABI APK 用 `android/universal` 并填写 APK 实际 `version_code`。使用 OpenList 发布技能先上传到版本目录并回下载校验，最后上传稳定版清单。
- 版本号来自 `pubspec.yaml`。发布前核对 Windows ZIP 与 Android APK 的真实版本和 SHA-256。APK 沿用旧版证书，Windows ZIP 保持根目录结构。
