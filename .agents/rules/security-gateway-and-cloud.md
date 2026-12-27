---
trigger: model_decision
description: 本地 :8787 远控网关零信任鉴权、ADB Bootstrap 一次性票据、Keystore 凭据加密、Sentry 全字段脱敏、四端 OTP 验证码同步提取与 Cloudflare 双 Worker 兼容安全规范。凡修改 remote_gateway*、AdbBridge*、SecureVault*、app_settings.dart、sentry_scrubber.dart、otp.dart、TelegramBotClient.kt、tools/esim-hub/ 或 cloudflare-*/ 时必须遵守。
---

# 远控网关安全、Keystore 凭据、脱敏、四端 OTP 与 Cloudflare 双项目红线规范

本规则覆盖 `eSIM-RoamPilot` 的本地 HTTP 远控网关（`:8787`）、桌面配对端（`tools/esim-hub`）、Android Keystore 凭据保险箱、崩溃日志脱敏、验证码提取引擎以及 Cloudflare 边缘门户/接码隧道的所有安全与兼容性契约。

---

## 1. 本地 `:8787` 远控网关与 ADB 免密握手安全铁律

相关核心文件：`lib/services/remote_gateway_service.dart`、`lib/services/remote_gateway_http_routes.dart`、`android/app/src/main/kotlin/io/github/wangskaa/esimroampilot/AdbBridgeProvider.kt`、`GatewayBootstrapTicket.kt`、`GatewayBootReceiver.kt`、`GatewayReceivers.kt`、`tools/esim-hub/`。

1. **全路由强制常量时间鉴权**：
   - 除 `GET /` 返回仪表盘静态 HTML 外，**所有 `/api/v1/*` 接口必须强制通过 Bearer Token 常量时间（Constant-Time）鉴权**；严禁新增任何免鉴权的状态读取或控制接口，**严禁接受固定魔术值（如旧版 `'1'`）作为后门票据**。
   - 仪表盘响应头必须保留严格的 `Content-Security-Policy`、`X-Frame-Options: DENY` 与 `X-Content-Type-Options: nosniff`。
2. **ADB Bootstrap 一次性票据（防同机恶意 App 环回劫持）**：
   - `AdbBridgeProvider` 的 `METHOD_GATEWAY_BOOTSTRAP` 与 `METHOD_REGISTER` **必须严格校验 `Binder.getCallingUid()` 仅允许 `2000`（`shell`）或 `0`（`root`）调用**；普通第三方 App UID 一律拒绝。
   - `GatewayBootstrapTicket` 必须保持 `192-bit SecureRandom` 随机熵、`120 秒` 有效期、**单次验证即销毁（Single-Use）**、签发新票据立即作废旧票据，且 Provider、票据内存态与网关引擎必须运行在同一主进程内。
3. **高危远程删卡双重强绑定**：
   - `/api/v1/profiles/delete/request` 生成的一次性确认码必须与目标卡 ICCID 强绑定；`/delete/confirm` 必须同时核对确认码与 `profile` 参数（目标不一致必须拒绝并返回 `delete_target_mismatch`），`/delete/cancel` 必须立即吊销未过期确认码。
4. **网关前台服务生命周期与低功耗看门狗契约**：
   - 用户手动关闭远控网关时，必须持久化写入关闭态并取消所有看门狗 Alarm，**严禁开机广播（`GatewayBootReceiver`）或看门狗接收器在用户已关闭网关的情况下自动诈尸拉起服务**。
   - 看门狗闹钟调度**必须使用单调时钟 `SystemClock.elapsedRealtime()`**（`ELAPSED_REALTIME_WAKEUP`），严禁使用受 NTP 校时或时区跳变影响的 `System.currentTimeMillis()`。
