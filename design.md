# eSIM-RoamPilot 系统架构设计与技术规范 (design.md)

## 1. 设计目标与工程隔离边界

`eSIM-RoamPilot` 面向多张 eSIM / 实体 SIM 管理与备用机远程值守场景，在**标准 Android 运行时权限模型**（同时兼容 Shizuku / 扩展读卡通道）下，将四大核心子系统整合为统一客户端：

1. **全通道卡片读写底座**：兼容可插拔 eUICC 的 GSMA SGP.22 LPA 管理，以及非 eUICC 普通实体 SIM 探测与 SIM PIN / PUK 安全托管。
2. **Android 全通道原生 VoWiFi 终端**：通过本机卡槽 OMAPI、外接 USB CCID 或蓝牙读卡器完成 USIM/ISIM 鉴权，建立 IKEv2/IPsec 隧道与 IMS SIP 会话，实现收发短信、双向语音通话与 USSD 查询。
3. **卡片全生命周期资产安全层**：硬件级加密管理待安装的囤卡激活码（Dormant Vault）、动态顺延的保号账本（Card Ledger）、防误删绑定备忘台账与桌面保号看板小组件。
4. **多维环境协同与远程网关**：切卡时协同调度「SIM Profile + 本地代理策略组 + 开发者模拟定位 + 漫游流量卫士」，并通过 Telegram Bot、内网 Web 控制台与多路 Webhook 实现远程管理。

### 1.1 应用隔离与安全配置规范
- **独立应用标识 (`applicationId`)**：采用独立包名命名空间 `io.github.****.esimroampilot.*`，与其它 LPA 客户端拥有完全隔离的沙盒存储、SQLite 数据库、Android Keystore 密钥空间、`ContentProvider` Authority（`${applicationId}.*`）及后台服务进程，支持同机并存。
- **原生 JNI / AAR 二进制兼容层**：Gradle 编译 `namespace` 与底层 JNI / `gomobile` 绑定接口保持固定包契约，确保 Rust 原生库（`librust_lib_nlpa2.so`）与 Go 通信引擎库（`mobilecore.aar`）零破坏衔接。
- **多证书兼容签名**：Release 构建支持通过 APK Signature Scheme v2 写入多套授权证书（`****`）以兼容主流可写 eUICC 卡片的 ARA-M 访问控制规则；本地私钥与口令须由受保护的构建环境提供，严禁明文提交公开仓库。
- **更新通道隔离**：应用更新源采用独立命名空间路径 `https://****/roampilot/update_feed.json`（支持自动回退至对应仓库 Releases 更新清单 `https://github.com/****/eSIM-RoamPilot/...`）。

---

## 2. 总体分层架构

