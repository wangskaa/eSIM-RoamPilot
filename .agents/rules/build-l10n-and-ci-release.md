---
trigger: model_decision
description: 代码静态检查、十语 L10n 国际化 (app_en.arb 唯一源)、Android R8 混淆与资源裁剪、三证书 ARA-M 联合签名、双语 README 与 Tag 更新日志（英文在前中文在后）及 GitHub Actions CI/CD 构建发布规范。凡修改 pubspec.yaml、analysis_options.yaml、l10n/、android/ 构建与混淆配置、scripts/、.github/workflows/、README*.md、CHANGELOG.md 或发布 Git Tag / GitHub Release 时必须遵守。
---

# 代码质量、十语国际化、Android R8、三证书签名与 CI 发布红线规范

本规则约束 `eSIM-RoamPilot` 的静态代码质量标准、多语言 ARB 资源管理、依赖版本锁定、Android 原生压缩与 R8 资源裁剪、三证书 ARA-M 联合签名以及 GitHub Actions 自动化构建工作流。

---

## 1. 代码静态检查与单元测试编写铁律

1. **严格 Lint 零警告标准（含 `test/` 目录）**：
   - `analysis_options.yaml` 已启用 `unawaited_futures: true` 与 `close_sinks: true`，且 **`test/` 目录同样在 `dart analyze` 检查范围内**。
   - 任何不等待结果的异步调用必须显式使用 `unawaited(...)`（来自 `dart:async`），严禁悬空 `Future`；所有 `StreamController`、`HttpClient`、`ServerSocket`、`ReceivePort` 必须在 `dispose` / `tearDown` 中可靠关闭。
2. **测试隔离与随机端口绑定**：
   - 本地网关与网络测试必须注入 `listenPort: 0` 由操作系统分配空闲端口，**严禁在单测中硬编码固定端口（如 `8787`）** 导致并发或本机占用失败。
   - 所有涉及删卡、切卡、改名、写卡、拨打电话、发短信、Telegram 全按钮回调的测试，**100% 必须在纯内存 Fake / Mock 对象上运行**，严禁依赖真机或外网。

---

## 2. 十语国际化（L10n ARB）唯一权威源铁律

相关核心文件：`l10n/app_*.arb`、`l10n.yaml`、`scripts/check_l10n.py`。

1. **`l10n/app_en.arb` 是唯一权威 Key 模板（Source of Truth）**：
   - 新增或重命名任何多语言词条时，**必须首先在 `l10n/app_en.arb` 中定义该 Key**。
   - **绝对禁止**只在 `app_zh.arb` 或其他非英语 `.arb` 文件中新增 `app_en.arb` 里不存在的 Key（Crowdin 同步会整文件覆盖翻译文件导致手工孤儿 Key 丢失，且 `scripts/check_l10n.py` 会在 CI 直接报错阻断构建）。
   - **绝对禁止**在任何 `.arb` 文件中出现重复的顶层 JSON Key（JSON 解析器会静默吞掉前一个副本）。
2. **推荐变更与校验流程**：
   - 在 `l10n/app_en.arb` 新增英文 Key（如需即时保证中文界面显示，可同步在 `l10n/app_zh.arb` 与 `l10n/app_zh-TW.arb` 补充**完全同名 Key** 的译文）。
   - 每次修改 `l10n/*.arb` 后，**必须顺序执行以下两条命令并确认 0 报错**：
     ```bash
     python scripts/check_l10n.py
     flutter gen-l10n
     ```

---

## 3. 锁死依赖与跨平台兼容性红线（严禁盲目升级依赖）

修改 `pubspec.yaml` 或原生构建脚本前，必须遵守以下已验证的版本锁死约束：

