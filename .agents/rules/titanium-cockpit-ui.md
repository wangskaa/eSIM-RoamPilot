---
trigger: model_decision
description: TITANIUM COCKPIT（钛金座舱）全端 UI 设计强制规范：凡新增或修改 Flutter 页面/组件/弹窗/表单/设置项、Telegram Bot 面板/按钮/文案、手机 :8787 Web 远控台、桌面端 esim-hub、Cloudflare 门户或 Android 桌面小组件 UI 时必须严格遵守，严禁 AI 随意发挥。
---

# TITANIUM COCKPIT（钛金座舱）全端 UI 设计强制规范

本规则是 `eSIM-RoamPilot (SimPilot)` 唯一获批的全端视觉与交互设计宪章。任何 AI Agent 在新增、重构或修复 **Flutter App（手机/平板/桌面）、Telegram Bot 22 个内联面板与推送、手机 `:8787` Web 远控台、桌面端 `tools/esim-hub`、`cloudflare-edge` / `cloudflare-tunnel` 门户、Android 桌面小组件** 时，**必须逐条严格执行，严禁凭个人审美自由发挥、发明新色板或回退到原生 Material 默认样式**。

---

## 1. 唯一皮肤定位与 90 / 8 / 2 航空暗座舱色彩铁律

1. **全项目唯一旗舰皮肤**：
   - 全端锁定唯一工业精工皮肤 **`TITANIUM COCKPIT`（钛金座舱，`RoamThemePreset.titanium`）**，仅提供「跟随系统 / 陶瓷亮色（Ceramic Light）/ 黑曜暗色（Obsidian Dark）」明暗切换。
   - **严禁**新增多套花哨主题皮肤或复活旧版 `tactical / bento / aurora / nomad` 分支逻辑（旧枚举在 `PilotThemeTokens` 中仅作向后兼容别名，统一解析为 `titanium`）。
2. **90 / 8 / 2 色彩配比铁律（严禁彩虹糖仪表盘）**：
   - **90% 钛金中性底盘**：背景、座舱凹槽、常规卡片、健康状态胶囊（`> 35%` 剩余 NVRAM、`> 7 天` 保号余量、常规协议徽章、已绑定服务计数）统一使用 `tokens.neutralPillDecoration()` 与灰阶文字，**严禁给正常健康指标涂满红黄绿蓝底色**。
   - **8% 品牌电光靛蓝（`primary` / `primarySolid`）**：仅用于当前激活导航项、唯一主行动按钮（Primary CTA）、开启态 `PilotSwitch`、激活卡片边框与聚焦态输入框。**同一视口最多只允许 1 个实心主色填充 CTA**。
   - **2% 语义状态灯（`success` / `warning` / `danger` / `info`）**：仅用于**真实射频/IMS 在网指示灯**或**需用户干预的异常告警**（保号 `<= 7 天`、NVRAM `< 35%`、Shizuku/代理断连、鉴权失败、锁卡/风险提示）。语义胶囊统一调用 `tokens.semanticPillDecoration(tone)`（暗色 `15%` 填充 + `36%` 描边；亮色 `9%` 填充 + `26%` 描边）。
3. **动态运营商色强制对比度钳制**：
   - 任何来自 eSIM Profile / 插件的动态强调色用于文字、徽章或图标前，**必须**调用 `tokens.clampReadableAccent(rawColor)`，确保在亮/暗 `surface` 上对比度 `>= 4.8:1`（彻底杜绝亮黄、浅青或深藏青看不清）。

---

## 2. 语义 Token 色板契约（严禁硬编码颜色）

所有 Flutter UI 代码必须通过 `final tokens = PilotThemeTokens.of(context);` 取色（定义于 `lib/theme/pilot_theme_tokens.dart`），**绝对禁止**在业务组件中硬编码 `Colors.white`、`Colors.black`、`Colors.grey[...]`、`Colors.green`、`Colors.orange` 或裸 `Color(0xFF...)`。