```mermaid
flowchart TD
    subgraph UI_Control["交互与远程控制面 (UI & Remote Control Plane)"]
        FlutterUI["Flutter 客户端 UI<br/>(首页内嵌 VoWiFi 卡 / 4页控制台 / 资产工具箱)"]
        AppWidget["Android 桌面小组件<br/>(KeepAliveWidgetProvider)"]
        TGBot["Telegram Bot 远控轮询"]
        WebAPI["内网暗色 Web 控制台 & REST API"]
    end

    subgraph Core_Services["Dart 核心业务与资产编排层 (lib/services & lib/vowifi)"]
        LpaMgr["LPA ProfileManager & CompositeAdapter"]
        VoWiFiSvc["VoWiFiService + OmapiApduBridge<br/>(按 ICCID 独立配置隔离)"]
        AssetLayer["CardVault (LPA保险箱) · CardLedger (保号账本)<br/>SimPinService · PlainSimInspector"]
        Linkage["多维协同状态机<br/>(ProxyLinkage + MockLocation + DataGuard)"]
        GatewaySvc["RemoteGatewayService & SmsRelayService"]
        UpdateSvc["UpdateService (SHA-256 + 受信任源校验)"]
    end

    subgraph Native_Engines["多语言原生引擎与宿主插件层 (Kotlin / Go / Rust)"]
        GoMobile["Go mobilecore.aar<br/>(IKEv2 / EAP-AKA / IPsec / IMS SIP / RTP / SMS / USSD)"]
        VoWiFiPlugin["ProletariusVowifiPlugin + ForegroundService<br/>+ VowifiAndroidAudio + Telecom ConnectionService"]
        KeystoreVault["SecureVaultPlugin (Android Keystore AES-256-GCM)"]
        RustJNI["Rust librust_lib_nlpa2.so (QRTR / SE HAL)"]
        AndroidHost["OmapiPlugin · ShizukuInstaller · SmsRelayReceiver<br/>MockLocationForegroundService · NetworkStatusPlugin"]
    end

    subgraph Hardware_External["物理读卡通道与外部协同组件"]
        Cards["本机卡槽 eUICC / 实体 SIM · USB CCID · BLE 读卡器"]
        ProxyCtrl["本地代理外部控制器 (127.0.0.1:****)"]
        EPDG["运营商 ePDG & IMS P-CSCF"]
    end

    FlutterUI --> LpaMgr
    FlutterUI --> VoWiFiSvc
    FlutterUI --> AssetLayer
    TGBot --> GatewaySvc
    WebAPI --> GatewaySvc
    GatewaySvc --> LpaMgr
    GatewaySvc --> Linkage
    AssetLayer --> KeystoreVault
    AssetLayer --> AppWidget
    VoWiFiSvc --> VoWiFiPlugin
    VoWiFiPlugin --> GoMobile
    GoMobile -->|APDU 回调| VoWiFiSvc
    VoWiFiSvc -->|逻辑通道转换 & 即用即释| LpaMgr
    LpaMgr --> AndroidHost
    LpaMgr --> RustJNI
    AndroidHost --> Cards
    RustJNI --> Cards
    Linkage --> ProxyCtrl
    Linkage --> AndroidHost
    GoMobile -->|NAT-T / SIP| EPDG
```

---

## 3. 核心子系统技术机制

### 3.1 Android 全通道 VoWiFi 与逻辑通道桥接
1. **OMAPI 基础通道到逻辑通道的无感转换 (`OmapiApduBridge`)**：
   - 底层通信引擎按标准智能卡接口发送基础通道的目录探测、文件读取与鉴权指令；Android OMAPI 仅开放基于 AID 的逻辑通道接口（`openLogicalChannel`）。
   - 桥接层自动识别 `USIM / ISIM` 应用选择请求（`A000000087****`）并按需建立逻辑通道、改写指令通道号、处理基带 `SELECT` 参数回退与 `ICCID` 十进制 BCD 合成；
   - **鉴权完成即刻释放通道**：检测到 AKA `AUTHENTICATE` 及后续响应读取完成后，立即关闭所有已打开的 OMAPI 逻辑通道，确保长连待机期间 **0 通道占用**，不阻塞手机基带或其它读卡操作。
2. **稳态长连保活策略**：
   - 关闭易引发部分运营商 P-CSCF 误判超时的客户端主动周期性 `SIP OPTIONS` 探测，统一采用 **IKEv2 NAT-T 保活 + IMS TCP 保活 + 被动响应入站 SIP 信令 + 注册周期到期自动 `SIP REGISTER` 续期** 模型；
   - 原生网络监听层过滤 Wi-Fi 信号强度波动产生的重复 `onCapabilitiesChanged` 事件，仅在网络真正切换或恢复可用（`onAvailable`）时触发平滑续期。
3. **按单卡 `ICCID` 严格隔离存储**：
   - 每张卡的运营商预设、ePDG 参数、本地代理地址、SMSC、设备标识与高级 YAML 覆盖均以规范化 `ICCID` 为作用域独立持久化，多卡切换互不干扰。
