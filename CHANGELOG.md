# Changelog

All notable changes to **eSIM-RoamPilot** are documented in this file.

## [v1.1.7] - 2026-12-31

### English

1. **100% Rootless Built-In Physical SIM Slot Recognition & Direct Power Control (`SIM 1 / SIM 2`)**: Added universal multi-tier probing (`gsm.sim.*` radio properties + Android Telephony/Subscription APIs + rootless Shizuku `UserService` & `AdbBridge` UID-verified IPC) that automatically detects and displays non-eUICC physical SIM cards across global carriers (including powered-off slots such as New Zealand Spark / Skinny `530-05`, One NZ `530-01`, 2degrees `530-24`, Philippines, Netherlands, and domestic CN SIMs); supports direct in-app slot power enable/disable, 5-minute temporary OTP reception (automatically locks data roaming off and powers down on expiry), per-slot SMS OTP viewer with pure-digit 3D keycap copy, Keep-Alive Ledger & 3D Proxy/GNSS environment linkage (including Auckland `NZ` and additional Asia-Pacific presets), seamless single-transaction SQLite migration from unprivileged synthetic slot keys (`PHYS_SLOT_*`) to real 20-digit `ICCID`s once Shizuku is enabled, and remote physical slot toggling in Telegram `/readers` (with removable eUICC slot deduplication and protection).
2. **Service Binding Registry, Modal IME Focus & Validation Overhaul**: Fixed cross-card phone-number leakage when switching or migrating bindings to cards without a saved MSISDN and fixed nullable field clearing (`phoneNumber` / `accountHint` / `notes`) on edit and migration in `CardLedgerPage` and `DormantVaultPage`; redesigned `登记/编辑服务绑定` and `换绑` dialogs with compact 2-row horizontal Titanium pills featuring `IsoCountryBadge` country badges, live `✓` active highlights, 1-tap category pills (eliminating keyboard-colliding dropdown overlays), 1-tap `×` field clear buttons, and field-specific validation that smoothly auto-scrolls to `0px` and highlights the missing input; fixed `SimpleDialogContainer` root widget-tree invariance so soft-keyboard animations never unmount `EditableText` or drop input focus; unified `PHYS_SLOT_*` PLMN country badge and flag resolution across `CardLedgerPage`, `BuiltInPhysicalSimPanel`, Telegram Bot, and `:8787` Web snapshots.

### 简体中文

1. **100% 免 Root 内置实体 SIM 卡槽识别与直控开关（`SIM 1 / SIM 2`）**：新增多级免 Root 物理卡槽探测与控制引擎（`gsm.sim.*` 基带属性 + 系统订阅接口 + 免 Root Shizuku `UserService` 与 `AdbBridge` 调用方 UID 鉴权桥接），即使实体卡槽在系统设置中处于停用断电状态，也能自动识别各国运营商实体卡（补齐新西兰 Spark / Skinny `530-05`、One NZ `530-01`、2degrees `530-24`、菲律宾、荷兰及国内运营商离线字典与奥克兰 `NZ` 等代理/定位映射）；配合免 Root Shizuku / ADB 可在应用内直接一键开关物理卡槽、开启 5 分钟临时开卡接码（自动关闭数据漫游防偷跑流量、到期自动断电省电）、按卡槽隔离查看历史验证码短信并一键复制纯数字、联动保号账本专属 `5分临时开卡` 动作与首页全局脱敏眼睛开关；支持开启 Shizuku 后将无特权合成键（`PHYS_SLOT_*`）下的账本余额、周期与服务绑定单事务无损自动升级至真实 20 位 `ICCID`，并同步支持 Telegram `/readers` 远程开关内置普通实体卡槽（含可插拔 eUICC 卡槽自动去重与防误关保护）。
2. **服务绑定台账防串号重构、弹窗输入法保焦与缺项回滚交互升级**：彻底修复在「服务绑定 / 换绑」中切换无号码卡片时残留上一张卡手机号导致跨卡串号的问题，并修复编辑服务绑定、换绑与未启用 LPA 保险箱中清空手机号/备注无法落盘写 `NULL` 的缺陷；将「登记/编辑服务绑定」与「换绑」重构为带国家徽章、`✓` 高亮选中态与实时已选指示的双排横向钛金胶囊，将服务分类升级为无键盘遮挡的一键 6 宫格图标胶囊，补齐输入框一键 `×` 清空按钮，并将必填校验拆分为单项精准提示且点击保存自动平滑滚回 `0px` 顶部标红定位；修复 `SimpleDialogContainer` 软键盘弹出时根组件树结构跳变导致输入框丢焦收起键盘的问题，并全量打通 App、Telegram 机器人国旗与 `:8787` Web 快照对内置实体卡 `PLMN` 国家徽章的统一解析。