| Token 字段 | Ceramic Light（亮色） | Obsidian Dark（暗色） | 强制语义用途 |
| :--- | :--- | :--- | :--- |
| `background` | `#F3F4F8` | `#07090E` | 页面主画布底色（`Scaffold` 背景） |
| `cockpitSurface` | `#E7EAF2` | `#0D111A` | 硬件座舱凹槽、分段切换器底槽、列表分组底托 |
| `surface` | `#FFFFFF` | `#131824` | 标准卡片、弹窗主体、列表项与输入框底色 |
| `surfaceSubtle` | `#F7F8FC` | `#0F141F` | 次级内嵌信息条、代码块与只读日志底槽 |
| `surfaceElevated` | `#EFF2F8` | `#1B2233` | 悬浮小胶囊、返回键方块、二级幽灵按钮底色 |
| `surfaceActive` | `#E6ECFF` | `#1A2544` | 选中态卡片/导航项/分段胶囊高辨识度微亮底色（配合 `1.4px borderActive`） |
| `heroCardGradient` | `#F3F6FF → #FFFFFF → #EAF0FC` | `#192238 → #111625 → #151E33` | 首页驻网主卡融合座舱背景（内舱槽 `heroBaySurface`: `#EDF1FA` / `#0D121D`） |
| `floatingDockBg` | `#F0FFFFFF` (94%) | `#EB121724` (92%) | 底部悬浮岛导航栏底色 |
| `border` / `borderSubtle` | `#DFE3EC` / `#ECEFF5` | `#232C3F` / `#19202F` | `1px` 卡片精密描边 / 内部微弱分割线 |
| `borderActive` | `#4F46E5` | `#6366F1` | `1.5px` 激活态卡片、输入框聚焦态边框 |
| `primary` / `primarySolid` | `#4F46E5` / `#4F46E5` | `#818CF8` / `#6366F1` | `primary` 用于文本/图标/描边；**实心按钮底色必须用 `primarySolid` 配纯白文字（对比度 `>= 4.5:1`）** |
| `secondary` | `#0F766E` | `#2DD4BF` | 芯片 NVRAM 健康段位条、硬件通道次级强调 |
| `success` | `#059669` | `#34D399` | 驻网激活、VoWiFi IMS 已注册、测试通过 |
| `warning` | `#B45309` | `#FBBF24` | 5 分钟临时切卡倒计时、保号临期（`<= 7 天`）、闪存偏低（`< 35%`） |
| `danger` | `#DC2626` | `#F87171` | 高危删卡、断连错误、流量熔断、死锁告警 |
| `info` | `#0369A1` | `#38BDF8` | 跨境代理联动、GNSS 虚拟定位激活态 |
| `violet` / `cyan` / `gold` / `rose` / `slate` | `#7C3AED` / `#0284C7` / `#B45309` / `#BE123C` / `#475569` | `#A78BFA` / `#22D3EE` / `#FBBF24` / `#FB7185` / `#94A3B8` | **宝石级领域分类色**（专用于 `PilotIconBox`、读卡总线、工具卡与标签分类，杜绝全页单调同色靛蓝） |
| `textPrimary` | `#0F172A` | `#F1F5F9` | 一级标题、核心卡名、关键数值（对比度 `>= 15:1`） |
| `textSecondary` | `#475569` | `#94A3B8` | 二级说明、表单顶栏标签、常规列表副文案（`>= 7:1`） |
| `textTertiary` | `#5B6B82` | `#7E8CA3` | 三级辅助时间戳、分组眉标（对比度严格 `>= 4.6:1`，严禁更淡） |
| `keycapBg` / `keycapBorder` | `#FFFFFF` / `#CBD5E1` | `#0C1019` / `#2A354B` | 3D 验证码独立键帽底色与边框 |

