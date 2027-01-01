---
name: roampilot-audit
description: >-
  Run a comprehensive 5-channel code quality, architecture, security, UI, and red-line
  compliance audit on eSIM-RoamPilot (full repository or git diff range). Use whenever
  the user asks to audit, review, inspect quality/rules, check compliance before release,
  or find bugs and UI inconsistencies across Flutter, Android OMAPI/Shizuku, VoWiFi,
  Remote Gateway (:8787), Telegram Bot, esim-hub, and Cloudflare Workers.
---

# eSIM-RoamPilot Five-Channel Quality & Red-Line Audit

Use this workflow to audit either the whole repository or a targeted `BASE..HEAD` git range against `AGENTS.md`, `.agents/rules/*.md`, and `CONTEXT.md`.

> **Safety Invariant**: Never invoke the 4 forbidden real-device operations: profile deletion / eUICC purge, phone/USSD calls, SMS sending, or enabling cellular mobile data (`mobile_data` must stay `0`). All other real-device functional and UI flows may be exercised on hardware provided initial card/chip/UI state is restored afterward.

## Execution Procedure

### Step 1: Read Applicable Domain Rules
Ensure the audit evaluators read the authoritative rule files under `.agents/rules/`:
- [sensitive-device-operations.md](../../rules/sensitive-device-operations.md)
- [titanium-cockpit-ui.md](../../rules/titanium-cockpit-ui.md)
- [euicc-hardware-and-telecom.md](../../rules/euicc-hardware-and-telecom.md)
- [security-gateway-and-cloud.md](../../rules/security-gateway-and-cloud.md)
- [build-l10n-and-ci-release.md](../../rules/build-l10n-and-ci-release.md)

### Step 2: Dispatch 4 Parallel Read-Only Subagents (`research` + `flutter_a11y_agent`)

Fan out 4 independent read-only audit channels in parallel (`invoke_subagent`):

1. **Channel A — TITANIUM COCKPIT UI & Accessibility (`UI & A11y Cockpit Auditor`)**:
   - Verify `PilotThemeTokens.of(context)` usage (zero hardcoded `Colors.*` or bare `Color(0x...)` outside token definitions / dark-surface `SnackBar` exceptions).
   - Verify `90 / 8 / 2` color discipline (`neutralPillDecoration()` for healthy metrics, max 1 `primarySolid` CTA per viewport, `clampReadableAccent()` on dynamic accents).
   - Check component reuse (`StyledHeaderScaffold`, `PilotSegmentedBar`, `PilotIconBox` with `*_rounded`/`*_outlined`, `PilotSwitch`, `SimpleDialogContainer`/`PremiumDialogs`, `PilotLabeledField` Tiers S/M/Code/L, `IsoCountryBadge` using `GLB`/`INTL` and never `GL` or misclassifying `EE`, `SplitKeycapOtpCabin` stripping prefixes on copy).
   - Check typography (`IBMPlexMono` + `tabularFigures()` on all numbers/ICCID/EID/dBm/timers/OTP; Chinese `>= 11sp`), zero `BackdropFilter` inside scrolling list cards, `disableAnimations` support, `>= 48x48dp` tap targets, screen-reader `Semantics`, `360dp @ 1.35x` `LayoutBuilder` wrap fallbacks, and soft-keyboard dock hiding (`viewInsets.bottom > 80`).
   - Check Telegram 22-panel button unit budgets (`4-col <= 7`, `3-col <= 12`, `copy_text`/`web_app <= 10`, `<= 12 cards` 2-col, 8-segment `▰`/`▱` bars) and Web 4-surface zero-Emoji + dark-mode contrast rules.

2. **Channel B — eUICC, OMAPI, Concurrency & VoWiFi (`eUICC OMAPI & VoWiFi Auditor`)**:
   - Verify zero `Session.closeChannels()` / `Reader.closeSessions()` calls; every logical channel closed via `OmapiCleanupCoordinator`.
   - Verify `OmapiPoisonPersistence` (`OMAPI_SESSION_CORRUPTED`) is never silently cleared when dirty, and APDU operations serialize strictly through `ForegroundCardSession` / controller mutexes across UI, keepalive, `:8787`/Telegram, and VoWiFi `OmapiApduBridge`.
   - Verify `SE0/SE1` cache invalidation & `inconclusive` vs `unsupported` distinction, 5-minute `Temporary Session` home-card revert + `CellularDataGuardian` restore across all exit paths, and graceful degradation of `ProxyLinkageService` / `MockLocationService`.
   - Scan for bare `catch (_) {}` (must use redacted `logSwallowedError`), unawaited futures, and unclosed `StreamController` / `StreamSubscription` / `Timer` / `HttpClient` / `ReceivePort` / Android `ServiceConnection`.

