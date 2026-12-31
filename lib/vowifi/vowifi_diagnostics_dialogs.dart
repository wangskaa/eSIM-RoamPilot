import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../adapter/euicc_adapter.dart';
import '../theme/pilot_theme_tokens.dart';
import '../ts43/types.dart';
import '../ts43/websheet.dart';
import '../utils/swallowed_error.dart';
import '../widgets/common/loading_spinner.dart';
import '../widgets/common/pilot_visuals.dart';
import '../widgets/common/simple_dialog_container.dart';
import '../widgets/styled_header_scaffold.dart';
import 'vowifi_log_store.dart';
import 'vowifi_preflight_service.dart';
import 'vowifi_service.dart';
import 'vowifi_ts43_e911_service.dart';

final Logger _log = Logger('VoWifiDiagnosticsDialogs');

/// TITANIUM COCKPIT switch row for per-card `bypass_vpn` (`NET_CAPABILITY_NOT_VPN`).
class VoWifiBypassVpnTile extends StatelessWidget {
  const VoWifiBypassVpnTile({
    super.key,
    required this.value,
    required this.hasExplicitProxy,
    required this.enabled,
    required this.onChanged,
  });

  final bool value;
  final bool hasExplicitProxy;
  final bool enabled;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final effectiveOn = value && !hasExplicitProxy;
    final canToggle = enabled && !hasExplicitProxy;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: effectiveOn ? tokens.surfaceActive : tokens.cockpitSurface,
        borderRadius: BorderRadius.circular(tokens.mediumRadius),
        border: Border.all(
          color: effectiveOn ? tokens.borderActive : tokens.border,
          width: effectiveOn ? 1.4 : 1.0,
        ),
      ),
      child: Row(
        children: [
          PilotIconBox(
            icon: Icons.shield_outlined,
            tone: effectiveOn ? tokens.primary : tokens.cyan,
            size: 36,
            iconSize: 18,
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '绕过本机 VPN 直连物理网络',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: tokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  hasExplicitProxy
                      ? '当前已填写 SOCKS5 代理，将以指定代理路由为准；清空代理后可开启直连绕过。'
                      : '适合 VOXI / giffgaff / Three UK / 3HK 等不锁 IP 卡：手机挂着梯子时仍直接走底层 Wi-Fi/5G 秒连 ePDG。',
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.38,
                    color: tokens.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          PilotSwitch(
            key: const ValueKey('vowifi-bypass-vpn-switch'),
            value: effectiveOn,
            onChanged: canToggle
                ? (next) {
                    unawaited(HapticFeedback.lightImpact());
                    onChanged(next);
                  }
                : null,
          ),
        ],
      ),
    );
  }
}

class VoWifiDiagnosticsDialogs {
  const VoWifiDiagnosticsDialogs._();