> **深色底 `SnackBar` 特例**：亮色模式下 `SnackBar` 仍为深色悬浮条，若内部包含错误/成功图标，必须按深色表面取高明度语义色（如 `tokens.isDark ? tokens.danger : const Color(0xFFF87171)`），防止深红图标在深色底条上发黑。

---

## 3. 12 级字体排印、等宽数字与字号红线

1. **双字体引擎**：
   - UI 与中文排版使用 `GoogleSans`（回退系统苹方 / HarmonyOS Sans / Noto Sans CJK）。
   - **所有数字、ICCID、EID、IMSI、MCC/MNC、信号 `dBm`、延迟 `ms`、容量 `KB/MB`、经纬度、端口号、倒计时、验证码、版本号**，**必须**使用 `tokens.tabularStyle(...)` 或 `tokens.monoStyle(...)`（`IBMPlexMono` + `FontFeature.tabularFigures()`），保证实时跳变或上下行对齐时 **0 像素抖动**。
2. **字号绝对底线**：
   - **任何中文字符与关键状态文案字号必须 `>= 11sp`（推荐 `>= 11.5sp`）**，严禁出现 `9sp / 10sp` 中文。
   - `10.0–10.5sp` **仅限**纯大写英文/数字微胶囊（如 `HK`、`SE0`、`OMAPI`），且字重必须 `>= w700`。
3. **标准字阶与字重梯度（仅用 `w400` / `w600` / `w700` / `w800`）**：
   - 页面主标题 `17–18.5sp w700`（`letterSpacing: -0.3`）；驻网主卡标题 `17sp w700`；常规卡名/模块标题 `15sp w600`；正文/设置项标题 `13.5–14.5sp w500/w600`；辅助副文案 `12sp w400`；表单外部标签/分段胶囊 `11.5sp w700`；分组眉标 `11sp w700`。

---

## 4. 圆角、间距与标准组件库强制复用（严禁重复造轮子）

新增或修改页面时，**必须直接复用以下标准组件**，严禁自行手写原生 `AppBar`、下划线 `TabBar`、裸 `AlertDialog` 或原生肥胖 `Switch`：

1. **圆角体系（嵌套同心圆法则 `R_outer = R_inner + Padding`）**：
   - 弹窗 / BottomSheet：`20dp`；一级大卡片（`tokens.cardRadius`）：`18dp`；二级模块容器 / 分段底槽（`tokens.mediumRadius`）：`14dp`；输入框 / 标准按钮 / 图标方块（`tokens.smallRadius`）：`10dp`；状态微胶囊：`6–8dp`；拨动开关与悬浮底栏：`999dp`。
2. **二级/三级/四级页面统一骨架**：
   - 必须使用 `StyledHeaderScaffold`（`lib/widgets/styled_header_scaffold.dart`）：自带 `48×44dp` 热区、`36×36dp` `surfaceElevated` 钛金圆角返回键与 `1px borderSubtle` 底部分割线。
   - 页面内多视图切换必须使用陶瓷滑动胶囊 `PilotSegmentedBar` + `PilotSegmentItem`（`lib/widgets/common/pilot_visuals.dart`），**严禁使用原生下划线 `TabBar` 或整块实心紫色按钮排**。
