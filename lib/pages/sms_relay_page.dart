import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:url_launcher/url_launcher.dart';

import '../utils/otp.dart';
import '../utils/swallowed_error.dart';

import '../l10n/app_localizations.dart';
import '../services/diagnostics_service.dart';
import '../services/sms_relay_service.dart';
import '../services/remote_gateway_service.dart';
import '../settings/app_settings.dart';
import 'location_console_page.dart';
import 'proxy_console_page.dart';
import '../theme/pilot_theme_tokens.dart';
import '../widgets/common/pilot_visuals.dart';
import '../widgets/common/simple_dialog_container.dart';
import '../widgets/styled_header_scaffold.dart';
class SmsRelayPage extends StatefulWidget {
  const SmsRelayPage({super.key, this.embeddedInHub = false});

  final bool embeddedInHub;

  @override
  State<SmsRelayPage> createState() => _SmsRelayPageState();
}

class _SmsRelayPageState extends State<SmsRelayPage>
    with WidgetsBindingObserver {
  static final Logger _log = Logger('SmsRelayPage');
  final SmsRelayService _service = const SmsRelayService();
  final TextEditingController _endpointController = TextEditingController();
  final TextEditingController _tokenController = TextEditingController();
  final TextEditingController _chatIdController = TextEditingController();
  final TextEditingController _cfChannelController = TextEditingController();
  final TextEditingController _activationCodeController = TextEditingController();
  final TextEditingController _confirmationCodeController = TextEditingController();

  bool _loading = true;
  bool _saving = false;
  bool _requestingPermission = false;
  bool _available = false;
  bool _permissionGranted = false;
  bool _enabled = false;
  bool _tokenConfigured = false;
  String _mode = SmsRelayMode.telegram;
  bool _webhookTokenConfigured = false;
  bool _telegramTokenConfigured = false;
  bool _cfTokenConfigured = false;
  bool _testingCfWorker = false;
  bool _discoveringChat = false;
  bool _testingTelegram = false;
  int? _lastDeliveryAtMillis;
  String? _lastDeliveryError;
  String? _savedChatId;
  String? _savedWebhookEndpoint;
  String? _savedCfEndpoint;
  String? _savedCfChannelId;
  String? _lastSavedCfKey;
  String? _error;
  List<SmsHistoryEntry> _history = const <SmsHistoryEntry>[];
  List<Map<String, Object?>> _gatewayProfiles = const <Map<String, Object?>>[];
  String? _gatewayDefaultProfile;
  String? _gatewayApiToken;
  bool _loadingGatewayProfiles = false;
  bool _pendingGatewayProfileRefresh = false;
  bool _downloadingProfile = false;
  bool _runningCardOp = false;
  String? _remoteOpStatus;
  bool _ignoringBatteryOptimizations = true;
  bool _canScheduleExactAlarms = true;
  bool _togglingKeepAlive = false;

  // Switch automation: roaming data guard + proxy linkage. These are stored in
  // AppSettings and applied by RemoteGatewayService on every profile switch.
  // The controller URL, secret and group live in the proxy console, which is the
  // only place that edits them, so this page does not carry copies.
  bool _guardEnabled = true;
  bool _guardRestoreOnRevert = true;
  bool _linkageBusy = false;
  String? _linkageStatus;
  bool _linkageStatusIsError = false;

  // Secondary sections start folded; the page's main job is the forwarding form.
  static const int _historyPageStep = 30;
  int _historyVisibleLimit = _historyPageStep;
  bool _historyExpanded = false;
  bool _remoteOpsExpanded = false;
  bool _linkageExpanded = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    RemoteGatewayService.instance.cardStateChange.addListener(
      _onRemoteCardChanged,
    );
    _endpointController.addListener(_onFormTextChanged);
    _cfChannelController.addListener(_onFormTextChanged);
    _tokenController.addListener(_onFormTextChanged);
    _chatIdController.addListener(_onFormTextChanged);
    _hydrateLinkage();
    unawaited(_load());
  }

  void _onFormTextChanged() {
    if (mounted) setState(() {});
  }

  void _onRemoteCardChanged() {
    if (!mounted || _saving || _runningCardOp || _downloadingProfile) return;
    if (!_available || _loading) {
      _pendingGatewayProfileRefresh = true;
      return;
    }
    unawaited(_refreshRemoteCardState());
  }

  Future<void> _refreshRemoteCardState() async {
    await _loadGatewayProfiles();
    if (!mounted) return;
    await _refreshStatusOnly();
  }

  void _hydrateLinkage() {
    final settings = AppSettings();
    _guardEnabled = settings.dataGuardEnabled;
    _guardRestoreOnRevert = settings.dataGuardRestoreOnRevert;
  }

  /// The gateway reads these switches on every switch, so they are written the
  /// moment they change. There is no Save button: a settings card whose only
  /// action is "save what you just toggled" is one more step to forget.
  Future<void> _persistLinkage() async {
    final settings = AppSettings();
    setState(() {
      _linkageBusy = true;
      _linkageStatus = null;
    });
    try {
      await settings.setDataGuardEnabled(_guardEnabled);
      await settings.setDataGuardRestoreOnRevert(_guardRestoreOnRevert);
      if (!mounted) return;
      setState(() {
        _linkageStatus = '已保存';
        _linkageStatusIsError = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _linkageStatus = '保存失败：$error';
        _linkageStatusIsError = true;
      });
    } finally {
      if (mounted) setState(() => _linkageBusy = false);
    }
  }

  void _toggleLinkage(VoidCallback change) {
    setState(change);
    unawaited(_persistLinkage());
  }

  /// The console owns injection testing now: it can pick a coordinate, show the
  /// providers that actually registered and report a real failure, none of which
  /// fits in a settings card.
  Future<void> _openLocationConsole() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const LocationConsolePage()),
    );
    if (!mounted) return;
    _hydrateLinkage();
    setState(() {});
  }

  Future<void> _openProxyConsole() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const ProxyConsolePage()),
    );
    if (!mounted) return;
    _hydrateLinkage();
    setState(() {});
  }

  @override
  void dispose() {
    RemoteGatewayService.instance.cardStateChange.removeListener(
      _onRemoteCardChanged,
    );
    WidgetsBinding.instance.removeObserver(this);
    _endpointController.removeListener(_onFormTextChanged);
    _cfChannelController.removeListener(_onFormTextChanged);
    _tokenController.removeListener(_onFormTextChanged);
    _chatIdController.removeListener(_onFormTextChanged);
    _lastSavedCfKey = null;
    _endpointController.dispose();
    _tokenController.dispose();
    _cfChannelController.dispose();
    _chatIdController.dispose();
    _activationCodeController.dispose();
    _confirmationCodeController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _available &&
        !_requestingPermission &&
        !_saving) {
      unawaited(_refreshStatusOnly());
    }
  }

  Future<void> _refreshStatusOnly() async {
    try {
      final permissionGranted = await _service.hasPermission();
      final configuration = await _service.loadConfiguration();
      final history = await _service.loadHistory();
      final ignoringBattery = await _service.isIgnoringBatteryOptimizations();
      final canExact = await _service.canScheduleExactAlarms();
      if (!mounted) return;
      setState(() {
        _permissionGranted = permissionGranted;
        _lastDeliveryAtMillis = configuration.lastDeliveryAtMillis;
        _lastDeliveryError = configuration.lastDeliveryError;
        _history = history;
        _ignoringBatteryOptimizations = ignoringBattery;
        _canScheduleExactAlarms = canExact;
        if (permissionGranted && _error == 'permission_denied') {
          _error = null;
        }
      });
    } catch (_) {}
  }
  Future<void> _load() async {
    if (mounted) setState(() => _loading = true);
    try {
      final available = await _service.isAvailable();
      if (!mounted) return;
      if (!available) {
        setState(() {
          _available = false;
          _loading = false;
        });
        return;
      }
      final permissionGranted = await _service.hasPermission();
      final configuration = await _service.loadConfiguration();
      final history = await _service.loadHistory();
      RemoteGatewayConfiguration? gwConfig;
      try {
        gwConfig = await _service.loadGatewayConfiguration();
      } catch (_) {}
      if (!mounted) return;
      _savedWebhookEndpoint = configuration.webhookEndpoint;
      _savedCfEndpoint = configuration.cfEndpoint;
      _savedCfChannelId = configuration.cfChannelId;
      _endpointController.text = switch (configuration.mode) {
        SmsRelayMode.cfWorker =>
          configuration.cfEndpoint ?? configuration.endpoint ?? '',
        SmsRelayMode.webhook =>
          configuration.webhookEndpoint ?? configuration.endpoint ?? '',
        _ => configuration.webhookEndpoint ?? configuration.endpoint ?? '',
      };
      _chatIdController.text = configuration.telegramChatId ?? '';
      _cfChannelController.text = configuration.cfChannelId ?? '';
      if (configuration.cfToken != null && configuration.cfToken!.isNotEmpty) {
        _lastSavedCfKey = configuration.cfToken;
      }
      _cfTokenConfigured = configuration.cfTokenConfigured;
      _savedChatId = configuration.telegramChatId;
      setState(() {
        _available = true;
        _permissionGranted = permissionGranted;
        _enabled = configuration.enabled;
        _mode = configuration.mode;
        _tokenConfigured = switch (configuration.mode) {
          SmsRelayMode.telegram => configuration.telegramTokenConfigured,
          SmsRelayMode.cfWorker => configuration.cfTokenConfigured,
          _ => configuration.webhookTokenConfigured,
        };
        _webhookTokenConfigured = configuration.webhookTokenConfigured;
        _telegramTokenConfigured = configuration.telegramTokenConfigured;
        _lastDeliveryAtMillis = configuration.lastDeliveryAtMillis;
        _lastDeliveryError = configuration.lastDeliveryError;
        _history = history;
        _gatewayApiToken = gwConfig?.apiToken;
        _ignoringBatteryOptimizations =
            gwConfig?.ignoringBatteryOptimizations ?? true;
        _canScheduleExactAlarms = gwConfig?.canScheduleExactAlarms ?? true;
        _error = null;
        _loading = false;
      });
      if (_enabled || (gwConfig?.enabled ?? false)) {
        unawaited(RemoteGatewayService.instance.resumeIfEnabled());
      }
      unawaited(_loadGatewayProfiles());
    } on PlatformException {
      if (!mounted) return;
      setState(() {
        _error = 'settings_unavailable';
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'settings_unavailable';
        _loading = false;
      });
    }
  }

  Future<bool> _requestPermission() async {
    setState(() => _requestingPermission = true);
    try {
      final granted = await _service.requestPermission();
      if (!mounted) return granted;
      setState(() {
        _permissionGranted = granted;
        _error = granted ? null : 'permission_denied';
        _requestingPermission = false;
      });
      return granted;
    } on PlatformException {
      if (!mounted) return false;
      setState(() {
        _error = 'settings_unavailable';
        _requestingPermission = false;
      });
      return false;
    }
  }

  void _onEnabledChanged(bool enabled) {
    setState(() {
      _enabled = enabled;
      _error = null;
    });
    unawaited(_persistEnabledToggle(enabled));
  }

  Future<void> _persistEnabledToggle(bool enabled) async {
    final isTelegram = _mode == SmsRelayMode.telegram;
    final isCf = _mode == SmsRelayMode.cfWorker;
    final endpoint = _endpointController.text.trim();
    final telegramChatId = _chatIdController.text.trim();
    final cfChannelId = _cfChannelController.text.trim();
    final hasToken =
        _tokenController.text.trim().isNotEmpty ||
        _tokenConfigured ||
        (isTelegram
            ? _telegramTokenConfigured
            : (isCf ? _cfTokenConfigured : _webhookTokenConfigured));
    if (enabled) {
      String? validationError;
      if (isTelegram) {
        if (!hasToken) {
          validationError = 'token_required';
        } else if (telegramChatId.isEmpty) {
          validationError = 'invalid_chat_id';
        }
      } else if (isCf) {
        if (!SmsRelayService.isSecureEndpoint(endpoint)) {
          validationError = 'invalid_endpoint';
        } else if (cfChannelId.isEmpty) {
          validationError = 'invalid_channel_id';
        } else if (!hasToken) {
          validationError = 'token_required';
        }
      } else if (!SmsRelayService.isSecureEndpoint(endpoint)) {
        validationError = 'invalid_endpoint';
      }
      if (validationError != null) {
        if (mounted) {
          setState(() {
            _enabled = false;
            _error = validationError;
          });
          final l10n = AppLocalizations.of(context)!;
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(_errorMessage(l10n))));
        }
        return;
      }
      if (!_permissionGranted) {
        if (_requestingPermission) {
          if (mounted) setState(() => _enabled = false);
          return;
        }
        final granted = await _requestPermission();
        if (!granted) {
          if (mounted) {
            setState(() => _enabled = false);
            final l10n = AppLocalizations.of(context)!;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(l10n.smsRelayPermissionDenied)),
            );
          }
          return;
        }
      }
    }
    try {
      await _service.saveConfiguration(
        mode: _mode,
        endpoint: isTelegram ? null : (endpoint.isEmpty ? null : endpoint),
        telegramChatId: isTelegram
            ? (telegramChatId.isEmpty ? null : telegramChatId)
            : null,
        cfChannelId: isCf ? (cfChannelId.isEmpty ? null : cfChannelId) : null,
        token: _tokenController.text,
        enabled: enabled,
      );
      if (enabled) {
        unawaited(RemoteGatewayService.instance.resumeIfEnabled());
      } else {
        unawaited(RemoteGatewayService.instance.stop());
      }
    } catch (e, st) {
      logSwallowed(_log, 'persistEnabledToggle', e, st);
      if (mounted) {
        setState(() {
          _enabled = !enabled;
          _error = 'settings_unavailable';
        });
        final l10n = AppLocalizations.of(context)!;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(l10n.smsRelaySettingsFailed)));
      }
    }
  }
  void _onModeChanged(String? mode) {
    if (mode == null || mode == _mode) return;
    final currentEndpoint = _endpointController.text.trim();
    if (_mode == SmsRelayMode.cfWorker && currentEndpoint.isNotEmpty) {
      _savedCfEndpoint = currentEndpoint;
    } else if (_mode == SmsRelayMode.webhook && currentEndpoint.isNotEmpty) {
      _savedWebhookEndpoint = currentEndpoint;
    }
    _tokenController.clear();
    setState(() {
      _mode = mode;
      _tokenConfigured = switch (mode) {
        SmsRelayMode.telegram => _telegramTokenConfigured,
        SmsRelayMode.cfWorker => _cfTokenConfigured,
        _ => _webhookTokenConfigured,
      };
      if (mode == SmsRelayMode.cfWorker) {
        final nextCf = _savedCfEndpoint?.trim() ?? '';
        _endpointController.text =
            nextCf.isNotEmpty ? nextCf : 'https://sms-kv.758777.xyz';
        if (_cfChannelController.text.trim().isEmpty) {
          _generateRandomChannel();
        }
      } else if (mode == SmsRelayMode.webhook) {
        _endpointController.text = _savedWebhookEndpoint ?? '';
      }
      _error = null;
    });
  }

  Future<void> _discoverTelegramChat() async {
    final l10n = AppLocalizations.of(context)!;
    if (_tokenController.text.trim().isEmpty && !_telegramTokenConfigured) {
      setState(() => _error = 'token_required');
      return;
    }
    setState(() {
      _discoveringChat = true;
      _error = null;
    });
    try {
      final chat = await _service.discoverTelegramChat(
        token: _tokenController.text.trim(),
      );
      if (!mounted) return;
      final confirmed = await showGeneralDialog<bool>(
        context: context,
        barrierDismissible: true,
        barrierLabel: l10n.cancel,
        barrierColor: PilotThemeTokens.of(context).scrim,
        transitionDuration: PilotThemeTokens.motionDuration(context),
        pageBuilder: (dialogCtx, anim1, anim2) {
          final tokens = PilotThemeTokens.of(dialogCtx);
          return SimpleDialogContainer(
            title: l10n.smsRelayConfirmPrivateChat,
            secondaryActionLabel: l10n.cancel,
            onSecondaryAction: () => Navigator.pop(dialogCtx, false),
            primaryActionLabel: l10n.smsRelayUsePrivateChat,
            onPrimaryAction: () => Navigator.pop(dialogCtx, true),
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Text(
                l10n.smsRelayDiscoveredPrivateChat(
                  chat.displayName,
                  chat.chatId,
                ),
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.5,
                  color: tokens.textSecondary,
                ),
              ),
            ),
          );
        },
      );
      if (confirmed == true && mounted) {
        _chatIdController.text = chat.chatId;
        setState(() => _error = null);
      }
    } on PlatformException catch (error) {
      if (mounted) setState(() => _error = _platformError(error.code));
    } catch (_) {
      if (mounted) setState(() => _error = 'telegram_request_failed');
    } finally {
      if (mounted) setState(() => _discoveringChat = false);
    }
  }

  Future<void> _testTelegram() async {
    final l10n = AppLocalizations.of(context)!;
    setState(() {
      _testingTelegram = true;
      _error = null;
    });
    try {
      await _service.testTelegram();
      final history = await _service.loadHistory();
      if (mounted) {
        setState(() => _history = history);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(l10n.smsRelayTelegramTestSent)));
      }
    } on PlatformException catch (error) {
      if (mounted) setState(() => _error = _platformError(error.code));
    } catch (_) {
      if (mounted) setState(() => _error = 'telegram_request_failed');
    } finally {
      if (mounted) setState(() => _testingTelegram = false);
    }
  }

  void _generateRandomChannel() {
    final random = Random.secure();
    final hex = List.generate(16, (_) => random.nextInt(16).toRadixString(16)).join();
    setState(() {
      _cfChannelController.text = 'ch_$hex';
    });
  }

  void _generateRandomSecret() {
    final random = Random.secure();
    final hex = List.generate(64, (_) => random.nextInt(16).toRadixString(16)).join();
    final currentCh = _cfChannelController.text.trim();
    final shouldRotateChannel =
        currentCh.isEmpty ||
        (_savedCfChannelId != null &&
            _savedCfChannelId!.isNotEmpty &&
            currentCh == _savedCfChannelId);
    final nextChannel = shouldRotateChannel
        ? 'ch_${List.generate(16, (_) => random.nextInt(16).toRadixString(16)).join()}'
        : currentCh;
    setState(() {
      _tokenController.text = hex;
      if (shouldRotateChannel) {
        _cfChannelController.text = nextChannel;
      }
    });
    if (shouldRotateChannel && _savedCfChannelId != null && _savedCfChannelId!.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('已生成新密钥并同步切换新通道 $nextChannel（避免与旧通道云端锁冲突）'),
        ),
      );
    }
  }

  Widget _buildDualDeliveryBanner() {
    final tokens = PilotThemeTokens.of(context);
    final tgReady =
        _telegramTokenConfigured && (_savedChatId?.isNotEmpty ?? false);
    final cfReady =
        _cfTokenConfigured &&
        (_savedCfEndpoint?.isNotEmpty ?? false) &&
        (_savedCfChannelId?.isNotEmpty ?? false);
    final gwLive = RemoteGatewayService.instance.isRunning;
    final activeChannels = <String>[
      if (tgReady) 'Telegram Bot',
      if (cfReady) 'Cloudflare 加密隧道',
      if (_webhookTokenConfigured && (_savedWebhookEndpoint?.isNotEmpty ?? false))
        'Webhook',
    ];
    final isMulti = activeChannels.length >= 2;
    final text = isMulti
        ? '已启用多通道同时双发：${activeChannels.join(' + ')}（收到短信与来电将并行送达，互不阻塞）'
        : '支持同时双发：分别保存「Telegram Bot」与「Cloudflare 加密隧道」后，收到短信与来电将自动双发至两个通道。';

    Widget channelPill({
      required String label,
      required bool active,
      required Color activeTone,
    }) {
      final fg = active ? activeTone : tokens.textTertiary;
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        decoration: tokens.recessedBayDecoration(
          radius: 9,
          borderColor: active
              ? activeTone.withValues(alpha: tokens.isDark ? 0.38 : 0.28)
              : tokens.borderSubtle,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(shape: BoxShape.circle, color: fg),
            ),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: tokens.tabularStyle(
                  fontSize: 11.5,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                  color: active ? tokens.textPrimary : tokens.textSecondary,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, box) {
            final scale = MediaQuery.textScalerOf(context).scale(1.0);
            final pills = [
              channelPill(
                label: tgReady && _enabled
                    ? 'TG 直推'
                    : (tgReady ? 'TG 就绪' : 'TG 待配'),
                active: tgReady,
                activeTone: tokens.success,
              ),
              channelPill(
                label: gwLive ? 'Web 在线' : 'Web 待命',
                active: gwLive,
                activeTone: tokens.cyan,
              ),
              channelPill(
                label: cfReady && _enabled
                    ? 'CF 加密舱'
                    : (cfReady ? 'CF 就绪' : 'CF 待配'),
                active: cfReady,
                activeTone: tokens.primary,
              ),
            ];
            if (box.maxWidth < 330 || scale > 1.25) {
              return Wrap(
                spacing: 6,
                runSpacing: 6,
                children: pills,
              );
            }
            return Row(
              children: [
                Expanded(child: pills[0]),
                const SizedBox(width: 6),
                Expanded(child: pills[1]),
                const SizedBox(width: 6),
                Expanded(child: pills[2]),
              ],
            );
          },
        ),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: isMulti
              ? tokens.semanticPillDecoration(
                  tokens.success,
                  radius: tokens.mediumRadius,
                )
              : BoxDecoration(
                  color: tokens.cockpitSurface,
                  borderRadius: BorderRadius.circular(tokens.mediumRadius),
                  border: Border.all(color: tokens.borderSubtle),
                ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                isMulti ? Icons.hub_rounded : Icons.info_outline_rounded,
                size: 17,
                color: isMulti ? tokens.success : tokens.textSecondary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  text,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.4,
                    color: isMulti ? tokens.textPrimary : tokens.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  String _getLiveWebUrl({bool masked = false}) {
    final endpoint = _endpointController.text
        .trim()
        .split('?')
        .first
        .split('#')
        .first
        .replaceAll(RegExp(r'/+$'), '');
    final channel = _cfChannelController.text.trim();
    final typedKey = _tokenController.text.trim();
    final key = typedKey.isNotEmpty ? typedKey : (_lastSavedCfKey ?? '');
    final base = endpoint.isNotEmpty ? endpoint : 'https://sms-kv.758777.xyz';
    final parsedBase = Uri.tryParse(base);
    final portalBase =
        (parsedBase != null &&
            (parsedBase.path.isEmpty || parsedBase.path == '/'))
        ? '$base/roampilot'
        : base;
    if (key.isNotEmpty) {
      if (masked) {
        final preview = key.length > 8
            ? '${key.substring(0, 4)}••••${key.substring(key.length - 4)}'
            : '••••';
        return '$portalBase?channel=$channel#key=$preview';
      }
      return '$portalBase?channel=$channel#key=$key';
    }
    return '$portalBase?channel=$channel';
  }

  Future<void> _testCfWorker() async {
    setState(() {
      _testingCfWorker = true;
      _error = null;
    });
    try {
      final endpoint = _endpointController.text.trim();
      final channel = _cfChannelController.text.trim();
      final pendingToken = _tokenController.text.trim();
      final hasUnsavedCfChanges =
          pendingToken.isNotEmpty ||
          (endpoint.isNotEmpty && endpoint != (_savedCfEndpoint ?? '')) ||
          (channel.isNotEmpty && channel != (_savedCfChannelId ?? ''));
      if (hasUnsavedCfChanges) {
        if (!SmsRelayService.isSecureEndpoint(endpoint)) {
          setState(() => _error = 'invalid_endpoint');
          return;
        }
        if (channel.isEmpty) {
          setState(() => _error = 'invalid_channel_id');
          return;
        }
        await _service.saveConfiguration(
          mode: SmsRelayMode.cfWorker,
          endpoint: endpoint,
          telegramChatId: null,
          cfChannelId: channel,
          token: _tokenController.text,
          enabled: _enabled,
        );
        if (pendingToken.isNotEmpty) {
          _lastSavedCfKey = pendingToken;
        }
        _tokenController.clear();
        await _load();
      }
      await _service.testCfWorker();
      final history = await _service.loadHistory();
      if (mounted) {
        setState(() => _history = history);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('CF Worker 加密隧道测试消息已送达！')),
        );
      }
    } on PlatformException catch (error) {
      if (mounted) setState(() => _error = _platformError(error.code));
    } catch (_) {
      if (mounted) setState(() => _error = 'network_error');
    } finally {
      if (mounted) setState(() => _testingCfWorker = false);
    }
  }

  String _platformError(String code) {
    if (code == 'http_403') return 'cf_channel_conflict_403';
    if (code == 'http_404') return 'cf_endpoint_404';
    if (code == 'network_error' || code.startsWith('http_')) {
      return 'cf_network_error';
    }
    return switch (code) {
      'invalid_endpoint' || 'https_required' => 'invalid_endpoint',
      'token_required' || 'telegram_config_required' || 'cf_config_required' => 'token_required',
      'invalid_chat_id' => 'invalid_chat_id',
      'invalid_channel_id' || 'invalid_channel' => 'invalid_channel_id',
      'invalid_cf_secret' || 'invalid_key' => 'invalid_cf_secret',
      'permission_required' => 'permission_required',
      'invalid_bot_token' ||
      'telegram_api_error' ||
      'telegram_api_rejected' ||
      'telegram_invalid_response' ||
      'telegram_network_error' ||
      'telegram_response_too_large' ||
      'telegram_transport_error' ||
      'telegram_unavailable' => 'telegram_request_failed',
      _ => 'settings_unavailable',
    };
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context)!;
    final isTelegram = _mode == SmsRelayMode.telegram;
    final isCf = _mode == SmsRelayMode.cfWorker;
    final endpoint = _endpointController.text.trim();
    final telegramChatId = _chatIdController.text.trim();
    final cfChannelId = _cfChannelController.text.trim();
    if (!isTelegram && !SmsRelayService.isSecureEndpoint(endpoint)) {
      setState(() => _error = 'invalid_endpoint');
      return;
    }
    if (isTelegram && telegramChatId.isEmpty) {
      setState(() => _error = 'invalid_chat_id');
      return;
    }
    if (isCf && cfChannelId.isEmpty) {
      setState(() => _error = 'invalid_channel_id');
      return;
    }
    if (isTelegram && telegramChatId != _savedChatId) {
      final confirmed = await showGeneralDialog<bool>(
        context: context,
        barrierDismissible: true,
        barrierLabel: l10n.cancel,
        barrierColor: PilotThemeTokens.of(context).scrim,
        transitionDuration: PilotThemeTokens.motionDuration(context),
        pageBuilder: (dialogCtx, anim1, anim2) {
          final tokens = PilotThemeTokens.of(dialogCtx);
          return SimpleDialogContainer(
            title: l10n.smsRelayConfirmPrivateChat,
            secondaryActionLabel: l10n.cancel,
            onSecondaryAction: () => Navigator.pop(dialogCtx, false),
            primaryActionLabel: l10n.save,
            onPrimaryAction: () => Navigator.pop(dialogCtx, true),
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Text(
                '${l10n.smsRelayPrivacy}\n\nChat ID: $telegramChatId',
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.5,
                  color: tokens.textSecondary,
                ),
              ),
            ),
          );
        },
      );
      if (confirmed != true || !mounted) return;
    }
    if (_enabled && !_permissionGranted) {
      if (!await _requestPermission() || !mounted) return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final savedToken = _tokenController.text.trim();
      await _service.saveConfiguration(
        mode: _mode,
        endpoint: isTelegram ? null : endpoint,
        telegramChatId: isTelegram ? telegramChatId : null,
        cfChannelId: isCf ? cfChannelId : null,
        token: _tokenController.text,
        enabled: _enabled,
      );
      if (!mounted) return;
      if (isCf && savedToken.isNotEmpty) {
        _lastSavedCfKey = savedToken;
      }
      _tokenController.clear();
      await _load();
      final hasTelegramBotReady =
          _telegramTokenConfigured && (_savedChatId?.isNotEmpty ?? false);
      if (_enabled || hasTelegramBotReady) {
        await RemoteGatewayService.instance.start();
        if (mounted) setState(() {});
      } else {
        unawaited(RemoteGatewayService.instance.stop());
      }
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(l10n.smsRelaySaved)));
      }
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(() => _error = _platformError(error.code));
    } catch (_) {
      if (mounted) setState(() => _error = 'settings_unavailable');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _clearToken() async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: l10n.cancel,
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: PilotThemeTokens.motionDuration(context),
      pageBuilder: (dialogCtx, anim1, anim2) {
        final tokens = PilotThemeTokens.of(dialogCtx);
        return SimpleDialogContainer(
          title: l10n.smsRelayClearToken,
          secondaryActionLabel: l10n.cancel,
          onSecondaryAction: () => Navigator.pop(dialogCtx, false),
          primaryActionLabel: l10n.smsRelayForgetToken,
          isPrimaryDestructive: true,
          onPrimaryAction: () => Navigator.pop(dialogCtx, true),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Text(
              l10n.smsRelayClearTokenConfirm,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.5,
                color: tokens.textSecondary,
              ),
            ),
          ),
        );
      },
    );
    if (confirmed != true) return;

    try {
      await _service.clearToken();
      if (!mounted) return;
      _lastSavedCfKey = null;
      _tokenController.clear();
      await _load();
      unawaited(RemoteGatewayService.instance.stop());
    } on PlatformException {
      if (mounted) setState(() => _error = 'settings_unavailable');
    }
  }

  String _errorMessage(AppLocalizations l10n) => switch (_error) {
    'invalid_endpoint' => l10n.smsRelayInvalidEndpoint,
    'token_required' =>
      _mode == SmsRelayMode.telegram
          ? l10n.smsRelayBotTokenRequired
          : _mode == SmsRelayMode.cfWorker
              ? '请输入或生成 256 位隧道加密密钥'
              : l10n.smsRelayTokenRequired,
    'invalid_channel_id' => '请输入有效的通道 ID（4~64位字母数字或下划线）',
    'invalid_cf_secret' => '隧道密钥格式无效，请提供 64 位 Hex 或 32 字节 Base64 密钥',
    'cf_channel_conflict_403' =>
      '通道密钥冲突 (HTTP 403)：该通道 ID 在云端已绑定旧密钥，请点击通道 ID 右侧「随机生成」更换新通道后保存重试。',
    'cf_endpoint_404' =>
      'Worker 接口返回 404：请确认节点地址填写为 https://sms-kv.758777.xyz',
    'cf_network_error' || 'network_error' =>
      '连接 Cloudflare Worker 超时或网络失败，请检查手机网络或代理分流设置后重试。',
    'invalid_chat_id' => l10n.smsRelayInvalidPrivateChat,
    'private_chat_not_found' => l10n.smsRelayPrivateChatNotFound,
    'telegram_request_failed' => l10n.smsRelayTelegramRequestFailed,
    'permission_required' ||
    'permission_denied' => l10n.smsRelayPermissionDenied,
    _ => l10n.smsRelaySettingsFailed,
  };

  String _deliveryLabel(AppLocalizations l10n) {
    if (_lastDeliveryError != null) {
      return l10n.smsRelayDeliveryFailed(_lastDeliveryError!);
    }
    final deliveredAt = _lastDeliveryAtMillis;
    if (deliveredAt == null) return l10n.smsRelayNoDelivery;
    final time = DateTime.fromMillisecondsSinceEpoch(
      deliveredAt,
    ).toLocal().toString();
    return l10n.smsRelayLastDelivery(time);
  }

  void _openSettings() {
    unawaited(openAppSettings());
  }

  Widget _buildCardContainer({
    required Widget child,
    Color? color,
    Color? borderColor,
    EdgeInsetsGeometry? padding = const EdgeInsets.all(16),
    EdgeInsetsGeometry? margin,
  }) {
    final tokens = PilotThemeTokens.of(context);
    return Container(
      margin: margin,
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? tokens.surface,
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        border: Border.all(color: borderColor ?? tokens.border),
      ),
      child: Material(type: MaterialType.transparency, child: child),
    );
  }

  Widget _buildSwitchRow({
    required String title,
    String? subtitle,
    required bool value,
    required ValueChanged<bool>? onChanged,
  }) {
    final tokens = PilotThemeTokens.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(tokens.smallRadius),
      onTap: onChanged != null ? () => onChanged(!value) : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: tokens.textPrimary,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            PilotSwitch(
              value: value,
              onChanged: onChanged,
              semanticLabel: title,
            ),
          ],
        ),
      ),
    );
  }

  /// Secondary sections are folded by default: the page's primary job is
  /// "forward SMS", and the card list had grown to five screens of controls the
  /// user only needs occasionally.
  Widget _buildCollapsibleCard({
    required String title,
    required IconData icon,
    required bool expanded,
    required VoidCallback onToggle,
    required List<Widget> children,
    Color? tone,
    String? subtitle,
    List<Widget> actions = const <Widget>[],
  }) {
    final tokens = PilotThemeTokens.of(context);
    return _buildCardContainer(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: onToggle,
              borderRadius: BorderRadius.circular(tokens.cardRadius),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
                child: Row(
                  children: [
                    PilotIconBox(
                      icon: icon,
                      tone: tone ?? tokens.primary,
                      size: 34,
                      iconSize: 17,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                              color: tokens.textPrimary,
                            ),
                          ),
                          if (subtitle != null) ...[
                            const SizedBox(height: 1),
                            Text(
                              subtitle,
                              style: TextStyle(
                                fontSize: 12,
                                color: tokens.textSecondary,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    ...actions,
                    Icon(
                      expanded
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      color: tokens.textSecondary,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (expanded) ...[
            Divider(height: 1, color: tokens.borderSubtle),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: children,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPermissionCard(AppLocalizations l10n) {
    final tokens = PilotThemeTokens.of(context);
    return _buildCardContainer(
      borderColor: tokens.warning.withValues(alpha: 0.45),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              PilotIconBox(
                icon: Icons.sms_failed_outlined,
                tone: tokens.warning,
                size: 38,
                iconSize: 19,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  l10n.smsRelayPermissionRequired,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: tokens.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            l10n.smsRelayPermissionHelp,
            style: TextStyle(
              fontSize: 13,
              height: 1.5,
              color: tokens.textSecondary,
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: _requestingPermission ? null : _requestPermission,
                icon: const Icon(Icons.sms_outlined, size: 17),
                label: Text(l10n.smsRelayGrantPermission),
              ),
              OutlinedButton.icon(
                onPressed: _openSettings,
                icon: const Icon(Icons.settings_outlined, size: 16),
                label: Text(l10n.openSettings),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildUnavailableCard(AppLocalizations l10n) {
    final tokens = PilotThemeTokens.of(context);
    return _buildCardContainer(
      child: Row(
        children: [
          PilotIconBox(
            icon: Icons.phonelink_off_rounded,
            tone: tokens.textSecondary,
            size: 36,
            iconSize: 18,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              l10n.smsRelayUnavailable,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.45,
                color: tokens.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _refreshHistory() async {
    try {
      final history = await _service.loadHistory();
      final configuration = await _service.loadConfiguration();
      if (!mounted) return;
      setState(() {
        _history = history;
        _lastDeliveryAtMillis = configuration.lastDeliveryAtMillis;
        _lastDeliveryError = configuration.lastDeliveryError;
      });
    } catch (error) {
      // Background refresh: log redacted summary only, the list simply keeps its last state.
      _log.fine(
        'SMS relay history refresh failed: ${DiagnosticsService.redact('$error')}',
      );
    }
  }

  /// User-initiated history actions used to fail silently; say so instead.
  void _reportActionFailure(String action, Object error, StackTrace stackTrace) {
    _log.warning(
      'SMS relay $action failed (${error.runtimeType}): '
      '${DiagnosticsService.redact('$error')}',
    );
    if (!mounted) return;
    final tokens = PilotThemeTokens.of(context);
    final snackErrColor =
        tokens.isDark ? tokens.danger : const Color(0xFFF87171);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Icon(Icons.error_outline_rounded, size: 18, color: snackErrColor),
            const SizedBox(width: 8),
            Expanded(child: Text('$action失败，请稍后重试')),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteHistoryItem(String id) async {
    try {
      await _service.deleteHistoryItem(id);
      await _refreshHistory();
    } catch (error, stackTrace) {
      _reportActionFailure('删除记录', error, stackTrace);
    }
  }

  Future<void> _retryFailedHistory({String? id}) async {
    try {
      final count = await _service.retryFailedHistory(id: id);
      await _refreshHistory();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              count > 0 ? '已成功补发 $count 条短信' : '补发未成功，请检查网络或 Bot 配置',
            ),
          ),
        );
      }
    } catch (error, stackTrace) {
      _reportActionFailure('补发短信', error, stackTrace);
    }
  }

  Future<void> _clearAllHistory() async {
    final confirmed = await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '取消',
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: PilotThemeTokens.motionDuration(context),
      pageBuilder: (dialogCtx, anim1, anim2) {
        final tokens = PilotThemeTokens.of(dialogCtx);
        return SimpleDialogContainer(
          title: '清空短信转发记录',
          secondaryActionLabel: '取消',
          onSecondaryAction: () => Navigator.pop(dialogCtx, false),
          primaryActionLabel: '确认清空',
          isPrimaryDestructive: true,
          onPrimaryAction: () => Navigator.pop(dialogCtx, true),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Text(
              '确定要删除所有本地保存的历史短信转发记录吗？此操作不可恢复。',
              style: TextStyle(
                fontSize: 13.5,
                height: 1.5,
                color: tokens.textSecondary,
              ),
            ),
          ),
        );
      },
    );
    if (confirmed != true) return;
    try {
      await _service.clearHistory();
      _historyVisibleLimit = _historyPageStep;
      await _refreshHistory();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已清空所有历史短信记录')),
        );
      }
    } catch (error, stackTrace) {
      _reportActionFailure('清空记录', error, stackTrace);
    }
  }

  Future<void> _loadGatewayProfiles() async {
    if (_loadingGatewayProfiles) {
      _pendingGatewayProfileRefresh = true;
      return;
    }
    _pendingGatewayProfileRefresh = false;
    if (mounted) setState(() => _loadingGatewayProfiles = true);
    try {
      final st = await RemoteGatewayService.instance.status();
      final list = await RemoteGatewayService.instance.listProfiles();
      RemoteGatewayConfiguration? gwConfig;
      try {
        gwConfig = await _service.loadGatewayConfiguration();
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _gatewayProfiles = list;
        _gatewayDefaultProfile = st['defaultProfile'] as String?;
        if (gwConfig != null) {
          _gatewayApiToken = gwConfig.apiToken;
        }
      });
    } catch (_) {
    } finally {
      if (mounted) {
        setState(() => _loadingGatewayProfiles = false);
        if (_pendingGatewayProfileRefresh &&
            !_saving &&
            !_runningCardOp &&
            !_downloadingProfile) {
          _pendingGatewayProfileRefresh = false;
          unawaited(_loadGatewayProfiles());
        }
      }
    }
  }

  Future<void> _downloadProfileFromUi({String? overrideCode}) async {
    final code = (overrideCode ?? _activationCodeController.text).trim();
    final cc = _confirmationCodeController.text.trim();
    if (code.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先输入 LPA:1\$... 激活码')),
      );
      return;
    }
    setState(() {
      _downloadingProfile = true;
      _remoteOpStatus = '正在连接 SM-DP+ 服务器下载并写入 eUICC 芯片（约需 15~45 秒）...';
    });
    try {
      final res = await RemoteGatewayService.instance.downloadProfile(
        code,
        confirmationCode: cc.isEmpty ? null : cc,
        onStatus: (msg) {
          if (mounted) setState(() => _remoteOpStatus = msg);
        },
      );
      if (!mounted) return;
      if (overrideCode == null) {
        _activationCodeController.clear();
        _confirmationCodeController.clear();
      }
      setState(() {
        _remoteOpStatus = '下卡成功！ICCID: ${res['iccid'] ?? ''}';
      });
      await _loadGatewayProfiles();
    } catch (e) {
      if (mounted) {
        setState(() => _remoteOpStatus = '下卡失败: $e');
      }
    } finally {
      if (mounted) setState(() => _downloadingProfile = false);
    }
  }

  Future<void> _switchProfileFromUi(String iccid, String alias) async {
    setState(() {
      _runningCardOp = true;
      _remoteOpStatus = '正在切换至【$alias】...';
    });
    try {
      await RemoteGatewayService.instance.switchProfile(iccid);
      if (!mounted) return;
      setState(() {
        _remoteOpStatus = '已切换至【$alias】，正在等待基带漫游搜网驻留...';
      });
      await _loadGatewayProfiles();
    } catch (e) {
      if (mounted) {
        setState(() => _remoteOpStatus = '切卡失败: $e');
      }
    } finally {
      if (mounted) setState(() => _runningCardOp = false);
    }
  }

  Future<void> _setDefaultFromUi() async {
    setState(() => _runningCardOp = true);
    try {
      final res = await RemoteGatewayService.instance.setDefaultProfile();
      if (!mounted) return;
      setState(() {
        _gatewayDefaultProfile = res['defaultProfile'] as String?;
        _remoteOpStatus = '已将【${res['defaultProfile']}】设为默认回滚主卡';
      });
    } catch (e) {
      if (mounted) {
        setState(() => _remoteOpStatus = '设定默认主卡失败: $e');
      }
    } finally {
      if (mounted) setState(() => _runningCardOp = false);
    }
  }

  Future<void> _deleteProfileFromUi(String iccid, String alias) async {
    setState(() => _runningCardOp = true);
    try {
      final req = await RemoteGatewayService.instance.requestDeleteProfile(iccid);
      final token = '${req['token'] ?? ''}';
      if (!mounted) return;
      final confirmed = await showGeneralDialog<bool>(
        context: context,
        barrierDismissible: true,
        barrierLabel: '取消',
        barrierColor: PilotThemeTokens.of(context).scrim,
        transitionDuration: PilotThemeTokens.motionDuration(context),
        pageBuilder: (dialogCtx, anim1, anim2) {
          final tokens = PilotThemeTokens.of(dialogCtx);
          return SimpleDialogContainer(
            title: '确认永久删除 eSIM 卡片',
            secondaryActionLabel: '取消',
            onSecondaryAction: () => Navigator.pop(dialogCtx, false),
            primaryActionLabel: '确认彻底删除',
            isPrimaryDestructive: true,
            onPrimaryAction: () => Navigator.pop(dialogCtx, true),
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Text(
                '即将从物理 eUICC 芯片中彻底抹除以下卡片：\n\n'
                '• 名称：$alias\n'
                '• ICCID：$iccid\n'
                '• 安全确认码：$token\n\n'
                '删除后不可撤销（系统将自动向运营商服务器发送删除通知以释放二维码）。确定继续吗？',
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.5,
                  color: tokens.textSecondary,
                ),
              ),
            ),
          );
        },
      );
      if (confirmed != true || !mounted) return;
      setState(() => _remoteOpStatus = '正在从芯片抹除【$alias】并同步通知服务器...');
      await RemoteGatewayService.instance.confirmDeleteProfile(token);
      if (!mounted) return;
      setState(() => _remoteOpStatus = '已成功删除卡片【$alias】');
      await _loadGatewayProfiles();
    } catch (e) {
      if (mounted) {
        setState(() => _remoteOpStatus = '删卡失败: $e');
      }
    } finally {
      if (mounted) setState(() => _runningCardOp = false);
    }
  }

  String _formatHistoryTime(int millis) {
    if (millis <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(millis).toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}:${two(dt.second)}';
  }

  /// Settings for what the gateway does automatically on every profile switch:
  /// turn mobile data off for the roaming card, and move the proxy node to the
  /// card's country. Both are applied by RemoteGatewayService, so this card only
  /// writes AppSettings.
  Widget _buildLinkageCard() {
    final tokens = PilotThemeTokens.of(context);
    return _buildCollapsibleCard(
      title: '切卡自动化',
      icon: Icons.bolt_rounded,
      tone: tokens.gold,
      expanded: _linkageExpanded,
      onToggle: () => setState(() => _linkageExpanded = !_linkageExpanded),
      subtitle: '开关即时生效，无需保存',
      actions: [
        if (_linkageStatus != null)
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Text(
              _linkageStatus!,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: _linkageStatusIsError ? tokens.danger : tokens.primary,
              ),
            ),
          ),
      ],
      children: [
        Text(
          '流量卫士只在这里；代理与定位的开关、节点和坐标都在各自的控制台里。',
          style: TextStyle(fontSize: 12, color: tokens.textSecondary),
        ),
        Divider(height: 20, color: tokens.borderSubtle),
        _buildSwitchRow(
          title: '流量卫士：切卡时关闭移动数据',
          subtitle: '需要特权构建（MODIFY_PHONE_STATE）或 root；都没有时只提示、不强制',
          value: _guardEnabled,
          onChanged: _linkageBusy
              ? null
              : (value) => _toggleLinkage(() => _guardEnabled = value),
        ),
        const SizedBox(height: 6),
        _buildSwitchRow(
          title: '切回默认卡时恢复数据开关',
          subtitle: '按切卡前记录的状态还原，不会把主卡数据永久关掉',
          value: _guardRestoreOnRevert,
          onChanged: _linkageBusy
              ? null
              : (value) => _toggleLinkage(() => _guardRestoreOnRevert = value),
        ),
        Divider(height: 24, color: tokens.borderSubtle),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: _openProxyConsole,
              icon: const Icon(Icons.router_rounded, size: 16),
              label: const Text('代理控制台（节点 / 策略组 / 联动开关）'),
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: _openLocationConsole,
              icon: const Icon(Icons.my_location_rounded, size: 16),
              label: const Text('虚拟定位控制台（坐标 / 通道 / 联动开关）'),
            ),
          ),
      ],
    );
  }

  Future<void> _requestBatteryUnrestricted() async {
    try {
      await _service.requestIgnoreBatteryOptimizations();
      await _refreshStatusOnly();
    } catch (e, st) {
      logSwallowed(_log, 'requestIgnoreBatteryOptimizations', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('无法打开电池优化设置，请在系统应用信息中手动设为无限制')),
        );
      }
    }
  }

  Future<void> _requestExactAlarmAccess() async {
    try {
      await _service.requestExactAlarmPermission();
      await _refreshStatusOnly();
    } catch (e, st) {
      logSwallowed(_log, 'requestExactAlarmPermission', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('无法打开闹钟与提醒权限页，请在系统设置中手动授权')),
        );
      }
    }
  }

  Future<void> _toggleBackgroundKeepAlive() async {
    if (_togglingKeepAlive) return;
    setState(() => _togglingKeepAlive = true);
    try {
      if (RemoteGatewayService.instance.isRunning) {
        await RemoteGatewayService.instance.stop();
      } else {
        await RemoteGatewayService.instance.start();
      }
      await _refreshStatusOnly();
    } catch (e, st) {
      logSwallowed(_log, 'toggleBackgroundKeepAlive', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('切换后台保活服务失败，请检查网关配置与通知权限')),
        );
      }
    } finally {
      if (mounted) setState(() => _togglingKeepAlive = false);
    }
  }

  Widget _buildKeepAliveCard() {
    final tokens = PilotThemeTokens.of(context);
    final running = RemoteGatewayService.instance.isRunning;
    final hasTelegramReady =
        _telegramTokenConfigured && (_savedChatId?.isNotEmpty ?? false);
    final statusColor = running ? tokens.secondary : tokens.textTertiary;

    return _buildCardContainer(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              PilotIconBox(
                icon: running ? Icons.shield_rounded : Icons.shield_outlined,
                tone: running ? tokens.secondary : tokens.textSecondary,
                size: 34,
                iconSize: 17,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '后台常驻与远控保活',
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8.5,
                  vertical: 3.5,
                ),
                decoration: running
                    ? tokens.semanticPillDecoration(tokens.secondary)
                    : tokens.neutralPillDecoration(),
                child: Text(
                  running
                      ? (hasTelegramReady ? '常驻 · TG 就绪' : '常驻运行中')
                      : '未启动',
                  style: TextStyle(
                    fontSize: 11,
                    color: statusColor,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '按返回键或退回桌面时，无界面引擎与前台服务会持续驻留响应 TG 指令；从最近任务上滑清理后，看门狗将在约 2.5 秒内尝试自愈拉起。',
            style: TextStyle(
              fontSize: 12.5,
              color: tokens.textSecondary,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: _togglingKeepAlive
                    ? null
                    : _toggleBackgroundKeepAlive,
                icon: _togglingKeepAlive
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(
                        running
                            ? Icons.stop_circle_outlined
                            : Icons.play_circle_outline,
                        size: 16,
                      ),
                label: Text(running ? '停止后台常驻' : '立即启动常驻'),
              ),
              if (!_ignoringBatteryOptimizations)
                FilledButton.tonalIcon(
                  onPressed: _requestBatteryUnrestricted,
                  icon: const Icon(Icons.battery_saver_outlined, size: 16),
                  label: const Text('开启省电无限制（推荐）'),
                )
              else
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: tokens.semanticPillDecoration(
                    tokens.secondary,
                    radius: tokens.smallRadius,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.check_circle_rounded,
                        size: 15,
                        color: tokens.secondary,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        '省电策略：无限制',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: tokens.secondary,
                        ),
                      ),
                    ],
                  ),
                ),
              if (!_canScheduleExactAlarms)
                OutlinedButton.icon(
                  onPressed: _requestExactAlarmAccess,
                  icon: const Icon(Icons.alarm_on_outlined, size: 16),
                  label: const Text('授权精确闹钟自愈'),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '国产系统提示（澎湃 HyperOS / MIUI / ColorOS 等）：建议同时在系统设置开启「自启动」，并在最近任务界面下拉卡片加锁，可防止系统深度清理断网。',
            style: TextStyle(
              fontSize: 11.5,
              color: tokens.textTertiary,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildHistorySlivers(AppLocalizations l10n) {
    final tokens = PilotThemeTokens.of(context);
    final headerActions = <Widget>[
      IconButton(
        onPressed: _refreshHistory,
        tooltip: '刷新记录',
        icon: const Icon(Icons.refresh_rounded, size: 20),
      ),
      if (_history.isNotEmpty)
        IconButton(
          onPressed: _clearAllHistory,
          tooltip: '清空记录',
          icon: Icon(
            Icons.delete_sweep_outlined,
            size: 20,
            color: tokens.danger,
          ),
        ),
    ];

    if (!_historyExpanded || _history.isEmpty) {
      return [
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverToBoxAdapter(
            child: _buildCollapsibleCard(
              title: '历史短信转发记录 (${_history.length})',
              icon: Icons.history_edu_rounded,
              tone: tokens.cyan,
              expanded: _historyExpanded,
              onToggle: () =>
                  setState(() => _historyExpanded = !_historyExpanded),
              subtitle: _deliveryLabel(l10n),
              actions: headerActions,
              children: [
                PilotEmptyState(
                  compact: true,
                  icon: Icons.mark_email_read_outlined,
                  tone: tokens.cyan,
                  title: '暂无短信转发记录',
                  subtitle: '收到新短信或发送测试消息后，此处会显示完整内容、发件号码与接收卡槽。',
                ),
              ],
            ),
          ),
        ),
      ];
    }

    final visibleCount = min(_history.length, _historyVisibleLimit);
    final remainingCount = _history.length - visibleCount;

    return [
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        sliver: SliverToBoxAdapter(
          child: Container(
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: BorderRadius.vertical(
                top: Radius.circular(tokens.cardRadius),
              ),
              border: Border.all(color: tokens.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: () =>
                        setState(() => _historyExpanded = !_historyExpanded),
                    borderRadius: BorderRadius.vertical(
                      top: Radius.circular(tokens.cardRadius),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
                      child: Row(
                        children: [
                          PilotIconBox(
                            icon: Icons.history_edu_rounded,
                            tone: tokens.cyan,
                            size: 34,
                            iconSize: 17,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '历史短信转发记录 (${_history.length})',
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w700,
                                    color: tokens.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 1),
                                Text(
                                  _deliveryLabel(l10n),
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: tokens.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          ...headerActions,
                          Icon(
                            Icons.expand_less_rounded,
                            color: tokens.textSecondary,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Divider(height: 1, color: tokens.borderSubtle),
              ],
            ),
          ),
        ),
      ),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        sliver: SliverList.builder(
          itemCount: visibleCount,
          itemBuilder: (context, index) =>
              _buildHistorySliverRow(tokens, index),
        ),
      ),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        sliver: SliverToBoxAdapter(
          child: ClipRect(
            child: Transform.translate(
              offset: const Offset(0, -1),
              child: Container(
                padding: EdgeInsets.fromLTRB(
                  16,
                  remainingCount > 0 ? 11 : 1,
                  16,
                  16,
                ),
                decoration: BoxDecoration(
                  color: tokens.surface,
                  borderRadius: BorderRadius.vertical(
                    bottom: Radius.circular(tokens.cardRadius),
                  ),
                  border: Border.all(color: tokens.border),
                ),
                child: remainingCount > 0
                    ? Center(
                        child: OutlinedButton.icon(
                          onPressed: () => setState(
                            () => _historyVisibleLimit += _historyPageStep,
                          ),
                          icon: const Icon(Icons.expand_more_rounded, size: 18),
                          label: Text('加载更多记录（剩余 $remainingCount 条）'),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      ),
    ];
  }

  Widget _buildHistorySliverRow(PilotThemeTokens tokens, int index) {
    final item = _history[index];
    final slotLabel = item.slotIndex != null
        ? 'SIM ${item.slotIndex! + 1}'
        : null;
    final originParts = <String>[?slotLabel, ?item.carrierName];
    final originText = originParts.isEmpty ? '本机接收' : originParts.join(' · ');
    final statusText = item.delivered
        ? '已转发 (${item.mode == SmsRelayMode.telegram
              ? "Telegram"
              : item.mode == SmsRelayMode.cfWorker
              ? "CF Worker"
              : "Webhook"})'
        : '失败 (${item.errorCode ?? "error"})';
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.surface,
        border: Border(
          left: BorderSide(color: tokens.border),
          right: BorderSide(color: tokens.border),
        ),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, index == 0 ? 14 : 10, 16, 0),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: tokens.cockpitSurface,
            borderRadius: BorderRadius.circular(tokens.mediumRadius),
            border: Border.all(
              color: item.delivered
                  ? tokens.borderSubtle
                  : tokens.danger.withValues(alpha: 0.45),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '发件人: ${item.sender}',
                      style: tokens.tabularStyle(
                        fontSize: 13,
                        weight: FontWeight.w700,
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2.5,
                    ),
                    decoration: tokens.semanticPillDecoration(
                      item.delivered ? tokens.success : tokens.danger,
                    ),
                    child: Text(
                      statusText,
                      style: TextStyle(
                        fontSize: 11,
                        color: item.delivered ? tokens.success : tokens.danger,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '$originText · ${_formatHistoryTime(item.receivedAtMillis)}',
                style: tokens.tabularStyle(
                  fontSize: 11.5,
                  color: tokens.textSecondary,
                ),
              ),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: tokens.surface,
                  borderRadius: BorderRadius.circular(tokens.smallRadius),
                  border: Border.all(color: tokens.borderSubtle),
                ),
                child: SelectableText(
                  item.body,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.45,
                    color: tokens.textPrimary,
                  ),
                ),
              ),
              Builder(
                builder: (_) {
                  final resolvedOtp =
                      (item.otp != null && item.otp!.trim().isNotEmpty)
                      ? item.otp!.trim()
                      : extractOtpCode(item.body);
                  if (resolvedOtp == null || resolvedOtp.isEmpty) {
                    return const SizedBox.shrink();
                  }
                  return Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: SplitKeycapOtpCabin(
                      otp: resolvedOtp,
                      receivedAtMillis: item.receivedAtMillis,
                    ),
                  );
                },
              ),
              const SizedBox(height: 6),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 4,
                children: [
                  if (!item.delivered)
                    TextButton.icon(
                      onPressed: () => _retryFailedHistory(id: item.id),
                      icon: const Icon(Icons.refresh, size: 16),
                      label: const Text('重发'),
                    ),
                  TextButton.icon(
                    onPressed: () {
                      unawaited(
                        Clipboard.setData(ClipboardData(text: item.body)),
                      );
                      unawaited(HapticFeedback.lightImpact());
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('已复制短信内容')),
                      );
                    },
                    icon: const Icon(Icons.copy_outlined, size: 16),
                    label: const Text('复制全文'),
                  ),
                  TextButton.icon(
                    onPressed: () => _deleteHistoryItem(item.id),
                    icon: Icon(
                      Icons.delete_outline,
                      size: 16,
                      color: tokens.danger,
                    ),
                    label: Text(
                      '删除',
                      style: TextStyle(color: tokens.danger),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRemoteOpsCard() {
    final theme = Theme.of(context);
    final gateway = RemoteGatewayService.instance;
    final apiUrl = gateway.apiUrl;
    return _buildCollapsibleCard(
      title: '远程下卡 / 切卡 / 删卡',
      icon: Icons.cloud_sync_rounded,
      tone: PilotThemeTokens.of(context).violet,
      expanded: _remoteOpsExpanded,
      onToggle: () => setState(() => _remoteOpsExpanded = !_remoteOpsExpanded),
      subtitle: gateway.isRunning
          ? '网关运行中 · ${apiUrl ?? "http://127.0.0.1:8787/"}'
          : '网关待命（保存上方配置后自动启动）',
      actions: [
        IconButton(
          onPressed: _loadingGatewayProfiles ? null : _loadGatewayProfiles,
          tooltip: '刷新卡内列表与网关状态',
          icon: _loadingGatewayProfiles
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.refresh_rounded, size: 20),
        ),
      ],
      children: [
        ListenableBuilder(
          listenable: AppSettings(),
          builder: (context, _) {
            final tokens = PilotThemeTokens.of(context);
            final l10n = AppLocalizations.of(context)!;
            final settings = AppSettings();
            final allowLan = settings.gatewayAllowLanHttp;
            return Container(
              margin: const EdgeInsets.only(top: 6, bottom: 4),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: tokens.cockpitSurface,
                borderRadius: BorderRadius.circular(tokens.mediumRadius),
                border: Border.all(
                  color: allowLan
                      ? tokens.warning.withValues(alpha: 0.45)
                      : tokens.borderSubtle,
                ),
              ),
              child: Row(
                children: [
                  PilotIconBox(
                    icon: allowLan ? Icons.lan_rounded : Icons.lan_outlined,
                    tone: allowLan ? tokens.warning : tokens.textSecondary,
                    size: 36,
                    iconSize: 18,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.gatewayAllowLanHttpTitle,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: tokens.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          allowLan
                              ? l10n.gatewayAllowLanHttpOnSubtitle
                              : l10n.gatewayAllowLanHttpOffSubtitle,
                          style: TextStyle(
                            fontSize: 12,
                            color: allowLan
                                ? tokens.warning
                                : tokens.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  PilotSwitch(
                    value: allowLan,
                    semanticLabel: l10n.gatewayAllowLanHttpTitle,
                    onChanged: (val) async {
                      try {
                        await settings.setGatewayAllowLanHttp(val);
                        await RemoteGatewayService.instance
                            .refreshNetworkBinding();
                        if (!context.mounted) return;
                        setState(() {});
                        final boundLabel =
                            RemoteGatewayService.instance.apiUrl ??
                            (val ? 'LAN HTTP' : '127.0.0.1 / Tailscale');
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              l10n.gatewayLanBindUpdatedToast(boundLabel),
                            ),
                          ),
                        );
                      } catch (e, st) {
                        logSwallowed(_log, 'toggleGatewayAllowLanHttp', e, st);
                        await settings.setGatewayAllowLanHttp(!val);
                        if (!context.mounted) return;
                        setState(() {});
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('切换局域网监听失败，已恢复原绑定状态'),
                          ),
                        );
                      }
                    },
                  ),
                ],
              ),
            );
          },
        ),
        if (apiUrl != null || (_gatewayApiToken?.isNotEmpty ?? false)) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (apiUrl != null)
                OutlinedButton.icon(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: apiUrl));
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('已复制 Web 面板地址: $apiUrl')),
                    );
                  },
                  icon: const Icon(Icons.link, size: 16),
                  label: const Text('复制 Web 面板地址'),
                ),
              if (_gatewayApiToken != null && _gatewayApiToken!.isNotEmpty)
                OutlinedButton.icon(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: _gatewayApiToken!));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('已复制 Web Bearer Token')),
                    );
                  },
                  icon: const Icon(Icons.key_outlined, size: 16),
                  label: const Text('复制 Web Token'),
                ),
            ],
          ),
        ],
            const Divider(height: 24),
            Text(
              '远程 / 快捷下卡 (Download eSIM)',
              style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 10),
            PilotLabeledField(
              label: 'LPA 激活码 (LPA:1\$smdp.address\$matchingId)',
              child: TextField(
                controller: _activationCodeController,
                enabled: !_downloadingProfile,
                autocorrect: false,
                style: PilotThemeTokens.of(context).monoStyle(fontSize: 13),
                decoration: const InputDecoration(
                  hintText: 'LPA:1\$rsp.truphone.com\$QRF-SPEEDTEST',
                ),
              ),
            ),
            const SizedBox(height: 10),
            PilotLabeledField(
              label: '确认码 Confirmation Code（选填）',
              child: TextField(
                controller: _confirmationCodeController,
                enabled: !_downloadingProfile,
                autocorrect: false,
                style: PilotThemeTokens.of(context).monoStyle(fontSize: 13),
                decoration: const InputDecoration(
                  hintText: '无确认码可留空',
                ),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: _downloadingProfile ? null : _downloadProfileFromUi,
                  icon: _downloadingProfile
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.download_outlined),
                  label: const Text('立即下载安装 eSIM'),
                ),
                FilledButton.tonalIcon(
                  onPressed: _downloadingProfile
                      ? null
                      : () {
                          _activationCodeController.text =
                              'LPA:1\$rsp.truphone.com\$QRF-SPEEDTEST';
                          _downloadProfileFromUi(
                            overrideCode: 'LPA:1\$rsp.truphone.com\$QRF-SPEEDTEST',
                          );
                        },
                  icon: const Icon(Icons.rocket_launch_outlined),
                  label: const Text('一键下载 Speedtest 公开测试 eSIM'),
                ),
                OutlinedButton.icon(
                  onPressed: _downloadingProfile
                      ? null
                      : () {
                          _activationCodeController.text =
                              'LPA:1\$rsp.truphone.com\$QRF-SPEEDTEST';
                        },
                  icon: const Icon(Icons.edit_note_outlined),
                  label: const Text('填入 Speedtest 激活码'),
                ),
              ],
            ),
            if (_remoteOpStatus != null) ...[
              const SizedBox(height: 10),
              Builder(
                builder: (context) {
                  final tokens = PilotThemeTokens.of(context);
                  return Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: tokens.cockpitSurface,
                      borderRadius: BorderRadius.circular(tokens.smallRadius),
                      border: Border.all(color: tokens.borderSubtle),
                    ),
                    child: Text(
                      _remoteOpStatus!,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: tokens.textSecondary,
                      ),
                    ),
                  );
                },
              ),
            ],
            const Divider(height: 24),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '卡内 Profile 列表与安全删卡 (${_gatewayProfiles.length})',
                    style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                TextButton.icon(
                  onPressed: _loadingGatewayProfiles ? null : _loadGatewayProfiles,
                  icon: const Icon(Icons.sim_card_outlined, size: 16),
                  label: const Text('读取卡内列表'),
                ),
              ],
            ),
            if (_gatewayDefaultProfile != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  '当前默认回滚主卡: $_gatewayDefaultProfile',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: PilotThemeTokens.of(context).primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            if (_gatewayProfiles.isEmpty)
              Text(
                '点击右上角“读取卡内列表”加载当前 eUICC 中的所有 Profile（也可直接在 Telegram 发送 /list、/download、/delete 操作）。',
                style: TextStyle(
                  fontSize: 12,
                  color: PilotThemeTokens.of(context).textSecondary,
                ),
              )
            else
              Column(
                children: [
                  for (var index = 0; index < _gatewayProfiles.length; index++) ...[
                    if (index > 0) const SizedBox(height: 8),
                    Builder(
                      builder: (context) {
                        final tokens = PilotThemeTokens.of(context);
                        final p = _gatewayProfiles[index];
                        final iccid = '${p['iccid'] ?? ''}';
                        final alias = '${p['alias'] ?? iccid}';
                        final suffix = '${p['iccidSuffix'] ?? ''}';
                        final active = p['enabled'] == true;
                        return Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: active
                                ? tokens.surfaceActive
                                : tokens.cockpitSurface,
                            borderRadius: BorderRadius.circular(
                              tokens.mediumRadius,
                            ),
                            border: Border.all(
                              color: active
                                  ? tokens.borderActive
                                  : tokens.borderSubtle,
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Icon(
                                          active
                                              ? Icons.check_circle_rounded
                                              : Icons
                                                    .radio_button_unchecked_rounded,
                                          size: 15,
                                          color: active
                                              ? tokens.secondary
                                              : tokens.textSecondary,
                                        ),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: Text(
                                            '[${index + 1}] $alias',
                                            style: TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w600,
                                              color: tokens.textPrimary,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    Text(
                                      '尾号 $suffix · ${active ? "当前激活中" : "未启用"}',
                                      style: tokens.tabularStyle(
                                        fontSize: 12,
                                        color: tokens.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (active)
                                OutlinedButton(
                                  onPressed: _runningCardOp
                                      ? null
                                      : _setDefaultFromUi,
                                  child: const Text('设为主卡'),
                                )
                              else ...[
                                OutlinedButton(
                                  onPressed: _runningCardOp
                                      ? null
                                      : () => _switchProfileFromUi(iccid, alias),
                                  child: const Text('启用'),
                                ),
                                const SizedBox(width: 6),
                                IconButton(
                                  tooltip: '删除此卡片（二步确认）',
                                  onPressed: _runningCardOp
                                      ? null
                                      : () => _deleteProfileFromUi(iccid, alias),
                                  icon: Icon(
                                    Icons.delete_forever_outlined,
                                    color: tokens.danger,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        );
                      },
                    ),
                  ],
                ],
              ),
            const Divider(height: 24),
            Text(
              'Telegram 远程下卡 / 删卡 / 切卡指令（点击可复制）：',
              style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final cmd in const [
                  ('/help', '帮助菜单 (/help)'),
                  ('/list', '查卡列表 (/list)'),
                  ('/status', '基带状态 (/status)'),
                  ('/use 1', '切卡 (/use <序号>)'),
                  ('/back', '切回主卡 (/back)'),
                  ('/default', '设为主卡 (/default)'),
                  ('/download LPA:1\$', '远程下卡 (/download)'),
                  ('/download_test', '下测试卡 (/download_test)'),
                  ('/delete 2', '远程删卡 (/delete <序号>)'),
                ])
                  ActionChip(
                    label: Text(cmd.$2, style: theme.textTheme.labelSmall),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: cmd.$1));
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('已复制 Telegram 指令: ${cmd.$1}')),
                      );
                    },
                  ),
              ],
            ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);
    final screenWidth = MediaQuery.sizeOf(context).width;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final bottomPad =
        (widget.embeddedInHub && screenWidth < 840 ? 96.0 : 20.0) +
        bottomInset;
    const modesOrder = <String>[
      SmsRelayMode.telegram,
      SmsRelayMode.cfWorker,
      SmsRelayMode.webhook,
    ];
    final selectedModeIdx = modesOrder.indexOf(_mode).clamp(0, 2);

    final listBody = RefreshIndicator(
      onRefresh: _load,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              16,
              14,
              16,
              (_loading || !_available) ? bottomPad : 12,
            ),
            sliver: SliverList.list(
              children: [
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    color: tokens.cockpitSurface,
                    borderRadius: BorderRadius.circular(tokens.mediumRadius),
                    border: Border.all(color: tokens.borderSubtle),
                  ),
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(tokens.mediumRadius),
                      onTap: () {
                        showGeneralDialog<void>(
                          context: context,
                          barrierDismissible: true,
                          barrierLabel: l10n.close,
                          barrierColor: tokens.scrim,
                          transitionDuration: PilotThemeTokens.motionDuration(
                            context,
                          ),
                          pageBuilder: (dialogCtx, _, _) {
                            final dTokens = PilotThemeTokens.of(dialogCtx);
                            return SimpleDialogContainer(
                              title: l10n.smsRelayTitle,
                              primaryActionLabel: l10n.close,
                              onPrimaryAction: () => Navigator.pop(dialogCtx),
                              child: Padding(
                                padding: const EdgeInsets.all(18),
                                child: Text(
                                  l10n.smsRelayPrivacy,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    height: 1.5,
                                    color: dTokens.textSecondary,
                                  ),
                                ),
                              ),
                            );
                          },
                        );
                      },
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 44),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.info_outline_rounded,
                                size: 17,
                                color: tokens.textSecondary,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  Localizations.localeOf(
                                        context,
                                      ).languageCode.startsWith('zh')
                                      ? '转发仅将短信发往你自行配置的目标端'
                                      : l10n.smsRelayPrivacy,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: tokens.textSecondary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                Localizations.localeOf(
                                      context,
                                    ).languageCode.startsWith('zh')
                                    ? '隐私说明'
                                    : 'Details',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: tokens.primary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                if (_loading)
                  const Column(
                    children: [
                      PilotSkeletonCard(lines: 3),
                      PilotSkeletonCard(lines: 2),
                      PilotSkeletonCard(lines: 2),
                    ],
                  )
                else if (!_available)
                  _buildUnavailableCard(l10n)
                else ...[
                  if (!_permissionGranted) ...[
                    _buildPermissionCard(l10n),
                    const SizedBox(height: 12),
                  ],
                  _buildCardContainer(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildSwitchRow(
                          title: l10n.smsRelayForwardingEnabled,
                          value: _enabled,
                          onChanged: _onEnabledChanged,
                        ),
                        const SizedBox(height: 12),
                        PilotLabeledField(
                          label: l10n.smsRelayDestination,
                          child: PilotSegmentedBar(
                            compact: true,
                            selectedIndex: selectedModeIdx,
                            onChanged: (idx) {
                              if (!_saving) _onModeChanged(modesOrder[idx]);
                            },
                            items: [
                              PilotSegmentItem(
                                label: 'Telegram',
                                icon: Icons.send_rounded,
                                showLiveDot:
                                    _telegramTokenConfigured &&
                                    (_savedChatId?.isNotEmpty ?? false),
                              ),
                              PilotSegmentItem(
                                label: 'CF 隧道',
                                icon: Icons.shield_rounded,
                                showLiveDot:
                                    _cfTokenConfigured &&
                                    (_savedCfEndpoint?.isNotEmpty ?? false) &&
                                    (_savedCfChannelId?.isNotEmpty ?? false),
                              ),
                              PilotSegmentItem(
                                label: 'Webhook',
                                icon: Icons.webhook_rounded,
                                showLiveDot:
                                    _webhookTokenConfigured &&
                                    (_savedWebhookEndpoint?.isNotEmpty ?? false),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        _buildDualDeliveryBanner(),
                        if (_mode == SmsRelayMode.webhook) ...[
                          const SizedBox(height: 12),
                          PilotLabeledField(
                            label: l10n.smsRelayEndpoint,
                            child: TextField(
                              controller: _endpointController,
                              keyboardType: TextInputType.url,
                              autocorrect: false,
                              textInputAction: TextInputAction.next,
                              decoration: InputDecoration(
                                hintText: l10n.smsRelayEndpointHint,
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                        ] else if (_mode == SmsRelayMode.cfWorker) ...[
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: tokens.cockpitSurface,
                              borderRadius: BorderRadius.circular(
                                tokens.mediumRadius,
                              ),
                              border: Border.all(color: tokens.borderSubtle),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(
                                  Icons.shield_outlined,
                                  color: tokens.primary,
                                  size: 19,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    '端到端零知识加密：短信由手机本地 AES-256-GCM 加密，CF Worker 仅作盲中继。任意电脑/手机浏览器打开专属看板链接即可解密接码。',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      height: 1.45,
                                      color: tokens.textSecondary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                          PilotLabeledField(
                            label: 'Cloudflare Worker 节点地址',
                            child: TextField(
                              controller: _endpointController,
                              keyboardType: TextInputType.url,
                              autocorrect: false,
                              decoration: const InputDecoration(
                                hintText: 'https://sms-kv.758777.xyz',
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                    PilotAdaptiveRow(
                      minWidth: 320,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      flexes: const [68, 32],
                      children: [
                        PilotLabeledField(
                          label: '通道 ID (Channel ID)',
                          child: TextField(
                            controller: _cfChannelController,
                            style: tokens.tabularStyle(
                              fontSize: 13.5,
                              color: tokens.textPrimary,
                            ),
                            decoration: const InputDecoration(
                              hintText: '如: ch_abc12345',
                            ),
                          ),
                        ),
                        SizedBox(
                          height: 45,
                          child: FilledButton.tonal(
                            onPressed: _saving ? null : _generateRandomChannel,
                            child: const Text(
                              '随机生成',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                  ] else ...[
                    const SizedBox(height: 10),
                    Text(
                      l10n.smsRelayTelegramSetupHelp,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.45,
                        color: tokens.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  PilotAdaptiveRow(
                    minWidth: 320,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    flexes: _mode == SmsRelayMode.cfWorker
                        ? const [68, 32]
                        : const [100],
                    children: [
                      PilotLabeledField(
                        label: _mode == SmsRelayMode.telegram
                            ? l10n.smsRelayBotToken
                            : _mode == SmsRelayMode.cfWorker
                                ? '隧道加密密钥 (AES-256 Secret Key)'
                                : l10n.smsRelayToken,
                        child: TextField(
                          controller: _tokenController,
                          obscureText: true,
                          autocorrect: false,
                          enableSuggestions: false,
                          textInputAction: TextInputAction.done,
                          decoration: InputDecoration(
                            hintText: _tokenConfigured
                                ? (_mode == SmsRelayMode.cfWorker
                                      ? '已加密保存，留空保持原密钥'
                                      : l10n.smsRelayTokenHint)
                                : null,
                          ),
                        ),
                      ),
                      if (_mode == SmsRelayMode.cfWorker)
                        SizedBox(
                          height: 45,
                          child: FilledButton.tonal(
                            onPressed: _saving ? null : _generateRandomSecret,
                            child: const Text(
                              '生成密钥',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (_tokenConfigured) ...[
                    const SizedBox(height: 6),
                    Text(
                      _mode == SmsRelayMode.telegram
                          ? l10n.smsRelayTelegramTokenStored
                          : _mode == SmsRelayMode.cfWorker
                              ? '隧道加密密钥已使用 Android Keystore 硬件安全模块加密存储。'
                              : l10n.smsRelayTokenStored,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                  if (_mode == SmsRelayMode.cfWorker) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: tokens.cockpitSurface,
                        borderRadius: BorderRadius.circular(tokens.mediumRadius),
                        border: Border.all(color: tokens.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                Icons.link_rounded,
                                color: tokens.primary,
                                size: 19,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                '网页专属接码看板链接',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: tokens.textPrimary,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _getLiveWebUrl(masked: true),
                            style: tokens.monoStyle(
                              fontSize: 12,
                              color: tokens.primary,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              OutlinedButton.icon(
                                icon: const Icon(Icons.copy_rounded, size: 16),
                                label: const Text('复制链接'),
                                onPressed: () {
                                  Clipboard.setData(
                                    ClipboardData(text: _getLiveWebUrl()),
                                  );
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('接码看板专属链接已复制到剪贴板！'),
                                    ),
                                  );
                                },
                              ),
                              OutlinedButton.icon(
                                icon: const Icon(
                                  Icons.open_in_browser_rounded,
                                  size: 16,
                                ),
                                label: const Text('打开看板'),
                                onPressed: () async {
                                  final uri = Uri.tryParse(_getLiveWebUrl());
                                  if (uri == null || !uri.hasScheme) return;
                                  await launchUrl(
                                    uri,
                                    mode: LaunchMode.externalApplication,
                                  );
                                },
                              ),
                              OutlinedButton.icon(
                                icon: _testingCfWorker
                                    ? const SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(Icons.send_rounded, size: 16),
                                label: const Text('测试通道'),
                                onPressed:
                                    _saving ||
                                        _testingCfWorker ||
                                        (!_cfTokenConfigured &&
                                            _tokenController.text
                                                .trim()
                                                .isEmpty)
                                    ? null
                                    : _testCfWorker,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (_mode == SmsRelayMode.telegram) ...[
                    const SizedBox(height: 12),
                    PilotAdaptiveRow(
                      minWidth: 330,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      flexes: const [64, 36],
                      children: [
                        PilotLabeledField(
                          label: l10n.smsRelayPrivateChat,
                          child: TextField(
                            controller: _chatIdController,
                            readOnly: _saving,
                            keyboardType:
                                const TextInputType.numberWithOptions(
                                  signed: true,
                                ),
                            autocorrect: false,
                            style: tokens.tabularStyle(
                              fontSize: 13.5,
                              color: tokens.textPrimary,
                            ),
                            decoration: const InputDecoration(
                              hintText: '如 123456789',
                            ),
                          ),
                        ),
                        SizedBox(
                          height: 45,
                          child: OutlinedButton.icon(
                            onPressed: _saving || _discoveringChat
                                ? null
                                : _discoverTelegramChat,
                            icon: _discoveringChat
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(
                                    Icons.person_search_outlined,
                                    size: 17,
                                  ),
                            label: Text(
                              l10n.smsRelayFindPrivateChat,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        onPressed:
                            _saving ||
                                _testingTelegram ||
                                !_telegramTokenConfigured ||
                                _chatIdController.text.isEmpty
                            ? null
                            : _testTelegram,
                        icon: _testingTelegram
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.send_outlined, size: 17),
                        label: Text(l10n.smsRelayTestTelegram),
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 46,
                          child: FilledButton.icon(
                            onPressed: _saving ? null : _save,
                            icon: _saving
                                ? SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: tokens.switchThumbOn,
                                    ),
                                  )
                                : const Icon(Icons.save_outlined, size: 18),
                            label: Text(l10n.smsRelaySave),
                          ),
                        ),
                      ),
                      if (_tokenConfigured) ...[
                        const SizedBox(width: 8),
                        IconButton(
                          tooltip: l10n.smsRelayForgetToken,
                          onPressed: _saving ? null : _clearToken,
                          icon: Icon(
                            Icons.delete_outline,
                            color: tokens.danger,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              _buildCardContainer(
                color: tokens.danger.withValues(
                  alpha: tokens.isDark ? 0.14 : 0.08,
                ),
                borderColor: tokens.danger.withValues(alpha: 0.4),
                child: Text(
                  _errorMessage(l10n),
                  style: TextStyle(color: tokens.danger, fontSize: 13),
                ),
              ),
            ],
            const SizedBox(height: 12),
            _buildKeepAliveCard(),
          ],
        ],
            ),
          ),
          if (!_loading && _available) ...[
            ..._buildHistorySlivers(l10n),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, bottomPad),
              sliver: SliverList.list(
                children: [
                  _buildLinkageCard(),
                  const SizedBox(height: 12),
                  _buildRemoteOpsCard(),
                ],
              ),
            ),
          ],
        ],
      ),
    );

    if (widget.embeddedInHub) {
      return listBody;
    }

    return StyledHeaderScaffold(
      title: l10n.smsRelayTitle,
      subtitle: l10n.smsRelaySubtitle,
      showBackButton: ModalRoute.of(context)?.canPop ?? false,
      actions: [
        IconButton(
          onPressed: _loading ? null : _load,
          tooltip: l10n.refresh,
          icon: const Icon(Icons.refresh),
        ),
      ],
      body: listBody,
    );
  }
}