## [v1.1.6] - 2026-12-31

### English

1. **Doze Screen-Off Anti-Zombie Pulse & Unattended VoWiFi Self-Healing**: Added a 15-minute monotonic (`ELAPSED_REALTIME_WAKEUP`) Doze keep-alive pulse (`VoWiFiKeepaliveAlarm`) that periodically unfreezes OEM cgroup freezers, detects physical Wi-Fi interface shifts while screen-off, and automatically revives built-in `omapi:*` Wi-Fi Calling sessions across reboots, OTA package updates, and unexpected OEM background kills; includes an intentional-stop guard with a 60-second fast-revival cooldown (preventing rapid offline wake loops), terminal SIM/AKA/Entitlement hard-rejection circuit breaking (`SIM 69xx/98xx`, `EAP failure`, `EntitlementStatus=0/2`) with user alert notifications, `OMAPI_SESSION_CORRUPTED` poison-lock halting, physical-slot `ICCID` change verification (preventing stale auto-restore or cross-card config writes after switching cards), automatic pause/resume across 5-minute temporary OTP switches, synchronous alarm cancellation on manual disconnect, and immediate Home-screen live VoWiFi card mounting after headless background recovery.
2. **Domestic IP-Literal DoH + RFC 7871 `/16` Regional ECS for Geo-DNS Carriers**: Upgraded Android `NOT_VPN` physical Wi-Fi resolution, Go `mobilecore` Fake-IP DoH fallback, and 3-second pre-flight diagnostics to race domestic IP-literal RFC 8484 DoH (`https://1.12.12.12/dns-query` and `https://120.53.53.53/dns-query`) carrying privacy-safe `/16` country carrier prefixes (RFC 7871 EDNS0 Client Subnet across 35+ roaming `MCC`s); resolves Geo-DNS-restricted ePDGs such as Vodafone Germany (`262-02` -> `139.7.117.169 / 170`) directly over domestic Wi-Fi in `~180ms` without relying on SNI-reset overseas DoH hosts or requiring a German proxy node; bound pre-flight DoH probing strictly to the active physical/SOCKS5 bridge and added automatic `1.4s` post-switch reader-busy retry in pre-flight checks.

### 简体中文

1. **Doze 息屏防假死脉冲与异常中断后台自愈重连**：新增基于单调时钟（`ELAPSED_REALTIME_WAKEUP`）的 15 分钟低功耗 Doze 保活脉冲（`VoWiFiKeepaliveAlarm`），息屏期间定时唤醒解冻厂商进程冻结器、探测底层物理网卡漂移，并在整机重启、应用覆盖升级或后台进程被异常回收后无头自动重连本机 `omapi:*` 卡槽 Wi-Fi 通话；内置主动停服识别与 60 秒快速复活冷却保护（杜绝无网离线态高频唤醒环）、SIM/AKA/Entitlement 终端硬拒绝（`SIM 69xx/98xx`、`EAP failure`、`EntitlementStatus=0/2`）自动熔断通知与保卡机制、`OMAPI_SESSION_CORRUPTED` 毒化锁停机保护、物理卡槽启用 `ICCID` 变更校验（防止离线切卡后误恢复旧卡或串写配置）、5 分钟临时切卡接码期间自动礼让与回切主卡无感续连、手动断开瞬间同步撤除唤醒闹钟，以及无头自愈后首次打开首页直显实时在线通话舱。
2. **国内 IP 字面量 DoH + RFC 7871 `/16` 国家网段 ECS 穿透 Geo-DNS 锁区**：在 Android 底层物理 Wi-Fi 直连桥、Go `mobilecore` Fake-IP 兜底与 3 秒链路体检中统一接入国内 IP 字面量 RFC 8484 DoH（`https://1.12.12.12/dns-query`、`https://120.53.53.53/dns-query`），按 `35+` 个主流漫游 `MCC` 自动附带零用户隐私的 `/16` 运营商公网网段（RFC 7871 EDNS0 Client Subnet）；无需域名引导、完全不受海外 DoH TLS SNI 连接重置影响，国内直连免代理 `~180ms` 即可稳定解析德国 Vodafone DE（`262-02` -> `139.7.117.169 / 170`）等 Geo-DNS 隐藏网关并一键直连拉起；同步将链路体检 DoH 严格绑定至物理网卡桥，并为切卡后立即点击链路体检补齐 `1.4s` 读卡器忙自动退避重试。

