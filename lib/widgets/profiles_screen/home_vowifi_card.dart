import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../adapter/euicc_adapter.dart';
import '../../data/carrier_directory.dart';
import '../../models/euicc_profile.dart';
import '../../settings/app_settings.dart';
import '../../theme/pilot_theme_tokens.dart';
import '../../vowifi/session_owner.dart';
import '../../vowifi/settings_store.dart';
import '../../vowifi/vowifi_service.dart';
import '../common/pilot_visuals.dart';

/// Inline Wi-Fi Calling control & IMS telemetry bay.
///
/// Supports two presentation modes in the `TITANIUM COCKPIT` architecture:
/// 1. `embeddedInHeroCard == true`: Docked seamlessly into the lower bay of
///    the active Hero SIM Card (`tokens.heroBaySurface`), collapsing to a crisp
///    `42dp` single-row standby bar when OFF and expanding smoothly when ON.
/// 2. `embeddedInHeroCard == false`: Standalone Titanium card (used when no
///    eSIM profile is enabled or when Compact Card mode is active).
class HomeVoWifiCard extends StatefulWidget {
  const HomeVoWifiCard({
    super.key,
    required this.adapter,
    required this.reader,
    required this.profiles,
    required this.isSwitchingProfile,
    required this.onOpenConsole,
    this.embeddedInHeroCard = false,
    this.hideDuplicatePhone = false,
  });

  final Adapter adapter;
  final Reader reader;
  final List<EuiccProfile> profiles;
  final bool isSwitchingProfile;
  final void Function({int initialTab, String? overrideIccid}) onOpenConsole;
  final bool embeddedInHeroCard;
  final bool hideDuplicatePhone;

  @override
  State<HomeVoWifiCard> createState() => _HomeVoWifiCardState();
}

class _HomeVoWifiCardState extends State<HomeVoWifiCard> {
  static final RegExp _leadingNonPhonePattern = RegExp(r'^[^\d+]+\s*');
  static final RegExp _digitPattern = RegExp(r'\d');

  final VoWifiSettingsStore _settingsStore = VoWifiSettingsStore();
  bool _toggling = false;
  String? _localError;

  @override
  void initState() {
    super.initState();
    VoWifiSessionOwner.instance.addListener(_onOwnerChanged);
  }

  @override
  void dispose() {
    VoWifiSessionOwner.instance.removeListener(_onOwnerChanged);
    super.dispose();
  }

