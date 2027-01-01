---
description: eSIM-RoamPilot 全局常驻红线总纲：真机敏感操作禁令、Cloudflare 双项目兼容、TITANIUM COCKPIT 全端 UI、eUICC/OMAPI 硬件安全、远控网关脱敏与构建发布规范路由
---

# eSIM-RoamPilot 全局 Agent 工程红线总纲（Always-On）

任何 AI Agent 在本仓库执行代码阅读、设计、修改、测试或真机调试前，**必须无条件遵守以下全局红线，并在触及对应子系统前先完整阅读 `.agents/rules/` 下的领域细则文件**。

## 1. 真机敏感 SIM / 通信操作绝对禁令（最高优先级）
详见 `.agents/rules/sensitive-device-operations.md`。连接真实手机（`adb`、UI 自动化、真机调试、实网 Telegram Bot、`:8787` 远控接口）或操作真实 eUICC / SIM 卡时，**严格锁死以下 4 条绝对禁令**：
1. **严禁删卡 / 抹除芯片**：绝不允许点击 UI「删除」或「抹除重置 eUICC」、调用 `deleteProfile` / `resetEuiccMemory` 或下发 `/delete`、`/delete_confirm`。
2. **严禁拨打电话 / USSD**：绝不允许通过系统电话或 VoWiFi 发起真实语音呼叫、接听/挂断通话或下发真实网络 USSD。
3. **严禁发送短信**：绝不允许通过系统短信或 VoWiFi 发送任何真实短信（含 UI 发送、`/vowifisms`、保号发信测试）。
4. **严禁打开移动数据 / 数据漫游**：绝不允许通过系统开关、`svc data enable`、`cmd phone data enable`、`settings put global mobile_data 1` / `data_roaming 1` 或关闭流量卫士开启蜂窝移动数据（防止产生漫游流量资费）；严禁修改或清除设备锁屏密码。
- **真机全流程可测范围与还原义务**：除上述 **删卡、发短信、打电话、打开移动数据** 四项禁令（该四项仅限本地纯内存 Mock / Fake 单元测试）外，其余真机业务全流程（读卡器/物理卡槽探测、`SE0 ⇄ SE1` 双芯片切换、切卡与 5 分钟临时切卡接码回切、VoWiFi 链路体检与注册连通性、3D 代理/虚拟定位联动、`:8787` 远控网关与 Telegram 查询面板、保号账本/囤卡库/绑定台账/离线工具箱/硬件诊断/主题与多语言切换）**均允许在真机实测**，但测试全程必须确保 `mobile_data=0`，且**测试结束后必须完整还原初始主卡、芯片位与界面配置**。

## 2. 全端 UI 设计一致性强制规范（TITANIUM COCKPIT 钛金座舱）
凡修改 **Flutter 页面/弹窗/表单/组件、Telegram Bot 22 个面板/按钮/推送、`:8787` Web 远控台、`tools/esim-hub`、Cloudflare 门户或 Android 桌面小组件 UI**，**动工前必读 `.agents/rules/titanium-cockpit-ui.md`**：
- **唯一皮肤与 `90 / 8 / 2` 克制色系**：全端锁定唯一 `TITANIUM COCKPIT`，强制通过 `PilotThemeTokens.of(context)` 取色（严禁硬编码 `Colors.*` 或裸 HEX）；健康指标一律用中性灰阶 `neutralPillDecoration()`，实心主按钮用 `primarySolid`（对比度 `>= 4.5:1`），动态色必过 `clampReadableAccent()`。
- **标准组件与排印复用**：二级页必用 `StyledHeaderScaffold` + `PilotSegmentedBar`（禁下划线 `TabBar`）；图标必用 `PilotIconBox` + `*_rounded/*_outlined`（Flutter/Web 禁 Emoji 充当结构图标）；开关必用 `PilotSwitch`（禁原生 `Switch`）；弹窗必用 `SimpleDialogContainer` / `PremiumDialogs`；表单必用 `PilotLabeledField` 四级紧凑高度（禁 `56dp` 浮动标签框）；所有数字/卡号/信号/倒计时/验证码必用 `IBMPlexMono` + `tabularFigures()`，中文字号 `>= 11sp`，列表卡片严禁 `BackdropFilter`。
- **Telegram 手机端零截断预算**：4 列导航键 `<= 7` units（`1 Emoji + 2 汉字`，禁括号，选中用 `✅` + `style: 'primary'`）；`<= 12` 张卡用 **2 列宽卡片键** + 1 列 `success` 驻网主卡键；3 列普通键 `<= 12` units（`<= 4` 汉字），带 `❐` 角标的 `web_app` / `copy_text` 键 `<= 10` units（`<= 3` 汉字）；进度条必用 8 段 `▰`/`▱`（严禁用 `█`）。