3. **图标、开关、弹窗与专用仪表控件（均位于 `lib/widgets/common/`）**：
   - **列表/设置项前缀图标**：必须包裹在 `PilotIconBox(icon: Icons.*_rounded, size: 36, iconSize: 18)` 中，**严禁在 Flutter 或 Web 界面用 Emoji（如 ⚡/📡/🛡️）充当结构化 UI 图标**。全端图标统一用 `*_rounded`（激活态）与 `*_outlined`（未选中态）。
   - **硬件拨动开关**：必须使用 `PilotSwitch`（视觉 `46×26dp` 胶囊轨道、外层保底 `>= 48×48dp` 触控热区，内置 `✓` / `🔒` / 加载菊花三重非色彩形状语义），**严禁使用原生 `Switch` 或 `SwitchListTile`**。
   - **弹窗与确认框**：统一使用 `SimpleDialogContainer`（`lib/widgets/common/simple_dialog_container.dart`）或 `PremiumDialogs.showConfirmDialog / showLoadingDialog`（`lib/widgets/common/premium_dialogs.dart`），危险操作按钮传 `isPrimaryDestructive: true`。
   - **国家/芯片/闪存/圆环/验证码标准件**：
     - 国家徽章：`IsoCountryBadge`（双字母 ISO 钛金键帽，未知国际卡回退 `GLB` / Web 端 `INTL`，**严禁用格陵兰代码 `GL` 代表全球卡，严禁将英国运营商 `EE` 误判为爱沙尼亚**）。
     - eUICC 芯片金手指与品牌标：`EuiccGoldChipIcon`、`SimPilotBrandMark`。
     - 芯片剩余闪存：`NvramSegmentedBar`（12 段硬件容量格，`>= 35%` 青绿/钛银、`< 35%` 琥珀、`< 18%` 珊瑚红）。
     - 保号圆环表盘：`KeepAliveRingDial`（内置弦长安全内边距 `chordInset` + `FittedBox`，**严禁手写无内缩圆环导致大字号下数字撞击圆弧线**）。
     - 3D 立体键帽验证码舱：`SplitKeycapOtpCabin`（支持 `[G-]` 大写前缀徽章 + `482 • 910` 3-3 分组立体键帽 + 10 分钟鲜活度衰减条；**一键复制必须调用 `stripOtpPrefix(otp)` 仅复制纯数字 `482910`**，且在窄屏或大字号下自动切换为上下堆叠满宽复制按钮）。
4. **触控热区、动效与 120Hz 滚动性能红线**：
   - 所有可点击控件热区必须 `>= 48×48dp`（紧凑行最低 `44dp`），相邻热区间距 `>= 8dp`。
   - **严禁在滚动列表卡片（如 `ProfileCard`、Bento 卡片）上使用 `BackdropFilter` 实时高斯模糊**！高斯模糊全屏最多仅允许用于底部 `Floating Island Dock` 或模态遮罩；卡片质感一律用 `1px` 描边 + 线性微渐变 + `RepaintBoundary` 实现。
   - 所有动画必须读取 `MediaQuery.maybeOf(context)?.disableAnimations` 并在开启减少动态效果时将时长降为 `Duration.zero`；触觉反馈分级：`selectionClick()`（切 Tab）、`lightImpact()`（开关/复制）、`mediumImpact()`（高危确认）。

---

## 5. 五级响应式栅格与四级业务自适应表单规范

1. **五级断点与导航自适应**：
   - `< 340dp`（超窄屏/折叠外屏）：紧凑 `12dp` 页边距，所有双列参数自动降级为单列堆叠。
   - `340–599dp`（标准手机竖屏）：`16dp` 页边距，卡片间距 `10–12dp`，底部 **悬浮岛导航栏（Floating Island Dock）**（距底 `10dp + SafeBottom`、圆角 `26dp`）。
     - **软键盘与防遮挡铁律**：当 `MediaQuery.viewInsetsOf(context).bottom > 80` 时**必须自动隐藏底部悬浮岛**；所有一级滚动列表底部必须留白 `96dp + SafeBottom`；弹出 `SnackBar` 时必须避让悬浮岛高度，严禁遮挡卡片末尾操作或输入框。
   - `600–839dp`（大折叠内屏/竖屏平板）：双列卡片矩阵（`12dp` 列间距），弹窗锁宽 `maxWidth: 460dp`。
   - `840–1119dp`（平板横屏/紧凑桌面）：底部悬浮岛自动切换为左侧 `88dp` 窄版 **Titanium Rail**。
   - `>= 1120dp`（宽屏桌面）：左侧 `212dp` 展开式侧边导航栏 + 右侧主工作区（居中锁宽 `maxWidth: 1280dp`）。
