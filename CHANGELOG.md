# Changelog

All notable changes to **eSIM-RoamPilot** are documented in this file.

## [v1.0.0] - 2026-12-25

1. **全新独立基线与 V3 视觉体系**：启用独立包名与三证书联合签名支持同机共存，内置 4 套 V3 工业主题预设、5 级导航中枢、验证码键帽舱与桌面保号小组件。
2. **全通道 Android VoWiFi 通话与短信**：打通本机 OMAPI、USB CCID 与蓝牙读卡器拉起海外运营商 Wi-Fi 通话、收发短信与 USSD，鉴权即释放通道且按单卡 ICCID 独立隔离配置。
3. **卡片资产库与全通道 LPA 底座**：新增普通实体 SIM 探测、Keystore 硬件加密 PIN 静默解锁、未启用 LPA 囤卡保险箱、动态顺延保号账本与防误删绑定台账，加固 OMAPI 基带重置防抖恢复。
4. **Telegram V3 远控、后台保活与零配额接码**：升级 Telegram HTML 面板、一键复制与彩色按钮自动降级，补齐后台看门狗自愈与省电无限制授权引导；Cloudflare 边缘加速与加密接码看板支持双项目兼容及零 `kv.list` 配额轮询。
5. **发布流水线与 Android 16 真机验收**：打通自动构建签名、规范更新日志与独立更新源发布闭环；已在 Android 16 真机完成覆盖安装、读卡、VoWiFi、后台保活与 Telegram 远控验证。