## [v1.1.5] - 2026-12-31

### English

1. **End-to-End Card Operation & RSP Session Safety Hardening**: Upgraded post-transfer source-profile deletion to enforce the same account-binding pre-check, non-dismissible double confirmation with swapped destructive action, and serialized `runExclusive` APDU guard as the main card matrix; automatically cancels open SM-DP+ `TransactionId` sessions on back navigation from the download preview screen and guarantees card-session release across all preview/install failure paths; added a cold-start duplicate `lpa:` dialog guard, two-step confirmation for database reset, past-date clamping and anti-reentrancy locks for keep-alive completion, and BCD trailing-`F` normalization when deleting ledger records.
2. **Silent Error Elimination & Permission-First Relay Guardrails**: Replaced swallowed errors across SMS Relay, Keep-Alive background toggles, LAN bind controls, Pending LPA Vault stashing, and notification/VoWiFi loading states with `try/catch/finally` recovery, redacted diagnostic logging, and localized user feedback with collapsible technical details; gated SMS Relay activation on explicit `RECEIVE_SMS` permission approval and field validation before persisting enabled state.
3. **Titanium Cockpit UI Polish, Material Icon Unification & WCAG Solid Tokens**: Migrated all remaining VoWiFi and dialer `CupertinoIcons` to unified Material `*_rounded` icons, replaced subscriber MSISDN flag emojis with `IsoCountryBadge` Titanium keycaps, collapsed the 5-line Telecom Hub privacy disclaimer into a compact 1-line strip, stripped BCD trailing `F` from masked VoWiFi ICCIDs, calibrated dark-mode `primarySolid` (`5.14:1`), `successSolid` (`5.49:1`), and disabled primary CTA icon contrast, unified `PilotSecondaryButton` outlined capsules and `PilotSegmentedBar` call-history tabs, eliminated narrow-screen text truncations across Settings, SMS Relay, Telecom Hub live-IMS pills, Download Profile, and Offline Toolbox, and localized all Level-1 navigation hubs (`app_en.arb` / `app_zh.arb` / `app_zh-TW.arb`).
4. **Standby Keep-Alive Priority, Local 5-Min Temp OTP Switch & Wide-Screen Dual-Pane**: Added keep-alive urgency sorting (`<= 7d` amber badges and standby summary pill), switching border progress feedback with reduced-motion compliance, 3-step onboarding cards for empty readers/profiles, top-pinned 1-tap local 5-minute temporary OTP switching on standby cards (with Roaming Data Guard micro-pill telemetry and automatic primary rollback even when the `:8787` gateway is off), and `>= 600dp` master-detail dual-pane layouts for VoWiFi Inbox and Keep-Alive Card Ledger.
5. **VoWiFi 3s Pre-Flight Diagnostics, Physical Wi-Fi VPN-Bypass & GSMA TS.43 E911 Suite**: Added one-tap 3-second pre-flight environment diagnostics (USIM AKA probe, TLS `443` physical-network HTTP egress IP/country verification, STUN UDP reachability, Fake-IP detection, and regional RFC 8484 Wire DoH ePDG resolution for Geo-DNS carriers such as Vodafone DE `262-02`), Android physical Wi-Fi `Network` auto-binding (`bypass_vpn` + local SOCKS5 bridge bypassing global VPN TUN without manual per-app allowlisting), lease-zone-safe immediate OMAPI logical-channel release after `readCard`, automatic post-switch reader-busy backoff retry, and GSMA TS.43 `ap2004` Entitlement & E911 emergency-address WebSheet provisioning; upgraded the Android 12+ dynamic-color Keep-Alive AppWidget (`1–3` row adaptive height), grapheme-safe zero-orphan-wrap Telegram 22 panels, and Cloudflare SSE CORS / pure-digit OTP parity.

### 简体中文