  static Future<void> showPreflightDialog(
    BuildContext context, {
    required Adapter adapter,
    required Reader? reader,
    required bool sessionActive,
    String customEpdg = '',
    String proxy = '',
    bool bypassVpn = false,
    String? fallbackIccid,
    VoWifiLogStore? logStore,
  }) async {
    VoWifiPreflightReport? report;
    String? fatalError;
    var running = true;
    var started = false;

    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '关闭',
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: PilotThemeTokens.motionDuration(context),
      pageBuilder: (ctx, anim1, _) => StatefulBuilder(
        builder: (context, setModal) {
          final tokens = PilotThemeTokens.of(context);
          Future<void> executeProbe() async {
            setModal(() {
              running = true;
              fatalError = null;
            });
            try {
              final res = await const VoWifiPreflightService().run(
                adapter: adapter,
                reader: reader,
                sessionActive: sessionActive,
                customEpdg: customEpdg,
                proxy: proxy,
                bypassVpn: bypassVpn,
                fallbackIccid: fallbackIccid,
                logStore: logStore,
              );
              if (ctx.mounted) {
                setModal(() {
                  report = res;
                  running = false;
                });
              }
            } catch (e) {
              if (ctx.mounted) {
                setModal(() {
                  fatalError = VoWifiService.describeError(e);
                  running = false;
                });
              }
            }
          }

          if (!started) {
            started = true;
            unawaited(executeProbe());
          }

          return SimpleDialogContainer(
            title: 'VoWiFi 链路与鉴权体检',
            maxWidth: 460,
            isLoading: running,
            headerAction: PilotIconBox(
              icon: Icons.radar_rounded,
              tone: tokens.cyan,
              size: 32,
              iconSize: 16,
            ),
            secondaryActionLabel: '关闭',
            onSecondaryAction: () => Navigator.of(ctx).pop(),
            primaryActionLabel: running ? null : '重新检测',
            onPrimaryAction: running ? null : executeProbe,
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: running
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          LoadingSpinner(color: tokens.primary),
                          const SizedBox(height: 14),
                          Text(
                            '正在并发实测 USIM AKA 鉴权、UDP STUN 穿透与公网 ePDG 解析…',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.4,
                              color: tokens.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    )
                  : fatalError != null
                  ? Container(
                      padding: const EdgeInsets.all(12),
                      decoration: tokens.semanticPillDecoration(
                        tokens.danger,
                        radius: tokens.mediumRadius,
                      ),
                      child: Text(
                        fatalError!,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: tokens.danger,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final item in report?.items ?? const <VoWifiCheckItem>[])
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: _buildCheckRow(tokens, item),
                          ),
                        if ((report?.advice ?? const <String>[]).isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: tokens.cockpitSurface,
                              borderRadius: BorderRadius.circular(
                                tokens.mediumRadius,
                              ),
                              border: Border.all(color: tokens.border),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '诊断结论与建议',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: tokens.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                for (final tip in report!.advice)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 4),
                                    child: Text(
                                      '• $tip',
                                      style: TextStyle(
                                        fontSize: 12,
                                        height: 1.42,
                                        color: tokens.textSecondary,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
            ),
          );
        },
      ),
    );
  }