5. **`tools/esim-hub` 桌面端配对一致性**：
   - `adb` 拉起 Activity（`am start`）与请求 Bootstrap 票据（`content call`）**必须锁定同一目标包名 `io.github.wangskaa.esimroampilot.multi`**，严禁拉起 A 包却去 B 包取票据导致莫名 `401`。
   - 配对时优先尝试现有有效 Bearer Token（避免无谓消耗一次性票据），冷启动遇到连接重置需做短时退避重试；若 `content call` 返回 `Result: null` 或找不到 Provider，必须向用户明确提示「请将手机端 SimPilot App 升级至最新版本」。

---

## 2. Keystore 敏感凭据加密与防密文泄漏铁律

相关核心文件：`lib/settings/app_settings.dart`、`lib/services/secure_vault_service.dart`、`android/app/src/main/kotlin/io/github/wangskaa/esimroampilot/SecureVaultPlugin.kt`。

1. **敏感凭据落盘必加密**：
   - Telegram Bot Token、远控网关密钥、`remoCardPassword`、`proxySecret`、短信加密隧道密钥等敏感配置必须经 `SecureVaultService.protect()`（基于 Android Keystore AES-GCM，密文带 `enc:v1:` 前缀）加密存储。
2. **解密失败绝对禁止原样返回密文（Critical）**：
   - 读取凭据时，若 `SecureVaultService.unprotect()` 解密失败、Keystore 密钥失效或返回值仍以 `enc:v1:` 开头，业务层**必须将其视为不可用（返回 `null`）并输出脱敏 `warning` 日志**。
   - **绝对禁止**将 `enc:v1:...` 密文字符串当作明文密码回填到 UI 输入框或发往 RemoCard / Clash / Telegram API！
3. **并发写与清空防竞态**：
   - 异步加密写入与清空敏感字段必须维护单调递增写序号（Write Generation Sequence），防止慢速异步加密完成后把用户刚刚清空的密码重新写回本地存储。

---

## 3. 异常记录与 Sentry 崩溃上报全字段脱敏铁律

相关核心文件：`lib/services/sentry_scrubber.dart`、`lib/utils/swallowed_error.dart`。

1. **禁止裸 `catch (_) {}` 静默吞异常与敏感日志外泄**：
   - 非致命兜底捕获统一调用 `logSwallowedError(...)`（使用 `Level.INFO` 及以上级别以便线上可诊断，但**严禁直接将可能包含完整 Webhook URL、Bot Token 或激活码的原始异常全文原样打入公开日志**）。
2. **`SentryScrubber` 全字段零死角清洗**：
   - 任何发往 Sentry 的 `SentryEvent` 与 `SentryTransaction` 必须经 `SentryScrubber` 递归脱敏，覆盖范围缺一不可：
     - `message`、`throwable`、`exceptions`、`culprit`；
     - `breadcrumbs`（含 `message` 与**多层嵌套 `Map` / `List` 的 `data`**）；
     - `tags`、`extra`、自定义 `contexts`、`request`（URL、Query、Headers、Data）、`user`（**必须强制清空 `ipAddress`**）；
     - `beforeSendTransaction` 中的 Transaction 名称与所有 `spans`（`context.description`、`data`、`tags`）。
   - 必脱敏模式：`LPA:1$...` 激活码、32 位 EID、19–20 位 ICCID、15 位 IMSI、Telegram `bot<id>:<token>`、`Bearer <token>`、`token=/key=/secret=/password=` 参数及手机号。新增敏感字段类型时必须同步补充 `test/services/sentry_scrubber_test.dart`。

---

## 4. 四端验证码（OTP）提取与纯数字复制同步铁律

项目内存在 **4 份必须保持语义完全一致的验证码提取实现**，**修改任何一处规则时，必须同轮同步更新全部 4 处并跑通各自测试**：