## 3. eUICC 硬件通道、OMAPI 防毒化、双芯片与 VoWiFi 规范
凡修改 **`lib/adapter/`、`lib/logic/`、`lib/plugins/`、`lib/vowifi/`、`rust/`、`mobilecore/` 或 Android OMAPI/Shizuku 桥接代码**，**动工前必读 `.agents/rules/euicc-hardware-and-telecom.md`**：
- **OMAPI 安全**：严禁调用 `Session.closeChannels()` / `Reader.closeSessions()` 等有缺陷的厂商批量关通道接口，只能经 `OmapiCleanupCoordinator` 逐个关闭已追踪通道；严禁静默抹除未重启的真实 `OMAPI_SESSION_CORRUPTED` 毒化锁；所有 APDU 会话必须遵守串行互斥防撞车。
- **切卡与插件**：切换 `SE0/SE1` 必须失效旧芯片缓存并重探；5 分钟临时接码必须保证回切主卡与 `CellularDataGuardian` 漫游流量保护闭环；`lib/plugins/build_plugin_registry.dart` 严禁手改（必须运行 `dart run scripts/generate_plugin_registry.dart`）；`rust/Cargo.toml` 严禁升级 `jni = "=0.21.1"` / `flutter_rust_bridge = "=2.13.0"` 或设 `panic = "abort"`。

## 4. 远控网关鉴权、Keystore 凭据、脱敏、四端 OTP 与 Cloudflare 双项目红线
凡修改 **`remote_gateway*`、`AdbBridge*`、`SecureVault*`、`app_settings.dart`、`sentry_scrubber.dart`、`otp.dart`、`TelegramBotClient.kt`、`tools/esim-hub/` 或 `cloudflare-*/`**，**动工前必读 `.agents/rules/security-gateway-and-cloud.md`**：
- **网关与凭据安全**：`:8787` 除 `GET /` 外全路由强制常量时间 Bearer 鉴权（禁用固定 `'1'` 后门）；ADB 引导票据仅签发给 UID `2000/0` 且单次有效；`esim-hub` 锁定 `.multi` 包名；Keystore 解密失败若仍带 `enc:v1:` **必须返回 `null` 告警，严禁把密文当明文密码泄漏或发往外部 API**；关闭网关后禁自启诈尸，看门狗必用 `elapsedRealtime()`。
- **脱敏与四端 OTP 同步**：禁止裸 `catch (_) {}`（统一用脱敏 `logSwallowedError`），`SentryScrubber` 必须清洗含 `tags/extra/contexts/request/user/breadcrumbs/spans` 在内的全量敏感字段；修改验证码提取规则必须同步更新 **Flutter `otp.dart`、`:8787` `extractOtpJs`、`TelegramBotClient.kt`、`esim-hub/main.go`** 四端，且一键复制必须剥离 `G-` 等前缀只复制纯数字。
- **Cloudflare 双项目兼容**：`cloudflare-edge/` 与 `cloudflare-tunnel/` 必须保留 `wrangler.jsonc` 的 `"keep_vars": true` 及 `/` 与 `/roampilot/*` 双命名空间兼容，严禁覆盖线上环境变量；`sms-kv` 必须先验密文格式再建通道，且 `/api/stream` 禁用 URL `?token=` 参数。

## 5. 代码规范、十语 L10n、Android R8、三证书签名、双语文档与 CI 发布红线
凡修改 **`pubspec.yaml`、`analysis_options.yaml`、`l10n/`、`android/` 构建混淆、`scripts/`、`.github/workflows/`、`README*.md`、`CHANGELOG.md` 或发布 Git Tag / GitHub Release**，**动工前必读 `.agents/rules/build-l10n-and-ci-release.md`**：
- **代码与 L10n**：`dart analyze` 含 `test/` 必须 `0 issues`（遵守 `unawaited_futures` 与 `close_sinks`，单测用 `listenPort: 0`）；`l10n/app_en.arb` 是唯一源模板，严禁在非英语 `.arb` 中私加孤儿 Key 或重复 Key，改完必跑 `python scripts/check_l10n.py` 与 `flutter gen-l10n`。
- **打包、混淆与三证书签名**：严禁加回 `android:extractNativeLibs="false"`，保持 `dependenciesInfo` 关闭；新增反射/JNI/Widget 资源必同步更新 `proguard-rules.pro` 与 `res/raw/keep.xml`；严禁盲目升级 `device_info_plus: 12.3.0`；主力 `multi` 包必须保持 `aram_keystores.json` **三证书 APK Signature Scheme v2 联合签名**（严禁改为单证书或 v3 轮换链）；GitHub Actions 第三方 Action 必须锁定 40 位 Commit SHA 并设最小权限与 `timeout-minutes`。
- **双语 README 与 Tag 更新日志铁律**：根目录 `README.md` 固定为**默认英文版**，必须与简体中文版 `README.zh-CN.md` 同步维护并保留顶部中英文切换栏及 `****` 脱敏占位符；`CHANGELOG.md`、Git Tag / GitHub Release 标签页说明及 `update_feed.json` 更新日志必须写成**中英文双份，且严格遵守「英文在前（`### English`）、中文在后（`### 简体中文`）」**（单版本段内严禁用 `## ` 二级标题，防止截断 CI 日志提取正则）。