1. **全链路卡务操作与 RSP 会话安全加固**：将 eSIM 迁移后删除源卡流程对齐主列表双重不可点外关闭确认（次步危险按钮换位）、服务绑定台账预检与 `runExclusive` 串行互斥保护；写卡预览页按系统返回键自动取消未决 SM-DP+ `TransactionId` 会话并在全失败路径可靠释放卡会话；补齐冷启动重复 `lpa:` 弹窗防重入锁、重置数据库双重确认、保号实际完成日期禁选未来日期与防连点锁，以及账本删除对末尾补位 `F` 的兼容清理。
2. **静默失败清零与短信转发先鉴权后落盘**：清理短信转发、后台保活、局域网监听、未启用卡片保险箱暂存、通知历史及首页 VoWiFi 控制卡中的静默吞错与加载悬挂，统一补齐 `try/catch/finally` 状态复位、脱敏日志记录与可展开技术详情的友好错误提示；短信转发改为先校验必填项并等待 `RECEIVE_SMS` 授权通过后再持久化启用状态。
3. **钛金座舱细节精修、全端图标统一与对比度校准**：全面清除 VoWiFi 与拨号盘残留的 `CupertinoIcons` 并统一为 `*_rounded` 图标体系，将已注册本机号码国旗 Emoji 替换为钛金 `IsoCountryBadge` 键帽，将通信中枢顶部 5 行隐私声明收敛为单行紧凑提示条，剥离 VoWiFi 掩码卡号末尾 `F` 补位符，新增满足 WCAG `>= 4.5:1` 的暗色 `primarySolid`（`5.14:1`）、`successSolid`（`5.49:1`）实心语义色并校准禁用态主按钮图标对比度，统一 `PilotSecondaryButton` 次级胶囊与通话记录 `PilotSegmentedBar` 滑动切换器，消除设置页、短信远控三胶囊、IMS 在线态分段栏、写卡页与离线工具箱真机微截断，并补齐四大一级门面中英文多语言词条。
4. **待机卡保号紧迫度排序、本地 5 分钟临时接码与大屏双栏布局**：新增待机卡「保号优先」排序与 `<= 7 天` 临期琥珀徽章、切卡边框进度条动效（严格遵循系统减少动态效果）、空读卡器/空卡片三步上手引导卡；在待机卡菜单置顶「5 分钟临时切卡接码」（无需开启 `:8787` 远控网关即可共享漫游流量卫士锁定与到期自动回切主卡闭环，并在顶舱 `EidContainer` 显示流量卫士微胶囊）；为 VoWiFi 收件箱与保号账本新增 `>= 600dp` 宽屏左列表、右详情双栏布局。
5. **VoWiFi 3 秒连接前预检、物理 Wi-Fi 自动穿隧绕过 VPN 与 GSMA TS.43 E911 登记套件**：新增一键 3 秒环境预检（USIM AKA 硬件鉴权探测、物理网卡 TLS `443` HTTP 出口 IP/国家核验、STUN UDP 连通性实测、Fake-IP 拦截识别及针对德国 Vodafone DE `262-02` 等 Geo-DNS 运营商的区域 RFC 8484 Wire DoH 解析与锁 IP 指引）、Android 底层物理 Wi-Fi 网卡自动绑定（`bypass_vpn` 本地 SOCKS5 桥接直穿全局 VPN TUN，无需手动配分应用白名单）、`readCard` 租约区域内秒级释放 OMAPI 逻辑通道、切卡后读卡器忙自动退避重试，以及 GSMA TS.43 `ap2004` 运营商资格核验与美卡 E911 紧急地址内置 WebSheet 登记流；同步升级 Android 12+ 动态取色自适应高度（`1–3` 行）桌面保号小组件、Telegram 全 22 面板字素簇安全零孤行排版以及 Cloudflare 隧道 SSE 跨域与纯数字验证码复制对齐。

## [v1.1.4] - 2026-12-29

### English