1. **Flutter App 核心库**：`lib/utils/otp.dart`（`extractOtpCode` & `stripOtpPrefix`，测试：`test/utils/otp_test.dart`）
2. **手机 `:8787` Web 远控台**：`lib/services/remote_gateway_service.dart` 内嵌 JS `extractOtpJs`（测试：`test/services/remote_gateway_dashboard_test.dart`）
3. **Android 原生后台直推**：`android/app/src/main/kotlin/io/github/wangskaa/esimroampilot/TelegramBotClient.kt`（测试：`TelegramBotClientTest.kt`）
4. **桌面端 `esim-hub`**：`tools/esim-hub/main.go`（测试：`tools/esim-hub/main_test.go`）

**强制行为基线**：
- 关键词匹配：关键词左侧必须带词边界（拒绝将 `postcode 10001` / `zipcode` 误判为验证码）；关键词与数字间使用非贪婪非数字匹配 `[^\d\r\n]{0,20}?`（确保 `"Your code is 4821. Order #123456"` 精准命中 `4821` 而非落入兜底误取 6 位订单号）。
- 噪声过滤：必须排除货币金额（`¥1288`、`$1299.00`、`€500`）、小数、订单/工单号（`#123456`）及 `1990–2035` 年份干扰。
- 前缀与复制分离：**仅保留大写字母短横线前缀**（如 `G-482910`，小写 `a-1234` 只提取 `1234`）；UI 键帽展示可带 `[G-]` 前缀徽章，但**全端所有「一键复制验证码」按钮与 Telegram `copy_text` 必须调用 `stripOtpPrefix` 仅复制纯数字 `482910`**。

---

## 5. Cloudflare 双 Worker 双项目兼容与零知识安全契约

相关核心文件：`cloudflare-edge/wrangler.jsonc`、`cloudflare-edge/edge_cdn_worker.js`、`cloudflare-tunnel/wrangler.jsonc`、`cloudflare-tunnel/worker.js`、`test/scripts/cloudflare_workers_v3.test.mjs`。

1. **双项目共存绝对红线（严禁破坏老项目线上服务）**：
   - `cloudflare-edge` 与 `cloudflare-tunnel` 的 `wrangler.jsonc` **必须永久保留 `"keep_vars": true`**，严禁在部署时覆盖或清空云端已配置的 `ROOT_UPSTREAM_REPO` / `ROOT_APP_NAME` 环境变量。
   - **双命名空间路由必须同时兼容**：
     - 根路径（`/`、`/legacy`、`/update_feed.json`、`/releases/download/*`、`/api/{push,heartbeat,poll,stream,health}`）服务云端环境变量指向的原并行项目；
     - `/roampilot/*` 子路径（`/roampilot`、`/roampilot/update_feed.json`、`/roampilot/api/*`）固定服务 `wangskaa/eSIM-RoamPilot`。
2. **`cloudflare-tunnel` 零知识 E2EE 与抗抢注安全要求**：
   - 服务端仅中转客户端本地 AES-GCM 加密后的密文载荷，**严禁在任何接口上传、记录或落盘明文短信与解密密钥**（浏览器解密密钥仅存在于 URL `#fragment`，绝不发往服务端）。
   - **先验格式后建通道（防恶意抢注 DoS）**：`handlePush` 与 `handleHeartbeat` 必须先校验 JSON 格式及 Base64 密文字段合法性（长度与格式有效），校验通过后才允许调用 `verifyAuth(..., { allowCreate: true })` 写入 KV（且仅心跳创建的临时通道使用短 TTL `24h`，真实推送续期 `30d`）；必须保留旧版 `m2:* / msgs:* / hb:*` KV 数据自动兼容迁移逻辑。
   - **请求头鉴权与 CORS 完整性**：`/api/stream`（SSE）仅接受请求头 Token 鉴权（**严禁恢复 `?token=` URL 查询参数**以免进入可观测性访问日志）；所有正常与错误响应均须附带完整 `corsHeaders`。
   - 修改任一 Worker 后必须跑通 `node --check` 与 `node --test test/scripts/*.test.mjs`。