2. **四级业务输入框高度（严禁一刀切 `56dp` 原生浮动标签高框）**：
   - 统一采用 **外部固定顶栏标签 `PilotLabeledField`（`11.5sp w700`）+ 紧凑输入框**，消除 Material 浮动标签动画裁切与空间浪费：
     - **Tier S（紧凑搜索/筛选框）**：高 `36–38dp`，圆角 `10dp`。
     - **Tier M（标准单行参数框：SM-DP+、API 地址、Token、Chat ID、端口、昵称）**：高 `44–46dp`，圆角 `10dp`，内边距 `12px × 10px`。
     - **Tier Code（居中短码框：SIM PIN / PUK / 6 位验证码）**：高 `46–48dp`，居中限宽 `maxWidth: 220dp`，大字重等宽字体。
     - **Tier L（多行载荷框：`LPA:1$...` 激活码、自定义 YAML 规则）**：`minLines: 2, maxLines: 4`（`72–108dp`），等宽字体，右上角内嵌清空/粘贴/扫码快捷小胶囊；高级 YAML 默认折叠在展开面板内。
3. **同行黄金宽度配比与防溢出回退**：
   - `主机/IP : 端口` = **`72% : 28%`**（`Expanded(flex: 72)` : `Expanded(flex: 28)`）；`Telegram Bot Token : Chat ID` = **`64% : 36%`**；`国家/备注 : 保号周期` = **`50% : 50%`**；`MCC : MNC : 运营商` = **`24% : 26% : 50%`**。
   - 所有多列同行表单与状态头**必须包裹 `LayoutBuilder`**：当容器宽度不足或系统字体放大至 `1.2x–1.35x` / 9 国长语言（德/俄/法/西语）时，自动降级为纵向 `Column` 或 `Wrap`，保证 **0 `RenderFlex overflowed`**。

---

## 6. Telegram Bot 22 面板手机端零截断铁律

修改 `lib/services/remote_gateway_service.dart` 或 `android/app/src/main/kotlin/io/github/wangskaa/esimroampilot/TelegramBotClient.kt` 中任何 Telegram 消息排版或 `inline_keyboard` 时，**必须严格遵守手机端窄屏宽度预算（由 `test/services/remote_gateway_service_test.dart` 中的 `mobileButtonUnits` 守卫测试强制校验）**：

1. **HTML 富文本排版规范**：
   - 统一使用 `parse_mode: 'HTML'`，利用 `<blockquote>` 承载核心遥测摘要舱、`<blockquote expandable>` 承载长 EID / 写卡指引 / 帮助详情（**折叠块首行摘要必须 `<= 18` 个中文字宽**，防止被右侧展开箭头 `⌄` 截断）、`<code>` 承载可点按复制的 ICCID/EID/验证码。
   - **进度条铁律**：芯片闪存与宿主电量条**必须使用 8 段几何格 `▰` / `▱`（如 `▰▰▰▰▰▰▱▱`）**；**绝对禁止**使用在 iOS / Android 上会渲染成黑粗涂抹条的 `█` / `░`，也**绝对禁止**使用旧版素描单色符号 `◈`、`▲`、`▪`。
   - **防孤行折行**：单行字段（如供电/温度/网络状态）总宽不得超过手机气泡单行上限（约 `26` 个中文字符宽），过长信息必须拆分为独立属性行，杜绝末尾孤立掉出 `ONLINE`、`卡)`、`360d` 等半截残词。