1. **Titanium Cockpit Information Hierarchy & Full VoWiFi Unification**: Refined ProfileCard subtitles to proportional carrier names with tabular `…tail4` ICCIDs (`0` clipping at `360dp @ 1.35x`), raised off-state `PilotSwitch` border contrast (`>= 3.4:1`), enforced `90/8/2` color discipline and indigo `PilotSegmentedBar` active states across all hubs, reorganized `SettingsPage` with a dedicated `AdvancedSettingsPage`, calibrated the opaque floating island dock and soft-keyboard vignette avoidance, unified all VoWiFi screens onto `StyledHeaderScaffold` and `PilotCollapsibleSection`, and extracted reusable `PilotEmptyState` and zero-timer `PilotSkeletonCard` views.
2. **Scoped Rebuild Performance & Lazy Sliver Virtualization**: Isolated live VoWiFi logs (`140ms` coalesced panel with near-bottom scroll guard), gated `ProfilesScreen` and `AppSettings` notifications on structural signatures, removed `BackdropFilter` from the floating dock, eliminated all `MediaQuery.of` full-tree keyboard rebuilds, virtualized Clash proxy nodes and SMS relay history via `SliverList.builder` with `250ms` coalesced speed-test flushes, and pre-encoded `:8787` dashboard HTML bytes.
3. **Two-Phase Fault-Isolated Cold Startup & Background Isolate Crypto**: Split `runApp` initialization into fast essential boot plus headless-safe `Timer.run` deferred startup with per-stage fault isolation and guaranteed `:8787` gateway auto-resume, moved Android Keystore AES-GCM and `NBridge` probes onto dedicated background `HandlerThread`s, and offloaded Dart IKEv2 Diffie-Hellman modular exponentiation to `Isolate.run`.
4. **4-End Shared OTP Parity Corpus**: Established a shared OTP extraction and pure-digit prefix-stripping test corpus (`otp_shared_cases.json`) verified across Flutter Dart, `:8787` Web JS, Android Kotlin `TelegramBotClient`, and desktop `esim-hub` Go.

### 简体中文

1. **钛金座舱信息层级优化与 VoWiFi 全页面视觉统一**：首页卡片副标题升级为「普通字体去重运营商名 · 等宽 `…后4位` ICCID」（`360dp @ 1.35x` 零截断），提升关闭态 `PilotSwitch` 轨道对比度（`>= 3.4:1`），收敛卡务工具页 `90/8/2` 语义色律并统一全中枢 `PilotSegmentedBar` 靛蓝激活态，精简设置页并拆分「高级设置」二级页，精校实色悬浮底栏边缘遮罩与软键盘弹出避让；将 VoWiFi 全系页面统一迁移至 `StyledHeaderScaffold` 与 `PilotCollapsibleSection`，并抽取通用 `PilotEmptyState` 与零定时器 `PilotSkeletonCard`。
2. **局部重绘性能治理与长列表 Sliver 懒加载**：拆分独立 VoWiFi 实时日志面板（`140ms` 合并刷新 + 距底 `24dp` 智能跟随防抢滚动），按结构签名收敛首页与 `AppSettings` 通知，移除底部悬浮岛实时高斯模糊，清零全仓 `MediaQuery.of` 软键盘逐帧整树重建；代理节点列表与短信转发历史升级为 `SliverList.builder` 懒加载与 `250ms` 批量测速合并刷新，并预编码 `:8787` 仪表盘字节流。
3. **两段式容错冷启动与后台线程加密隔离**：拆分为首帧前极速核心初始化与兼容无头引擎的 `Timer.run` 独立容错延迟启动（确保远控网关自恢复必达），将 Android Keystore 解密与 `NBridge` 探测移入独立后台 `HandlerThread`，并将 Dart IKEv2 DH 模幂运算通过 `Isolate.run` 隔离出 UI 线程。
4. **四端 OTP 共享测试语料对齐**：建立跨 Flutter Dart、`:8787` Web JS、Android Kotlin `TelegramBotClient` 与桌面端 `esim-hub` Go 的共享验证码提取与纯数字复制回归测试集。

## [v1.1.3] - 2026-12-27

### English

1. **Persisted SMS Watchdog Revival Cursor & 1:1 Inbox Pairing**: Persist the SMS inbox cursor across OEM background terminations, trigger an immediate 20-minute recovery sweep on watchdog revival without replaying historic messages, and bind system inbox `_id` 1:1 so duplicate broadcast pushes are suppressed without swallowing resent identical OTPs.
2. **Headless Keep-Alive Expiry Alerts & Interactive Multi-Turn USSD**: Add daily headless Telegram V5 expiry warnings (`<= 7` days) listing bound accounts at risk, and wire `/ussd` multi-turn interactive carrier menu buttons, text replies, and 60-second automatic `SIP BYE` session cleanup.
3. **eUICC CI Root Issuer Recognition & 360dp Dynamic Type Hardening**: Identify GSMA Live, Chinese Carrier/CAICT, OEM/Vendor, and SGP.26 Test Certificate Issuers in `EuiccInfoDialog` with Titanium Cockpit neutral pills and zero-overflow `360dp @ 1.35x` wrapping.
4. **Read-Only Process Exit & 3-Cert ARA-M Diagnostics + VoWiFi Proxy Hint**: Surface Android 11+ `ApplicationExitInfo` termination reasons and 3-certificate ARA-M SHA-1 summaries in read-only hardware diagnostics, plus actionable SOCKS5 UDP timeout hints during VoWiFi `IKE_SA_INIT`.

