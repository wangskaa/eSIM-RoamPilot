---
trigger: model_decision
description: eUICC 读卡器、OMAPI 会话防毒化、ESTK 双芯片 (SE0/SE1)、临时切卡回切、插件注册表生成、Rust QRTR 与 Go VoWiFi 通信引擎开发强制规范。凡修改 lib/adapter/、lib/logic/、lib/plugins/、lib/vowifi/、rust/、mobilecore/ 或 Android OMAPI/Shizuku 原生桥接代码时必须遵守。
---

# eUICC 硬件通道、双芯片切卡、Rust QRTR 与 VoWiFi 协议红线规范

本规则约束 `eSIM-RoamPilot` 中所有涉及底层智能卡通信（APDU / LPA / ES9+ / ES10x）、Android OMAPI、Shizuku QRTR、PC/SC、BLE 读卡器、三维环境联动及 VoWiFi IMS 协议栈的代码改动。

---

## 1. Android OMAPI 生命周期与防崩溃毒化铁律

相关核心文件：`android/app/src/main/kotlin/io/github/wangskaa/esimroampilot/Omapi*.kt`、`lib/adapter/omapi/`、`docs/omapi-recovery.md`。

1. **严禁调用厂商批量关通道接口（Samsung / 部分国产 ROM 致命缺陷）**：
   - 在清理 OMAPI 资源时，**绝对禁止**直接调用系统 `Session.closeChannels()` 或 `Reader.closeSessions()` 等批量关闭方法（在三星等设备上会触发底层 Secure Element 服务死锁或半残会话）。
   - **唯一合法清理路径**：必须通过 `OmapiCleanupCoordinator` 逐个关闭已显式追踪的逻辑 `Channel`，并在全部通道确认关闭后执行受控释放。
2. **`OMAPI_SESSION_CORRUPTED` 持久化安全锁契约**：
   - `OmapiPoisonPersistence` 用于标记“硬件操作中途进程非正常死亡导致的未决脏状态”。
   - 仅当校验确认 **当前 `0` 活跃逻辑通道、无正在进行的切卡事务、且持久化写入成功** 时，才允许走 `safe-idle checkpoint` 清除标记；同进程多 Flutter Engine 切换时必须通过 `OmapiProcessArmRegistry` 等待上一持有者异步清理完毕，严禁误判为进程崩溃。
   - 若确实发生底层通道关闭失败或切卡中断，**必须保留 `RebootRequired` 毒化锁直至整机重启**，并在无其他读卡器可用时向用户明确展示恢复提示，**严禁静默吞掉该异常或强行抹除持久化毒化文件**。
3. **全局读卡器会话串行互斥（禁止并发 APDU 撞车）**：
   - 物理 eUICC 芯片同一时刻只能承受单一逻辑通道事务流。前台 UI 手动刷新/切卡、后台保号巡检、`:8787` / Telegram 远控指令**必须遵守 `ForegroundCardSession` 与控制器互斥锁**，严禁绕过队列并发打开同一 eUICC 的 ISD-R 通道（否则会导致 `6985` / 通道耗尽锁卡）。

---

## 2. 双芯片（`SE0 / SE1`）、5 分钟临时接码与流量卫士联动铁律

相关核心文件：`lib/services/remote_profile_controller.dart`、`lib/services/cellular_data_guardian.dart`、`lib/services/proxy_linkage_service.dart`、`lib/services/mock_location_service.dart`。

1. **ESTKme Max 等双芯片（`SE0` 主芯片 / `SE1` 副芯片）上下文隔离**：
   - 每次切换 `SE0 / SE1` 物理芯片后，**必须立即失效旧芯片的 EID、剩余 NVRAM 与 Profile 列表缓存并重新探测**；严禁拿着 `SE0` 的 ICCID 缓存向 `SE1` 下发启用/禁用指令。
   - 副芯片探测出现 `inconclusive`（不确定）与 `unsupported`（明确不支持）必须严格区分，不得因单次瞬态超时永久屏蔽双芯片入口。
2. **5 分钟临时接码切卡（Temporary Session）安全回切闭环**：
   - 进入临时接码切卡前，必须持久化记录原驻网默认主卡（`homeIccid` 及所属读卡器/芯片槽位）与到期时间戳。
   - 无论倒计时自然归零、用户主动点击「切回主卡」、还是网关重启恢复，**都必须可靠执行回切主卡闭环**；若用户在此期间显式切换了「持久切卡」模式或更换了新主卡，必须立即取消旧的临时回切定时器，防止误回切。
