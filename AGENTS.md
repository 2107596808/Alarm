# 学习台开发说明

- 仓库 `I:/projects/Alarm` 是 Flutter 学习台，支持 Android 和 Windows x64。
- `lib/` 是应用代码，`android/` 和 `windows/` 是原生宿主，`test/` 和 `integration_test/` 分别存放单元测试和集成测试。统一设置页从顶栏「设置」进入，当前包含临期显示窗口和课程同步选择。Classviva、超星学习通和 U 校园的课程选择及临期窗口保存在 `StudyData`，平台同步先读取课程目录，再按基础课程选择键跳过未选课程的详情请求。超星章节和 U 校园目录任务的层级课程名统一按顶层课程匹配，课程变更在已有同步运行时会排队补做一次全量同步。
- 构建产物统一收集到 `dist/`。Windows 发布包包含完整的 Release 目录内容。当前 Android APK 使用本机调试签名，覆盖升级需要沿用原签名。
- 本机执行 Python 脚本走 `uv run python`。OpenList 发布凭据由环境变量或 `~/.trae-cn/secrets/openlist.env` 提供。

- U 校园单元进入目录后优先展示未过期的待完成任务（含进行中），没有待完成任务时显示全部。状态计数按当前单元与搜索范围计算。窄屏回归：`flutter --no-version-check test --no-pub test/study_appearance_test.dart --plain-name U校园 -r expanded`。

## 构建与验证

- 依次执行 `flutter pub get --offline`、`flutter analyze --no-pub`、`flutter test --no-pub`。本机 Flutter SDK 位于 `D:/flutter`，Windows 构建使用 Visual Studio 的 C++ 桌面工具和 Windows SDK。
- Windows 使用 `flutter build windows --release --no-pub`，将 `build/windows/x64/runner/Release/` 的内容打包为 ZIP，ZIP 根目录直接包含程序、DLL 和 `data/`。用 `study_alarm.exe` 的 `ProductVersion` 核对成品版本。运行 `flutter test integration_test/app_update_native_test.dart -d windows` 验证原生版本读取。
- Android 使用 `flutter build apk --release --split-per-abi`，产出 `app-arm64-v8a-release.apk`、`app-armeabi-v7a-release.apk` 和 `app-x86_64-release.apk`。发布清单分别使用 `aarch64`、`armv7` 和 `x86_64`，不再把新版本合并成 universal APK。单测后避免紧接着用 `--no-pub` 构建 APK，测试插件注册可能残留在生成文件里。用 SDK 的 `aapt2 dump badging` 和 `apksigner verify --print-certs` 核对每个 APK 的版本、ABI 与证书，再用 `adb install -r` 在对应设备验证覆盖安装。

- Windows 全新构建需让原生 `PATH` 包含 `nuget.exe`。NuGet 默认缓存遇到访问拒绝时，在同一构建进程中将 `TEMP`、`TMP`、`NUGET_SCRATCH`、`NUGET_HTTP_CACHE_PATH` 和 `NUGET_PACKAGES` 指向可写的本地目录。
- Android Release 若持续因生成的注册表引用 `integration_test` 而编译失败，可备份 `pubspec.yaml` 和 `pubspec.lock`，临时去掉 `integration_test` 开发依赖，重新运行离线依赖解析后打包。打包后恢复两个文件并重新解析依赖，再运行测试。
- 集成测试用 `Directory.systemTemp.createTemp` 时会写入系统临时目录，本机该目录可能被拒绝访问（`OS Error: 拒绝访问, errno = 5`）。运行时把 `TEMP`、`TMP` 指向仓库内的可写目录，例如 `TEMP=I:/projects/Alarm/.tmp-integration TMP=I:/projects/Alarm/.tmp-integration flutter test integration_test/app_update_native_test.dart -d windows --no-pub`。

## Android 模拟器验证

- 学习台使用 `ndtest`（API 36、x86_64）模拟器，不使用实体手机。以 `-avd ndtest -port 5580 -no-snapshot -read-only` 启动独立实例，先用 `adb -s emulator-5580 emu avd name` 核对名称。所有设备操作都明确指定模拟器。
- U 校园只读双音频和配图回归：`flutter --no-version-check test integration_test/study_app_test.dart --no-pub -d emulator-5580 --plain-name "U校园双问题共用音频和配图只读展示" --dart-define=ALARM_NATIVE_SUITE=unipus -r expanded`。Debug 测试版本号可能低于分架构 Release，Flutter 会尝试卸载重装，仅在临时只读实例内运行。

## Classviva 作答

- Classviva 按同名 AnSwEr 控件分组单选、多选。下拉框后一段的字母配图仅在完整一一对应时绑定。安装 jsdom 26 到 `.build-tools/qa` 后，PowerShell 运行 `$env:NODE_PATH=".build-tools/qa/node_modules"; node tool/classviva_choices.cjs` 验证填入、撤销和配图回退。 中文下拉默认项（选择、请选择）按空值处理；一一匹配要求题干明确约束且各空共享同组选项，普通分类允许重复。公式未就绪或存在不支持的空时整题暂缓，避免后续空号错位。

