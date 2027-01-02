# eSIM-RoamPilot

<p align="center">
  <b>全通道 eSIM / 实体 SIM 管理 · Android 原生 VoWiFi 通话短信控制台 · 卡片资产保险箱与保号账本 · 多维环境协同与远程网关</b><br/>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue.svg?style=flat-square" alt="MIT License" /></a>
  <img src="https://img.shields.io/badge/Release-v1.2.1-0ea5e9?style=flat-square" alt="Release v1.2.1" />
  <a href="https://github.com/iebb/NekokoLPA2"><img src="https://img.shields.io/badge/Upstream-NekokoLPA2-6E56CF?style=flat-square" alt="Based on NekokoLPA2" /></a>
</p>

<p align="center">
  <a href="README.md">English</a> · <b>简体中文</b>
</p>

> **独立包名与共存说明**：`eSIM-RoamPilot` 采用独立应用包名（`io.github.****.esimroampilot.multi`），内置主流可写 eUICC 多证书兼容签名（`****`），支持插卡即用，且可与其它 LPA 客户端在同一台手机上**完全隔离共存**（数据库、Keystore 密钥空间、常驻服务与更新通道互不干扰）。

> **开源与商标声明**：本项目基于 [iebb/NekokoLPA2](https://github.com/iebb/NekokoLPA2)（及 [OTBridge](https://github.com/iebb/OTBridge)、[remocard](https://github.com/iebb/remocard)）二次开发，遵循 [MIT License](LICENSE)。`NekokoLPA` 为 `SIMLINK LTD.` 注册商标，本项目由第三方独立开发维护，并非官方产品（详见 [`NOTICE`](NOTICE) 与 [`docs/UPSTREAM_BRANDING.md`](docs/UPSTREAM_BRANDING.md)）。仅供个人管理自有合法 SIM / eSIM 卡片与合规漫游通信测试，严禁用于任何非法用途。

---

## 一、功能全景概览

`eSIM-RoamPilot` 由 **Flutter (Dart)** 跨端交互层、**Rust (`flutter_rust_bridge`)** 底层硬件总线层与 **Go (`mobilecore` / `gomobile`)** 嵌入式通信协议栈协同驱动，覆盖六大核心能力域：

| 功能域 | 核心能力摘要 |
| :--- | :--- |
| **1. 全通道 Android VoWiFi** | 支持本机卡槽 OMAPI、外接 USB CCID 与蓝牙读卡器拉起海外运营商 Wi-Fi 通话；鉴权完成后即刻释放读卡逻辑通道；内置 3 秒环境预检、物理 Wi-Fi 自动穿隧绕过 VPN（含国内 IP 字面量 DoH + RFC 7871 Geo-DNS 解析）与 GSMA TS.43 `ap2004` E911 地址登记；提供首页内嵌状态卡片 + 独立 4 页控制台（连接日志与 USSD / 短信收发与验证码提取 / 明文拨号与通话 / 按 `ICCID` 独立隔离配置），具备 Doze 息屏防假死脉冲与异常强杀无头后台自愈重连能力。 |
| **2. 全通道 LPA & 实体卡 / PIN 管理** | 支持 Android OMAPI（含双芯片 `SE0/SE1` 切换）、USB CCID、BLE 蓝牙读卡器、QRTR / SE HAL、远程读卡器与桌面 PC/SC；支持 100% 免 Root 识别手机内置普通实体 SIM 卡槽（`SIM 1 / SIM 2`，含停用状态识别）与 Shizuku / ADB 应用内一键开关卡及 5 分钟临时开卡接码；支持外置读卡器普通实体 SIM 探测与芯片内短信读取；支持 Keystore 硬件加密 SIM PIN / PUK 托管与拉起 VoWiFi 前自动静默解锁。 |
| **3. 卡片资产库与保号防误删体系** | **未启用 LPA 保险箱**（硬件加密保管待写 `LPA:1$...` 激活码与激活期限，联动芯片剩余容量预估）；**保号账本**（按实际完成日动态顺延周期，与到期标签及定时保号双向同步）；**绑定备忘台账**（删卡前强提醒防误删）；**Android 桌面保号看板小组件**。 |
| **4. 多维网络与位置协同联动** | 切卡时可原子级协同切换 **物理 SIM Profile + 本地代理控制器节点（支持按 `ICCID` 专属绑定）+ 开发者模拟位置注入**，内置**漫游流量卫士**自动关闭蜂窝移动数据防漫游资费消耗，临时切卡结束后全自动快照回滚。 |
| **5. 多路转发与远程无人值守网关** | 基带短信 + VoWiFi 短信 + 呼入来电自动提取验证码，多路推送至 Telegram Bot、自定义 Webhook 与自建端到端加密接码看板（`https://****`）；支持 Telegram 按钮化远控、发二维码图片远程写卡、定时轮巡保号及内网暗色 Web 控制台。 |
| **6. 离线排障工具箱与存储维护** | 内置常用海外运营商离线参数速查（PLMN / APN / ePDG / 保号周期）与多芯片容量对比、10 类硬件/ROM 接口自检与脱敏排查报告导出、日志/数据库分项体积统计与一键清理，以及 `1.25x+` 大字体自适应布局。 |

---

## 二、核心功能模块详解

### 1. Android 全通道 Wi-Fi 通话 (VoWiFi)
- **多读卡通道无缝支持**：打通 Android 本机卡槽 OMAPI、外接 USB CCID 读卡器与 BLE 蓝牙读卡器。
- **OMAPI 逻辑通道无感桥接**：
  - 自动将基础读卡指令转换为 Android OMAPI 逻辑通道调用（`A000000087****`），兼容不同基带的参数回退与 `ICCID` 编码合成；
  - **零占道长连待机**：每次 AKA 鉴权指令执行完毕后**立即主动关闭并释放 OMAPI 逻辑通道**，长连待机期间不占用手机卡槽通道。
- **原生前台保活与双向语音**：
  - 内置独立前台保活服务（低延迟 Wi-Fi 锁与唤醒锁）及来电通知提醒；
  - 原生双向音频链路（支持通话静音、免提切换与 DTMF 按键音）+ Android Telecom 自托管通话服务与紧急呼叫护栏。
- **首页内嵌卡片 + 4 页全功能控制台**：
  - **首页内嵌卡片**：位于「管理」页顶部，直观展示国旗、当前启用卡别名徽章、运营商与 `PLMN`、一键开关、6 阶段连接进度链（`解析 → IKE → 认证 → 隧道 → IMS → 就绪`）、本机号码（点按复制）、实时在线计时与短信/拨号快捷入口；下方对应 Profile 卡片同步高亮显示就绪徽章。
  - **独立 4 页控制台**（底部导航直达，无卡或离线时也可查阅历史消息与预配参数）：
    1. **连接日志**：读卡器/卡槽切换、阶段进度、3 秒连接前环境预检（Fake-IP/VPN 检测、ePDG DNS 与 UDP `500/4500` 探测及出口 IP 核验）、USSD 指令收发（内置常用查号与查余额快捷码）、彩色环形缓冲日志终端（自动脱敏密钥字段，支持筛选/全屏/一键复制）。
    2. **信息**：离线与实时短信会话收件箱（`>= 600dp` 宽屏双栏视图）、全文搜索、自动提取 4–8 位纯数字验证码一键复制、发送短信与会话内回复、缺 SMSC 自动引导配置、发信后快捷顺延保号账本周期。
    3. **拨号键盘**：可编辑号码输入框（支持光标处插入/退格、粘贴、长按 `0` 输入 `+`、空按拨号键回填最近号码、`*...#` 自动跳转 USSD）、通话控制条与最近通话记录。
    4. **配置**：**严格按单卡 `ICCID` 独立隔离持久化**（多卡切换绝不串改 ePDG / 代理 / SMSC / 设备标识）；内置主流海外运营商一键预设模式（支持免代理直连模板与服务端证书校验保护）、Android 物理 Wi-Fi 网卡自动穿隧绕过全局 VPN（`bypass_vpn` 无需手动配置分应用白名单）、GSMA TS.43 `ap2004` 资格核验与美卡 E911 紧急地址内置 WebSheet 登记、一键切换该卡绑定的代理 UDP 节点、SMSC 覆盖及可折叠高级参数（自定义端口 / YAML 覆盖）。
- **稳态长连保活与切卡闭环**：
  - 针对不同运营商 IMS 特性采用 NAT-T 保活 + TCP 保活 + 被动响应入站信令 + 到期自动 `SIP REGISTER` 续期机制，并过滤 Wi-Fi 信号波动噪音，避免周期性误拆链重连；
  - VoWiFi 运行期间若触发切卡、切双芯片、写新卡或管理 PIN，自动弹出**「断开并继续」**一键确认框；收到的 VoWiFi 短信自动触发本地通知并同步进入多渠道转发队列，IMS 下发的本机号自动同步回写保号账本。

### 2. 全通道 eSIM (LPA) + 普通实体 SIM 探测 + SIM PIN / PUK 安全托管
- **全通道 LPA 底座**：
  - 支持 Android 本机 OMAPI（含双芯片 `SE0 ⇄ SE1` 切换与通道异常自动复位）、高通 QRTR / Root SE HAL、USB CCID 外置读卡器、主流蓝牙读卡器、远程读卡器共享与桌面端 PC/SC；
  - 支持扫码 / 相册图片识别 / 剪贴板 / `lpa:` 链接写卡、启用/禁用/切换/备注/标签管理、待处理通知（Notifications）静默自洁、芯片剩余空间检测与写入体积预估、自定义 SM-DP+ 证书管理。
- **普通实体 SIM 探测与免 Root 内置卡槽直控**：
  - **内置普通实体卡槽（`SIM 1 / SIM 2`，100% 免 Root）**：即使卡槽在系统中处于停用断电状态，也可自动识别各国运营商实体卡（PLMN、运营商参考参数、驻网信号遥测与按卡槽隔离的历史验证码短信）；配合免 Root 的 Shizuku / ADB 桥接可在应用内直接一键开关卡槽、开启 5 分钟临时接码（自动锁死数据漫游防偷跑流量、到期自动关回省电），并打通保号账本、服务绑定、三维代理/定位联动及 Telegram `/readers` 远程开关控制。
  - **外接读卡器普通实体 SIM 探测**：外接读卡器插入非 eUICC 普通实体 SIM 时，自动探测 `ICCID`、`IMSI`、`MCC/MNC`、`SPN`、本机号、应用 AID、推荐 ePDG 以及芯片内存储的 `EF_SMS` 历史短信，支持一键同步保号账本或直跳拉起 VoWiFi。
- **SIM PIN / PUK 硬件加密托管**：
  - 支持查询 PIN1/PUK1 剩余尝试次数、校验/开关/修改 PIN1 与 PUK 解锁（含剩余 1 次高危防锁提示）；
  - 基于 Android Keystore `AES-256-GCM` 硬件密钥加密保存单卡 PIN，拉起 VoWiFi 前自动静默解锁（剩余次数 `≤ 1` 时自动停止静默尝试，防止锁卡）。

### 3. 海外卡资产库：未启用 LPA 保险箱 + 保号账本 + 绑定台账 + 桌面小组件
- **未启用 LPA 卡片保险箱**：硬件加密托管囤积未安装的 `LPA:1$...` 激活码、来源、面值与最晚激活期限；支持剪贴板自动识别、联动当前芯片剩余 NVRAM 容量预估是否够写、扫码弹窗一键「存入未启用卡片库」及写卡成功后自动归档。
- **保号账本与动态顺延**：统一记录每张卡的主/副号码、余额、资费周期与保号方式；支持**按实际完成保号当日起算往后顺延完整周期**（如 180 天周期提前完成，自动从完成日起顺延 180 天），并与卡片到期标签、定时保号任务及后台每日 Telegram 临期预警（自动附带关联绑定账号）实时联动。
- **服务绑定防误删台账**：登记号码关联的重要账号备忘及换绑历史；执行删除 eSIM Profile 前自动检测并强提醒已关联服务，防止误删。
- **桌面保号看板小组件**：Android 桌面直观展示在管卡片数、临期/过期提醒、剩余天数与余额。

### 4. 多维网络与位置协同联动（切卡自动化）
切卡时可按需开启多维环境原子级协同切换与自动回滚：
```text
触发切卡（手动 / 持久切卡 / 5 分钟临时接码）
  ├─ 1. SIM 基带域：物理 Profile 热切换 ➔ CS/PS 双域漫游搜网监听（超时支持射频快速刷新）
  ├─ 2. 网络代理域：漫游流量卫士自动关闭移动数据 ➔ 本地代理控制器自动切至该卡绑定/同地区节点
  └─ 3. 模拟定位域：开发者模拟位置 / Shizuku Fused Location 协同切换至预设坐标模板
  │
临时会话到期或点击 [ 🏠 切回主卡 ]
  └─ 全自动回滚：切回默认主卡 ➔ 还原原代理策略组节点 ➔ 停止模拟位置并恢复系统定位
```

### 5. 多路短信/来电转发 + Telegram 远控 + 内网 Web 控制台
- **多路通知转发**：自动捕获基带短信、VoWiFi 短信与呼入来电，智能提取验证码置顶，支持多路并发推送至 **Telegram Bot**、**自定义 Webhook**（企微/飞书/钉钉/Bark 等）与 **自建 Cloudflare 零知识加密实时接码看板**（`https://****`），内置断网退避重试队列与低电量/断电告警。
- **Telegram 按钮化远控 & 二维码远程写卡**：支持菜单按钮切卡、5 分钟临时接码、直接发送二维码图片或 `LPA:1$...` 远程下卡、定时自动轮巡驻网保号（`/keepalive`）及远程控制 VoWiFi / 代理 / 定位。
- **暗色 Web 控制台 & 桌面中枢**：开启网关后可通过局域网或虚拟组网（如 Tailscale）访问内置暗色 Web 仪表盘（`http://<设备内网IP>:****`）与 Bearer Token REST API；仓库同时提供 `tools/esim-hub` Windows 桌面控制端。

---

## 三、快速上手与使用指南

### 1. 基础权限与后台设置
1. 插入可写 eUICC 芯片（或连接 USB / 蓝牙读卡器），安装并打开应用，按提示授予电话、短信、通知与定位权限。
2. 如需后台常驻转发短信或保持 VoWiFi 在线，请在手机系统设置中将本应用电池策略设为 **「无限制」**。
3. 若需使用 Shizuku 模式（系统级模拟定位 / QRTR / SE HAL），在 Shizuku 应用中为本应用开启授权即可。

### 2. Wi-Fi 通话 (VoWiFi) 配置步骤
1. 进入底部 **「Wi-Fi通话」➔「配置」** 页（配置按当前卡片 `ICCID` 独立隔离保存）：
   - 常用预设运营商可直接选择内置官方模板，默认免代理直连；
   - 需归属地网络接入的运营商，可在配置页填写本地 SOCKS5 代理（`127.0.0.1:****`）或一键切换绑定的代理 UDP 节点。
   - *提示：在 Android 上开启配置页的**「物理 Wi-Fi 直连绕过 VPN」**后，即便手机处于代理软件的 Fake-IP 全局 TUN 模式，也可自动将 ePDG 流量直绑物理 Wi-Fi 网卡而无需手动加分应用白名单；美系运营商（如 T-Mobile / Ultra / Mint）首次拉起若报 IMS `403`，可直接在配置页运行内置 **TS.43 E911 紧急地址登记**。*
2. 返回首页卡片或「连接日志」页打开开关，状态显示 **「就绪」** 后即可在「信息」页收发短信、在「拨号键盘」明文拨号或发送 `*...#` USSD 指令。

### 3. Telegram Bot 与加密接码看板配置
1. **Telegram Bot**：通过 `@BotFather` 创建机器人获取 `Bot Token`（`****:****`），给机器人发一次 `/start`；进入应用「短信转发」页填入 Token，点击 **「自动发现私聊 ID」**，开启转发与远程控制开关并保存。
2. **常用 Telegram 指令速查**：

| 指令 | 功能说明 |
| :--- | :--- |
| `/menu` / `/status` / `/list` | 打开主控按钮面板 / 查看双卡信号电量与芯片余量 / 列出全部 Profile |
| `/use <序号>` / `/use_temp <序号>` | 持久切换到指定卡 / 临时切卡接码（5 分钟后自动切回默认主卡） |
| `/default` / `/readers` | 将当前激活卡设为默认主卡 / 切换卡槽、读卡器或 `SE0 ⇄ SE1` 双芯片 |
| `/keepalive` / `/ledger` | 管理定时自动切卡驻网保号任务 / 查看保号账本到期概览 |
| `/vowifi` / `/vowifi_on` / `/vowifi_off` | 查看 VoWiFi 状态或远程开启/关闭 Wi-Fi 通话 |
| `/vowifisms <号码> <内容>` | 通过当前已就绪的 VoWiFi 远程发送短信 |
| `/ussd <指令>` | 通过已就绪的 VoWiFi 发送单次或多轮交互式菜单 USSD 查询（60 秒无操作自动结束会话） |
| `/proxy` / `/location` / `/guard` | 远程查看或切换代理节点、模拟位置与漫游流量卫士 |
| *发送二维码图片或 `LPA:1$...`* | 远程识别激活码并下载写入新 eSIM |

3. **自建加密接码看板（可选）**：在「短信转发 ➔ 目标通道」选择 Cloudflare 加密隧道，填入自建 Worker 域名 `https://****`，一键生成随机通道 ID 与本地解密密钥（密钥仅存在于浏览器 URL `#key=****` 片段中，服务端零明文）。

### 4. FlClash / Mihomo 代理联动配置（可选）
1. 在 FlClash「设置 ➔ 外部控制」开启本机控制端口（如 `127.0.0.1:****`）与密钥；
2. 在本应用「代理」页填入控制器地址、密钥与目标策略组（如 `PROXY`），点击「测试连接」；
3. 可在卡片菜单中为单张 `ICCID` 绑定专属节点，或交由系统按卡片国家自动匹配节点。

---

## 四、本地构建与开发测试

### 1. 环境要求
- **Flutter SDK**：Dart `^3.10.0`
- **JDK 17** + **Android SDK / NDK**（Platform 36 / Build-Tools `36.0.0` / NDK `28.x`）
- **Rust 工具链**：已安装 `aarch64-linux-android` 交叉编译目标
- **Go / gomobile（可选）**：仅在修改 `mobilecore/` 通信引擎源码时需重编 `.aar`

### 2. 构建与校验命令
```powershell
# 1. Flutter / Dart 静态检查与全量纯内存单元/组件测试
flutter pub get
dart analyze
flutter test --concurrency=1

# 2. 十语 L10n ARB 词条对齐校验与国际化代码生成（以 app_en.arb 为唯一权威源）
python scripts/check_l10n.py
flutter gen-l10n

# 3. Android 原生 Kotlin JUnit 套件（OMAPI 通道防毒化、ADB 票据、Telegram 客户端与桌面小组件）
cd android && .\gradlew.bat :app:testMReleaseUnitTest && cd ..

# 4. Go VoWiFi 通信核心引擎与 Windows 桌面端 esim-hub 单测校验
cd mobilecore && go test ./... && cd ..
cd tools/esim-hub && go test ./... && cd ../..

# 5. Cloudflare 双 Worker 语法/零知识接码/五端 OTP 对齐测试与 Python 发布验签测试
node --check cloudflare-tunnel/worker.js && node --check cloudflare-edge/edge_cdn_worker.js
node --test test/scripts/*.test.mjs
python -m unittest discover -s test_release -v

# 6. 本地编译三证书 ARA-M 联合签名 Release 安装包（自定义更新源与私有签名请在本地构建环境中配置）
powershell -ExecutionPolicy Bypass -File scripts\build_local_apk.ps1
```

---

## 五、项目目录结构

```text
eSIM-RoamPilot/
├── lib/                        # Flutter 核心业务与 TITANIUM COCKPIT 界面层
│   ├── adapter/                # 多通道读卡适配器 (OMAPI / BLE / CCID / QRTR / SE HAL / RemoCard)
│   ├── logic/ & plugins/       # GSMA SGP.22 LPA 状态机、ASN.1 编解码、通知清理与卡商扩展插件
│   ├── vowifi/                 # VoWiFi 服务、逻辑通道桥接、单卡隔离存储与 4 页控制台
│   ├── services/               # 保号账本、LPA 保险箱、实体卡探测/PIN、三维联动与 7 切片 RemoteGatewayService
│   ├── pages/ & widgets/       # 5 切片 ProfilesScreen 矩阵、内嵌 VoWiFi 卡片、工具箱与响应式座舱组件
│   └── data/ & l10n/           # 离线海外运营商/芯片容量参考目录与十语 100% 覆盖国际化资源包
├── mobilecore/                 # Go 嵌入式 VoWiFi 通信核心引擎 (IKEv2 / EAP-AKA / IPsec / IMS / SMS / USSD)
├── local_packages/             # 本地插件层 (proletarius_vowifi / ble / ccid)
├── rust/ & rust_builder/       # Rust 原生层 (QRTR 总线与 SE HAL JNI 桥接)
├── android/                    # Android 宿主工程 (OMAPI、桌面保号小组件、Keystore 硬件加密、安装校验)
├── otbridge/                   # Android 扩展 APDU 桥接独立子工程
├── cloudflare-edge/            # 自建边缘静态资源与更新加速 Worker 模板 (域名自行配置为 https://****)
├── cloudflare-tunnel/          # 自建端到端加密实时接码看板 Worker 模板 (域名自行配置为 https://****)
├── tools/esim-hub/             # Windows 桌面端远程控制与多路 Webhook 转发客户端 (Go)
├── scripts/ & test_release/    # 本地构建、多语言校验、三证书 ARA-M 联合签名与发布校验测试脚本
├── docs/                       # 专项技术说明与上游商标合规指南
├── CONTEXT.md                  # 限界上下文、深模块架构切面与权威领域词汇表
└── design.md                   # 系统架构设计与核心模块技术规范
```

---

## 六、相关文档索引

- **领域模型与深模块架构切面**：[`CONTEXT.md`](CONTEXT.md)
- **系统架构与技术规范**：[`design.md`](design.md)
- **版本更新记录**：[`CHANGELOG.md`](CHANGELOG.md)
- **专项技术文档 (`docs/`)**：
  - [`docs/UPSTREAM_BRANDING.md`](docs/UPSTREAM_BRANDING.md) — 上游 NekokoLPA 商标使用规范与参考说明
  - [`docs/omapi-recovery.md`](docs/omapi-recovery.md) — Android OMAPI 通道生命周期与异常恢复机制
  - [`docs/android-adb-bridge.txt`](docs/android-adb-bridge.txt) & [`docs/android-root.md`](docs/android-root.md) — ADB / Shizuku / 扩展读卡桥接说明
  - [`docs/ios-vowifi.txt`](docs/ios-vowifi.txt) & [`docs/desktop-ims.md`](docs/desktop-ims.md) — iOS 读卡器 VoWiFi 与桌面端实验性 IMS 说明