3. **三维环境联动（基带 + 代理 + 虚拟定位）与漫游流量熔断**：
   - **流量卫士（`CellularDataGuardian`）**：切换到非本地漫游副卡接码时，若开启了漫游数据保护，必须在切卡窗口内联动保护/限制蜂窝移动数据，防止后台应用偷跑高价国际漫游流量；回切主卡后按原状态恢复。
   - **代理与定位联动（`ProxyLinkageService` / `MockLocationService`）**：按卡片/国家映射切换 Clash/Mihomo 节点或注入 GNSS 虚拟定位时，外部代理 API 超时或缺少模拟定位权限**只能降级告警，绝对不能阻塞或回滚核心 eUICC 切卡主流程**。

---

## 3. 卡片插件系统与自动生成注册表规范（`lib/plugins/`）

1. **`lib/plugins/build_plugin_registry.dart` 严禁手改**：
   - 该文件带有 `// GENERATED FILE - DO NOT EDIT` 头标。
   - 凡新增、删除或重命名继承 `ProfilePlugin` 或 `SessionPlugin` 的插件类后，**必须在仓库根目录运行**：
     ```bash
     dart run scripts/generate_plugin_registry.dart
     ```
     （公开构建脚本会使用 `--public` 仅收录 Git 已跟踪的公开插件，确保私有叠加层插件不会串入公开产物）。

---

## 4. Rust QRTR 原生模块红线（`rust/` & `flutter_rust_bridge`）

相关核心文件：`rust/Cargo.toml`、`rust/src/qrtr_bus.rs`、`android/app/src/main/kotlin/io/github/wangskaa/esimroampilot/QrtrUserService.kt`。

1. **锁死关键 Crate 版本与 Feature**：
   - `flutter_rust_bridge = "=2.13.0"`：必须与 `pubspec.yaml` 中的 `flutter_rust_bridge: 2.13.0` 精确锁死一致。
   - `jni = "=0.21.1"`：**严禁升级到 `0.22+`**（`0.22` 拆分了 `JNIEnv` 为 `Env`/`EnvUnowned` 并重命名了核心方法，会直接破坏 `QrtrUserService` 手写 JNI 桥接入口）。
   - `rm-qmi`：**仅允许开启 `features = ["qrtr"]`**（严禁开启 `usb` 特性引入额外系统 C 库依赖），且 `Cargo.toml` 中严禁引用仓库外部的本地相对路径依赖，保证任意干净环境可直接编译。
2. **FFI Panic 安全与符号裁剪**：
   - `[profile.release]` **必须保持 Rust 默认 `panic = "unwind"`**（**严禁设置 `panic = "abort"`**，否则 Rust 侧异常跨越 FFI 边界会直接令整个 App 进程硬崩溃而非转为 Dart 异常）。
   - 保持 `strip = "debuginfo"`（配合 `proguard-rules.pro` 保留 JNI 导出符号，严禁改成激进剥离全局导出符号导致 `UnsatisfiedLinkError`）。
3. **Android QRTR Socket 权限边界**：
   - Android 内核限制仅 `shell`（UID `2000`）或 `root`（UID `0`）进程可创建 `AF_QIPCRTR` socket；App 进程必须通过 Shizuku 拉起 `QrtrUserService` 获取文件描述符并通过 Binder 传回，严禁在普通 App UID 下直接裸调 QRTR socket。

---

## 5. Go `mobilecore` VoWiFi / IMS 协议栈规范（`mobilecore/` & `lib/vowifi/`）

1. **跨端产物与包名反射契约**：
   - Android 端通过 `gomobile` AAR（`io.github.wangskaa.esimroampilot.vowifi.mobilecore.*` 与 `go.**`）桥接；这些包名被反射与 JNI 引用，**严禁在未同步更新 `MobilecoreBridge` 与 `proguard-rules.pro` 的情况下更改 Go 导出包名或方法签名**。
2. **网络防环与测试铁律**：
   - 保持 `fakeip_guard.go` 对 Clash/代理 Fake-IP 网段（如 `198.18.0.0/15`）的拦截与直连绕行能力，防止 ePDG IPsec 隧道建连到代理虚拟 IP 上。
   - 修改 `mobilecore/*.go` 后必须在 `mobilecore/` 目录执行 `go test ./...`，修改 Dart 侧状态机/日志/号码解析后必须执行 `flutter test test/vowifi/`；**绝对禁止在真机上用真实 SIM 卡发起实网语音拨号或实网短信发送来测试代码**。
