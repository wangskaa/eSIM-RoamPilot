import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../adapter/euicc_adapter.dart';
import '../../data/carrier_directory.dart';
import '../../models/euicc_profile.dart';
import '../../settings/app_settings.dart';
import '../../utils/mcc_mapper.dart';
import '../../vowifi/session_owner.dart';
import '../../vowifi/settings_store.dart';
import '../../vowifi/vowifi_service.dart';

/// SIMHub-style inline Wi-Fi Calling control & status card embedded directly
/// at the top of the Home (`管理`) profile list when the active reader supports
/// VoWiFi (e.g. Android OMAPI slot, USB CCID, or BLE SIM reader).
class HomeVoWifiCard extends StatefulWidget {
  const HomeVoWifiCard({
    super.key,
    required this.adapter,
    required this.reader,
    required this.profiles,
    required this.isSwitchingProfile,
    required this.onOpenConsole,
  });

  final Adapter adapter;
  final Reader reader;
  final List<EuiccProfile> profiles;
  final bool isSwitchingProfile;
  final void Function({int initialTab, String? overrideIccid}) onOpenConsole;

  @override
  State<HomeVoWifiCard> createState() => _HomeVoWifiCardState();
}

class _HomeVoWifiCardState extends State<HomeVoWifiCard> {
  final VoWifiSettingsStore _settingsStore = VoWifiSettingsStore();
  Timer? _durationTicker;
  bool _toggling = false;
  String? _localError;

  @override
  void initState() {
    super.initState();
    VoWifiSessionOwner.instance.addListener(_onOwnerChanged);
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant HomeVoWifiCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncTicker();
  }

  @override
  void dispose() {
    _durationTicker?.cancel();
    VoWifiSessionOwner.instance.removeListener(_onOwnerChanged);
    super.dispose();
  }

  void _onOwnerChanged() {
    if (!mounted) return;
    _syncTicker();
    setState(() {});
  }

  VoWifiService? get _serviceForThisReader {
    final svc = VoWifiSessionOwner.instance.service;
    if (svc == null) return null;
    if (svc.reader.id != widget.reader.id) return null;
    return svc;
  }

  VoWifiService? get _activeServiceForThisReader {
    final svc = VoWifiSessionOwner.instance.activeService;
    if (svc == null) return null;
    if (svc.reader.id != widget.reader.id) return null;
    return svc;
  }