1. **`device_info_plus: 12.3.0`（严禁升至 `12.4.0+`）**：`12.4.0` 强依赖 iOS 26.1 SDK，高于 GitHub Actions `macos-15` Runner 的 Xcode SDK 版本，升级会直接打挂 `ios-vowifi.yml` 流水线。
2. **`flutter_rust_bridge: 2.13.0`**：必须与 `rust/Cargo.toml` 中的 `flutter_rust_bridge = "=2.13.0"` 及 `rust/src/frb_generated.rs` 严格一致，严禁单边改动。
3. **`enable-swift-package-manager: false`**：保持关闭，避免破坏现有 CocoaPods 与 iOS VoWiFi Go 静态框架链接管线。
4. **严禁引入无用重型依赖**：保持包体积精简（例如已移除未使用的 `cached_network_image`）。

---

## 4. Android 打包体积、R8 混淆与资源裁剪红线

相关核心文件：`android/app/build.gradle.kts`、`android/app/proguard-rules.pro`、`android/app/src/main/res/raw/keep.xml`、`android/app/src/main/AndroidManifest.xml`。

1. **严禁加回 `android:extractNativeLibs="false"`**：
   - 本应用通过侧载与在线自更新分发，下载体积优先级极高。`build.gradle.kts` 已配置 `packagingOptions.jniLibs.useLegacyPackaging = true` 将 `.so` 原生库压缩存储（APK 体积从 ~65 MB 降至 ~28.6 MB），并在安装时解压到 `nativeLibraryDir` 供 Shizuku `QrtrUserService` 直接加载。若在 `AndroidManifest.xml` 中写入 `extractNativeLibs="false"`，AGP 会静默覆盖该配置导致 APK 体积暴涨一倍！
2. **可重现构建（Reproducible APK）**：
   - `dependenciesInfo { includeInApk = false; includeInBundle = false }` 必须永久保持关闭，防止 AGP 每次用随机公钥加密注入 Google Play 依赖元数据块破坏构建可重现性。
3. **R8 代码压缩（`isMinifyEnabled = true`）与资源裁剪（`isShrinkResources = true`）守则**：
   - 凡新增通过以下方式动态触达的类或方法，**必须在 `android/app/proguard-rules.pro` 添加 `-keep` 规则**：
     - `app_process` 命令行入口（如 `AdbBridgeStarter`）与 AIDL 接口；
     - Shizuku `UserService` 反射实例化的服务类及 Rust `jni` 按名绑定的方法（如 `QrtrUserService`）；
     - `Class.forName` 反射调用类（如 `KeepAliveWidgetProvider`）、`gomobile` 桥接包（`go.**`、`io.github.wangskaa.esimroampilot.vowifi.**`）及 `native` 方法。
   - 凡新增桌面 AppWidget 布局/配置、自定义通知图标或通过 `getIdentifier` 按名查找的原生资源，**必须登记到 `android/app/src/main/res/raw/keep.xml` 的 `tools:keep`**，并在可能的情况下通过真机覆盖安装检查 `logcat` 确认零 `ClassNotFoundException` / `NoSuchMethodError` / `Resources$NotFoundException`。

---

## 5. 三证书 ARA-M 联合签名、双语发版文档与 CI/CD 自动化发布铁律

相关核心文件：`android/app/aram_keystores.json`、`scripts/sync_aram_keystores.py`、`scripts/build_local_apk.ps1`、`.github/workflows/*.yml`、`README.md`、`README.zh-CN.md`、`CHANGELOG.md`。

1. **主力 `multi` 包三证书同时签名机制（严禁改成单证书或 v3 轮换链）**：
   - 正式发布的 `m` 风味包（`io.github.wangskaa.esimroampilot.multi`）**必须使用 `apksigner`（APK Signature Scheme v2）同时写入三张公开 ARA-M 证书签名**：`community.jks` + `9eSIMCommunityKey.jks` + `sakurasim.jks`。
   - **核心硬件原因**：不同品牌的实体可插拔 eUICC 卡（9eSIM / SakuraSIM / 社区卡）固件内的 ARA-M 访问控制表分别校验各自对应的签名证书指纹；`apksigner rotate`（v3 签名轮换证明）只能用于系统升级兼容，**不能替代多张证书同时呈现给 OMAPI 验签**！
   - 三张公开证书离线锚定在仓库 `android/app/aram_keystores.json` 中，构建与同步脚本（`scripts/sync_aram_keystores.py` / `sync_aram_keystores.yml`）强制校验固定 SHA-256 指纹，彻底杜绝上游远端仓库变动导致 CI 打包断流或供应链投毒。
   - 本地完整构建并完成三证书验签的标准命令：`powershell -ExecutionPolicy Bypass -File scripts\build_local_apk.ps1`（产物输出至被忽略的 `dist/` 目录，严禁将 `.apk` 提交进 Git）。