3. **Channel C — Gateway Auth, Keystore, Redaction & 4-Surface OTP (`Security Gateway & OTP Auditor`)**:
   - Verify `:8787` constant-time Bearer auth on every `/api/v1/*` route, CSP/XFO/nosniff headers, ICCID-bound delete confirmation (`delete_target_mismatch`), UID `2000/0`-only single-use 120s `GatewayBootstrapTicket`, `elapsedRealtime()` watchdog without zombie revival after manual shutdown, and `.multi` package lock in `tools/esim-hub`.
   - Verify `SecureVaultService` (`enc:v1:`) returns `null` + redacted warning on decryption failure (never leaking `enc:v1:...` as plaintext) and enforces monotonic write-generation sequence.
   - Verify `SentryScrubber` recursive scrubbing across `message`, `exceptions`, `breadcrumbs` (nested `data`), `tags`, `extra`, `contexts`, `request`, `user` (cleared `ipAddress`), and `spans`.
   - Line-by-line **4-Surface OTP Parity Check** across `lib/utils/otp.dart`, `lib/services/remote_gateway_service.dart` (`extractOtpJs`), `TelegramBotClient.kt`, and `tools/esim-hub/main.go`.
   - Verify Cloudflare `wrangler.jsonc` `"keep_vars": true`, `/` + `/roampilot/*` dual-namespace parity, pre-auth ciphertext validation before KV channel creation, header-only `/api/stream` auth, and CORS headers on all responses.

4. **Channel D — Architecture Depth, Build/R8/3-Cert & Release Hygiene (`Architecture Build & Test Auditor`)**:
   - Identify shallow modules, god-files, and missing test seams using `CONTEXT.md` domain vocabulary.
   - Cross-check reflection/JNI/Shizuku/AppWidget classes & resources against `android/app/proguard-rules.pro` and `android/app/src/main/res/raw/keep.xml`; verify locked dependencies (`device_info_plus: 12.3.0`, `flutter_rust_bridge: 2.13.0`, `jni = "=0.21.1"`), no `extractNativeLibs="false"`, `dependenciesInfo` off, and 3-cert `aram_keystores.json`.
   - Check `.github/workflows/*.yml` 40-char Commit SHA pinning, minimal `permissions`, and `timeout-minutes`.
   - Check `README.md` (EN default) vs `README.zh-CN.md` sync & `****` redaction, and `CHANGELOG.md` / `update_feed.json` English-first (`### English` before `### 简体中文`, no internal `## `) structure.

### Step 3: Run Channel E — Deterministic Verification Gates
Execute the applicable local test gates and confirm exact exit codes:
- `dart analyze`
- `python scripts/check_l10n.py`
- `flutter test test/theme/pilot_v3_ui_test.dart test/utils/otp_test.dart test/services/sentry_scrubber_test.dart test/services/remote_gateway_service_test.dart test/services/remote_gateway_dashboard_test.dart`
- `node --check cloudflare-tunnel/worker.js && node --check cloudflare-edge/edge_cdn_worker.js && node --test test/scripts/*.test.mjs`
- `python -m unittest discover -s test_release -v`

### Step 4: Synthesize Graded Report
Aggregate all verified findings (discarding false positives after reading the cited lines directly), ordered by:
- **`P0 — Critical / Red-Line / Crash / Security / Overflow`** (must fix immediately)
- **`P1 — Architecture Seam / Reliability / Cross-Surface Drift / Test Gap`** (next sprint priority)
- **`P2 — UI Motion, L10n Completeness & Polish`** (experience refinement)

Every item must include: **File & Line Link**, **Problem & Failure Mode**, **Concrete Fix**, and **Verification Test**.