- 数学平台自动续登根据已保存的方式选择 Moodle 平台账号或学校统一认证。广州校区认证表单明确要求邮箱前缀时，只填账号前缀。选择平台账号却被导到学校认证时，会回到 Moodle 登录页。OAuth 回调和港科大 IdP 中转继续等待跳转，验证码和二次验证仍在应用内完成。
- Classviva 原站窗口打开期间暂停该站后台同步，关闭后恢复。保存和提交都使用原站表单。回归测试用本地 HTML 验证两种填入方式的表单字段，并模拟最终提交返回 HTTP 403，验证草稿复制和返回测验页。运行 `flutter test integration_test/study_app_test.dart -d windows --plain-name 'Classviva 填入后保留原生保存'`。

## 超星题目转写和答案核对

- WebView 读取播放器暴露的媒体地址和字幕轨道。Dart 读取片段与字幕，并调用转写服务获取说话人分段。原站资源按当前 URL 读取 WebView 会话，转写服务使用独立配置或复用 AI 配置。
- AI 配置支持通过 `lib/model_discovery.dart` 读取兼容 `/models`、LM Studio `/api/v1/models` 等模型目录，解析图片、音频、工具调用、结构化输出、推理、上下文长度和最大输出。能力字段采用 supported、unsupported、unknown 三态，结果按服务地址保存在安全存储缓存中。服务目录没有结果时，可按模型 ID 查询 OpenRouter 和 models.dev 资料，并以当前服务目录优先合并。模型发现解析测试运行 `flutter test --no-pub test/model_discovery_test.dart`。
- 回归用本地 WebView 题页及模拟服务验证跨子域播放器、字幕、分角色转写、精确定位和 AI 填答。选择题以选项内容重新匹配，按原站控件填入。单测运行 `flutter test --no-pub test/question_media_test.dart`。原生用例运行 `flutter test --no-pub integration_test/study_app_test.dart -d windows --plain-name '超星音视频转写区分说话人'`，Android 替换为对应的设备 ID。

## 超星截止日期

- 超星作业页有明确截止时间时优先使用。只在作业或章节标题标日期时，按北京时间于截止日当天显示临期，页面只显示日期。旧快照里的 `dateHint` 也能参与提醒，跨年以最近同步时间推定年份。

## 超星视频任务点

- 带任务点标记的视频可从统一作答页打开。`assets/answer.js` 会在同一登录 WebView 中隔离当前视频卡片，保留超星播放器和播放事件，返回时恢复页面并重新读取任务点完成标记。
- 视频任务集成测试运行 `TEMP=I:/projects/Alarm/.tmp-video-test TMP=I:/projects/Alarm/.tmp-video-test flutter test integration_test/study_app_test.dart -d windows --plain-name '超星视频任务在统一作答页内播放'`。

## 题目识别完整性

- `assets/answer.js` 的超星题目收集会归一化多选、判断、填空、连线、单选和简答题型。未知题型按页面控件形态回退识别，并在 `status` 返回 `parsed`、`expected`、`skipped`、`skippedReasons` 和截断信息。当前题目收集上限为 120 题，同源 iframe 文档遍历上限为 32 个，超过时会显式记录原因。
- `lib/school_browser.dart` 会把原站识别数量和未识别原因显示在统一作答状态中。连续两次结构性识别失败时暂停目录自动识别，切换页面或手动查看原站后可重试。
- `lib/answer_bank.dart` 保留严格题目键匹配，并对带题干指纹的新记录提供高置信度模糊匹配。模糊匹配要求最高相似度至少 0.85 且领先第二候选至少 0.08，题库候选读取通过 OpenList `/api/fs/list` 分页读取，模糊匹配最多使用前 200 条候选；批量补录的已收录检查优先使用目录清单，减少逐题请求。

- 超星章节测验后紧邻的 PDF 预览会作为该测验的配套文档，统一作答和导出均可读取。向后查找在新章节标题、另一测验或其它有内容的附件处停止。统一作答按 PDF 附件身份校验草稿，同一附件的预览页加载完成后仍可写回，提交前继续核对题目、选项和原站答案。
- 同页多份超星测验按测验键与 iframe 实例定位。章节外层共用的提交确认框归发起提交的测验。同一测验存在多个匹配的提交按钮时，统一作答隐藏提交入口。
- U校园统一作答优先使用教材导航栏唯一匹配的提交入口。仅在导航栏没有匹配时才查找通用提交按钮，导航栏匹配多项时隐藏统一提交。

## OpenList 更新

- 顶栏「检查更新」匿名查找 `/releases/StudyAlarm/stable.json`，再从 `fs/get` 返回的 `raw_url` 读取清单。`ALARM_UPDATE_SITE` 和 `ALARM_UPDATE_PATH` 是 Flutter 构建变量。
- 发布规格使用 `app: StudyAlarm` 和 `channel: stable`。Windows 便携包使用 `windows/x86_64`，Android 按 ABI 分别使用 `android/aarch64`、`android/armv7` 和 `android/x86_64`，每项填写 APK 实际 `version_code`。使用 OpenList 发布技能先上传版本目录中的所有产物并回下载校验，最后上传稳定版清单。超星提交后若批阅页已展示逐题正确答案，自动同步可完整匹配的客观题答案，不要求整份成绩满分；U 校园仍按明确满分结果同步。
- 版本号来自 `pubspec.yaml`。发布前核对 Windows ZIP 与 Android APK 的真实版本和 SHA-256。APK 沿用旧版证书，Windows ZIP 保持根目录结构。