2. **手机端 `4 + 2 + 3` 混合内联键盘宽度硬预算（1 中文/Emoji = 2 units，ASCII = 1 unit）**：
   - **4 列顶/底导航行（每键严格 `<= 7` display units）**：
     - 格式固定为 **`1 Emoji + 空格 + 2 中文词根`**（如 `💠 矩阵` | `🛰️ 联动` | `💬 接码` | `🛡️ 保号`；3D 子导航 `📡 基带` | `🛡️ 卫士` | `🌐 代理` | `📍 定位`；保号子导航 `⏱️ 保号` | `📒 账本` | `🗄️ 囤卡` | `🔗 绑定`）。
     - **严禁加 `[ ]` 或 `【】` 括号**！选中态仅用 `✅ 词根` + Telegram 原生染色字段 `style: 'primary'` 高亮。
   - **卡片选择矩阵（`/list` 与 `/keepalive`）**：
     - 当前驻网激活卡：**独占 1 整行**，使用 `style: 'success'` 翡翠绿高亮（点击进入单卡精细面板）。
     - 未激活卡片：当总卡数 `<= 12` 张时**必须采用 2 列宽按键排布**（每键预算 `<= 14` units），彻底杜绝 `#2 Carrier...` 卡名截断；仅当卡数 `> 12` 张时才自动紧凑为 3 列（`<= 11` units）。
   - **3 列功能动作行**：
     - 普通回调按钮：**严格 `<= 12` display units**（即 `1 Emoji + 最多 4 个汉字`，如 `📶 拉起直连`、`💳 卡槽芯片`、`📨 补发短信`）。
     - **带右上角角标（`❐`）的 `web_app` 或 `copy_text` 按钮**：因角标会额外挤占宽度，**严格 `<= 10` display units**（即 `1 Emoji + 最多 3 个汉字`，如 `🔐 接码舱`、`📋 复制EID`）。
   - **Telegram 键盘安全红线**：主面板与单卡面板**严禁直接放置一键删卡按钮（`del:*`）或下载测试卡按钮（`cmd:download_test`）**；高危操作必须经过显式二次确认流且高危确认键使用 `style: 'danger'`。

---

## 7. Web 四端控制台统一视觉契约（`:8787` / `esim-hub` / Cloudflare 双门户）

手机本地 `:8787` 仪表盘（`remote_gateway_service.dart` 内 `_dashboardHtml`）、桌面端 `tools/esim-hub/web/index.html`、`cloudflare-edge/worker.js` 与 `cloudflare-tunnel/worker.js` 必须与 App 共享同一套 `TITANIUM COCKPIT` 视觉基因：

1. **CSS 变量与明暗对比度铁律**：
   - 默认启用暗色钛金主题（`--bg: #07090e`、`--surface: #131824`、`--surface-2: #0d111a`、`--border: #232c3f`、`--text: #f1f5f9`、`--muted: #94a3b8`、`--accent: #818cf8`、`--accent-solid: #6366f1`）。
   - **实心主按钮（`button.primary`）背景必须使用 `var(--accent-solid, var(--accent))` 配 `#ffffff` 文字**，严禁在暗色模式下直接拿浅紫 `#818cf8` 当白字按钮背景（对比度不足 4.5:1）。
   - 危险/成功幽灵按钮描边必须使用随主题切换的 `var(--danger-border)` / `var(--success-border)`，**严禁在暗色模式下硬编码亮色粉边 `#fecaca` 或浅绿边 `#bbf7d0`**。
2. **零 Emoji 结构图标与立体键帽对齐**：
   - Web HTML 界面**严禁使用任何 Emoji 充当图标或状态点**（`test/scripts/cloudflare_workers_v3.test.mjs` 会执行正则零 Emoji 门禁扫描），统一使用内联单色 SVG 线性图标与 CSS 状态圆点。
   - 网页端 3D 验证码键帽（`.keycap-cell` / `.keycap-prefix`）必须设置 `font-variant-numeric: tabular-nums; letter-spacing: 0;` 保证数字绝对水平居中，且一键复制同样只复制剥离前缀后的纯数字。
   - 国际漫游卡徽章统一显示 `INTL`（严禁显示格陵兰 `GL`）；所有网关错误码必须经 `ERR_MAP` / `explainGatewayError` 转换为清晰中文提示。
