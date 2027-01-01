import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../adapter/euicc_adapter.dart';
import '../l10n/app_localizations.dart';
import '../logic/profile_manager.dart';
import '../models/euicc_profile.dart';
import '../services/card_ledger_service.dart';
import '../services/notification_service.dart';
import '../services/smds_discovery_service.dart';
import '../services/transfer_downloader.dart';
import '../settings/app_settings.dart';
import '../theme/pilot_theme_tokens.dart';
import '../ts43/entitlement.dart';
import '../ts43/enums.dart';
import '../ts43/errors.dart';
import '../ts43/sim/identity.dart';
import '../ts43/source_sim_channel.dart';
import '../ts43/ts43_client.dart';
import '../ts43/types.dart';
import '../ts43/websheet.dart';
import '../utils/foreground_card_session.dart';
import '../utils/imei_codec.dart';
import '../utils/swallowed_error.dart';
import '../widgets/common/loading_spinner.dart';
import '../widgets/common/pilot_visuals.dart';
import '../widgets/common/simple_dialog_container.dart';
import '../widgets/styled_header_scaffold.dart';

/// Multi-step Titanium wizard driving a TS.43 carrier-managed eSIM transfer of
/// an eligible (enabled) source profile onto the managed eUICC.
class EsimTransferPage extends StatefulWidget {
  final ProfileManager manager;
  final Adapter adapter;
  final Reader reader;
  final EuiccProfile profile;

  const EsimTransferPage({
    super.key,
    required this.manager,
    required this.adapter,
    required this.reader,
    required this.profile,
  });

  @override
  State<EsimTransferPage> createState() => _EsimTransferPageState();
}

enum _Phase { working, terminalSuccess, terminalInfo, error }

class _EsimTransferPageState extends State<EsimTransferPage> {
  static final Logger _log = Logger('EsimTransferPage');

  _Phase _phase = _Phase.working;
  String _status = '';
  String? _message;
  String? _error;
  double? _progress;
  int _activeStep = 0; // 0..3

  SourceSimChannel? _source;
  Ts43Client? _client;
  Identity? _identity;
  bool _holdsCardSession = false;

