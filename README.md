# eSIM-RoamPilot

<p align="center">
  <b>Full-Channel eSIM & Physical SIM Manager · Native Android VoWiFi Call & SMS Console · Card Asset Vault & Keep-Alive Ledger · Multi-Domain Environment Orchestration & Remote Gateway</b><br/>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue.svg?style=flat-square" alt="MIT License" /></a>
  <img src="https://img.shields.io/badge/Release-v1.2.0-0ea5e9?style=flat-square" alt="Release v1.2.0" />
  <a href="https://github.com/iebb/NekokoLPA2"><img src="https://img.shields.io/badge/Upstream-NekokoLPA2-6E56CF?style=flat-square" alt="Based on NekokoLPA2" /></a>
</p>

<p align="center">
  <b>English</b> · <a href="README.zh-CN.md">简体中文</a>
</p>

> **Standalone Package & Isolated Coexistence**: `eSIM-RoamPilot` uses an independent application ID (`io.github.****.esimroampilot.multi`) signed with multi-certificate ARA-M keys compatible with mainstream writable eUICC cards (`****`). It works out of the box and **coexists in full isolation** alongside other LPA clients on the same phone (separate databases, Android Keystore keyspaces, background services, and update channels with zero interference).

> **Open-Source & Trademark Notice**: This project is an open-source derivative built upon [iebb/NekokoLPA2](https://github.com/iebb/NekokoLPA2) (along with [OTBridge](https://github.com/iebb/OTBridge) and [remocard](https://github.com/iebb/remocard)) under the [MIT License](LICENSE). `NekokoLPA` is a registered trademark of `SIMLINK LTD.`; this project is independently developed and maintained by a third party and is not an official product (see [`NOTICE`](NOTICE) and [`docs/UPSTREAM_BRANDING.md`](docs/UPSTREAM_BRANDING.md) for details). Intended strictly for managing your own legitimate SIM / eSIM cards and compliant roaming tests; any unlawful use is strictly prohibited.

---

## 1. Feature Overview

`eSIM-RoamPilot` is collaboratively powered by a **Flutter (Dart)** cross-platform UI layer, a **Rust (`flutter_rust_bridge`)** low-level hardware bus layer, and a **Go (`mobilecore` / `gomobile`)** embedded telecom protocol stack across six core capability domains:

| Domain | Core Capabilities |
| :--- | :--- |
| **1. Full-Channel Android VoWiFi** | Brings up overseas carrier Wi-Fi Calling via built-in OMAPI SIM slots, external USB CCID readers, and BLE Bluetooth readers; releases logical SIM channels immediately after AKA authentication; includes 3-second pre-flight diagnostics, physical Wi-Fi VPN-TUN bypass with domestic IP-literal RFC 7871 Geo-DNS resolution, and GSMA TS.43 `ap2004` E911 WebSheet registration; provides an inline Home status card + a dedicated 4-tab console (Connection Logs & USSD / SMS Inbox & OTP Extraction / Plain-Text Keypad & Voice Calls / Per-`ICCID` Isolated Configuration) with Doze anti-zombie pulse and unattended background self-healing. |
| **2. Full-Channel LPA, Physical SIM & PIN Management** | Supports Android OMAPI (including `SE0/SE1` dual-chip switching), USB CCID, BLE Bluetooth readers, QRTR / SE HAL, remote readers, and desktop PC/SC; provides 100% rootless built-in physical SIM slot (`SIM 1 / SIM 2`) recognition (even when powered off) and Shizuku / ADB direct in-app slot power toggling with 5-minute temporary OTP auto-off; probes external non-eUICC physical SIMs and reads on-card SMS; provides Android Keystore hardware-encrypted SIM PIN / PUK custody with silent auto-unlock before launching VoWiFi. |
| **3. Card Asset Vault, Keep-Alive & Anti-Delete Suite** | **Pending LPA Vault** (hardware-encrypted custody for uninstalled `LPA:1$...` activation codes and expiry deadlines, linked with remaining eUICC storage estimation); **Keep-Alive Ledger** (dynamically extends cycles from the actual completion date, synced bidirectionally with expiry tags and scheduled keep-alive jobs); **Account Binding Registry** (strong pre-delete warnings to prevent accidental removal); **Android Home Screen Keep-Alive Widget**. |
| **4. Multi-Domain Network & Location Orchestration** | Atomically coordinates **Physical SIM Profile + Local Proxy Controller Node (with per-`ICCID` dedicated binding) + Developer Mock Location Injection** upon switching cards; built-in **Roaming Data Guardian** automatically disables cellular data to prevent unexpected roaming charges, with full snapshot rollback after temporary sessions. |
| **5. Multi-Channel Relay & Unattended Remote Gateway** | Automatically extracts OTP codes from baseband SMS, VoWiFi SMS, and incoming calls, pushing concurrently to Telegram Bot, custom Webhooks, and a self-hosted end-to-end encrypted OTP dashboard (`https://****`); supports button-driven Telegram remote control, remote eSIM provisioning via QR photos, scheduled keep-alive rotation, and a dark LAN Web console. |
| **6. Offline Troubleshooting Toolkit & Storage Maintenance** | Built-in offline reference directory for major international carriers (PLMN / APN / ePDG / keep-alive cycles) and multi-chip capacity comparison, 10-category hardware/ROM interface self-diagnostics with redacted report export, itemized log/database size breakdown with one-tap cleanup, and `1.25x+` large-font adaptive layouts. |

---

## 2. Core Modules in Detail

### 1. Full-Channel Android Wi-Fi Calling (VoWiFi)
- **Seamless Multi-Reader Support**: Works across built-in Android OMAPI SIM slots, external USB CCID readers, and BLE Bluetooth readers.
- **Transparent OMAPI Logical Channel Bridging**:
  - Automatically translates standard card commands into Android OMAPI logical channel calls (`A000000087****`), with baseband parameter fallback and `ICCID` encoding synthesis;
  - **Zero-Occupancy Long-Lived Standby**: Actively closes and releases the OMAPI logical channel **immediately after each AKA authentication exchange**, leaving the phone's SIM slot channel completely free during standby.
- **Native Foreground Keep-Alive & Two-Way Voice**:
  - Built-in dedicated foreground keep-alive service (low-latency Wi-Fi lock and wake lock) with incoming call notifications;
  - Native bidirectional audio pipeline (mute, speakerphone toggle, and DTMF tones) + Android Telecom self-managed `ConnectionService` with emergency-call guardrails.
- **Inline Home Card + 4-Tab Full-Featured Console**:
  - **Inline Home Card**: Pinned at the top of the **Manage** tab, displaying country flag, active profile alias badge, carrier & `PLMN`, one-tap toggle, 6-stage handshake progress chain (`Resolve → IKE → Auth → Tunnel → IMS → Ready`), subscriber phone number (tap to copy), live online timer, and SMS/Keypad shortcuts; the active profile card below highlights a synchronized ready badge.
  - **Dedicated 4-Tab Console** (accessible directly from the bottom navigation bar; historical messages and pre-configured parameters remain accessible even offline or without a card):
    1. **Connection Logs**: Reader/slot switcher, handshake stage progress, 3-second pre-flight environment diagnostics (Fake-IP/VPN check, carrier DNS & UDP `500/4500` probe, egress IP verification), USSD command send/receive (with built-in number and balance check shortcuts), and colorized ring-buffer log terminal (auto-redacts secret keys, with filtering, fullscreen view, and one-tap copy).
    2. **Messages**: Offline and real-time SMS conversation inbox (`>= 600dp` dual-pane view), full-text search, automatic 4–8 digit pure-digit OTP extraction with one-tap copy, compose & in-thread reply, guided SMSC configuration when missing, and quick Keep-Alive Ledger cycle extension after sending an SMS.
    3. **Keypad**: Editable number input field (supports cursor insertion/backspace, paste, long-press `0` for `+`, tap Dial while empty to recall last dialed number, and automatic USSD routing for `*...#`), in-call control bar, and recent call history.
    4. **Configuration**: **Strictly isolated and persisted per card `ICCID`** (switching cards never cross-contaminates ePDG / proxy / SMSC / device identity); built-in one-tap presets for major international carriers (proxy-free direct templates with server certificate verification), Android physical Wi-Fi `Network` auto-binding (`bypass_vpn` direct egress without manual VPN per-app allowlisting), GSMA TS.43 `ap2004` Entitlement & US carrier E911 address WebSheet provisioning, one-tap switch for the card's bound UDP proxy node, SMSC override, and collapsible advanced settings (custom ports / YAML overrides).
- **Steady-State Keep-Alive & Card-Switching Loop**:
  - Combines NAT-T keep-alives, TCP keep-alives, passive inbound signaling responses, and automatic pre-expiry `SIP REGISTER` renewal tailored to carrier IMS behaviors while filtering out Wi-Fi RSSI fluctuations to prevent spurious tear-downs and reconnect loops;
  - Triggering profile switching, dual-chip switching, profile download, or PIN management while VoWiFi is active prompts a one-tap **"Disconnect & Continue"** confirmation dialog; incoming VoWiFi SMS triggers local notifications and enters the multi-channel relay queue, while IMS-provisioned phone numbers automatically sync back to the Keep-Alive Ledger.

### 2. Full-Channel eSIM (LPA), Physical SIM Probing & SIM PIN / PUK Vault
- **Full-Channel LPA Foundation**:
  - Supports built-in Android OMAPI (including `SE0 ⇄ SE1` dual-chip switching and automatic channel error recovery), Qualcomm QRTR / Root SE HAL, external USB CCID readers, mainstream BLE Bluetooth readers, remote reader sharing, and desktop PC/SC;
  - Supports profile provisioning via camera QR scan, gallery image recognition, clipboard, or `lpa:` links; enable/disable/switch/nickname/tag management; silent auto-cleanup of pending GSMA notifications; remaining eUICC NVRAM inspection and profile size estimation; and custom SM-DP+ certificate management.
- **Standard Physical SIM Probing & Rootless Built-In Slot Control**:
  - **Built-In Physical SIM Slots (`SIM 1 / SIM 2`, 100% Rootless)**: Automatically identifies non-eUICC physical SIM cards across carriers (PLMN, carrier profile, roaming/signal telemetry, and per-slot OTP SMS inbox) even while a slot is powered off; pairs with rootless Shizuku / ADB Bridge for direct in-app slot enable/disable, 5-minute temporary OTP sessions (auto-disables data roaming and powers off after expiry), Keep-Alive Ledger & Service Binding sync, 3D Proxy/GNSS linkage, and Telegram `/readers` remote slot toggling.
  - **External Reader Physical SIM Probing**: Inserting a non-eUICC physical SIM into an external reader automatically probes `ICCID`, `IMSI`, `MCC/MNC`, `SPN`, subscriber number, application AIDs, recommended ePDG, and on-card `EF_SMS` historical messages, with one-tap sync to the Keep-Alive Ledger or direct launch into VoWiFi.
- **Hardware-Backed SIM PIN / PUK Custody**:
  - Query remaining PIN1/PUK1 attempts, verify/toggle/change PIN1, and unlock via PUK (with high-risk lockout warnings when 1 attempt remains);
  - Stores per-card PINs encrypted with Android Keystore `AES-256-GCM` hardware-backed keys and silently auto-unlocks before starting VoWiFi (automatically halts silent attempts when remaining retries `≤ 1` to prevent card lockout).

### 3. Roaming Card Asset Suite: Pending LPA Vault, Keep-Alive Ledger, Binding Registry & Home Widget
- **Pending LPA Card Vault**: Hardware-encrypted custody for uninstalled `LPA:1$...` activation codes, purchase sources, face values, and latest activation deadlines; supports automatic clipboard detection, live eUICC free NVRAM capacity checks, one-tap "Save to Pending Vault" from the QR scan dialog, and automatic archiving once installed.
- **Keep-Alive Ledger & Dynamic Rolling Extension**: Tracks primary/secondary phone numbers, balances, billing cycles, and keep-alive actions for every card; supports **dynamic full-cycle extension starting from the actual completion date** (e.g., completing a 180-day keep-alive early automatically extends the next due date 180 days from that completion day), with real-time bidirectional sync across profile expiry tags, scheduled keep-alive jobs, and headless daily Telegram expiry alerts listing bound accounts at risk.
- **Service Binding Anti-Delete Registry**: Records critical online accounts linked to each phone number along with rebinding history; automatically checks and displays a prominent warning before deleting an eSIM profile that still has bound services.
- **Home Screen Keep-Alive Widget**: Displays managed card counts, expiring/overdue alerts, remaining days, and balances directly on the Android home screen.

### 4. Multi-Domain Network & Location Orchestration (Switch Automation)
Enable atomic multi-domain environment orchestration and automatic rollback whenever switching cards:
```text
Trigger Card Switch (Manual / Persistent Switch / 5-Minute Temp OTP Session)
  ├─ 1. SIM Baseband Domain: Hot physical profile switch ➔ CS/PS dual-domain roaming registration monitor (with fast radio refresh on timeout)
  ├─ 2. Network Proxy Domain: Roaming Data Guardian auto-disables mobile data ➔ Local proxy controller switches to card-bound / region-matched node
  └─ 3. Mock Location Domain: Developer mock location / Shizuku Fused Location switches to preset coordinate template
  │
Temp Session Expires or Tap [ 🏠 Switch Back to Primary ]
  └─ Automatic Snapshot Rollback: Restore default primary card ➔ Restore original proxy group node ➔ Stop mock location & restore system positioning
```

### 5. Multi-Channel SMS/Call Relay, Telegram Remote Control & LAN Web Console
- **Multi-Channel Notification Relay**: Automatically captures baseband SMS, VoWiFi SMS, and incoming calls, pins extracted OTP verification codes at the top, and pushes concurrently to **Telegram Bot**, **Custom Webhooks** (WeCom / Feishu / DingTalk / Bark / Slack, etc.), and a **self-hosted Cloudflare zero-knowledge E2EE live OTP dashboard** (`https://****`), backed by an offline exponential-backoff retry queue and low-battery / power-loss alerts.
- **Button-Driven Telegram Remote & QR Remote Provisioning**: Switch profiles via interactive inline menus, start 5-minute temporary OTP sessions, send a QR code image or `LPA:1$...` string to remotely download and install new eSIMs, manage scheduled keep-alive rotation (`/keepalive`), and remotely control VoWiFi, proxy nodes, and mock location.
- **Dark Web Console & Desktop Hub**: When the local gateway is enabled, access the built-in dark Web dashboard (`http://<Device-LAN-IP>:****`) and Bearer Token REST API over LAN or virtual mesh networks (such as Tailscale); the repository also includes `tools/esim-hub`, a native Windows desktop control client.

---

## 3. Quick Start & Usage Guide

### 1. Basic Permissions & Background Setup
1. Insert a writable eUICC card (or connect a USB / Bluetooth reader), install and launch the app, and grant Phone, SMS, Notification, and Location permissions when prompted.
2. For persistent background SMS forwarding or always-on VoWiFi standby, set the app's battery usage policy to **"Unrestricted"** in Android system settings.
3. To use Shizuku features (system-level fused mock location / QRTR / SE HAL), authorize `eSIM-RoamPilot` inside the Shizuku app.

### 2. Wi-Fi Calling (VoWiFi) Setup
1. Navigate to **Wi-Fi Calling ➔ Configuration** from the bottom bar (settings are isolated and saved per active card `ICCID`):
   - For supported mainstream carriers, pick a built-in official template (uses proxy-free direct connection by default);
   - For carriers requiring home-country IP access, enter a local SOCKS5 proxy (`127.0.0.1:****`) or switch the card's bound UDP proxy node with one tap.
   - *Tip: On Android, enabling **Direct Wi-Fi VPN Bypass** in Configuration automatically binds IKEv2/ePDG traffic to the physical Wi-Fi interface even while a Fake-IP Global TUN VPN is active; for US carriers (such as T-Mobile / Ultra / Mint), run the built-in **TS.43 E911 Address Registration** if IMS returns `403` before first activation.*
2. Return to the Home inline card or the **Connection Logs** tab and toggle the switch on. Once the status reaches **Ready**, you can send/receive SMS in **Messages**, place plain-text calls, or run `*...#` USSD codes in **Keypad**.

### 3. Telegram Bot & Encrypted OTP Dashboard Setup
1. **Telegram Bot**: Create a bot via `@BotFather` to obtain a `Bot Token` (`****:****`) and send `/start` to your bot once; open the **SMS Relay** page in the app, enter the token, tap **"Find Private Chat"** (auto-discover chat ID), enable forwarding and remote control, and save.
2. **Common Telegram Commands Quick Reference**:

| Command | Description |
| :--- | :--- |
| `/menu` / `/status` / `/list` | Open interactive control panel / View dual-SIM signal, battery & free eUICC space / List all profiles |
| `/use <index>` / `/use_temp <index>` | Persistently switch to a card / Temp switch for OTP reception (auto-reverts to default primary card after 5 min) |
| `/default` / `/readers` | Set current active card as default primary / Switch SIM slot, reader, or `SE0 ⇄ SE1` dual chip |
| `/keepalive` / `/ledger` | Manage scheduled auto-rotation keep-alive jobs / View Keep-Alive Ledger expiry summary |
| `/vowifi` / `/vowifi_on` / `/vowifi_off` | Check VoWiFi status or remotely start/stop Wi-Fi Calling |
| `/vowifisms <number> <text>` | Remotely send an SMS over the active VoWiFi session |
| `/ussd <code>` | Run single-shot or multi-turn interactive USSD menus over active VoWiFi (auto-closes idle sessions after 60s) |
| `/proxy` / `/location` / `/guard` | Remotely inspect or toggle proxy nodes, mock location, and Roaming Data Guardian |
| *Send QR photo or `LPA:1$...`* | Remotely parse activation code and download/install a new eSIM profile |

3. **Self-Hosted Encrypted OTP Dashboard (Optional)**: Under **SMS Relay ➔ Delivery Destination**, select the Cloudflare encrypted tunnel, enter your Worker domain `https://****`, and generate a random channel ID plus local decryption key in one tap (the key lives exclusively in your browser URL `#key=****` fragment — zero plaintext ever touches the server).

### 4. FlClash / Mihomo Proxy Orchestration (Optional)
1. In FlClash **Settings ➔ External Controller**, enable the local control port (e.g., `127.0.0.1:****`) and secret;
2. Open the **Proxy** page in `eSIM-RoamPilot`, fill in the controller address, secret, and target policy group (e.g., `PROXY`), and tap **Test Connection**;
3. Bind a dedicated proxy node to an individual `ICCID` from the profile menu, or let the app automatically match nodes by the card's country.

---

## 4. Local Build & Development

### 1. Prerequisites
- **Flutter SDK**: Dart `^3.10.0`
- **JDK 17** + **Android SDK / NDK** (Platform 36 / Build-Tools `36.0.0` / NDK `28.x`)
- **Rust Toolchain**: With the `aarch64-linux-android` cross-compilation target installed
- **Go / gomobile (Optional)**: Only required when modifying `mobilecore/` telecom engine source code and rebuilding the `.aar`

### 2. Build & Verification Commands
```powershell
# 1. Flutter / Dart static analysis & full in-memory unit/widget test suite
flutter pub get
dart analyze
flutter test --concurrency=1

# 2. 10-locale L10n ARB parity & generated localizations check (app_en.arb source of truth)
python scripts/check_l10n.py
flutter gen-l10n

# 3. Android native Kotlin JUnit suite (OMAPI, ADB bootstrap, Telegram client & AppWidget)
cd android && .\gradlew.bat :app:testMReleaseUnitTest && cd ..

# 4. Go VoWiFi telecom core & Windows desktop esim-hub verification
cd mobilecore && go test ./... && cd ..
cd tools/esim-hub && go test ./... && cd ../..

# 5. Cloudflare dual-Worker syntax/E2EE/5-surface OTP parity & Python release/signing checks
node --check cloudflare-tunnel/worker.js && node --check cloudflare-edge/edge_cdn_worker.js
node --test test/scripts/*.test.mjs
python -m unittest discover -s test_release -v

# 6. Build a local 3-cert ARA-M signed Release APK (configure custom feeds/keys in local env)
powershell -ExecutionPolicy Bypass -File scripts\build_local_apk.ps1
```

---

## 5. Project Structure

```text
eSIM-RoamPilot/
├── lib/                        # Flutter core business logic & TITANIUM COCKPIT UI layer
│   ├── adapter/                # Multi-channel reader adapters (OMAPI / BLE / CCID / QRTR / SE HAL / RemoCard)
│   ├── logic/ & plugins/       # GSMA SGP.22 LPA state machine, ASN.1 codec, notification cleanup & carrier plugins
│   ├── vowifi/                 # VoWiFi service, logical channel bridge, per-ICCID isolated storage & 4-tab console
│   ├── services/               # Keep-Alive Ledger, LPA Vault, SIM probe/PIN, 3D linkage & 7-slice RemoteGatewayService
│   ├── pages/ & widgets/       # 5-slice ProfilesScreen matrix, inline VoWiFi card, toolkit & responsive cockpit widgets
│   └── data/ & l10n/           # Offline carrier/chip reference directory & 10-locale 100%-coverage localization bundle
├── mobilecore/                 # Go embedded VoWiFi telecom engine (IKEv2 / EAP-AKA / IPsec / IMS / SMS / USSD)
├── local_packages/             # Local plugin packages (proletarius_vowifi / ble / ccid)
├── rust/ & rust_builder/       # Native Rust layer (QRTR bus & SE HAL JNI bridge)
├── android/                    # Android host project (OMAPI, Keep-Alive widget, Keystore crypto, installer checks)
├── otbridge/                   # Standalone Android extended APDU bridge subproject
├── cloudflare-edge/            # Self-hosted edge static asset & update acceleration Worker template (configure https://****)
├── cloudflare-tunnel/          # Self-hosted E2EE real-time OTP dashboard Worker template (configure https://****)
├── tools/esim-hub/             # Windows desktop remote control & multi-Webhook relay client (Go)
├── scripts/ & test_release/    # Local build, L10n validation, 3-cert ARA-M signing & release verification scripts
├── docs/                       # Technical deep-dives & upstream trademark compliance guide
├── CONTEXT.md                  # Bounded contexts, deep-module architectural seams & canonical domain glossary
└── design.md                   # System architecture design & core module technical specifications
```

---

## 6. Related Documentation

- **Domain Context & Architectural Seams**: [`CONTEXT.md`](CONTEXT.md)
- **System Architecture & Technical Spec**: [`design.md`](design.md)
- **Release Changelog**: [`CHANGELOG.md`](CHANGELOG.md)
- **Technical Guides (`docs/`)**:
  - [`docs/UPSTREAM_BRANDING.md`](docs/UPSTREAM_BRANDING.md) — Upstream NekokoLPA trademark usage guidelines and reference notes
  - [`docs/omapi-recovery.md`](docs/omapi-recovery.md) — Android OMAPI channel lifecycle and fault-recovery mechanisms
  - [`docs/android-adb-bridge.txt`](docs/android-adb-bridge.txt) & [`docs/android-root.md`](docs/android-root.md) — ADB / Shizuku / extended reader bridging notes
  - [`docs/ios-vowifi.txt`](docs/ios-vowifi.txt) & [`docs/desktop-ims.md`](docs/desktop-ims.md) — iOS reader VoWiFi and experimental desktop IMS notes