2. **GitHub Actions 工作流安全与发布红线（`.github/workflows/*.yml`）**：
   - **Action SHA 锁定**：所有第三方 GitHub Action `uses:` 必须固定到 **完整 40 位 Commit SHA**（并在行尾注释语义版本号），严禁裸写浮动 `@v4` / `@master`。
   - **最小权限与超时保护**：工作流顶层默认声明 `permissions: contents: read`；仅在确需上传 Release、更新 `update-feed` 或创建 PR 的独立 Job 上按需授予最小写权限；每个 Job 必须显式配置 `timeout-minutes`。
   - **保留 Tag 保护**：`update-feed` 是云端在线更新源索引专用保留 Tag，严禁将其用作 APK 版本发布 Tag；非 `main` 分支手动触发构建时严禁使用正式 `v*` Release Tag。
3. **双语 README 与 Git Tag / Release 更新日志强制规范（英文在前、中文在后）**：
   - **README 默认英文与中英双语切换**：仓库根目录 `README.md` 固定为**英文默认版**，`README.zh-CN.md` 为简体中文版，两者顶部均须保留 `<p align="center">...English · 简体中文...</p>` 切换入口。凡新增功能或变更使用说明，必须**双文件同步更新**，并保留全部 `****` 脱敏占位符（严禁写入私有域名、真实 Token 或未脱敏包名）。
   - **Tag / Release / `CHANGELOG.md` 双语顺序铁律**：所有版本更新日志（`CHANGELOG.md`、GitHub Releases 标签页正文、`update-feed` 在线更新源 `update_feed.json` 的 `changelog` 字段及 Annotated Git Tag 附注）必须同时包含中英文双份内容，且**严格执行「英文在前、中文在后」**：
     - 在 `CHANGELOG.md` 的每个 `## [vX.Y.Z] - YYYY-MM-DD` 版本段下，依次使用三级标题 `### English` 与 `### 简体中文` 编写对应编号条目。
     - **严禁在单个版本段内部使用 `## ` 二级标题**（`build_esim_roampilot_apk.yml` 通过正则 `(?=^##\s+|\Z)` 自动提取单版本日志，内部出现 `## ` 会直接截断后续中文内容）。
     - 手动编辑或补发 GitHub Release 说明（`gh release edit` / `gh release create`）时，同样须保持「`### English` 在前、`### 简体中文` 在后」并完整保留底部的构建校验元数据行（`Version / Ref / Commit / SHA-256 / Update Feed`）。

---

## 6. 全栈提交前分层验证命令速查表

根据本次修改涉及的模块，提交前按需执行对应自动化检查并确保全部绿灯：

- **Flutter / Dart 全量**：`dart analyze` && `flutter test --concurrency=1`
- **多语言 ARB**：`python scripts/check_l10n.py` && `flutter gen-l10n`
- **Android Kotlin 单测**：`cd android && ./gradlew :app:testMReleaseUnitTest`
- **桌面端 `esim-hub` (Go)**：`cd tools/esim-hub && go vet ./... && go test ./...`
- **VoWiFi 核心 (`mobilecore` Go)**：`cd mobilecore && go test ./...`
- **Cloudflare 双 Worker 与发布脚本**：`node --check cloudflare-tunnel/worker.js && node --check cloudflare-edge/edge_cdn_worker.js && node --test test/scripts/*.test.mjs`
- **Python 发布与签名工具链**：`python -m unittest discover -s test_release -v`