  void _setHoldsCardSession(bool hold) {
    if (_holdsCardSession == hold) return;
    _holdsCardSession = hold;
    if (hold) {
      ForegroundCardSession.begin();
    } else {
      ForegroundCardSession.end();
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  @override
  void dispose() {
    _client?.dispose();
    _source?.dispose();
    _setHoldsCardSession(false);
    super.dispose();
  }

  AppLocalizations get _l10n => AppLocalizations.of(context)!;

  void _setStatus(String s, {double? progress, int? step}) {
    if (!mounted) return;
    setState(() {
      _status = s;
      _progress = progress;
      if (step != null) _activeStep = step;
    });
  }

  Future<void> _run() async {
    _setHoldsCardSession(true);
    try {
      // 1. Ensure the source profile is enabled and read the target EID.
      _setStatus(_l10n.transferEnablingSource, step: 0);
      String? targetEid;
      var refreshRequested = false;
      await widget.adapter.runExclusive(() async {
        await widget.adapter.connect(widget.reader);
        final session = await widget.manager.openSession();
        try {
          if (!widget.profile.enabled) {
            refreshRequested = await widget.manager.enableProfile(
              widget.profile.rawIccid,
              useChannel: session,
            );
          }
          try {
            targetEid = await widget.manager.getEid(useChannel: session);
          } catch (e) {
            _log.warning('Failed to read target EID: $e');
          }
        } finally {
          await session.close();
        }
      });
      if (refreshRequested) {
        await widget.adapter.proactiveRefresh();
      }
      if (!mounted) return;

      // 2. Read the source SIM identity over its USIM applet.
      _setStatus(_l10n.transferReadingSource, step: 1);
      _source = SourceSimChannel(widget.adapter);
      try {
        _identity = await _source!.probe();
      } on SourceSimUnavailable catch (e) {
        _log.warning('Source SIM unavailable: $e');
        if (mounted) _terminalError(_l10n.transferIneligibleReader);
        return;
      }
      if (!mounted) return;

      // 3. Discover the carrier entitlement configuration.
      _setStatus(_l10n.transferCheckingEligibility, step: 2);
      Entitlement entitlement;
      try {
        entitlement = await Ts43EntitlementDb.discover(
          _identity!,
          SimType.esim,
        );
      } on EntitlementException catch (e) {
        _log.warning('Entitlement discovery failed: $e');
        if (mounted) _terminalError(_l10n.transferNoEntitlement);
        return;
      }
      if (!mounted) return;

      // 4. Build the target device + TS.43 client.
      final imeiBytes = await AppSettings().getImei();
      if (!mounted) return;
      final imei = imeiDigitsFromStoredBytes(imeiBytes);
      final target = Device(imei: imei, eid: targetEid ?? '');
      final source = Device(
        imei: imei,
        iccid: _identity!.iccid,
        eid: targetEid ?? '',
      );

      _client = Ts43Client(
        Ts43Config(
          entitlement: entitlement,
          source: Endpoint(channel: _source, device: source),
          target: Endpoint(device: target),
          appVersion: '1',
        ),
      );

      // 5. Run the transfer state machine.
      _setStatus(_l10n.transferContactingCarrier, step: 3);
      var result = await _client!.transfer();
      if (!mounted) return;
      await _drive(result);
    } catch (e, st) {
      _log.severe('Transfer failed: $e', e, st);
      if (mounted) _terminalError(_l10n.transferFailed(e.toString()));
    } finally {
      _setHoldsCardSession(false);
    }
  }

  Future<void> _drive(Ts43Result result) async {
    while (mounted) {
      switch (result.state) {
        case Ts43State.done:
          _terminalSuccess();
          return;
        case Ts43State.dismissed:
          _terminalInfo(_l10n.transferDismissed);
          return;
        case Ts43State.pendingActivation:
          _terminalInfo(_l10n.transferPendingActivation);
          return;
        case Ts43State.pendingUserInput:
          final event = result.event as UserInputEvent;
          final answer = await _askUserInput(event.message);
          if (answer == null || !mounted) return;
          _setStatus(_l10n.transferContactingCarrier, step: 3);
          result = await _client!.continueFlow(
            result,
            ContinueRequest(userInput: answer),
          );
          break;
        case Ts43State.pendingWebsheet:
          final event = result.event as WebsheetEvent;
          final ws = await _openWebsheet(event.websheet);
          if (ws == null || !mounted) return;
          _setStatus(_l10n.transferContactingCarrier, step: 3);
          result = await _client!.continueFlow(
            result,
            ContinueRequest(websheet: ws),
          );
          break;
        case Ts43State.pendingSourceProfileDeletion:
          final event = result.event as SourceProfileDeletionEvent;
          final ok = await _deleteSourceProfile(event.iccid);
          if (!ok || !mounted) return;
          _setStatus(_l10n.transferContactingCarrier, step: 3);
          result = await _client!.continueFlow(
            result,
            const ContinueRequest(sourceProfileDeleted: true),
          );
          break;
        case Ts43State.pendingDownload:
          final iccid = await _downloadProfile(result.downloadConfig);
          if (!mounted) return;
          _setStatus(_l10n.transferContactingCarrier, step: 3);
          result = await _client!.completeActivation(
            result,
            ActivationResult(iccid: iccid ?? ''),
          );
          break;
        case Ts43State.pendingSmdsDiscovery:
          final iccid = await _smdsDiscoverAndDownload();
          if (iccid == null || !mounted) return;
          _setStatus(_l10n.transferContactingCarrier, step: 3);
          result = await _client!.completeActivation(
            result,
            ActivationResult(iccid: iccid),
          );
          break;
        case Ts43State.pendingDelayedDownload:
          final iccid = await _promptInstalledIccid();
          if (iccid == null || !mounted) return;
          _setStatus(_l10n.transferContactingCarrier, step: 3);
          result = await _client!.completeActivation(
            result,
            ActivationResult(iccid: iccid),
          );
          break;
        default:
          _terminalInfo(_l10n.transferPendingActivation);
          return;
      }
    }
  }

  Future<UserInputResult?> _askUserInput(Message message) async {
    final controller = TextEditingController();
    return showGeneralDialog<UserInputResult>(
      context: context,
      barrierDismissible: false,
      barrierLabel: _l10n.transferTitle,
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: PilotThemeTokens.motionDuration(context),
      pageBuilder: (ctx, anim1, anim2) {
        final tokens = PilotThemeTokens.of(ctx);
        return SimpleDialogContainer(
          title: message.title.isNotEmpty ? message.title : _l10n.transferTitle,
          secondaryActionLabel: message.rejectButton
              ? (message.rejectButtonLabel.isNotEmpty
                    ? message.rejectButtonLabel
                    : _l10n.transferReject)
              : null,
          onSecondaryAction: message.rejectButton
              ? () => Navigator.pop(
                  ctx,
                  const UserInputResult(button: MessageButton.rejected),
                )
              : null,
          primaryActionLabel: message.acceptButtonLabel.isNotEmpty
              ? message.acceptButtonLabel
              : _l10n.transferAccept,
          onPrimaryAction: () => Navigator.pop(
            ctx,
            UserInputResult(
              response: controller.text,
              button: MessageButton.accepted,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (message.text.isNotEmpty)
                  Text(
                    message.text,
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.5,
                      color: tokens.textSecondary,
                    ),
                  ),
                if (message.acceptFreeText) ...[
                  if (message.text.isNotEmpty) const SizedBox(height: 12),
                  TextField(
                    controller: controller,
                    decoration: InputDecoration(
                      hintText: message.acceptFreeTextHint,
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    ).whenComplete(
      () => Future<void>.delayed(
        const Duration(milliseconds: 350),
        controller.dispose,
      ),
    );
  }

  Future<WebsheetResult?> _openWebsheet(Websheet websheet) async {
    return Navigator.push<WebsheetResult>(
      context,
      MaterialPageRoute(builder: (_) => _WebsheetPage(websheet: websheet)),
    );
  }

  Future<bool> _deleteSourceProfile(String iccid) async {
    List<BoundServiceEntry> boundServices = const [];
    var bindingReadFailed = false;
    try {
      boundServices = await CardLedgerService().listBindingsForIccid(iccid);
    } catch (e, st) {
      bindingReadFailed = true;
      logSwallowed(_log, 'listBindingsForIccid_transferDelete', e, st);
    }
    if (!mounted) return false;

    final String? bindingWarning = bindingReadFailed
        ? '防误删提醒：当前无法读取「服务绑定台账」，请人工确认该源卡关联的重要账号均已迁移或可在新卡接收验证码后再删除！'
        : (boundServices.isEmpty
              ? null
              : '防误删警告：该源卡在「服务绑定台账」中登记了 ${boundServices.length} 个重要服务：\n'
                    '${boundServices.map((b) => '• ${b.serviceName}${b.accountHint != null ? ' (${b.accountHint})' : ''}').join('\n')}\n\n'
                    '请确认目标新卡已正常驻网并可接收验证码后再删除源卡！');
    final baseBody = _l10n.transferDeleteSourceBody(iccid);
    final promptBody = bindingWarning == null
        ? baseBody
        : '$bindingWarning\n\n$baseBody';

    final confirmed = await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: false,
      barrierLabel: _l10n.transferClose,
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: PilotThemeTokens.motionDuration(context),
      pageBuilder: (ctx, anim1, anim2) {
        final tokens = PilotThemeTokens.of(ctx);
        return SimpleDialogContainer(
          title: boundServices.isNotEmpty
              ? '该源卡已绑定重要服务'
              : _l10n.transferDeleteSourceTitle,
          secondaryActionLabel: _l10n.transferClose,
          onSecondaryAction: () => Navigator.pop(ctx, false),
          primaryActionLabel: _l10n.transferDeleteSourceConfirm,
          isPrimaryDestructive: true,
          onPrimaryAction: () => Navigator.pop(ctx, true),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Text(
              promptBody,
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
    if (confirmed != true || !mounted) return false;

    final secondConfirmed = await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: false,
      barrierLabel: _l10n.transferClose,
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: PilotThemeTokens.motionDuration(context),
      pageBuilder: (ctx, anim1, anim2) {
        final tokens = PilotThemeTokens.of(ctx);
        return SimpleDialogContainer(
          title: _l10n.transferDeleteSourceTitle,
          secondaryActionLabel: _l10n.transferDeleteSourceConfirm,
          isSecondaryDestructive: true,
          onSecondaryAction: () => Navigator.pop(ctx, true),
          primaryActionLabel: _l10n.transferClose,
          isPrimaryDestructive: false,
          onPrimaryAction: () => Navigator.pop(ctx, false),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Text(
              promptBody,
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
    if (secondConfirmed != true) return false;

    await _source?.dispose();
    if (!mounted) return false;
    _setStatus(_l10n.transferEnablingSource);
    await widget.adapter.runExclusive(() async {
      await widget.adapter.connect(widget.reader);
      final session = await widget.manager.openSession();
      try {
        try {
          await widget.manager.disableProfile(iccid, useChannel: session);
        } catch (e, st) {
          logSwallowed(_log, 'disableSourceBeforeDelete', e, st);
        }
        await widget.manager.deleteProfile(iccid, useChannel: session);
        final settings = AppSettings();
        if (settings.isAnyNotificationProcessingEnabled) {
          try {
            await NotificationService().processPendingNotifications(
              widget.manager,
              session,
              autoSendInstall: settings.notifAutoSendInstall,
              autoRemoveInstall: settings.notifAutoRemoveInstall,
              autoSendEnable: settings.notifAutoSendEnable,
              autoRemoveEnable: settings.notifAutoRemoveEnable,
              deleteWithoutSendingEnable:
                  settings.notifDeleteWithoutSendingEnable,
              autoSendDisable: settings.notifAutoSendDisable,
              autoRemoveDisable: settings.notifAutoRemoveDisable,
              deleteWithoutSendingDisable:
                  settings.notifDeleteWithoutSendingDisable,
              autoSendDelete: settings.notifAutoSendDelete,
              autoRemoveDelete: settings.notifAutoRemoveDelete,
            );
          } catch (e, st) {
            logSwallowed(_log, 'processNotificationsAfterTransferDelete', e, st);
          }
        }
      } finally {
        await session.close();
      }
    });
    return true;
  }

  Future<String?> _downloadProfile(DownloadConfig config) async {
    _setStatus(_l10n.transferDownloadingProfile, progress: 0, step: 3);
    final code = config.activationCode.isNotEmpty
        ? config.activationCode
        : 'LPA:1\$${config.smdpFqdn}\$${config.matchingId}';
    final downloader = TransferDownloader(
      manager: widget.manager,
      adapter: widget.adapter,
      reader: widget.reader,
    );
    final result = await downloader.downloadInstallEnable(
      activationCode: code,
      onStatus: (m) => _setStatus(m, progress: _progress, step: 3),
      onProgress: (p) {
        if (mounted) {
          _setStatus(_l10n.transferDownloadingProfile, progress: p, step: 3);
        }
      },
    );
    return (result.iccid?.isNotEmpty ?? false)
        ? result.iccid
        : config.profileIccid;
  }

  Future<String?> _promptInstalledIccid() async {
    final controller = TextEditingController();
    return showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: _l10n.transferClose,
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: PilotThemeTokens.motionDuration(context),
      pageBuilder: (ctx, anim1, anim2) {
        final tokens = PilotThemeTokens.of(ctx);
        return SimpleDialogContainer(
          title: _l10n.transferTitle,
          secondaryActionLabel: _l10n.transferClose,
          onSecondaryAction: () => Navigator.pop(ctx),
          primaryActionLabel: _l10n.transferContinue,
          onPrimaryAction: () => Navigator.pop(ctx, controller.text.trim()),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  _l10n.transferDelayedDownload,
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.48,
                    color: tokens.textSecondary,
                  ),
                ),
                const SizedBox(height: 12),
                PilotLabeledField(
                  label: _l10n.transferInstalledIccid,
                  child: TextField(
                    controller: controller,
                    style: tokens.monoStyle(fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ).whenComplete(
      () => Future<void>.delayed(
        const Duration(milliseconds: 350),
        controller.dispose,
      ),
    );
  }

  Future<String?> _smdsDiscoverAndDownload() async {
    _setStatus(_l10n.transferSmdsDiscovering, step: 3);
    final imei = await AppSettings().getImei();
    final service = SmdsDiscoveryService(
      manager: widget.manager,
      adapter: widget.adapter,
      reader: widget.reader,
    );
    final events = await service.discover(
      smdsAddress: kRootSmdsAddress,
      imei: imei,
    );
    if (!mounted) return null;
    if (events.isEmpty) {
      _terminalInfo(_l10n.transferSmdsNoProfiles);
      return null;
    }
    final chosen = events.length == 1
        ? events.first
        : await _selectEvent(events);
    if (chosen == null || !mounted) return null;
    return _downloadProfile(
      DownloadConfig(smdpFqdn: chosen.address, matchingId: chosen.eventId),
    );
  }

  Future<DiscoveredEvent?> _selectEvent(List<DiscoveredEvent> events) {
    return showGeneralDialog<DiscoveredEvent>(
      context: context,
      barrierDismissible: true,
      barrierLabel: _l10n.transferClose,
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: PilotThemeTokens.motionDuration(context),
      pageBuilder: (ctx, anim1, anim2) {
        final tokens = PilotThemeTokens.of(ctx);
        return SimpleDialogContainer(
          title: _l10n.transferSelectProfile,
          secondaryActionLabel: _l10n.transferClose,
          onSecondaryAction: () => Navigator.pop(ctx),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final e in events)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Material(
                      color: tokens.cockpitSurface,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(
                          tokens.mediumRadius,
                        ),
                        side: BorderSide(color: tokens.borderSubtle),
                      ),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(
                          tokens.mediumRadius,
                        ),
                        onTap: () => Navigator.pop(ctx, e),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(
                            children: [
                              PilotIconBox(
                                icon: Icons.sim_card_download_rounded,
                                tone: tokens.primary,
                                size: 34,
                                iconSize: 17,
                              ),
                              const SizedBox(width: 11),
                              Expanded(
                                child: Text(
                                  _l10n.transferProfileOnServer(
                                    e.eventId,
                                    e.address,
                                  ),
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: tokens.textPrimary,
                                  ),
                                ),
                              ),
                              Icon(
                                Icons.chevron_right_rounded,
                                size: 18,
                                color: tokens.textTertiary,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _terminalSuccess() {
    if (!mounted) return;
    setState(() {
      _phase = _Phase.terminalSuccess;
      _message = _l10n.transferSuccess;
    });
  }

  void _terminalInfo(String message) {
    if (!mounted) return;
    setState(() {
      _phase = _Phase.terminalInfo;
      _message = message;
    });
  }

  void _terminalError(String message) {
    if (!mounted) return;
    setState(() {
      _phase = _Phase.error;
      _error = message;
    });
  }

  @override
  Widget build(BuildContext context) {
    return StyledHeaderScaffold(
      title: _l10n.transferTitle,
      subtitle: '${widget.profile.displayName} · GSMA TS.43 运营商托管换机',
      body: Center(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            20,
            24,
            20,
            28 + MediaQuery.paddingOf(context).bottom,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: _buildBody(),
          ),
        ),
      ),
    );
  }

  Widget _buildBody() {
    final tokens = PilotThemeTokens.of(context);
    const steps = ['源卡就绪', 'USIM 探测', '资格核验', '下发移机'];

    switch (_phase) {
      case _Phase.working:
        return Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            color: tokens.surface,
            borderRadius: BorderRadius.circular(tokens.cardRadius),
            border: Border.all(color: tokens.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // 4-Step Titanium Wizard Stepper
              Row(
                children: [
                  for (var i = 0; i < steps.length; i++) ...[
                    Column(
                      children: [
                        Container(
                          width: 24,
                          height: 24,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: i < _activeStep
                                ? tokens.successSolid
                                : (i == _activeStep
                                      ? tokens.primarySolid
                                      : tokens.cockpitSurface),
                            border: Border.all(
                              color: i < _activeStep
                                  ? tokens.success
                                  : (i == _activeStep
                                        ? tokens.primary
                                        : tokens.border),
                            ),
                          ),
                          child: i < _activeStep
                              ? Icon(
                                  Icons.check_rounded,
                                  size: 14,
                                  color: tokens.switchThumbOn,
                                )
                              : Text(
                                  '${i + 1}',
                                  style: tokens.tabularStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: i == _activeStep
                                        ? tokens.switchThumbOn
                                        : tokens.textTertiary,
                                  ),
                                ),
                        ),
                        const SizedBox(height: 5),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 64),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              steps[i],
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: i <= _activeStep
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: i < _activeStep
                                    ? tokens.success
                                    : (i == _activeStep
                                          ? tokens.primary
                                          : tokens.textTertiary),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (i < steps.length - 1)
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 18),
                          child: Container(
                            height: 2,
                            color: i < _activeStep
                                ? tokens.success
                                : tokens.border,
                          ),
                        ),
                      ),
                  ],
                ],
              ),
              const SizedBox(height: 22),
              if (_progress != null)
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: _progress,
                    minHeight: 5,
                    color: tokens.primary,
                    backgroundColor: tokens.cockpitSurface,
                  ),
                )
              else
                LoadingSpinner(color: tokens.primary),
              const SizedBox(height: 18),
              Text(
                _status,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: tokens.textPrimary,
                ),
              ),
              if (_identity != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: tokens.neutralPillDecoration(radius: 999),
                  child: Text(
                    _l10n.transferSourceCarrier(_identity!.mccMnc),
                    style: tokens.tabularStyle(
                      fontSize: 11.5,
                      color: tokens.textSecondary,
                    ),
                  ),
                ),
              ],
            ],
          ),
        );
      case _Phase.terminalSuccess:
        return _Result(
          icon: Icons.check_circle_rounded,
          color: tokens.success,
          message: _message ?? '',
          onClose: () => Navigator.pop(context, true),
          closeLabel: _l10n.transferClose,
        );
      case _Phase.terminalInfo:
        return _Result(
          icon: Icons.info_outline_rounded,
          color: tokens.primary,
          message: _message ?? '',
          onClose: () => Navigator.pop(context, false),
          closeLabel: _l10n.transferClose,
        );
      case _Phase.error:
        return _Result(
          icon: Icons.error_outline_rounded,
          color: tokens.danger,
          message: _error ?? '',
          onClose: () => Navigator.pop(context, false),
          closeLabel: _l10n.transferClose,
        );
    }
  }
}

class _Result extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String message;
  final VoidCallback onClose;
  final String closeLabel;
  const _Result({
    required this.icon,
    required this.color,
    required this.message,
    required this.onClose,
    required this.closeLabel,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    return Container(
      padding: const EdgeInsets.all(26),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        border: Border.all(color: tokens.border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Icon(icon, size: 44, color: color),
          ),
          const SizedBox(height: 18),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14.5,
              height: 1.45,
              color: tokens.textPrimary,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 24),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: FilledButton(onPressed: onClose, child: Text(closeLabel)),
          ),
        ],
      ),
    );
  }
}

class _WebsheetPage extends StatefulWidget {
  final Websheet websheet;
  const _WebsheetPage({required this.websheet});

  @override
  State<_WebsheetPage> createState() => _WebsheetPageState();
}

class _WebsheetPageState extends State<_WebsheetPage> {
  static final Logger _log = Logger('Websheet');
  late final WebViewController _controller;
  bool _completed = false;
  bool _isLoading = true;

  static const _bridge = '''
(function(g){
  function post(line){ try { TS43Channel.postMessage(line); } catch(e){} }
  g.addEventListener('ts43-odsa-callback', function(ev){
    try { post('TS43_ODSA_CALLBACK ' + JSON.stringify(ev.detail)); } catch(e){}
  });
  var orig = g.console && g.console.log;
  if (orig) {
    g.console.log = function(){
      try {
        var s = Array.prototype.join.call(arguments, ' ');
        if (s.indexOf('TS43_ODSA_CALLBACK') === 0 || s.indexOf('TS43_VOWIFI_CALLBACK') === 0) post(s);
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
        onMessageReceived: (msg) => _onCallback(msg.message),
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            if (mounted) setState(() => _isLoading = true);
          },
          onPageFinished: (_) async {
            if (mounted) setState(() => _isLoading = false);
            try {
              await _controller.runJavaScript(_bridge);
            } catch (e) {
              _log.warning('Bridge injection failed: $e');
            }
          },
          onWebResourceError: (_) {
            if (mounted) setState(() => _isLoading = false);
          },
          onNavigationRequest: (request) {
            if (request.url.contains('/_callback')) {
              _onCallback(request.url);
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
        ),
      );
    final uri = Uri.tryParse(widget.websheet.url);
    if (uri != null) {
      _controller.loadRequest(uri);
    }
  }

  void _onCallback(String raw) {
    if (_completed) return;
    try {
      final result = parseWebsheetResult(raw);
      _completed = true;
      if (mounted) Navigator.pop(context, result);
    } catch (e) {
      _log.fine('Ignoring non-callback message: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    return StyledHeaderScaffold(
      title: AppLocalizations.of(context)!.transferTitle,
      actions: [
        IconButton(
          tooltip: 'Reload',
          icon: Icon(Icons.refresh_rounded, color: tokens.textSecondary),
          onPressed: () => _controller.reload(),
        ),
      ],
      body: Stack(
        children: [
          WebViewWidget(controller: _controller),
          if (_isLoading)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: LinearProgressIndicator(
                minHeight: 2.5,
                color: tokens.primary,
                backgroundColor: Colors.transparent,
              ),
            ),
        ],
      ),
    );
  }
}