  void _onOwnerChanged() {
    if (!mounted) return;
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
      if (widget.profiles.isNotEmpty && profile == null) {
        const noEnabledMsg = '当前读卡器暂无已启用卡片，请先启用一张卡片后再开启 Wi-Fi 通话。';
        setState(() => _localError = noEnabledMsg);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text(noEnabledMsg)));
        return;
      }
      final Map<String, dynamic> startConfig;
      if (profile != null && profile.iccid.trim().isNotEmpty) {
        final rawIccid = profile.iccid.trim();
        var saved = await _settingsStore.load(rawIccid);
        final canonical = VoWifiSessionOwner.canonicalIccid(rawIccid);
        if (saved.isEmpty && canonical != rawIccid) {
          saved = await _settingsStore.load(canonical);
        }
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

  Widget _buildOverflowMenu(PilotThemeTokens tokens, EuiccProfile? profile) {
    return PopupMenuButton<int>(
      tooltip: 'Wi-Fi 通话菜单',
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
      icon: Icon(
        Icons.more_horiz_rounded,
        size: 19,
        color: tokens.textSecondary,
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
    );
  }

  Widget _buildSixStageStepper({
    required PilotThemeTokens tokens,
    required Color activeGreen,
    required int completedStages,
    required int activeStageIdx,
    required bool dense,
  }) {
    const stageLabels = ['解析', 'IKE', '认证', '隧道', 'IMS', '就绪'];
    final dotSize = dense ? 19.0 : 21.0;

    return Row(
      children: [
        for (var i = 0; i < stageLabels.length; i++) ...[
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: dotSize,
                height: dotSize,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: i < completedStages
                      ? tokens.successSolid
                      : (i == activeStageIdx
                            ? tokens.primarySolid
                            : tokens.surfaceElevated),
                  border: Border.all(
                    color: i < completedStages
                        ? activeGreen
                        : (i == activeStageIdx
                              ? tokens.primary
                              : tokens.border),
                    width: 1,
                  ),
                ),
                child: i < completedStages
                    ? Icon(
                        Icons.check_rounded,
                        size: 12.5,
                        color: tokens.onPrimary,
                      )
                    : (i == activeStageIdx
                          ? SizedBox(
                              width: 9.5,
                              height: 9.5,
                              child: CircularProgressIndicator(
                                strokeWidth: 1.7,
                                color: tokens.onPrimary,
                              ),
                            )
                          : Container(
                              width: 4.5,
                              height: 4.5,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: tokens.textTertiary.withValues(
                                  alpha: 0.5,
                                ),
                              ),
                            )),
              ),
              const SizedBox(height: 3.5),
              Text(
                stageLabels[i],
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: i < completedStages
                      ? FontWeight.w700
                      : FontWeight.w500,
                  color: i < completedStages
                      ? activeGreen
                      : tokens.textSecondary,
                ),
              ),
            ],
          ),
          if (i < stageLabels.length - 1)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Container(
                  height: 1.8,
                  color: (i + 1) < completedStages ||
                          (completedStages == stageLabels.length)
                      ? activeGreen
                      : tokens.border,
                ),
              ),
            ),
        ],
      ],
    );
  }

  Widget _buildQuickActionCapsule({
    required PilotThemeTokens tokens,
    required IconData icon,
    required String label,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: tokens.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: tokens.border),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 32, minWidth: 44),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8.5, vertical: 5),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 14.5, color: tokens.primary),
                  const SizedBox(width: 4),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: tokens.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!VoWifiService.supports(widget.reader)) {
      return const SizedBox.shrink();
    }
    final tokens = PilotThemeTokens.of(context);
    final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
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
    final cardAlias = profile?.displayName.trim() ??
        VoWifiSessionOwner.instance.aliasForIccid(activeSvc?.lineKey) ??
        '';

    final errorText = _localError ?? activeSvc?.error ?? lastSvc?.error;
    final hasError = errorText != null && errorText.isNotEmpty;
    final registered = activeSvc?.registered == true;
    final (completedStages, activeStageIdx) = _computeSixStages(activeSvc);
    final activeGreen = tokens.success;

    String? statusPillText;
    Color statusPillTone = activeGreen;

    if (registered) {
      statusPillText = (activeSvc?.callReady == true)
          ? '已注册 · 可收发短信与语音'
          : '已注册 · 可收发短信';
      statusPillTone = activeGreen;
    } else if (isOn) {
      statusPillTone = tokens.primary;
      statusPillText = switch (activeStageIdx) {
        0 => '正在读取 SIM 卡与解析 ePDG…',
        1 => '正在建立 IKEv2 安全关联…',
        2 => '正在执行 USIM EAP-AKA 鉴权…',
        3 || 4 => '隧道已建立，正在注册 IMS…',
        _ => '正在拉起 Wi-Fi 通话…',
      };
    } else if (hasError) {
      statusPillTone = tokens.danger;
      statusPillText = errorText;
    }

    final rawPhoneCandidate =
        activeSvc?.ownPhoneNumber ?? activeSvc?.ownNumberDisplay;
    final rawPhone = rawPhoneCandidate
        ?.replaceFirst(_leadingNonPhonePattern, '')
        .trim();
    final hidePhone =
        AppSettings().nicknameRedactionMode ==
        NicknameRedactionMode.redactPhoneNumbers;
    final displayPhone = (rawPhone == null || rawPhone.isEmpty)
        ? null
        : (hidePhone ? rawPhone.replaceAll(_digitPattern, '•') : rawPhone);

    final toggleSwitch = PilotSwitch(
      value: isOn,
      activeColor: tokens.successSolid,
      isLoading: _toggling,
      isLocked: widget.isSwitchingProfile,
      semanticLabel: 'Wi-Fi 通话开关',
      onChanged: (_toggling || widget.isSwitchingProfile) ? null : _handleToggle,
    );

    if (widget.embeddedInHeroCard) {
      return _buildEmbeddedHeroBay(
        context,
        tokens: tokens,
        reduceMotion: reduceMotion,
        profile: profile,
        isOn: isOn,
        registered: registered,
        hasError: hasError,
        activeGreen: activeGreen,
        completedStages: completedStages,
        activeStageIdx: activeStageIdx,
        statusPillText: statusPillText,
        statusPillTone: statusPillTone,
        rawPhone: rawPhone,
        displayPhone: displayPhone,
        activeSvc: activeSvc,
        toggleSwitch: toggleSwitch,
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AnimatedSize(
        duration: Duration(milliseconds: reduceMotion ? 0 : 200),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: Container(
          key: const ValueKey('home-inline-vowifi-card'),
          padding: EdgeInsets.fromLTRB(
            14,
            (!isOn && !hasError) ? 8 : 12,
            10,
            (!isOn && !hasError) ? 8 : 12,
          ),
          decoration: BoxDecoration(
            color: registered ? tokens.surfaceActive : tokens.surface,
            borderRadius: BorderRadius.circular(tokens.cardRadius),
            border: Border.all(
              color: registered ? activeGreen : tokens.border,
              width: registered ? 1.5 : 1.0,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  EuiccGoldChipIcon(size: 26, active: isOn),
                  const SizedBox(width: 8),
                  IsoCountryBadge(
                    mcc: mcc.isEmpty ? null : mcc,
                    mnc: mnc.isEmpty ? null : mnc,
                    iccid: activeSvc?.lineKey ?? profile?.iccid,
                    carrierHint: carrierLabel,
                    compact: true,
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => widget.onOpenConsole(
                        initialTab: 0,
                        overrideIccid: profile?.iccid,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    (!isOn && !hasError)
                                        ? 'Wi-Fi 通话 · 待机'
                                        : 'Wi-Fi 通话',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w700,
                                      color: tokens.textPrimary,
                                    ),
                                  ),
                                ),
                                if (cardAlias.isNotEmpty) ...[
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 1.5,
                                      ),
                                      decoration: tokens.neutralPillDecoration(),
                                      child: Text(
                                        cardAlias,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: tokens.textSecondary,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 1.5),
                            Text(
                              subtitleParts.join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: tokens.tabularStyle(
                                fontSize: 11,
                                color: tokens.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  _buildOverflowMenu(tokens, profile),
                  Container(width: 1, height: 24, color: tokens.border),
                  const SizedBox(width: 6),
                  toggleSwitch,
                ],
              ),
              if (statusPillText != null) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: tokens.semanticPillDecoration(
                    statusPillTone,
                    radius: 999,
                  ),
                  child: Text(
                    statusPillText,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: statusPillTone,
                    ),
                  ),
                ),
              ],
              if (isOn || registered) ...[
                const SizedBox(height: 10),
                _buildSixStageStepper(
                  tokens: tokens,
                  activeGreen: activeGreen,
                  completedStages: completedStages,
                  activeStageIdx: activeStageIdx,
                  dense: false,
                ),
              ],
              if (registered) ...[
                const SizedBox(height: 10),
                Divider(height: 1, color: tokens.border),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Icon(Icons.call_rounded, size: 15, color: activeGreen),
                    const SizedBox(width: 6),
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: rawPhone == null || rawPhone.isEmpty
                            ? null
                            : () {
                                Clipboard.setData(
                                  ClipboardData(text: rawPhone),
                                );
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
                                style: tokens.tabularStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: tokens.textPrimary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Icon(
                              Icons.access_time_rounded,
                              size: 13.5,
                              color: tokens.textSecondary,
                            ),
                            const SizedBox(width: 3),
                            RepaintBoundary(
                              child: _VoWifiElapsedText(
                                since: activeSvc?.registeredSince,
                                style: tokens.tabularStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: tokens.textSecondary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    _buildQuickActionCapsule(
                      tokens: tokens,
                      icon: Icons.sms_outlined,
                      label: '短信',
                      tooltip: '打开 VoWiFi 短信',
                      onTap: () => widget.onOpenConsole(
                        initialTab: 1,
                        overrideIccid: profile?.iccid,
                      ),
                    ),
                    const SizedBox(width: 6),
                    _buildQuickActionCapsule(
                      tokens: tokens,
                      icon: Icons.dialpad_rounded,
                      label: '拨号',
                      tooltip: '打开拨号键盘与 USSD',
                      onTap: () => widget.onOpenConsole(
                        initialTab: 2,
                        overrideIccid: profile?.iccid,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmbeddedHeroBay(
    BuildContext context, {
    required PilotThemeTokens tokens,
    required bool reduceMotion,
    required EuiccProfile? profile,
    required bool isOn,
    required bool registered,
    required bool hasError,
    required Color activeGreen,
    required int completedStages,
    required int activeStageIdx,
    required String? statusPillText,
    required Color statusPillTone,
    required String? rawPhone,
    required String? displayPhone,
    required VoWifiService? activeSvc,
    required Widget toggleSwitch,
  }) {
    final dotColor = registered
        ? activeGreen
        : (isOn
              ? tokens.primary
              : (hasError ? tokens.danger : tokens.textTertiary));

    return AnimatedSize(
      duration: Duration(milliseconds: reduceMotion ? 0 : 200),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: Container(
        key: const ValueKey('home-inline-vowifi-card'),
        padding: EdgeInsets.fromLTRB(
          14,
          (isOn || hasError) ? 8 : 4,
          10,
          (isOn || hasError) ? 10 : 4,
        ),
        decoration: BoxDecoration(
          color: tokens.heroBaySurface,
          border: Border(top: BorderSide(color: tokens.border, width: 1)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => widget.onOpenConsole(
                      initialTab: 0,
                      overrideIccid: profile?.iccid,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: dotColor,
                              boxShadow: registered
                                  ? [
                                      BoxShadow(
                                        color: activeGreen.withValues(
                                          alpha: 0.45,
                                        ),
                                        blurRadius: 6,
                                      ),
                                    ]
                                  : null,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              registered
                                  ? 'Wi-Fi 通话 · IMS 就绪'
                                  : (isOn
                                        ? 'Wi-Fi 通话 · 握手中'
                                        : 'Wi-Fi 通话 · 待机 (0 通道占用)'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: registered
                                    ? activeGreen
                                    : tokens.textPrimary,
                              ),
                            ),
                          ),
                          if (registered) ...[
                            const SizedBox(width: 6),
                            RepaintBoundary(
                              child: _VoWifiElapsedText(
                                since: activeSvc?.registeredSince,
                                style: tokens.tabularStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: tokens.textSecondary,
                                ),
                              ),
                            ),
                          ],
                          if (registered &&
                              !widget.hideDuplicatePhone &&
                              displayPhone != null) ...[
                            const SizedBox(width: 6),
                            Flexible(
                              child: GestureDetector(
                                onTap: rawPhone == null || rawPhone.isEmpty
                                    ? null
                                    : () {
                                        Clipboard.setData(
                                          ClipboardData(text: rawPhone),
                                        );
                                        ScaffoldMessenger.of(
                                          context,
                                        ).showSnackBar(
                                          const SnackBar(
                                            content: Text('已复制本机号码'),
                                          ),
                                        );
                                      },
                                child: Text(
                                  '· $displayPhone',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: tokens.tabularStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: tokens.textSecondary,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                if (registered) ...[
                  _buildQuickActionCapsule(
                    tokens: tokens,
                    icon: Icons.sms_outlined,
                    label: '短信',
                    tooltip: '打开 VoWiFi 短信',
                    onTap: () => widget.onOpenConsole(
                      initialTab: 1,
                      overrideIccid: profile?.iccid,
                    ),
                  ),
                  const SizedBox(width: 5),
                  _buildQuickActionCapsule(
                    tokens: tokens,
                    icon: Icons.dialpad_rounded,
                    label: '拨号',
                    tooltip: '打开拨号键盘与 USSD',
                    onTap: () => widget.onOpenConsole(
                      initialTab: 2,
                      overrideIccid: profile?.iccid,
                    ),
                  ),
                ],
                _buildOverflowMenu(tokens, profile),
                Container(width: 1, height: 22, color: tokens.border),
                const SizedBox(width: 6),
                toggleSwitch,
              ],
            ),
            if (!registered && statusPillText != null) ...[
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: tokens.semanticPillDecoration(
                  statusPillTone,
                  radius: 999,
                ),
                child: Text(
                  statusPillText,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: statusPillTone,
                  ),
                ),
              ),
            ],
            if (isOn || registered) ...[
              const SizedBox(height: 8),
              _buildSixStageStepper(
                tokens: tokens,
                activeGreen: activeGreen,
                completedStages: completedStages,
                activeStageIdx: activeStageIdx,
                dense: true,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _VoWifiElapsedText extends StatefulWidget {
  const _VoWifiElapsedText({required this.since, required this.style});

  final DateTime? since;
  final TextStyle style;

  @override
  State<_VoWifiElapsedText> createState() => _VoWifiElapsedTextState();
}

class _VoWifiElapsedTextState extends State<_VoWifiElapsedText>
    with WidgetsBindingObserver {
  Timer? _ticker;
  bool _tabActive = true;
  bool _isForeground = _isLifecycleForeground(
    WidgetsBinding.instance.lifecycleState,
  );

  static bool _isLifecycleForeground(AppLifecycleState? state) =>
      state == null ||
      state == AppLifecycleState.resumed ||
      state == AppLifecycleState.inactive;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _syncTicker();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextTabActive = TickerMode.valuesOf(context).enabled;
    if (_tabActive == nextTabActive) return;
    _tabActive = nextTabActive;
    _syncTicker();
    if (_tabActive && _isForeground && widget.since != null) {
      setState(() {});
    }
  }

  @override
  void didUpdateWidget(covariant _VoWifiElapsedText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.since != widget.since) {
      _syncTicker();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final nextForeground = _isLifecycleForeground(state);
    if (_isForeground == nextForeground) return;
    _isForeground = nextForeground;
    _syncTicker();
    if (_isForeground && _tabActive && mounted && widget.since != null) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _syncTicker() {
    final shouldTick = _isForeground && _tabActive && widget.since != null;
    if (shouldTick && _ticker == null) {
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else if (!shouldTick && _ticker != null) {
      _ticker?.cancel();
      _ticker = null;
    }
  }

  static String _format(DateTime? since) {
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
    return Text(_format(widget.since), style: widget.style);
  }
}