3. **Android 原生桌面小组件与系统资源（`android/app/src/main/res/`）**：
   - 桌面保号小组件（`layout/keepalive_widget.xml`、`drawable/keepalive_widget_bg.xml`）必须使用 `values/colors.xml` 与 `values-night/colors.xml` 中的 `@color/pilot_widget_*` 双态语义色，严禁写死单态颜色；数据行保持 `android:fontFamily="monospace"` 与 `singleLine/maxLines="1"` 防溢出。
   - 因 Release 已开启 `isShrinkResources = true`，任何新增或改名的原生 Widget 布局、Drawable 或通知图标**必须同步登记到 `res/raw/keep.xml` 的 `tools:keep`**，防止 R8 资源裁剪导致线上 `Resources$NotFoundException`。

---

## 8. AI 绝对禁止自由发挥负面清单（12 条红线）

1. ❌ **严禁**硬编码 `Colors.*` 或裸 HEX 颜色绕过 `PilotThemeTokens.of(context)`。
2. ❌ **严禁**新增除 `TITANIUM COCKPIT` 以外的主题分支、霓虹赛博发光阴影或花哨渐变背景。
3. ❌ **严禁**把正常健康指标（充足闪存、充裕保号天数、常规协议标签）渲染成五颜六色的彩色胶囊。
4. ❌ **严禁**在二级/三级页面手写原生 `AppBar`、下划线 `TabBar`、裸 `AlertDialog` 或原生 `Switch` / `SwitchListTile`。
5. ❌ **严禁**在 Flutter 页面或 Web HTML 中使用 Emoji 代替矢量 `Icon` / `PilotIconBox` / 内联 SVG。
6. ❌ **严禁**对数字、ICCID、EID、信号、倒计时、验证码漏加 `tabularFigures()` 等宽数字特性。
7. ❌ **严禁**出现 `< 11sp` 的中文字号，或未经 `clampReadableAccent()` 校验对比度的动态颜色。
8. ❌ **严禁**在滚动列表卡片内添加 `BackdropFilter` 造成掉帧与发热。
9. ❌ **严禁**使用 `56dp` 原生浮动标签高输入框，或让底部悬浮岛在软键盘弹出时遮挡表单。
10. ❌ **严禁**在验证码一键复制时把 `G-` 等前缀连带复制进剪贴板（展示保留前缀徽章，复制必须是纯数字）。
11. ❌ **严禁**在 Telegram 4 列导航按钮中使用超过 2 个汉字或添加 `[ ]` / `【】`，严禁在 `copy_text` / `web_app` 3 列按钮中超过 3 个汉字，严禁使用 `█` 黑色方块进度条。
12. ❌ **严禁**在真机测试中触发删卡/抹除芯片、拨打电话/USSD、发送短信或打开蜂窝移动数据（其余真机 UI 与业务全流程均可实测，详见 `AGENTS.md` 与 `sensitive-device-operations.md`）。

---

## 9. UI 改动提交前必跑门禁清单

每次完成 UI / Telegram / Web 改动后，必须执行并通过以下自动化门禁，确认零溢出、零截断、零对比度违规后方可交付：

- `dart analyze`（必须 `No issues found!`）
- `flutter test test/theme/pilot_v3_ui_test.dart test/utils/otp_test.dart`（校验亮暗 Token 对比度、组件规范与 `360dp @ 1.35x` 大字号无溢出）
- `flutter test test/services/remote_gateway_service_test.dart test/services/remote_gateway_dashboard_test.dart`（校验 Telegram 全 22 面板 `mobileButtonUnits` 手机零截断守卫与 `:8787` 仪表盘契约）
- 若修改了 `cloudflare-edge/` 或 `cloudflare-tunnel/`：`node --test test/scripts/*.test.mjs`（校验零 Emoji 门禁与双项目路由兼容）