4. **切卡互斥与消息同步闭环**：
   - VoWiFi 在线期间若触发切卡、切双芯片、下载新卡或 PIN 操作，统一弹出「断开并继续」确认框优雅停机释放锁后再执行；
   - 收到的 VoWiFi 短信实时入库、弹出本地通知并投递至 `SmsRelayService` 转发管线；IMS 注册返回的本机号码自动同步至保号账本。

### 3.2 普通实体 SIM 探测、PIN 托管与卡片资产层
1. **普通实体 SIM 探测 (`PlainSimInspectorService`)**：
   - 当外接 CCID / BLE 读卡器中的卡片不包含 eUICC `ISD-R` 应用时，自动遍历 `EF_DIR` 定位 `USIM/ISIM`，读取 `ICCID / IMSI / MCC-MNC / SPN / MSISDN / EF_SMS`（3GPP TS 23.040 PDU 解码），并匹配推荐 ePDG 支持一键拉起 VoWiFi。
2. **Android Keystore 硬件加密保险箱 (`SecureVaultPlugin`)**：
   - 采用 Android Keystore 非导出 `AES-256-GCM` 密钥保护本地高敏数据：
     - **记住的单卡 SIM PIN1**：自动解锁前先校验剩余尝试次数，当剩余次数 `≤ 1` 时自动熔断中止并要求人工确认，严防自动重试导致锁卡；
     - **未启用 LPA 卡片保险箱 (`CardVaultService`)**：加密存储囤积的 `LPA:1$...` 激活码，写卡前自动结合芯片剩余 NVRAM 容量进行空间预估。
3. **保号账本顺延与桌面小组件同步 (`CardLedgerService`)**：
   - 保号截止日按「最近一次实际完成保号日期 + 周期天数」动态顺延计算，与卡片到期标签及网关 `/keepalive` 定时任务双向同步，并实时刷新 `KeepAliveWidgetProvider` 桌面小组件；
   - 删除 Profile 前自动检索绑定服务台账，存在关联账号记录时触发高危二次确认拦截。

### 3.3 多维协同切换状态机与高可靠消息转发
1. **切卡协同与快照回滚**：
   - 触发持久切卡或临时接码会话时，按序执行：`CellularDataGuardian` 关闭漫游移动数据 ➔ `ProfileStateTransition` 容错切换芯片 Profile 并监听 CS/PS 驻网状态 ➔ `ProxyLinkageService` 记录原节点快照并切换本地代理策略组 ➔ `MockLocationForegroundService` 启动常驻模拟定位（或 Shizuku 注入）；
   - 临时会话超时或执行切回主卡时，按快照自动逆序还原主卡、原代理节点与系统定位。
2. **双保险短信监听与零知识加密看板**：
   - Android 端同时结合 `SMS_RECEIVED` 广播接收器与常驻服务 `ContentObserver` 监听收件箱，配合指数退避持久化队列保障弱网送达；
   - 自建 Cloudflare 接码看板（`cloudflare-tunnel/`）采用客户端本地 `AES-256-GCM` 加密，Worker 端采用单键聚合存储 + 边缘缓存（`caches.default`）+ 内存鉴权缓存架构，实现 **0 `kv.list()` 配额消耗** 与端到端零明文托管。

### 3.4 自更新四重安全校验链路
- **传输与源白名单（`UpdateService` + `ShizukuDownload`）**：仅允许 HTTPS，逐跳校验重定向域名必须归属配置的自建更新域名（`https://****`）或指定仓库 Releases 路径，并限制清单最大体积防止内存耗尽。
- **安装前归档身份核验（`verifyAppUpdateArchiveIdentity`）**：APK 下载完成后，在移交系统安装器前强制核验 **① 文件实际 `SHA-256` 一致、② 归档包名与当前已安装包名完全相同、③ `versionCode` 严格递增防降级、④ 归档签名证书集合（`****`）与当前已安装应用 100% 一致**。