### 简体中文

1. **短信看门狗复活游标持久化与收件箱 `inboxId` 1:1 精准去重**：跨进程强杀持久化短信游标，在看门狗唤醒复活时立即执行 20 分钟回溯补扫（首次启用不重放旧短信），并通过系统收件箱 `_id` 1:1 认领配对，彻底消除广播重复推送且绝不误吞重发的相同验证码。
2. **无头后台保号到期 Telegram 预警与多轮交互式 USSD**：新增后台每日一次保号临期/逾期（`<= 7` 天）Telegram V5 主动告警并自动列出关联绑定账号；打通 `/ussd` 多轮交互式菜单按钮、文字回复续回及 60 秒无操作自动 `SIP BYE` 释放会话。
3. **eUICC 根证书签发机构（CI）自动识别与 `360dp` 大字号加固**：在芯片信息弹窗自动识别 GSMA 生产根、泰尔及国内三大运营商、OEM/厂商与 SGP.26 测试根证书机构，严格对齐钛金座舱中性胶囊规范并通过 `360dp @ 1.35x` 零溢出校验。
4. **只读历史退出原因与三证书签名诊断 + VoWiFi 代理 UDP 排障提示**：在只读硬件诊断中补充 Android 11+ `ApplicationExitInfo` 后台退出记录与三证书 ARA-M SHA-1 掩码摘要（全程零新增 OMAPI 会话），并在 VoWiFi 代理模式 `IKE_SA_INIT` 超时时输出 SOCKS5 UDP 排查提示。

## [v1.1.2] - 2026-12-27

### English

1. **Titanium Cockpit Deep UI Polish & 5-Domain Semantic Palette**: Expanded 5 jewel-grade domain accent palettes (Electric Violet / Abyssal Teal / Warm Amber / Rose Crimson / Slate Blue) with high-contrast active highlights across navigation bars, segmented pills, chip selectors, and list tiles; audited and unified icon accents, tabular monospace numerals, and zero-truncation narrow-screen layouts across L1–L4 subpages, settings, plugin dialogs, and VoWiFi screens.
2. **Zero-Truncation Mobile Telegram Hybrid Panels & Geometric Progress Bars**: Redesigned all 22 Telegram remote-control panels into an adaptive `4+2+3` zero-truncation mobile keyboard layout (2-column wide profile keys + dedicated emerald-green active primary card key), and upgraded NVRAM storage and battery indicators to high-legibility 8-segment geometric progress bars (`▰`/`▱`).
3. **Cross-Platform OTP Extraction Calibration & Pure-Digit One-Tap Copy**: Unified the OTP extraction engine across the Flutter app, `:8787` Web console, direct native Telegram push, `esim-hub`, and the encrypted OTP dashboard; fixed multi-word English keyword matching while filtering out currency amounts, order IDs, and calendar years; preserved prefix badges such as `G-` for display while automatically stripping prefixes on one-tap copy to output pure digits only.
4. **Zero-Trust Remote Gateway Auth, Keystore Credential Custody & Privacy Scrubbing**: Upgraded the `:8787` gateway to Shell-UID-verified 120-second single-use ADB bootstrap tickets locked to same-package pairing with `esim-hub`; migrated sensitive passwords to Android Keystore AES-GCM encryption while blocking ciphertext leakage on decryption failure; added full-field recursive Sentry scrubbing, optional strict SM-DP+ TLS certificate verification, and anti-squatting + header-based auth hardening for the Cloudflare OTP tunnel.
5. **Android R8 Size Reduction, Background Battery Savings & Engineering Guardrails**: Enabled R8 code shrinking, resource shrinking, and compressed native library packaging (reducing APK size to ~`28.6 MB`); fixed unexpected gateway auto-restart after manual shutdown and switched the watchdog to a monotonic clock; locked offline 3-certificate ARA-M SHA-256 fingerprints and codified full-stack engineering specifications.

### 简体中文