  static Widget _buildCheckRow(PilotThemeTokens tokens, VoWifiCheckItem item) {
    final (IconData icon, Color tone, bool neutral) = switch (item.status) {
      VoWifiCheckStatus.pass => (Icons.check_circle_rounded, tokens.success, false),
      VoWifiCheckStatus.warn => (Icons.warning_amber_rounded, tokens.warning, false),
      VoWifiCheckStatus.fail => (Icons.cancel_rounded, tokens.danger, false),
      VoWifiCheckStatus.skipped => (
        Icons.remove_circle_outline_rounded,
        tokens.textSecondary,
        true,
      ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: tokens.surfaceSubtle,
        borderRadius: BorderRadius.circular(tokens.mediumRadius),
        border: Border.all(
          color: neutral ? tokens.borderSubtle : tone.withValues(alpha: 0.32),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 18, color: tone),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.title,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: tokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                SelectableText(
                  item.detail,
                  style: tokens.tabularStyle(
                    fontSize: 12,
                    color: tokens.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static Future<void> showTs43E911Dialog(
    BuildContext context, {
    required Adapter adapter,
    required Reader? reader,
    required bool sessionActive,
    String imei = '',
    String? fallbackIccid,
    VoWifiLogStore? logStore,
  }) async {
    final urlCtrl = TextEditingController();
    VoWifiTs43Status? status;
    String? errText;
    var checking = false;
    Animation<double>? routeAnim;

    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '关闭',
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: PilotThemeTokens.motionDuration(context),
      pageBuilder: (ctx, anim1, _) {
        routeAnim = anim1;
        return StatefulBuilder(
          builder: (context, setModal) {
          final tokens = PilotThemeTokens.of(context);

          Future<void> runCheck() async {
            if (sessionActive) {
              setModal(() {
                errText = '请先断开当前运行中的 Wi-Fi 通话会话以释放读卡器，再执行 TS.43 EAP-AKA 检测。';
              });
              return;
            }
            if (reader == null) {
              setModal(() {
                errText = '请先选择 SIM 读卡器或本机卡槽。';
              });
              return;
            }
            setModal(() {
              checking = true;
              errText = null;
            });
            try {
              final res = await const VoWifiTs43E911Service().checkStatus(
                adapter: adapter,
                reader: reader,
                customServerUrl: urlCtrl.text.trim(),
                imei: imei,
                fallbackIccid: fallbackIccid,
                logStore: logStore,
              );
              if (ctx.mounted) {
                setModal(() {
                  status = res;
                  checking = false;
                });
              }
            } catch (e) {
              if (ctx.mounted) {
                setModal(() {
                  errText = VoWifiService.describeError(e);
                  checking = false;
                });
              }
            }
          }

          Future<void> openWebsheet(VoWifiTs43Status current) async {
            final updated = await Navigator.of(ctx).push<bool>(
              MaterialPageRoute<bool>(
                builder: (_) => _VoWifiTs43WebsheetPage(
                  url: current.serviceFlowUrl,
                  userData: current.serviceFlowUserData,
                ),
              ),
            );
            if (updated == true && ctx.mounted) {
              await runCheck();
            }
          }

          final hasWebsheet =
              status != null && status!.serviceFlowUrl.trim().isNotEmpty;

          return SimpleDialogContainer(
            title: '美卡 TS.43 开通与 E911 登记',
            maxWidth: 460,
            isLoading: checking,
            headerAction: PilotIconBox(
              icon: Icons.verified_user_outlined,
              tone: tokens.violet,
              size: 32,
              iconSize: 16,
            ),
            secondaryActionLabel: '关闭',
            onSecondaryAction: () => Navigator.of(ctx).pop(),
            primaryActionLabel: checking
                ? null
                : (hasWebsheet && !status!.isReady ? '登记 E911 地址' : '检测开通状态'),
            onPrimaryAction: checking
                ? null
                : () {
                    if (hasWebsheet && !status!.isReady) {
                      unawaited(openWebsheet(status!));
                    } else {
                      unawaited(runCheck());
                    }
                  },
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '适用 T-Mobile US / Ultra / Mint / Tello / AT&T 等北美运营商：通过 SIM 卡硬件 EAP-AKA 查询 ap2004 签约状态，并拉起官方 E911 紧急地址登记页（英卡 VOXI / giffgaff / 港卡 3HK 无需此步）。',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.42,
                      color: tokens.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 12),
                  PilotLabeledField(
                    label: 'Entitlement 服务器覆盖（可选，留空自动匹配）',
                    child: TextField(
                      controller: urlCtrl,
                      enabled: !checking,
                      style: tokens.monoStyle(fontSize: 12.5),
                      decoration: const InputDecoration(
                        hintText: '如 https://eas3.msg.t-mobile.com/generic_devices',
                      ),
                    ),
                  ),
                  if (status != null) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: tokens.cockpitSurface,
                        borderRadius: BorderRadius.circular(tokens.mediumRadius),
                        border: Border.all(
                          color: status!.isReady ? tokens.success : tokens.warning,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _ts43Row(
                            tokens,
                            'PLMN / 网关',
                            '${status!.mccMnc} · ${Uri.tryParse(status!.serverUrl)?.host ?? status!.serverUrl}',
                          ),
                          _ts43Row(tokens, 'VoWiFi 签约', status!.entitlementLabel),
                          _ts43Row(tokens, 'E911 地址状态', status!.addrLabel),
                          _ts43Row(tokens, '服务条款状态', status!.tcLabel),
                          if (status!.addrExpiry.isNotEmpty)
                            _ts43Row(tokens, '地址有效期', status!.addrExpiry),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  status!.isReady
                                      ? '该卡已完成运营商侧 VoWiFi 开通与 E911 登记，可直接拉起连接。'
                                      : (hasWebsheet
                                            ? '该卡尚未完成 E911 紧急地址或条款登记，请点击下方「登记 E911 地址」。'
                                            : '运营商返回未就绪状态，请确认套餐支持 Wi-Fi Calling。'),
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: status!.isReady
                                        ? tokens.success
                                        : tokens.warning,
                                  ),
                                ),
                              ),
                              if (hasWebsheet && status!.isReady)
                                TextButton(
                                  onPressed: checking
                                      ? null
                                      : () => openWebsheet(status!),
                                  child: const Text('修改地址'),
                                ),
                            ],
                          ),
                          if (hasWebsheet && !status!.isReady)
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton.icon(
                                onPressed: checking ? null : runCheck,
                                icon: const Icon(Icons.refresh_rounded, size: 16),
                                label: const Text('重新检测状态'),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                  if (errText != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: tokens.semanticPillDecoration(
                        tokens.danger,
                        radius: tokens.mediumRadius,
                      ),
                      child: SelectableText(
                        errText!,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: tokens.danger,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
        );
      },
    );
    disposeControllersAfterModal(routeAnim, [urlCtrl]);
  }

  static Widget _ts43Row(PilotThemeTokens tokens, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 96,
            child: Text(
              label,
              style: TextStyle(fontSize: 12, color: tokens.textSecondary),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: tokens.tabularStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: tokens.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _VoWifiTs43WebsheetPage extends StatefulWidget {
  const _VoWifiTs43WebsheetPage({
    required this.url,
    required this.userData,
  });

  final String url;
  final String userData;

  @override
  State<_VoWifiTs43WebsheetPage> createState() =>
      _VoWifiTs43WebsheetPageState();
}

class _VoWifiTs43WebsheetPageState extends State<_VoWifiTs43WebsheetPage> {
  late final WebViewController _controller;
  bool _loading = true;
  bool _popped = false;

  static const String _jsBridge = '''
(function(g){
  function post(line){ try { TS43Channel.postMessage(line); } catch(e){} }
  if (!g.VoWiFiWebServiceFlow) {
    g.VoWiFiWebServiceFlow = {
      entitlementChanged: function(){ post('TS43_VOWIFI_CALLBACK VoWiFiWebServiceFlow.entitlementChanged()'); },
      dismissFlow: function(){ post('TS43_VOWIFI_CALLBACK VoWiFiWebServiceFlow.dismissFlow()'); }
    };
  }
  var orig = g.console && g.console.log;
  if (orig) {
    g.console.log = function(){
      try {
        var s = Array.prototype.join.call(arguments, ' ');
        if (s.indexOf('TS43_VOWIFI_CALLBACK') === 0 || s.indexOf('VoWiFiWebServiceFlow.') >= 0) post(s);
      } catch(e){}
      return orig.apply(g.console, arguments);
    };
  }
})(window);
''';

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel(
        'TS43Channel',
        onMessageReceived: (msg) => _handleJsCallback(msg.message),
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            if (mounted) setState(() => _loading = true);
          },
          onPageFinished: (_) async {
            if (mounted) setState(() => _loading = false);
            try {
              await _controller.runJavaScript(_jsBridge);
            } catch (e, st) {
              logSwallowed(_log, 'injectTs43JsBridge', e, st);
            }
          },
        ),
      );
    _loadWebsheet();
  }

  void _loadWebsheet() {
    final uri = Uri.parse(widget.url.trim());
    final data = widget.userData.trim();
    if (data.isEmpty) {
      unawaited(_controller.loadRequest(uri));
      return;
    }
    unawaited(
      _controller.loadRequest(
        uri,
        method: LoadRequestMethod.post,
        headers: const <String, String>{
          'Content-Type': 'application/x-www-form-urlencoded',
        },
        body: Uint8List.fromList(utf8.encode(data)),
      ),
    );
  }

  void _handleJsCallback(String raw) {
    if (_popped || !mounted) return;
    try {
      final parsed = parseWebsheetResult(raw);
      _popped = true;
      Navigator.of(context).pop(
        parsed.event == WebsheetCallbackEvent.voWiFiEntitlementChanged,
      );
    } catch (e, st) {
      logSwallowed(_log, 'parseTs43WebsheetCallback', e, st);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    return StyledHeaderScaffold(
      title: '运营商 E911 紧急地址登记',
      actions: [
        TextButton(
          onPressed: () {
            if (_popped) return;
            _popped = true;
            Navigator.of(context).pop(true);
          },
          child: Text(
            '已完成并重检',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: tokens.primary,
            ),
          ),
        ),
      ],
      body: Stack(
        children: [
          WebViewWidget(controller: _controller),
          if (_loading)
            LinearProgressIndicator(
              minHeight: 3,
              color: tokens.primary,
              backgroundColor: tokens.cockpitSurface,
            ),
        ],
      ),
    );
  }
}