  void _syncTicker() {
    final shouldTick = _activeServiceForThisReader?.registered == true;
    if (shouldTick && _durationTicker == null) {
      _durationTicker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else if (!shouldTick && _durationTicker != null) {
      _durationTicker?.cancel();
      _durationTicker = null;
    }
  }

  EuiccProfile? get _resolvedProfile {
    final activeSvc = _activeServiceForThisReader;
    if (activeSvc != null &&
        VoWifiSessionOwner.isLikelyIccid(activeSvc.lineKey)) {
      final target = VoWifiSessionOwner.canonicalIccid(activeSvc.lineKey);
      for (final p in widget.profiles) {
        if (VoWifiSessionOwner.canonicalIccid(p.iccid) == target) {
          return p;
        }
      }
    }
    for (final p in widget.profiles) {
      if (p.enabled) return p;
    }
    return null;
  }

  Future<void> _handleToggle(bool turnOn) async {
    if (_toggling || widget.isSwitchingProfile) return;
    final currentActive = VoWifiSessionOwner.instance.activeService;
    if (turnOn &&
        currentActive != null &&
        currentActive.reader.id != widget.reader.id) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '另一读卡器 (${currentActive.reader.name}) 正在运行 Wi-Fi 通话，请先断开后再开启。',
          ),
        ),
      );
      return;
    }

    setState(() {
      _toggling = true;
      _localError = null;
    });
    try {
      if (!turnOn) {
        final svc = _activeServiceForThisReader ?? _serviceForThisReader;
        if (svc != null) {
          await svc.stop();
        }
        return;
      }

      final profile = _resolvedProfile;
      final Map<String, dynamic> startConfig;
      if (profile != null && profile.iccid.trim().isNotEmpty) {
        final saved = await _settingsStore.load(profile.iccid.trim());
        startConfig = {
          'epdg': (saved['epdg'] ?? '').trim(),
          if ((saved['epdg_port'] ?? '').trim().isNotEmpty)
            'epdg_port': saved['epdg_port']!.trim(),
          'proxy': (saved['proxy'] ?? '').trim(),
          if ((saved['imei'] ?? '').trim().isNotEmpty)
            'imei': saved['imei']!.trim(),
          'smsc': (saved['smsc'] ?? '').trim(),
          if ((saved['carrier_overrides_yaml'] ?? '').trim().isNotEmpty)
            'carrier_overrides_yaml': saved['carrier_overrides_yaml']!
                .trimRight(),
        };
      } else {
        // Plain non-eUICC physical SIM: let VoWifiService load the card's own
        // per-ICCID settings once readCard discovers its ICCID.
        startConfig = const <String, dynamic>{};
      }
      if (widget.adapter.connectedReader?.id != widget.reader.id) {
        await widget.adapter.connect(widget.reader);
      }
      if (!mounted) return;
      final service = VoWifiSessionOwner.instance.obtain(
        widget.adapter,
        widget.reader,
        profile?.iccid,
      );
      unawaited(service.requestSmsNotifications());
      await service.start(startConfig);
    } catch (e) {
      if (mounted) {
        final msg = VoWifiService.describeError(e);
        setState(() => _localError = msg);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('拉起 Wi-Fi 通话失败：$msg')));
      }
    } finally {
      if (mounted) setState(() => _toggling = false);
    }
  }

  /// Maps `VoWifiService` runtime state onto the 6 SIMHub milestones:
  /// 1. 解析 -> 2. IKE -> 3. 认证 -> 4. 隧道 -> 5. IMS -> 6. 就绪
  /// Returns `(completedCount, activeIndex)` where `completedCount` is 0..6.
  (int, int) _computeSixStages(VoWifiService? svc) {
    if (svc == null || (!svc.active && !svc.busy)) return (0, -1);
    if (svc.registered && (svc.messagingReady || svc.callReady)) {
      return (6, 6);
    }
    if (svc.registered) {
      return (5, 5);
    }
    final phase = svc.phase;
    final ikeStage = (svc.status['ike_stage']?.toString() ?? '').toLowerCase();
    if (phase == 'ims') {
      return (4, 4);
    }
    if (phase == 'ike') {
      if (ikeStage.contains('ipsec') || ikeStage.contains('tunnel')) {
        return (4, 4);
      }
      if (ikeStage.contains('auth') || ikeStage.contains('eap')) {
        return (2, 2);
      }
      if (ikeStage.isNotEmpty) {
        return (1, 1);
      }
      return (1, 1);
    }
    if (svc.simReady) {
      return (1, 1);
    }
    return (0, 0);
  }

  String _formatElapsed(DateTime? since) {
    if (since == null) return '00:00';
    final diff = DateTime.now().difference(since);
    final totalSec = diff.inSeconds < 0 ? 0 : diff.inSeconds;
    final hours = totalSec ~/ 3600;
    final mins = (totalSec % 3600) ~/ 60;
    final secs = totalSec % 60;
    final mm = mins.toString().padLeft(2, '0');
    final ss = secs.toString().padLeft(2, '0');
    if (hours > 0) {
      return '${hours.toString().padLeft(2, '0')}:$mm:$ss';
    }
    return '$mm:$ss';
  }

  @override
  Widget build(BuildContext context) {
    if (!VoWifiService.supports(widget.reader)) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final activeSvc = _activeServiceForThisReader;
    final lastSvc = _serviceForThisReader;
    final isOn = activeSvc != null || _toggling;
    final profile = _resolvedProfile;

    final svcMcc = (activeSvc?.status['mcc']?.toString() ?? '').trim();
    final svcMnc = (activeSvc?.status['mnc']?.toString() ?? '').trim();
    final mcc = svcMcc.isNotEmpty ? svcMcc : (profile?.mcc ?? '').trim();
    final mnc = svcMnc.isNotEmpty ? svcMnc : (profile?.mnc ?? '').trim();
    final plmn = (mcc.isNotEmpty && mnc.isNotEmpty) ? '$mcc$mnc' : '';
    final carrierEntry = plmn.isNotEmpty
        ? CarrierDirectory.entries.where((e) => e.plmn == plmn).firstOrNull
        : null;

    final carrierLabel =
        carrierEntry?.carrierName ??
        ((profile?.serviceProviderName?.trim().isNotEmpty ?? false)
            ? profile!.serviceProviderName!.trim()
            : ((profile?.name?.trim().isNotEmpty ?? false)
                  ? profile!.name!.trim()
                  : '自动识别运营商'));
    final subtitleParts = <String>[
      carrierLabel,
      if (plmn.isNotEmpty) 'PLMN $plmn',
    ];
    final flagEmoji = MccMapper.getFlagEmoji(
      mcc.isEmpty ? null : mcc,
      mnc: mnc.isEmpty ? null : mnc,
      iccid: activeSvc?.lineKey ?? profile?.iccid,
    );
    final cardAlias = profile?.displayName.trim() ??
        VoWifiSessionOwner.instance.aliasForIccid(activeSvc?.lineKey) ??
        '';

    final errorText = _localError ?? activeSvc?.error ?? lastSvc?.error;
    final registered = activeSvc?.registered == true;
    final (completedStages, activeStageIdx) = _computeSixStages(activeSvc);

    String? statusPillText;
    Color statusPillBg = const Color(0xFF34C759).withValues(alpha: 0.14);
    Color statusPillFg = isDark
        ? const Color(0xFF4ADE80)
        : const Color(0xFF1E7E3E);

    if (registered) {
      statusPillText = (activeSvc?.callReady == true)
          ? '已注册，可以收发短信与语音'
          : '已注册，可以收发短信';
    } else if (isOn) {
      statusPillBg = theme.colorScheme.primary.withValues(alpha: 0.12);
      statusPillFg = theme.colorScheme.primary;
      statusPillText = switch (activeStageIdx) {
        0 => '正在读取 SIM 卡与解析 ePDG…',
        1 => '正在建立 IKEv2 安全关联…',
        2 => '正在执行 USIM EAP-AKA 鉴权…',
        3 || 4 => '隧道已建立，正在注册 IMS…',
        _ => '正在拉起 Wi-Fi 通话…',
      };
    } else if (errorText != null && errorText.isNotEmpty) {
      statusPillBg = theme.colorScheme.error.withValues(alpha: 0.12);
      statusPillFg = theme.colorScheme.error;
      statusPillText = errorText;
    }

    final rawPhone =
        activeSvc?.ownNumberDisplay ?? activeSvc?.ownPhoneNumber;
    final hidePhone =
        AppSettings().nicknameRedactionMode ==
        NicknameRedactionMode.redactPhoneNumbers;
    final displayPhone = (rawPhone == null || rawPhone.isEmpty)
        ? null
        : (hidePhone ? rawPhone.replaceAll(RegExp(r'\d'), '•') : rawPhone);

    const stageLabels = ['解析', 'IKE', '认证', '隧道', 'IMS', '就绪'];
    const greenActive = Color(0xFF2E9B4F);

    return Container(
      key: const ValueKey('home-inline-vowifi-card'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(14, 13, 12, 13),
      decoration: BoxDecoration(
        color: isDark
            ? theme.colorScheme.surfaceContainerHigh
            : theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: registered
              ? greenActive.withValues(alpha: 0.45)
              : theme.dividerColor.withValues(alpha: 0.14),
          width: registered ? 1.5 : 1.0,
        ),
        boxShadow: [
          if (!isDark)
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.03),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: theme.colorScheme.surfaceContainerHighest.withValues(
                    alpha: 0.65,
                  ),
                ),
                child: Text(
                  flagEmoji,
                  style: const TextStyle(fontSize: 22, height: 1.0),
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => widget.onOpenConsole(
                    initialTab: 0,
                    overrideIccid: profile?.iccid,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              'Wi-Fi 通话',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: theme.colorScheme.onSurface,
                              ),
                            ),
                          ),
                          if (cardAlias.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            Flexible(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: theme.colorScheme.primary.withValues(
                                    alpha: 0.10,
                                  ),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  cardAlias,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: theme.colorScheme.primary,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitleParts.join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: theme.colorScheme.onSurface.withValues(
                            alpha: 0.62,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              PopupMenuButton<int>(
                tooltip: 'Wi-Fi 通话菜单',
                icon: Icon(
                  Icons.more_horiz_rounded,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                onSelected: (tab) => widget.onOpenConsole(
                  initialTab: tab,
                  overrideIccid: profile?.iccid,
                ),
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 0,
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.terminal_rounded, size: 20),
                      title: Text('连接日志与详情'),
                    ),
                  ),
                  PopupMenuItem(
                    value: 1,
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.sms_outlined, size: 20),
                      title: Text('信息（收发短信）'),
                    ),
                  ),
                  PopupMenuItem(
                    value: 2,
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.dialpad_rounded, size: 20),
                      title: Text('拨号键盘 / USSD'),
                    ),
                  ),
                  PopupMenuItem(
                    value: 3,
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.tune_rounded, size: 20),
                      title: Text('查看 / 修改配置'),
                    ),
                  ),
                ],
              ),
              Transform.scale(
                scale: 0.92,
                child: CupertinoSwitch(
                  value: isOn,
                  activeTrackColor: const Color(0xFF34C759),
                  onChanged: (_toggling || widget.isSwitchingProfile)
                      ? null
                      : _handleToggle,
                ),
              ),
            ],
          ),
          if (statusPillText != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: statusPillBg,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                statusPillText,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: statusPillFg,
                ),
              ),
            ),
          ],
          if (isOn || registered) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                for (var i = 0; i < stageLabels.length; i++) ...[
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 22,
                        height: 22,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: i < completedStages
                              ? greenActive
                              : (i == activeStageIdx
                                    ? theme.colorScheme.primary
                                    : theme
                                          .colorScheme
                                          .surfaceContainerHighest),
                        ),
                        child: i < completedStages
                            ? const Icon(
                                Icons.check_rounded,
                                size: 14,
                                color: Colors.white,
                              )
                            : (i == activeStageIdx
                                  ? const SizedBox(
                                      width: 10,
                                      height: 10,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 1.8,
                                        color: Colors.white,
                                      ),
                                    )
                                  : CircleAvatar(
                                      radius: 3,
                                      backgroundColor: theme
                                          .colorScheme
                                          .onSurfaceVariant
                                          .withValues(alpha: 0.4),
                                    )),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        stageLabels[i],
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: i < completedStages
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: i < completedStages
                              ? greenActive
                              : theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  if (i < stageLabels.length - 1)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: Container(
                          height: 2,
                          color: (i + 1) < completedStages ||
                                  (completedStages == stageLabels.length)
                              ? greenActive
                              : theme.colorScheme.surfaceContainerHighest,
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ],
          if (registered) ...[
            const SizedBox(height: 10),
            Divider(
              height: 1,
              color: theme.dividerColor.withValues(alpha: 0.16),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                const Icon(
                  Icons.call_rounded,
                  size: 16,
                  color: greenActive,
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: GestureDetector(
                    onTap: rawPhone == null || rawPhone.isEmpty
                        ? null
                        : () {
                            Clipboard.setData(ClipboardData(text: rawPhone));
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('已复制本机号码')),
                            );
                          },
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            displayPhone ?? 'IMS 已就绪',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: theme.colorScheme.onSurface,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Icon(
                          Icons.access_time_rounded,
                          size: 15,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 3),
                        Text(
                          _formatElapsed(activeSvc?.registeredSince),
                          style: TextStyle(
                            fontSize: 13,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: theme.colorScheme.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => widget.onOpenConsole(
                    initialTab: 1,
                    overrideIccid: profile?.iccid,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    child: Icon(
                      Icons.sms_outlined,
                      size: 19,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                ),
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => widget.onOpenConsole(
                    initialTab: 2,
                    overrideIccid: profile?.iccid,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    child: Icon(
                      Icons.dialpad_rounded,
                      size: 19,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