1. **钛金座舱 UI 全量深层精修与五色领域体系**：扩充 5 组宝石级领域语义色（电光紫 / 深海青 / 暖金 / 玫红 / 石板蓝），强化导航栏、分段胶囊、芯片选择器与列表项的高对比度选中高亮态；全量走查并统一一至四级深层子页面、设置项、插件弹窗与 VoWiFi 界面的图标色彩、等宽数字排版与窄屏零截断布局。
2. **Telegram 手机端零截断混合面板与进度条升级**：重构全 22 个 Telegram 远控面板为手机端 `4+2+3` 自适应零截断键盘（双列宽卡片键 + 独立翡翠绿驻网主卡键），并将闪存与电量统一升级为高辨识度 8 段几何进度条（`▰`/`▱`）。
3. **全端验证码（OTP）提取校准与一键纯数字复制**：统一 App、`:8787` 远控台、Telegram 原生直推、`esim-hub` 与加密接码看板的验证码提取引擎，修复英文关键词隔词匹配并过滤金额、订单号与年份干扰；保留 `G-` 等前缀徽章展示的同时，一键复制自动剥离前缀仅输出纯数字。
4. **远控网关零信任鉴权、Keystore 凭据保护与隐私脱敏加固**：`:8787` 网关升级为 Shell UID 校验的 120 秒单次 ADB 握手票据并与 `esim-hub` 锁定同包配对；敏感密码迁入 Keystore AES-GCM 加密且阻断解密异常密文外泄；补齐 Sentry 全字段递归脱敏、可选 SM-DP+ TLS 严格证书校验及 Cloudflare 接码隧道抗抢注与请求头鉴权加固。
5. **Android R8 瘦身、后台省电与工程规范固化**：启用 R8 代码压缩、资源裁剪与原生库压缩打包（安装包精简至约 `28.6 MB`）；修复网关手动关闭后自启问题并将看门狗切换至单调时钟；完成离线三证书 ARA-M 指纹锁定与全栈工程规范入库。

## [v1.1.0] - 2026-12-26

### English

1. **"Titanium Cockpit" Full UI Overhaul & End-to-End Polish**: Rebuilt Ceramic White Titanium and Obsidian Dark Titanium dual themes, floating adaptive bottom bar (automatically switching to a left titanium navigation rail on wide screens), and four core hubs (Card Matrix / 3D Orchestration / Telecom & OTP / Vault & Diagnostics); unified the active primary card with the inline Wi-Fi Calling pod, upgraded the non-overlapping dual-layer temporary OTP countdown pod, added adaptive chip EID tail display, and refined typography across all L2–L4 subpages and dialogs.
2. **All 22 Telegram Remote Panels Upgraded & Cross-Endpoint Visual Unification**: Overhauled the Telegram master console, all subpanels, command receipts, and native call/SMS push bubbles with 3-tier active highlights, monospace column-aligned schedules, zero-clipping collapsible summaries, proxy country flags, and service category icons; synchronized the Titanium Cockpit visual theme across the Android Keep-Alive home widget, `:8787` local Web console, and dual Cloudflare edge OTP portals.
3. **Deep Standby & Background Resident Power Optimization**: Subscribes to baseband radio state strictly on-demand during card-switch registration windows and unbinds immediately once registered, eliminating idle radio listener drain; added exponential backoff for offline polling, automatically froze countdown and signal-graph repaint tickers on inactive tabs or background states, and significantly reduced wake-lock and watchdog alarm wakeups.
4. **VoWiFi Screen-Off Power Saving & Call Pipeline Hardening**: Automatically switches to a low-power keep-alive cadence with extended heartbeat intervals and suppressed redundant re-registration wakeups while the screen is off; hardened IKEv2 protocol windows and audio media runtime lifecycles for 24/7 low-drain standby alongside reliable overseas OTP reception and voice calls.
5. **Multi-Viewport Large-Font Adaptation & Full On-Device Verification**: Completed Simplified & Traditional Chinese localizations, passed `360dp–1200dp` multi-viewport and `1.25x–1.35x` system large-font / reduced-motion overflow stress tests with 1,130+ Flutter and Android native unit tests green, and verified every screen via full on-device walkthroughs.

### 简体中文

1. **「钛金座舱 (Titanium Cockpit)」全界面焕新与无死角精修**：重构陶瓷白钛与黑曜暗钛明暗双模皮肤、悬浮灵动底栏（宽屏自动切换左侧钛金导航轨）及四大核心中枢（卡片矩阵 / 3D 联动 / 通信接码 / 金库诊断）；主卡与内嵌 Wi-Fi 通话舱一体化融合，升级双层无遮挡临时接码倒计时舱、自适应芯片 EID 尾号显示与全量二至四级子页面、弹窗排版精修。
2. **Telegram 远控全 22 面板升级与多端视觉统一**：全面重塑 Telegram 远控主控台及全部子面板、指令回执与原生来电/短信推送气泡，采用三层高亮选中态、等宽时刻表列对齐、零裁切折叠摘要、代理节点国旗与服务分类图标；同步换肤 Android 桌面保号小组件、`:8787` 本地控制台与 Cloudflare 双项目边缘接码门户。
3. **待机功耗与后台常驻深度省电优化**：后台网关仅在切卡搜网窗口按需订阅基带状态并在驻网就绪后自动解绑，消除空闲无线电监听耗电；断网离线轮询引入指数退避防空转，非活跃标签页与退后台自动冻结倒计时及信号曲线重绘 Ticker，并大幅收敛唤醒锁与守护闹钟唤醒频次。
4. **VoWiFi 引擎熄屏节电与通话链路加固**：屏幕关闭待机时自动切入低功耗保活周期、智能拉长心跳间隔并抑制冗余重注册唤醒；同时加固 IKEv2 协议窗口与音频媒体运行时生命周期，兼顾全天候低耗电待机与海外收码/语音稳定在线。
5. **多视口大字号适配与全链路真机验收**：补齐简繁双语本地化资源，通过 `360dp–1200dp` 多视口与 `1.25x–1.35x` 系统大字号/减弱动画防溢出压测，全仓 1,130+ 项 Flutter 测试与 Android 原生单元测试全绿通过，并完成真机逐页走查验证。

## [v1.0.0] - 2026-12-25

### English

1. **Standalone Baseline & V3 Industrial Visual System**: Adopted an independent package ID with 3-certificate ARA-M joint signing for side-by-side coexistence on the same phone, featuring 4 built-in V3 industrial theme presets, a 5-tab navigation hub, OTP keycap pods, and an Android home-screen Keep-Alive widget.
2. **Full-Channel Android VoWiFi Voice & SMS**: Enabled overseas carrier Wi-Fi Calling, SMS, and USSD over built-in OMAPI SIM slots, USB CCID readers, and BLE Bluetooth readers, releasing logical SIM channels immediately after AKA authentication with strict per-`ICCID` isolated configuration.
3. **Card Asset Suite & Full-Channel LPA Foundation**: Added standard non-eUICC physical SIM probing, Android Keystore hardware-encrypted silent PIN unlock, Pending LPA Card Vault, dynamically rolling Keep-Alive Ledger, and anti-delete Account Binding Registry, alongside hardened OMAPI baseband-reset debounce recovery.
4. **Telegram V3 Remote Control, Background Keep-Alive & Zero-Quota OTP Relay**: Upgraded Telegram HTML control panels with one-tap copy and automatic colored-button fallback, added background watchdog self-healing and unrestricted battery setup guidance, and delivered dual-project Cloudflare edge acceleration & E2EE OTP dashboard support with zero `kv.list` quota polling.
5. **Automated Release Pipeline & Android 16 On-Device Verification**: Established automated multi-cert build signing, structured release notes, and standalone update-feed publishing; verified in-place upgrades, card reading, VoWiFi, background keep-alive, and Telegram remote control on physical Android 16 hardware.

### 简体中文

1. **全新独立基线与 V3 视觉体系**：启用独立包名与三证书联合签名支持同机共存，内置 4 套 V3 工业主题预设、5 级导航中枢、验证码键帽舱与桌面保号小组件。
2. **全通道 Android VoWiFi 通话与短信**：打通本机 OMAPI、USB CCID 与蓝牙读卡器拉起海外运营商 Wi-Fi 通话、收发短信与 USSD，鉴权即释放通道且按单卡 ICCID 独立隔离配置。
3. **卡片资产库与全通道 LPA 底座**：新增普通实体 SIM 探测、Keystore 硬件加密 PIN 静默解锁、未启用 LPA 囤卡保险箱、动态顺延保号账本与防误删绑定台账，加固 OMAPI 基带重置防抖恢复。
4. **Telegram V3 远控、后台保活与零配额接码**：升级 Telegram HTML 面板、一键复制与彩色按钮自动降级，补齐后台看门狗自愈与省电无限制授权引导；Cloudflare 边缘加速与加密接码看板支持双项目兼容及零 `kv.list` 配额轮询。
5. **发布流水线与 Android 16 真机验收**：打通自动构建签名、规范更新日志与独立更新源发布闭环；已在 Android 16 真机完成覆盖安装、读卡、VoWiFi、后台保活与 Telegram 远控验证。
