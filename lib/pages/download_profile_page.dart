import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import '../l10n/app_localizations.dart';
import '../logic/profile_manager.dart';
import '../adapter/euicc_adapter.dart';
import '../adapter/se_hal_adapter.dart';
import '../adapter/se_hal_host.dart';
import '../models/activation_code.dart';
import '../models/asn1/rsp_definitions.g.dart';
import '../services/es9plus_service.dart';
import '../utils/foreground_card_session.dart';
import '../utils/hex_utils.dart';
import '../utils/iccid_formatter.dart';
import '../widgets/common/simple_dialog_container.dart';
import '../widgets/common/loading_spinner.dart';
import '../widgets/styled_header_scaffold.dart';
import '../widgets/common/pilot_visuals.dart';
import '../theme/app_theme.dart';
import '../logic/profile_download_session.dart';
import '../logic/profile_download_retry.dart';
import 'package:logging/logging.dart';
import '../utils/mcc_mapper.dart';
import '../utils/crypto_utils.dart';
import '../services/notification_service.dart';
import '../settings/app_settings.dart';
import '../widgets/euicc_info_dialog.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'dart:io' as io if (dart.library.html) '../utils/io_stub.dart';
import '../utils/platform_adapter_io.dart' if (dart.library.js_interop) '../utils/platform_adapter_web.dart';
import 'package:file_picker/file_picker.dart';
import '../services/database_service.dart';
import '../utils/size_formatter.dart';
import 'qr_scanner_page.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:mobile_scanner/mobile_scanner.dart' as ms;
import '../utils/zxing_decoder.dart' if (dart.library.js_interop) '../utils/zxing_decoder_web.dart';
import '../widgets/lpa_text_editing_controller.dart';
import '../services/profile_size_prediction_service.dart';
import '../services/card_vault_service.dart';
import '../utils/error_codes.dart';
import '../plugins/plugin_base.dart';
import '../plugins/plugin_manager.dart';


class DownloadProfilePage extends StatefulWidget {
  final ProfileManager profileManager;
  final Adapter adapter;
  final Reader reader;

  final String? initialCode;
  final bool autoStart;

  const DownloadProfilePage({
    super.key,
    required this.profileManager,
    required this.adapter,
    required this.reader,
    this.initialCode,
    this.autoStart = false,
  });

  @override
  State<DownloadProfilePage> createState() => _DownloadProfilePageState();
}

class _DownloadProfilePageState extends State<DownloadProfilePage> {
  static final Logger _log = Logger('DownloadProfilePage');
  final LpaTextEditingController _controller = LpaTextEditingController();
  final TextEditingController _smdpController = TextEditingController();
  final TextEditingController _matchingIdController = TextEditingController();
  final TextEditingController _ccController = TextEditingController();
  final TextEditingController _smdpOidController = TextEditingController();
  bool _isInternalUpdating = false;
  bool _isLoading = false;
  bool _isFinished = false;
  String? _statusMessage;
  String? _error;
  StoreMetadataRequest? _metadata;
  ProfileDownloadSession? _session;
  String? _installedIccid;
  String? _actualConfirmationCode;
  bool _showCcInput = false;
  bool _showValidationErrors = false;
  final Set<String> _touchedFields = {};
  
  final FocusNode _fullFocusNode = FocusNode();
  final FocusNode _smdpFocusNode = FocusNode();
  final FocusNode _matchingIdFocusNode = FocusNode();
  final FocusNode _ccFocusNode = FocusNode();

  int? _predictedSize;

  double? _progress;

  bool _isConfirmationCodeRequired = false;
  final TextEditingController _confirmationCodeController = TextEditingController();
  AuthenticateResponseOk? _authServerResponse; // Store for euiccInfo2 access
  AuthenticateResponseOk? _authServer2Response;

  /// Identifies the RSP session both the eUICC and the SM-DP+ are holding once
  /// AuthenticateServer succeeds. Non-null exactly while a CancelSession is
  /// owed; cleared once the download commits or the session is cancelled.
  ///
  /// Held as the server's own hex text: the ES9+ body must echo that spelling,
  /// while the ES10b request takes the octets it decodes to.
  String? _pendingCancelTransactionIdHex;
  String? _pendingCancelSmdpAddress;

  /// True while this page owns a card session that background work must not
  /// disturb. Held from the first card exchange until the flow ends or the
  /// page goes away; see NotificationService.beginForegroundSession.
  bool _holdsCardSession = false;

  void _setHoldsCardSession(bool held) {
    if (held == _holdsCardSession) return;
    _holdsCardSession = held;
    if (held) {
      ForegroundCardSession.begin();
    } else {
      ForegroundCardSession.end();
    }
  }

  /// Waits for background card work that is already running to finish.
  ///
  /// Claiming the foreground session stops new background passes starting, but
  /// one already in flight spends seconds on the network between its card
  /// reads and still owns a logical channel. Opening ours alongside it gives
  /// two sessions on one adapter, and whichever finishes first closes the
  /// channel under the other -- the card answers 6881.
  ///
  /// Bounded: if the flag were ever left set, a download must still proceed
  /// rather than hang.
  Future<void> _waitForBackgroundCardWork() async {
    final service = NotificationService();
    if (!service.isProcessing.value) return;

    _log.info('Waiting for background notification processing to release the card');
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    while (service.isProcessing.value && DateTime.now().isBefore(deadline)) {
      await Future.delayed(const Duration(milliseconds: 100));
    }
    if (service.isProcessing.value) {
      _log.warning('Background card work still running; continuing anyway');
    } else {
      _log.info('Background card work finished; taking the card');
    }
  }
  EUICCInfo2? _finalEuiccInfo2;
  Channel? _sessionChannel;
  Uint8List? _euiccInfo1Bytes;

  @override
  void initState() {
    super.initState();
    if (widget.initialCode != null) {
      _controller.text = widget.initialCode!;
    }
    _updateSplitFromFull();
    
    _controller.addListener(_onFullCodeChanged);
    _smdpController.addListener(_onAddressOrMatchingIdChanged);
    _matchingIdController.addListener(_onAddressOrMatchingIdChanged);
    _ccController.addListener(_onSplitCodeChanged);

    // Track touches via focus nodes
    _fullFocusNode.addListener(() {
      if (mounted && !_fullFocusNode.hasFocus) {
        setState(() => _touchedFields.add('full'));
      }
    });
    _smdpFocusNode.addListener(() {
      if (mounted && !_smdpFocusNode.hasFocus) {
        setState(() => _touchedFields.add('smdp'));
      }
    });
    _matchingIdFocusNode.addListener(() {
      if (mounted && !_matchingIdFocusNode.hasFocus) {
        setState(() => _touchedFields.add('matchingId'));
      }
    });
    _ccFocusNode.addListener(() {
      if (mounted && !_ccFocusNode.hasFocus) {
        setState(() => _touchedFields.add('cc'));
      }
    });

    if (widget.initialCode != null && widget.autoStart && !_isHalDownload) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _startPreview();
      });
    }
  }

  void _onFullCodeChanged() {
    if (_isInternalUpdating) return;
    if (_controller.text.trim().isNotEmpty) {
      _fullEverNonEmpty = true;
    }
    _touchedFields.add('full');
    _updateSplitFromFull();
  }

  void _onAddressOrMatchingIdChanged() {
    if (_isInternalUpdating) return;
    if (_smdpController.text.trim().isNotEmpty) {
      _smdpEverNonEmpty = true;
    }
    _touchedFields.add('smdp');
    _touchedFields.add('matchingId');
    _updateFullFromSplit();
  }

  void _onSplitCodeChanged() {
    if (_isInternalUpdating) return;
    _touchedFields.add('cc');
    _updateFullFromSplit();
  }

  void _updateSplitFromFull() {
    setState(() {
      _isInternalUpdating = true;
      final ac = ActivationCode.parse(_controller.text);
      if (ac != null) {
        _smdpController.text = ac.smdpAddress;
        _matchingIdController.text = ac.matchingId;
        _smdpOidController.text = ac.smdpOid ?? "";
        
        // Only show CC box if the LPA code has '1' in that bit
        if (ac.confirmationCode == '1') {
          _showCcInput = true;
          _ccController.text = _actualConfirmationCode ?? "";
        } else {
          _showCcInput = false;
          // If it's not '1', we don't show the box, but if it's something else, 
          // we might want to store it anyway (though user said "otherwise don't give the box")
          _actualConfirmationCode = ac.confirmationCode;
        }
        
        // When we successfully populate fields from a pasted/scanned LPA string, 
        // we should show any validation errors (like invalid FQDN) immediately.
        _touchedFields.addAll(['smdp', 'matchingId', 'cc', 'oid']);
      }
      _isInternalUpdating = false;
    });
  }

  void _updateFullFromSplit() {
    _isInternalUpdating = true;
    final smdp = _smdpController.text.trim();
    final matchingId = _matchingIdController.text.trim();
    final ccInput = _ccController.text.trim();
    _actualConfirmationCode = ccInput.isNotEmpty ? ccInput : (_showCcInput ? null : _actualConfirmationCode);
    final oid = _smdpOidController.text.trim();
    
    // Strict FQDN check
    final fqdnRegex = RegExp(r'^(?=^.{4,253}\.?$)(^((?!-)[a-zA-Z0-9-]{1,63}(?<!-)\.)+[a-zA-Z]{2,63}\.?$)$');
    final isValidSmdp = fqdnRegex.hasMatch(smdp);

    // OID check (optional but must be valid if present)
    final oidRegex = RegExp(r'^\d+(\.\d+)+$');
    final isValidOid = oid.isEmpty || oidRegex.hasMatch(oid);

    // Matching ID check
    final matchingIdRegex = RegExp(r'^[0-9A-Z\-]*$');
    final isValidMatchingId = matchingIdRegex.hasMatch(matchingId);

    if (isValidSmdp && isValidOid && isValidMatchingId) {
      // Parse current state to know what the '1' bit currently is
      final currentAc = ActivationCode.parse(_controller.text);
      
      // If user is typing in CC box, it should be '1' if not empty.
      // Otherwise, if the box is hidden but the original LPA had '1', keep the '1'.
      final canonicalCc = ccInput.isNotEmpty ? "1" : (currentAc?.confirmationCode == '1' ? "1" : null);
      
      final finalAc = ActivationCode(
        format: "LPA:1",
        smdpAddress: smdp,
        matchingId: matchingId,
        confirmationCode: canonicalCc,
        smdpOid: oid.isNotEmpty ? oid : null,
      );

      _controller.text = finalAc.toString();
    }
    
    _isInternalUpdating = false;
    // Trigger rebuild to update error states if they are being shown
    setState(() {});
  }

  Uint8List _decodeEs9Base64(dynamic value, String fieldName) {
    if (value is! String || value.isEmpty) {
      throw Exception("Missing $fieldName in SM-DP+ response");
    }
    return base64Decode(value.replaceAll(RegExp(r'\s+'), ''));
  }

  bool _fullEverNonEmpty = false;
  bool _smdpEverNonEmpty = false;
  String? _rawErrorDetail;

  (String, String?) _humanizeDownloadError(Object e, AppLocalizations local) {
    final raw = e.toString().trim();
    if (e is AppException) {
      switch (e.code) {
        case AppErrorCode.ERROR_BLUETOOTH_TIMEOUT:
          return (local.errorBluetoothTimeout, raw);
        case AppErrorCode.ERROR_OMAPI_SECURITYEXCEPTION:
        case AppErrorCode.ERROR_OMAPI_PERMISSION_DENIED:
          return (local.errorOmapiSecurity, raw);
        case AppErrorCode.ERROR_APPLICATION_NOT_FOUND:
          return (local.errorApplicationNotFound, raw);
        default:
          final msg = e.message?.trim();
          if (msg != null && msg.isNotEmpty && !msg.startsWith('Exception:')) {
            return (msg, raw == msg ? null : raw);
          }
      }
    }
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final lower = raw.toLowerCase();
    if (_isStrictTlsCertificateFailure(raw) ||
        lower.contains('handshakeexception') ||
        lower.contains('tlsexception') ||
        lower.contains('certificate')) {
      return (
        isZh
            ? 'SM-DP+ 服务器 TLS 证书握手失败，请核对服务器域名或网络环境。'
            : 'SM-DP+ TLS certificate handshake failed. Check the server address or network.',
        raw,
      );
    }
    if (lower.contains('socketexception') ||
        lower.contains('timed out') ||
        lower.contains('timeoutexception') ||
        lower.contains('connection closed') ||
        lower.contains('failed host lookup')) {
      return (
        isZh
            ? '连接 SM-DP+ 服务器超时或网络不可达，请检查网络连接或代理配置后重试。'
            : 'Could not reach the SM-DP+ server. Check your network or proxy and try again.',
        raw,
      );
    }
    final cleaned = raw
        .replaceFirst(RegExp(r'^(Exception|StateError|FormatException):\s*'), '')
        .trim();
    if (cleaned.isNotEmpty &&
        cleaned.length <= 140 &&
        !cleaned.contains('StackTrace') &&
        !cleaned.contains('#0 ')) {
      return (cleaned, raw == cleaned ? null : raw);
    }
    return (
      isZh
          ? '下载或写入配置文件失败，可展开查看技术详情后重试。'
          : 'Failed to download or install the profile. Expand technical details for more information.',
      raw,
    );
  }

  String? get _smdpErrorText {
    if (!_showValidationErrors && !_touchedFields.contains('smdp')) return null;
    final l10n = AppLocalizations.of(context)!;
    final val = _smdpController.text.trim();
    if (val.isEmpty) {
      return (_showValidationErrors || _smdpEverNonEmpty)
          ? l10n.smdpAddressRequired
          : null;
    }
    final fqdnRegex = RegExp(r'^(?=^.{4,253}\.?$)(^((?!-)[a-zA-Z0-9-]{1,63}(?<!-)\.)+[a-zA-Z]{2,63}\.?$)$');
    if (!fqdnRegex.hasMatch(val)) return l10n.invalidFqdnFormat;
    return null;
  }

  String? get _matchingIdErrorText {
    if (!_showValidationErrors && !_touchedFields.contains('matchingId')) return null;
    final val = _matchingIdController.text.trim();
    final matchingIdRegex = RegExp(r'^[0-9A-Z\-]*$');
    if (!matchingIdRegex.hasMatch(val)) return AppLocalizations.of(context)!.invalidMatchingIdChars;
    return null;
  }

  String? get _oidErrorText {
    if (!_showValidationErrors && !_touchedFields.contains('oid')) return null;
    final val = _smdpOidController.text.trim();
    if (val.isEmpty) return null; // OID is optional
    final oidRegex = RegExp(r'^\d+(\.\d+)+$');
    if (!oidRegex.hasMatch(val)) return AppLocalizations.of(context)!.invalidOidFormat;
    return null;
  }

  String? get _fullErrorText {
    if (!_showValidationErrors && !_touchedFields.contains('full')) return null;
    final l10n = AppLocalizations.of(context)!;
    final code = _controller.text.trim();
    if (code.isEmpty) {
      return (_showValidationErrors || _fullEverNonEmpty)
          ? l10n.activationCodeRequired
          : null;
    }
    if (ActivationCode.parse(code) == null) return l10n.invalidLpaFormatGeneric;
    return null;
  }

  @override
  void dispose() {
    _setHoldsCardSession(false);
    _controller.removeListener(_onFullCodeChanged);
    _smdpController.removeListener(_onAddressOrMatchingIdChanged);
    _matchingIdController.removeListener(_onAddressOrMatchingIdChanged);
    _ccController.removeListener(_onSplitCodeChanged);
    _fullFocusNode.dispose();
    _smdpFocusNode.dispose();
    _matchingIdFocusNode.dispose();
    _ccFocusNode.dispose();
    _controller.dispose();
    _smdpController.dispose();
    _matchingIdController.dispose();
    _ccController.dispose();
    _smdpOidController.dispose();
    _confirmationCodeController.dispose();
    if (_pendingCancelTransactionIdHex != null) {
      // Leaving without the Cancel button: no card I/O is possible from here,
      // so the SM-DP+ falls back to its own session timeout.
      _log.warning('Page closed with an RSP session still open; not cancelled');
    }
    final staleChannel = _sessionChannel;
    _sessionChannel = null;
    if (staleChannel != null) {
      unawaited(staleChannel.close().catchError((Object _) {}));
    }
    if (_isHalDownload) {
      SeHalHost.halEndDownload(_halSlot).catchError((Object e) {
        _log.warning('Could not clear HAL download approval: $e');
      });
    }
    super.dispose();
  }

  int get _halSlot => SeHalAdapter.slotFor(widget.reader);

  bool get _isHalDownload => widget.reader.source is SeHalAdapter;

  Future<bool> _confirmHalDownload({required bool write}) async {
    if (!_isHalDownload) return true;
    final l10n = AppLocalizations.of(context)!;
    return await showGeneralDialog<bool>(
          context: context,
          barrierDismissible: false,
          barrierLabel: l10n.cancel,
          barrierColor: PilotThemeTokens.of(context).scrim,
          transitionDuration: PilotThemeTokens.motionDuration(context),
          pageBuilder: (dialogCtx, anim1, anim2) {
            final tokens = PilotThemeTokens.of(dialogCtx);
            return SimpleDialogContainer(
              title: l10n.seHalDownloadTitle,
              secondaryActionLabel: l10n.cancel,
              onSecondaryAction: () => Navigator.pop(dialogCtx, false),
              primaryActionLabel: write
                  ? l10n.seHalAcceptInstall
                  : l10n.seHalContinuePreview,
              onPrimaryAction: () => Navigator.pop(dialogCtx, true),
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Text(
                  write ? l10n.seHalInstallWarning : l10n.seHalPreviewWarning,
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.5,
                    color: tokens.textSecondary,
                  ),
                ),
              ),
            );
          },
        ) ??
        false;
  }

  Future<void> _startPreview() async {
    await _authenticateDownloadSession();
  }

  /// Rejects the previewed profile: releases the RSP session before leaving so
  /// the order does not stay stuck server-side, then closes the page.
  Future<void> _cancelPreview() async {
    setState(() => _isLoading = true);
    // Cleanup on the way out — bounded so a wedged SM-DP+ cannot trap the user
    // on a page they have already dismissed.
    await _cancelRspSession().timeout(
      const Duration(seconds: 20),
      onTimeout: () => _log.warning('CancelSession timed out; leaving anyway'),
    );
    if (!mounted) return;
    setState(() => _isLoading = false);
    Navigator.pop(context);
  }

  /// Tears down an RSP session the user walked away from, on the eUICC and
  /// then at the SM-DP+ (SGP.22 §3.1.3.2).
  ///
  /// Best effort by design: this runs on the way out, so a failure is logged
  /// and swallowed rather than blocking the user behind a dead session.
  /// Cancelling only the eUICC still leaves the order pending server-side, so
  /// the ES9+ leg is attempted even when the ES10b leg fails.
  Future<void> _cancelRspSession({
    CancelSessionReason reason = CancelSessionReason.endUserRejection,
  }) async {
    final transactionIdHex = _pendingCancelTransactionIdHex;
    final smdpAddress = _pendingCancelSmdpAddress;
    if (transactionIdHex == null || smdpAddress == null) return;
    final transactionId = HexUtils.hexToBytes(transactionIdHex);

    // Claim it up front so a second cancel (dispose after the button) is a
    // no-op rather than a duplicate round trip.
    _pendingCancelTransactionIdHex = null;
    _pendingCancelSmdpAddress = null;

    final channel = _sessionChannel;
    _sessionChannel = null;

    CancelSessionResponse? euiccResponse;
    try {
      euiccResponse = await widget.profileManager.cancelSession(
        transactionId: transactionId,
        reason: reason,
        useChannel: channel,
      );
    } catch (e) {
      _log.warning('ES10b.CancelSession failed: $e');
    } finally {
      try {
        await channel?.close();
      } catch (_) {}
      _setHoldsCardSession(false);
    }

    if (euiccResponse == null) return;

    try {
      await Es9PlusService().cancelSession(
        smdpAddress: smdpAddress,
        transactionId: transactionIdHex,
        cancelSessionResponse: base64Encode(euiccResponse.encode()),
      );
      _log.info('RSP session cancelled with $smdpAddress');
    } catch (e) {
      _log.warning('ES9+.cancelSession failed: $e');
    }
  }

  Future<Channel?> _authenticateDownloadSession({
    ActivationCode? activationCode,
    String? confirmationCode,
    bool retryingInstall = false,
  }) async {
     if (!retryingInstall) {
       _log.info("Download preview requested");
       setState(() {
         _showValidationErrors = true;
         _touchedFields.addAll(['full', 'smdp', 'matchingId', 'cc', 'oid']);
       });

       if (_smdpErrorText != null || _matchingIdErrorText != null || _oidErrorText != null || _fullErrorText != null) {
         return null;
       }
     }

     final code = _controller.text.trim();
     final ac = activationCode ?? ActivationCode.parse(code);
     if (!retryingInstall) {
       _log.info(
         "Download preview activation code parsed: "
         "hasAc=${ac != null}, inputLength=${code.length}",
       );
     }
     
     if (ac == null) {
       if (mounted) {
         setState(() => _error = AppLocalizations.of(context)!.invalidAcFormatDetailed);
       }
       return null;
     }


     if (!retryingInstall) {
       if (!await _confirmHalDownload(write: false) || !mounted) return null;
       setState(() {
         _isLoading = true;
         _error = null;
         _statusMessage = AppLocalizations.of(context)!.connectingToEuicc;
         _metadata = null;
         _session = null;
       });
     }

     try {
       // From here the page owns a card session, and keeps it open across the
       // user's confirmation, so background card work has to stand down.
       // Claim first so nothing new starts, then let anything already running
       // finish before opening a session of our own.
       _setHoldsCardSession(true);
       await _waitForBackgroundCardWork();
       if (!retryingInstall) {
         await widget.adapter.connect(widget.reader);
         if (_isHalDownload) {
           await SeHalHost.halBeginDownload(_halSlot);
         }
         final existingChannel = _sessionChannel;
         _sessionChannel = null;
         if (existingChannel != null) {
           try {
             await existingChannel.close();
           } catch (_) {}
         }
       }
       _sessionChannel = null;
       
       final channel = await widget.profileManager.openSession();
       try {
          // Step 1 & 2: Get eUICC Info and Challenge
          if (mounted) {
            setState(() => _statusMessage = AppLocalizations.of(context)!.gettingChallenge);
          }
          final challengeBytes = await widget.profileManager.getEuiccChallenge(useChannel: channel);
          final info1Bytes = await widget.profileManager.getEuiccInfo1(useChannel: channel);
          _euiccInfo1Bytes = info1Bytes;
          
          String? currentEid;
          try {
            currentEid = await widget.profileManager.getEid(useChannel: channel);
          } catch (e) {
            if (retryingInstall &&
                isTransientProfileDownloadBluetoothError(e)) {
              rethrow;
            }
            _log.warning("Failed to get EID for size prediction: $e");
          }

          // Predict size
          try {
            await ProfileSizePredictionService().ensureLoaded();
            final predicted = ProfileSizePredictionService().predictSize(
              eid: currentEid, 
              smdpAddress: ac.smdpAddress,
            );
            if (mounted) setState(() => _predictedSize = predicted);
          } catch (e) {
            _log.warning("Size prediction failed: $e");
          }
          
          // Use the actual confirmation code if we have one, otherwise fallback to parsed
          final effectiveCc = retryingInstall
              ? confirmationCode
              : ((_actualConfirmationCode != null && _actualConfirmationCode!.isNotEmpty)
                  ? _actualConfirmationCode
                  : (ac.confirmationCode != '1' ? ac.confirmationCode : null));

          // Create download session
          final session = ProfileDownloadSession(
            smdpAddress: ac.smdpAddress,
            matchingId: ac.matchingId,
            confirmationCode: effectiveCc,
          );
          
          session.processEuiccInfo1(info1Bytes);
          session.processEuiccChallenge(challengeBytes);
          
          _log.fine("eUICC Info1: ${HexUtils.bytesToHex(info1Bytes)}");
          _log.fine("eUICC Challenge: ${HexUtils.bytesToHex(challengeBytes)}");
          
          // Step 3: InitiateAuthentication with SM-DP+
          if (mounted) {
            setState(() => _statusMessage = AppLocalizations.of(context)!.authenticatingWithSmdp);
          }
          final initAuthReq = session.getInitiateAuthenticationRequest();
          final initAuthResp = await Es9PlusService().initiateAuthentication(
             smdpAddress: ac.smdpAddress, 
             euiccChallenge: base64Encode(initAuthReq.euiccChallenge!), 
             euiccInfo1: base64Encode(initAuthReq.euiccInfo1!.encode()),
             clientTransactionId: "0"
          );
          
          // Process response - store raw data in session
          _log.fine("InitiateAuthentication RESPONSE: $initAuthResp");
          
          if (initAuthResp['serverSigned1'] == null) {
            throw Exception("Missing serverSigned1 in InitiateAuthentication response");
          }
          if (initAuthResp['serverSignature1'] == null) {
            throw Exception("Missing serverSignature1 in InitiateAuthentication response");
          }
          if (initAuthResp['euiccCiPKIdToBeUsed'] == null) {
            throw Exception("Missing euiccCiPKIdToBeUsed in InitiateAuthentication response");
          }
          if (initAuthResp['serverCertificate'] == null) {
            throw Exception("Missing serverCertificate in InitiateAuthentication response");
          }
          if (initAuthResp['transactionId'] == null) {
            throw Exception("Missing transactionId in InitiateAuthentication response");
          }
          
          final serverSigned1 = _decodeEs9Base64(initAuthResp['serverSigned1'], 'serverSigned1');
          final serverSignature1 = _decodeEs9Base64(initAuthResp['serverSignature1'], 'serverSignature1');
          final euiccCiPKId = _decodeEs9Base64(initAuthResp['euiccCiPKIdToBeUsed'], 'euiccCiPKIdToBeUsed');
          final serverCert = _decodeEs9Base64(initAuthResp['serverCertificate'], 'serverCertificate');
          final txnId = initAuthResp['transactionId'] as String;

          // Store transaction ID and server certificate in session
          session.processInitiateAuthenticationResponse(
            'Executed-Success',
            txnId,
            serverCert
          );
          
          // Step 4: AuthenticateServer with eUICC
          if (mounted) {
            setState(() => _statusMessage = AppLocalizations.of(context)!.verifyingSignatures);
          }
          final authServerResp = await widget.profileManager.authenticateServer(
             serverSigned1: serverSigned1, 
             serverSignature1: serverSignature1, 
             euiccCiPKIdToBeUsed: euiccCiPKId, 
             serverCertificate: serverCert, 
             matchingId: ac.matchingId,
             useChannel: channel
          );
          
          session.processAuthenticateServerResponse(authServerResp);
          
          // Step 5: AuthenticateClient with SM-DP+
          if (mounted) {
            setState(() => _statusMessage = AppLocalizations.of(context)!.retrievingMetadata);
          }
          final authClientReq = session.getAuthenticateClientRequest();
          final clientResp = await Es9PlusService().authenticateClient(
             smdpAddress: ac.smdpAddress, 
             transactionId: txnId,
             authenticateServerResponse: base64Encode(authClientReq.authenticateServerResponse!.encode()),
          );
          
          _log.fine("AuthenticateClient RESPONSE: $clientResp");
          
          // Process and check success
          if (clientResp['profileMetadata'] != null) {
              final metadataBytes = _decodeEs9Base64(clientResp['profileMetadata'], 'profileMetadata');
              _log.fine("Profile Metadata (Hex): ${HexUtils.bytesToHex(metadataBytes)}");
              final metadata = StoreMetadataRequest.decode(metadataBytes);
              _log.info("Decoded Metadata: ICCID=${metadata.iccid != null ? HexUtils.bytesToHex(metadata.iccid!) : 'null'}, Provider=${metadata.serviceProviderName}");
              
              final authClientResponse = AuthenticateClientResponseEs9(
                authenticateClientOk: AuthenticateClientOk(
                  transactionId: session.getTransactionId(),
                  profileMetadata: metadata,
                  smdpSigned2: clientResp['smdpSigned2'] != null ? SmdpSigned2.decode(_decodeEs9Base64(clientResp['smdpSigned2'], 'smdpSigned2')) : null,
                  smdpSignature2: clientResp['smdpSignature2'] != null ? _decodeEs9Base64(clientResp['smdpSignature2'], 'smdpSignature2') : null,
                  smdpCertificate: clientResp['smdpCertificate'] != null ? Certificate.decode(_decodeEs9Base64(clientResp['smdpCertificate'], 'smdpCertificate')) : null,
                ),
              );
              
              session.processAuthenticateClientResponse('Executed-Success', authClientResponse);
              
              if (session.isClientAuthenticatedSuccessfully()) {
                final signed2 = session.getSmdpSigned2();
                // Check if confirmation code is required
                final ccRequired = signed2?.ccRequiredFlag ?? false;
                if (!mounted) {
                  throw StateError('Download page disposed during authentication');
                }
                setState(() {
                  _metadata = session.getProfileMetadata();
                  if (_metadata?.estimatedProfileSize != null && _metadata!.estimatedProfileSize! > 0) {
                    _predictedSize = _metadata!.estimatedProfileSize;
                  } else {
                    // Refine prediction with metadata (Provider Name, PLMN)
                    String? plmn; 
                    if (_metadata?.profileOwner != null) {
                      final parsed = MccMapper.parseOperatorId(_metadata!.profileOwner!.mccMnc);
                      if (parsed != null) plmn = "${parsed['mcc']}${parsed['mnc']}";
                    }
                    
                    final improvedPrediction = ProfileSizePredictionService().predictSize(
                       eid: currentEid, 
                       smdpAddress: ac.smdpAddress,
                       plmn: plmn,
                       serviceProviderName: _metadata?.serviceProviderName,
                    );
                    
                    if (improvedPrediction != null) {
                      _predictedSize = improvedPrediction;
                    }
                  }
                  _session = session;
                  _isConfirmationCodeRequired = ccRequired;
                  _authServerResponse = authServerResp; // Store for preview
                  if (!retryingInstall) _isLoading = false;
                  _sessionChannel = channel;
                  _pendingCancelTransactionIdHex = session.getTransactionIdHex();
                  _pendingCancelSmdpAddress = ac.smdpAddress;
                });
              } else {
                throw Exception("Client authentication failed");
              }
          } else {
              throw Exception("No profile metadata returned.");
          }
       } catch (e) {
          if (!retryingInstall || !isTransientProfileDownloadBluetoothError(e)) {
            await channel.close();
          }
          rethrow;
       }
       return channel;
     } catch (e, stackTrace) {
       if (retryingInstall) rethrow;
       _log.severe("Error during profile download: $e", e, stackTrace);
       final leakedChannel = _sessionChannel;
       _sessionChannel = null;
       if (leakedChannel != null) {
         unawaited(leakedChannel.close().catchError((Object _) {}));
       }
       _setHoldsCardSession(false);
       if (mounted) {
         final local = AppLocalizations.of(context)!;
         final (summary, detail) = _humanizeDownloadError(e, local);
         setState(() {
           _isLoading = false;
           _error = summary;
           _rawErrorDetail = detail;
         });
       }
     } finally {
       // Keep connection alive between transactions
     }
     return null;
  }

  Future<void> _downloadProfile() async {
    final previewSession = _session;
    if (previewSession == null || _metadata == null) return;
    if (!await _confirmHalDownload(write: true) || !mounted) return;
    final l10n = AppLocalizations.of(context)!;

    final activationCode = ActivationCode.parse(_controller.text);
    if (activationCode == null) return;
    final enteredConfirmationCode = _confirmationCodeController.text.trim();
    final confirmationCode = enteredConfirmationCode.isNotEmpty
        ? enteredConfirmationCode
        : previewSession.confirmationCode;

    setState(() {
      _isLoading = true;
      _error = null;
      _statusMessage = AppLocalizations.of(context)!.preparingDownload;
    });

    int? bppSize;
    try {
      // A Bluetooth retry re-runs the install; the SE HAL never resends a write.
      await ProfileDownloadRetry(maxAttempts: _isHalDownload ? 1 : 3).run<void>(
        (attempt) async {
          bppSize = null;
          _log.info(
            'Profile download attempt '
            '${attempt.number}/${attempt.maxAttempts} started',
          );
          await _downloadProfileAttempt(
            attempt: attempt,
            activationCode: activationCode,
            confirmationCode: confirmationCode,
            onBppSize: (value) => bppSize = value,
            l10n: l10n,
          );
        },
        beforeRetry: (event) async {
          _sessionChannel = null;
          _log.warning(
            'Profile download attempt '
            '${event.attempt}/${event.maxAttempts} failed with a transient '
            'Bluetooth error; retrying with a fresh session',
          );
          if (mounted) {
            setState(() {
              _progress = null;
              _statusMessage =
                  AppLocalizations.of(context)!.connectingToEuicc;
            });
          }
        },
      );
    } catch (e, stackTrace) {
      _handleInstallationFailure(
        e,
        _authServerResponse,
        bppSize: bppSize,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> _downloadProfileAttempt({
    required ProfileDownloadRetryAttempt attempt,
    required ActivationCode activationCode,
    required String? confirmationCode,
    required ValueChanged<int?> onBppSize,
    required AppLocalizations l10n,
  }) async {
     int? bppSize;
     Channel? channel;
     var shouldCloseChannel = true;
      _log.info("Profile download requested");
      if (attempt.number > 1) {
        _sessionChannel = null;
        if (mounted) {
          setState(() {
            _progress = null;
            _statusMessage = AppLocalizations.of(context)!.connectingToEuicc;
          });
        }
        await widget.adapter.reconnect();
      }
      await widget.adapter.connect(widget.reader);

      _log.info(
        "Profile download context: reader=${widget.reader.id}, "
        "smdp=${activationCode.smdpAddress}, "
        "matchingIdLength=${activationCode.matchingId.length}, "
        "hasConfirmationCode=${confirmationCode != null}",
      );
      if (attempt.number == 1 && _sessionChannel != null) {
        _log.info("Reusing existing authenticated session channel");
        channel = _sessionChannel;
      } else {
        _log.info(
          'Profile download attempt ${attempt.number}/${attempt.maxAttempts} '
          'starting a fresh eUICC and SM-DP+ session',
        );
        channel = await _authenticateDownloadSession(
          activationCode: activationCode,
          confirmationCode: confirmationCode,
          retryingInstall: true,
        );
      }

      if (channel == null || _session == null || _metadata == null) {
        throw StateError('Authenticated download session is missing');
      }

      try {
        final smdpSigned2 = _session!.getSmdpSigned2()!;
        final smdpSignature2 = _session!.getSmdpSignature2()!;
        final serverCert = _session!.getServerCertificate()!;
        final txnId = _session!.getTransactionIdHex()!;

        // Step 1: Prepare Download on eUICC
        if (mounted) {
          setState(() => _statusMessage = AppLocalizations.of(context)!.preparingEuicc);
        }
        
        Uint8List? hashCc;
        if (_session!.confirmationCode != null) {
          hashCc = CryptoUtils.computeHashCc(_session!.confirmationCode!, _session!.getTransactionId()!);
          _log.info("Using Hashed Confirmation Code: ${HexUtils.bytesToHex(hashCc)}");
        }

        final settings = AppSettings();
        if (!_isHalDownload && settings.notifProcessBeforeDownload &&
            settings.isAnyNotificationProcessingEnabled) {
          try {
            await NotificationService().processPendingNotifications(
              widget.profileManager,
              channel,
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
          } catch (e) {
            if (isTransientProfileDownloadBluetoothError(e)) rethrow;
            _log.warning("Pre-download notification processing failed: $e");
          }
        }

        final prepareDownloadResp = await widget.profileManager.prepareDownload(
          smdpSigned2: smdpSigned2.encode(),
          smdpSignature2: smdpSignature2,
          smdpCertificate: serverCert,
          hashCc: hashCc,
          useChannel: channel
        );

        // Step 2: Get Bound Profile Package from SM-DP+
        if (mounted) {
          setState(() => _statusMessage = AppLocalizations.of(context)!.fetchingProfilePackage);
        }
        final bppResp = await Es9PlusService().getBoundProfilePackage(
          smdpAddress: activationCode.smdpAddress,
          transactionId: txnId,
          prepareDownloadResponse: base64Encode(prepareDownloadResp.encode())
        );
        _log.info(
          "getBoundProfilePackage response hasBpp="
          "${bppResp['boundProfilePackage'] != null}",
        );

        if (bppResp['boundProfilePackage'] == null) {
          throw Exception("No boundProfilePackage returned from SM-DP+");
        }

        final bppBytes = _decodeEs9Base64(bppResp['boundProfilePackage'], 'boundProfilePackage');
        bppSize = bppBytes.length;
        onBppSize(bppSize);
        _log.info("Decoded bound profile package: $bppSize bytes");

        // Step 3: Load Bound Profile Package to eUICC
        if (mounted) {
          setState(() => _statusMessage = AppLocalizations.of(context)!.installing(0, bppBytes.length));
        }
        await widget.profileManager.loadBoundProfilePackage(
          bppBytes, 
          useChannel: channel,
          onProgress: (sent, total) {
            if (mounted) {
              setState(() {
                _progress = total > 0 ? (sent / total).clamp(0.0, 1.0) : 0.0;
                _statusMessage = AppLocalizations.of(context)!.installing(sent, total);
              });
            }
          },
          onStatusMessage: (msg) {
             if (mounted) {
               setState(() {
                 _statusMessage = msg;
               });
             }
          }
        );

        // Success! The session is consumed, so nothing is owed a CancelSession.
        _pendingCancelTransactionIdHex = null;
        _pendingCancelSmdpAddress = null;

        _installedIccid = _metadata?.iccid != null
            ? IccidFormatter.forDisplay(
                HexUtils.swapNibbles(HexUtils.bytesToHex(_metadata!.iccid!)),
              )
            : null;

        if (_isHalDownload) {
          final installed = await widget.profileManager.listProfiles(useChannel: channel);
          if (_installedIccid == null || !installed.any((p) => IccidFormatter.forDisplay(p.iccid) == _installedIccid)) {
            throw InstallationException(l10n.seHalInstallNotVerified);
          }
        }

        // Post-installation: Get updated free space.
        //
        // The eUICC will report its free space to a plain ES10b GetEUICCInfo2,
        // which is one APDU. The ES9+ round trip below exists only to get that
        // same figure *signed* by the eUICC, as evidence for the size
        // statistics; measured against a real SM-DP+ it costs about 1.2 s. With
        // statistics off nothing consumes the signature, so take the cheap path
        // -- the consumed size is still recorded locally either way.
        final wantsSignedInfo2 = AppSettings().enableNekokoStats;
        if (_euiccInfo1Bytes != null && wantsSignedInfo2 && !_isHalDownload) {
          try {
             if (mounted) {
               setState(() => _statusMessage = AppLocalizations.of(context)!.finalizing);
             }
             // Start a new logical sequence to get fresh eUICCInfo2
             
             // 1. Get new challenge
             final newChallenge = await widget.profileManager.getEuiccChallenge(useChannel: channel);
             
             // 2. Initiate Authentication (using stored EuiccInfo1 + new Challenge)
             // We can reuse the original download session object logic or create a temp one 
             // but we just need the request parameters.
             final tempSession = ProfileDownloadSession(
                smdpAddress: activationCode.smdpAddress,
                matchingId: activationCode.matchingId,
             );
             tempSession.processEuiccInfo1(_euiccInfo1Bytes!);
             tempSession.processEuiccChallenge(newChallenge);
             
             final initAuthReq = tempSession.getInitiateAuthenticationRequest();
             
             final initAuthResp = await Es9PlusService().initiateAuthentication(
                smdpAddress: activationCode.smdpAddress,
                euiccChallenge: base64Encode(initAuthReq.euiccChallenge!), 
                euiccInfo1: base64Encode(initAuthReq.euiccInfo1!.encode()),
                clientTransactionId: "1" // Use different transaction ID
             );
             
             if (initAuthResp['serverSigned1'] != null && 
                 initAuthResp['serverSignature1'] != null && 
                 initAuthResp['euiccCiPKIdToBeUsed'] != null && 
                 initAuthResp['serverCertificate'] != null) {
                   
                 final serverSigned1 = _decodeEs9Base64(initAuthResp['serverSigned1'], 'serverSigned1');
                 final serverSignature1 = _decodeEs9Base64(initAuthResp['serverSignature1'], 'serverSignature1');
                 final euiccCiPKId = _decodeEs9Base64(initAuthResp['euiccCiPKIdToBeUsed'], 'euiccCiPKIdToBeUsed');
                 final serverCert = _decodeEs9Base64(initAuthResp['serverCertificate'], 'serverCertificate');
                 
                 // 3. AuthenticateServer to get fresh eUICCInfo2
                 final finalAuthResp = await widget.profileManager.authenticateServer(
                    serverSigned1: serverSigned1,
                    serverSignature1: serverSignature1,
                    euiccCiPKIdToBeUsed: euiccCiPKId,
                    serverCertificate: serverCert,
                    matchingId: activationCode.matchingId,
                    useChannel: channel
                 );
                 _finalEuiccInfo2 = finalAuthResp.euiccSigned1?.euiccInfo2;
                 _authServer2Response = finalAuthResp;
             } else {
                 _log.warning("Final InitiateAuthentication failed: missing fields");
                 _finalEuiccInfo2 = await widget.profileManager.getEuiccInfo2(useChannel: channel);
             }
          } catch (e) {
             _log.warning("Failed to fetch final eUICC Info 2 via ES9+: $e");
             // Fallback
             try {
                _finalEuiccInfo2 = await widget.profileManager.getEuiccInfo2(useChannel: channel);
             } catch (e2) {
                _log.warning("Fallback getEuiccInfo2 failed: $e2");
             }
          }
        } else {
           // Reached when statistics are off, or when no EUICCInfo1 was kept.
           // One APDU, unsigned, which is all the local size record needs.
           try {
             _finalEuiccInfo2 = await widget.profileManager.getEuiccInfo2(useChannel: channel);
           } catch (e) {
             _log.warning("Failed to fetch final eUICC Info 2: $e");
           }
         }

          // Calculate and save consumed space
         if (_installedIccid != null && _authServerResponse?.euiccSigned1?.euiccInfo2?.extCardResource != null && _finalEuiccInfo2?.extCardResource != null) {
             final initialFree = _authServerResponse!.euiccSigned1!.euiccInfo2!.extCardResource?.freeNonVolatileMemory ?? 0;
             final finalFree = _finalEuiccInfo2!.extCardResource?.freeNonVolatileMemory ?? 0;
             final consumed = initialFree - finalFree;
             if (consumed > 0) {
                try {
                   // Retrieve EID if needed
                   String? eid;
                   try {
                     eid = await widget.profileManager.getEid(useChannel: channel);
                   } catch (_) {}
                   
                   if (eid != null) {
                     // Only present when the signed pair was fetched. Asserting
                     // it threw away the whole size record whenever the ES9+
                     // step was skipped or failed.
                     final signedAfter = _authServer2Response;

                     await DatabaseService().saveProfileSize(
                        eid,
                        _installedIccid!,
                        consumed,
                        info2Before: signedAfter == null
                            ? null
                            : base64Encode(_authServerResponse!.encode()),
                        info2After: signedAfter == null
                            ? null
                            : base64Encode(signedAfter.encode()),
                        bppLength: bppBytes.length,
                     );
                  }
               } catch (e) {
                  _log.warning("Failed to save profile size: $e");
               }
            }
         }

        if (_isHalDownload) {
          try {
            await NotificationService().processPendingNotifications(widget.profileManager, channel,
              autoSendInstall: true, autoRemoveInstall: false,
              autoSendEnable: true, autoRemoveEnable: false, deleteWithoutSendingEnable: false,
              autoSendDisable: true, autoRemoveDisable: false, deleteWithoutSendingDisable: false,
              autoSendDelete: false, autoRemoveDelete: false);
          } catch (e) { _log.warning('HAL installation notification reporting failed; send manually: $e'); }
        }

        if (!_isHalDownload && settings.notifProcessAfterInstall &&
            settings.isAnyNotificationProcessingEnabled) {
          try {
            await NotificationService().processPendingNotifications(
              widget.profileManager, 
              channel,
              autoSendInstall: settings.notifAutoSendInstall, autoRemoveInstall: settings.notifAutoRemoveInstall,
              autoSendEnable: settings.notifAutoSendEnable, autoRemoveEnable: settings.notifAutoRemoveEnable, deleteWithoutSendingEnable: settings.notifDeleteWithoutSendingEnable,
              autoSendDisable: settings.notifAutoSendDisable, autoRemoveDisable: settings.notifAutoRemoveDisable, deleteWithoutSendingDisable: settings.notifDeleteWithoutSendingDisable,
              autoSendDelete: settings.notifAutoSendDelete, autoRemoveDelete: settings.notifAutoRemoveDelete,
            );
          } catch (e) {
            _log.warning("Notification processing failed (non-critical): $e");
          }
        }

        // The install is done; the channel is released just below, so let
        // background card work resume even if this page stays on screen.
        _setHoldsCardSession(false);

        // If this LPA existed in the Dormant LPA Vault, automatically mark it
        // installed and link the newly assigned ICCID regardless of whether the
        // download was launched from the vault, QR scan, paste, or deep link.
        try {
          final parsedVaultLpa = LpaClipboardParser.parse(
            _controller.text.trim().isNotEmpty
                ? _controller.text.trim()
                : 'LPA:1\$${_smdpController.text.trim()}\$${_matchingIdController.text.trim()}',
          );
          if (parsedVaultLpa != null) {
            final vaultEntry = await CardVaultService().findByLpa(
              parsedVaultLpa.canonical,
            );
            if (vaultEntry?.id != null) {
              await CardVaultService().markInstalled(
                vaultEntry!.id!,
                iccid: _installedIccid,
              );
            }
          }
        } catch (e) {
          _log.fine('Dormant vault post-install status sync skipped: $e');
        }

        if (mounted) {
          setState(() {
             _isLoading = false;
             _isFinished = true;
             _statusMessage = AppLocalizations.of(context)!.profileInstalledSuccessfully;
          });
        }

        unawaited(
          _notifyInstallationReported(
            authBefore: _authServerResponse,
            authAfter: _authServer2Response,
            bppSize: bppSize,
          ),
        );
      } catch (e) {
        if (isTransientProfileDownloadBluetoothError(e)) {
          shouldCloseChannel = false;
          if (channel == _sessionChannel) _sessionChannel = null;
          _log.warning(
            'Profile download attempt '
            '${attempt.number}/${attempt.maxAttempts} lost its Bluetooth '
            'session; abandoning the stale logical channel',
          );
        }
        rethrow;
      } finally {
        if (shouldCloseChannel) {
          if (channel == _sessionChannel) _sessionChannel = null;
          try {
            await channel.close();
          } catch (_) {}
        }
      }
  }

  @override
  Widget build(BuildContext context) {
    final notifications = NotificationService();
    return ListenableBuilder(
      listenable: Listenable.merge([
        notifications.isProcessing,
        notifications.isFetching,
      ]),
      builder: (context, _) {
        final isBusy =
            _isLoading ||
            _isInternalUpdating ||
            notifications.isProcessing.value ||
            notifications.isFetching.value;
        final hasOpenRspSession = _pendingCancelTransactionIdHex != null;
        return PopScope(
          canPop: !isBusy && !hasOpenRspSession,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop || !mounted) return;
            if (isBusy) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    AppLocalizations.of(context)!.downloadBusyCannotLeave,
                  ),
                ),
              );
              return;
            }
            if (hasOpenRspSession) {
              unawaited(_cancelPreview());
            }
          },
          child: StyledHeaderScaffold(
            title: AppLocalizations.of(context)!.downloadProfileTitle,
            body: SizedBox(
              width: double.infinity,
              height: double.infinity,
              child: _buildContent(context),
            ),
          ),
        );
      },
    );
  }

  Widget _buildContent(BuildContext context) {
     if (_error != null) return _buildErrorScreen(context);
     return ValueListenableBuilder<bool>(
       valueListenable: NotificationService().isFetching,
       builder: (context, isFetching, _) {
         if (_isLoading || isFetching) return _buildLoading(context, isFetching: isFetching);
         if (_isFinished) return _buildSuccessView(context);
         if (_metadata != null) return _buildPreview(context);
         return _buildInput(context);
       },
     );
  }

  Widget _buildRspStageTimeline(
    BuildContext context,
    PilotThemeTokens tokens, {
    required int activeStage,
  }) {
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final steps = isZh
        ? const ['① 芯片握手', '② 双向验签', '③ 容量预检', '④ 写入回执']
        : const ['1. Handshake', '2. Auth', '3. Fitment', '4. Write'];

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: tokens.heroCockpitDecoration(
        radius: tokens.mediumRadius + 2,
        active: activeStage > 0,
      ),
      child: Row(
        children: [
          for (var i = 0; i < steps.length; i++) ...[
            if (i > 0) const SizedBox(width: 6),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    height: 5,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(99),
                      color: i < activeStage
                          ? tokens.success
                          : (i == activeStage
                                ? tokens.primary
                                : tokens.border),
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    steps[i],
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: i <= activeStage
                          ? FontWeight.w800
                          : FontWeight.w600,
                      color: i < activeStage
                          ? tokens.success
                          : (i == activeStage
                                ? tokens.primary
                                : tokens.textTertiary),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildLoading(BuildContext context, {bool isFetching = false}) {
    final tokens = PilotThemeTokens.of(context);
    final loadingStage = _progress != null
        ? 3
        : ((_metadata != null || _session != null) ? 1 : 0);
    return SizedBox(
      width: double.infinity,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: _buildRspStageTimeline(
                context,
                tokens,
                activeStage: loadingStage,
              ),
            ),
            const SizedBox(height: 24),
            if (_progress == null || isFetching)
              LoadingSpinner(color: tokens.primary)
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 400),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Column(
                    children: [
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final maxWidth = constraints.maxWidth;
                          return SizedBox(
                            height: 50,
                            child: Stack(
                              clipBehavior: Clip.none,
                              alignment: Alignment.bottomCenter,
                              children: [
                                Container(
                                  margin: const EdgeInsets.only(top: 40),
                                  child: LinearProgressIndicator(
                                    value: _progress,
                                    minHeight: 8,
                                    backgroundColor: tokens.cockpitSurface,
                                    valueColor: AlwaysStoppedAnimation<Color>(
                                      tokens.primary,
                                    ),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                ),
                                if (_progress != null)
                                  AnimatedPositioned(
                                    duration: const Duration(milliseconds: 30),
                                    curve: Curves.easeInOut,
                                    left: (maxWidth * _progress!) - 24,
                                    top: -5,
                                    child: Transform.flip(
                                      flipX: true,
                                      child: Image.asset(
                                        'assets/turtle.webp',
                                        width: 48,
                                        height: 48,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 12),
                      Text(
                        "${(_progress! * 100).toInt()}%",
                        style: tokens.tabularStyle(
                          weight: FontWeight.w800,
                          fontSize: 18,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 20),
            Text(
              isFetching
                  ? AppLocalizations.of(context)!.loadingNotifications
                  : (_statusMessage ??
                        AppLocalizations.of(context)!.processing),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14.5,
                height: 1.45,
                color: tokens.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInput(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final l10n = AppLocalizations.of(context)!;

    final matchingIdField = PilotLabeledField(
      label: l10n.matchingIdLabel,
      child: TextField(
        controller: _matchingIdController,
        focusNode: _matchingIdFocusNode,
        style: tokens.tabularStyle(
          fontSize: 13.5,
          color: _matchingIdErrorText != null
              ? tokens.danger
              : AppTheme.matchingId(context),
        ),
        inputFormatters: [
          FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9\-]')),
          TextInputFormatter.withFunction((oldValue, newValue) {
            return newValue.copyWith(text: newValue.text.toUpperCase());
          }),
        ],
        decoration: InputDecoration(
          hintText: l10n.matchingIdHint,
          errorText: _matchingIdErrorText,
        ),
      ),
    );

    final ccField = PilotLabeledField(
      label: l10n.confirmationCodeLabel,
      child: TextField(
        controller: _ccController,
        focusNode: _ccFocusNode,
        style: tokens.tabularStyle(
          fontSize: 13.5,
          color: AppTheme.confirmationCode(context),
        ),
        decoration: InputDecoration(hintText: l10n.confirmationCodeHint),
      ),
    );

    return DropTarget(
      onDragDone: (detail) async {
        if (detail.files.isNotEmpty) {
          await _handleImageFile(detail.files.first.path);
        }
      },
      child: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          16,
          28 + MediaQuery.paddingOf(context).bottom,
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildErrorDisplay(context),
                _buildRspStageTimeline(context, tokens, activeStage: 0),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: tokens.elevatedCardDecoration(
                    radius: tokens.cardRadius,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          PilotIconBox(
                            icon: Icons.sim_card_download_rounded,
                            tone: tokens.primary,
                            size: 38,
                            iconSize: 19,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  l10n.activationCodeTitle,
                                  style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -0.3,
                                    color: tokens.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  l10n.activationCodeSubtitle,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: tokens.textSecondary,
                                    height: 1.35,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          ListenableBuilder(
                            listenable: AppSettings(),
                            builder: (context, _) {
                              if (!AppSettings().strictSmdpTlsVerification) {
                                return const SizedBox.shrink();
                              }
                              return Padding(
                                padding: const EdgeInsets.only(left: 8),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  decoration: tokens.neutralPillDecoration(
                                    radius: 999,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.verified_user_rounded,
                                        size: 13,
                                        color: tokens.secondary,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        l10n.strictSmdpTlsBadge,
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: tokens.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      // Tier L: Multi-line GSMA LPA:1$ Activation Code Payload Box
                      PilotLabeledField(
                        label: l10n.fullActivationCodeLabel,
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              tooltip: l10n.pasteFromClipboardTooltip,
                              icon: Icon(
                                Icons.content_paste_rounded,
                                size: 17,
                                color: tokens.primary,
                              ),
                              onPressed: () async {
                                final data = await Clipboard.getData(
                                  Clipboard.kTextPlain,
                                );
                                final text = data?.text;
                                if (text != null && mounted) {
                                  if (text.startsWith('LPA:1\$')) {
                                    _controller.text = text;
                                  } else {
                                    final parsed = LpaClipboardParser.parse(
                                      text,
                                    );
                                    if (parsed != null) {
                                      _controller.text = parsed.canonical;
                                    } else {
                                      setState(
                                        () => _error = l10n.invalidLpaClipboard,
                                      );
                                    }
                                  }
                                }
                              },
                            ),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              tooltip: l10n.selectFromGalleryTooltip,
                              icon: Icon(
                                Icons.image_outlined,
                                size: 17,
                                color: tokens.textSecondary,
                              ),
                              onPressed: () async {
                                final result = await FilePicker.platform
                                    .pickFiles(type: FileType.image);
                                if (!mounted) return;
                                if (result != null &&
                                    result.files.single.path != null) {
                                  await _handleImageFile(
                                    result.files.single.path!,
                                  );
                                }
                              },
                            ),
                            if (!PlatformX.isWindows && !PlatformX.isLinux)
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                tooltip: l10n.scanQrCodeTooltip,
                                icon: Icon(
                                  Icons.qr_code_scanner_rounded,
                                  size: 17,
                                  color: tokens.primary,
                                ),
                                onPressed: () async {
                                  final code = await Navigator.push<String>(
                                    context,
                                    MaterialPageRoute(
                                      builder: (context) =>
                                          const QrScannerPage(),
                                    ),
                                  );
                                  if (code != null && mounted) {
                                    _controller.text = code;
                                  }
                                },
                              ),
                          ],
                        ),
                        child: TextField(
                          controller: _controller,
                          focusNode: _fullFocusNode,
                          autofocus: false,
                          minLines: 2,
                          maxLines: 4,
                          keyboardType: TextInputType.multiline,
                          style: tokens.tabularStyle(
                            fontSize: 13,
                            height: 1.4,
                            color: tokens.textPrimary,
                          ),
                          decoration: InputDecoration(
                            hintText: l10n.fullActivationCodeHint,
                            errorText: _fullErrorText,
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      // 100% Width SM-DP+ FQDN Field
                      PilotLabeledField(
                        label: l10n.smdpAddressLabel,
                        child: TextField(
                          controller: _smdpController,
                          focusNode: _smdpFocusNode,
                          style: tokens.tabularStyle(
                            fontSize: 13.5,
                            color: _smdpErrorText != null
                                ? tokens.danger
                                : AppTheme.smdpAddress(context),
                          ),
                          decoration: InputDecoration(
                            hintText: l10n.smdpAddressHint,
                            errorText: _smdpErrorText,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      // 64% : 36% Business-Proportional Matching ID + Confirmation Code Split
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final sideBySide =
                              _showCcInput && constraints.maxWidth >= 340;
                          if (sideBySide) {
                            return Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(flex: 64, child: matchingIdField),
                                const SizedBox(width: 10),
                                Expanded(flex: 36, child: ccField),
                              ],
                            );
                          }
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              matchingIdField,
                              if (_showCcInput) ...[
                                const SizedBox(height: 12),
                                ccField,
                              ],
                            ],
                          );
                        },
                      ),
                      if (_smdpOidController.text.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        PilotLabeledField(
                          label: l10n.smdpOidLabel,
                          child: TextField(
                            controller: _smdpOidController,
                            readOnly: true,
                            style: tokens.tabularStyle(
                              fontSize: 13,
                              color: _oidErrorText != null
                                  ? tokens.danger
                                  : AppTheme.smdpOid(context),
                            ),
                            decoration: InputDecoration(
                              errorText: _oidErrorText,
                              suffixIcon: IconButton(
                                tooltip: l10n.clear,
                                icon: const Icon(Icons.close_rounded, size: 18),
                                onPressed: () {
                                  setState(() {
                                    _touchedFields.add('oid');
                                    _smdpOidController.clear();
                                    _updateFullFromSplit();
                                  });
                                },
                              ),
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 18),
                      SizedBox(
                        height: 46,
                        child: FilledButton.icon(
                          onPressed: _startPreview,
                          icon: const Icon(
                            Icons.arrow_forward_rounded,
                            size: 18,
                          ),
                          label: Text(
                            _isHalDownload
                                ? l10n.seHalDownloadUnusedQr
                                : l10n.continueButton,
                          ),
                        ),
                      ),
                      if (!_isHalDownload) ...[
                        const SizedBox(height: 8),
                        PilotSecondaryButton(
                          expand: true,
                          onPressed: _stashCurrentCodeToVault,
                          icon: Icons.inventory_2_outlined,
                          label: l10n.stashToPendingVault,
                        ),
                      ],
                    ],
                  ),
                ),
                if (!_isHalDownload) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: tokens.surface,
                      borderRadius: BorderRadius.circular(tokens.cardRadius),
                      border: Border.all(color: tokens.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.speed_outlined,
                              size: 18,
                              color: tokens.secondary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Speedtest 公开测试 eSIM（用于验证读写链路）',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: tokens.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'LPA:1\$rsp.truphone.com\$QRF-SPEEDTEST',
                          style: tokens.tabularStyle(
                            fontSize: 11.5,
                            color: tokens.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            PilotSecondaryButton(
                              compact: true,
                              onPressed: () {
                                _controller.text =
                                    'LPA:1\$rsp.truphone.com\$QRF-SPEEDTEST';
                                setState(() {
                                  _error = null;
                                  _rawErrorDetail = null;
                                });
                              },
                              icon: Icons.edit_note_rounded,
                              label: '填入测试码',
                            ),
                            PilotSecondaryButton(
                              compact: true,
                              onPressed: () {
                                _controller.text =
                                    'LPA:1\$rsp.truphone.com\$QRF-SPEEDTEST';
                                setState(() {
                                  _error = null;
                                  _rawErrorDetail = null;
                                });
                                _startPreview();
                              },
                              icon: Icons.rocket_launch_outlined,
                              label: '一键预检 Speedtest 测试卡',
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _stashCurrentCodeToVault() async {
    final parsed = LpaClipboardParser.parse(_controller.text);
    if (parsed == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先输入或扫描有效的 LPA:1\$ 激活码')),
      );
      return;
    }
    final vault = CardVaultService();
    final existing = await vault.findByLpa(parsed.canonical);
    if (!mounted) return;
    if (existing != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('该 LPA 已存在未启用卡片库中（${existing.nickname}）')),
      );
      return;
    }
    final sizeService = ProfileSizePredictionService();
    await sizeService.ensureLoaded();
    final carrier = sizeService.inferCarrierForSmdp(parsed.smdpAddress);
    final predicted = sizeService.predictSize(
      eid: null,
      smdpAddress: parsed.smdpAddress,
      serviceProviderName: carrier,
    );
    final now = DateTime.now().millisecondsSinceEpoch;
    await vault.addEntry(
      DormantEsimEntry(
        nickname: carrier ?? parsed.smdpAddress,
        lpaCode: parsed.canonical,
        smdpAddress: parsed.smdpAddress,
        matchingId: parsed.matchingId,
        smdpOid: parsed.smdpOid,
        confirmationCode: _ccController.text.trim().isNotEmpty
            ? _ccController.text.trim()
            : parsed.confirmationCodeHint,
        carrierName: carrier,
        predictedSizeBytes: predicted,
        createdAtMs: now,
        updatedAtMs: now,
      ),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已将「${carrier ?? parsed.smdpAddress}」暂存到未启用卡片库'),
      ),
    );
  }

  Future<void> _handleImageFile(String path) async {
     if (!mounted) return;
     final l10n = AppLocalizations.of(context)!;
     setState(() {
        _isLoading = true;
        _statusMessage = l10n.analyzingImage;
        _error = null;
     });
     
     try {
        String? code;
        
        // Use zxing_lib pure dart fallback for Windows and Linux 
        // as mobile_scanner analyzeImage is not implemented there.
        // On Android/iOS, we rely on mobile_scanner and avoid linking zxing_lib via ENABLE_ZXING flag.
        const bool useZxing = bool.fromEnvironment("ENABLE_ZXING", defaultValue: true);

        if ((PlatformX.isWindows || PlatformX.isLinux) && useZxing) {
           code = await decodeQrWithZxing(path);
        } else {
           // For mobile platforms and macOS, try mobile_scanner first
           try {
              final controller = ms.MobileScannerController();
              try {
                final capture = await controller.analyzeImage(path);
                if (capture != null && capture.barcodes.isNotEmpty) {
                   code = capture.barcodes.first.rawValue;
                }
              } finally {
                await controller.dispose();
              }
           } catch (e) {
              _log.warning("mobile_scanner analyzeImage failed: $e");
              if (useZxing) {
                  _log.info("Falling back to zxing_lib.");
                  code = await decodeQrWithZxing(path);
              }
           }
        }
        
        if (code != null && mounted) {
           setState(() {
              _controller.text = code!;
              _isLoading = false;
           });
           return;
        }
        
        if (mounted) {
           setState(() {
              _isLoading = false;
              _error = l10n.noQrFoundInImage;
           });
        }
     } catch (e) {
        if (mounted) {
           setState(() {
              _isLoading = false;
              _error = "${l10n.invalidAcInImage}: $e";
           });
        }
     }
  }

  Widget _buildPreview(BuildContext context) {
    // Show metadata
    final l10n = AppLocalizations.of(context)!;
    final iccidHex = _metadata?.iccid != null ? HexUtils.swapNibbles(HexUtils.bytesToHex(_metadata!.iccid!)) : l10n.unavailable;
    final iccidDisplay = IccidFormatter.forDisplay(iccidHex);
    final name = _metadata?.profileName ?? l10n.unknownProfile;
    final provider = _metadata?.serviceProviderName ?? l10n.unknownProvider;
    
    String? flagUrl;
    final opId = _metadata?.profileOwner;
    String mcc = "";
    String mnc = "";
    if (opId != null) {
      final parsed = MccMapper.parseOperatorId(opId.mccMnc);
      if (parsed != null) {
        mcc = parsed['mcc']!;
        mnc = parsed['mnc']!;
        flagUrl = MccMapper.getFlagUrl(parsed['mcc'], mnc: parsed['mnc'], iccid: iccidHex);
      }
    }

    final tokens = PilotThemeTokens.of(context);
    final infoCard = Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        border: Border.all(color: tokens.border),
      ),
      child: Column(
        children: [
          _buildElegantInfoRow(
            Icons.business_rounded,
            l10n.provider,
            provider,
            context,
            tone: tokens.primary,
          ),
          _buildElegantInfoRow(
            Icons.sim_card_rounded,
            l10n.iccid,
            iccidDisplay,
            context,
            mono: true,
            tone: tokens.secondary,
          ),
          _buildElegantInfoRow(
            Icons.public_rounded,
            l10n.plmn,
            "$mcc $mnc",
            context,
            mono: true,
            tone: tokens.cyan,
          ),
          if (_authServerResponse
                  ?.euiccSigned1
                  ?.euiccInfo2
                  ?.extCardResource !=
              null) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      PilotIconBox(
                        icon: Icons.storage_rounded,
                        tone: tokens.primary,
                        size: 28,
                        iconSize: 14,
                      ),
                      const SizedBox(width: 10),
                      Text(
                        l10n.storage,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: tokens.textSecondary,
                        ),
                      ),
                      const SizedBox(width: 6),
                      IconButton(
                        tooltip: l10n.euiccInfo,
                        onPressed: () => EuiccInfoDialog.show(
                          context,
                          _authServerResponse!.euiccSigned1!.euiccInfo2!,
                        ),
                        icon: Icon(
                          Icons.info_outline_rounded,
                          size: 17,
                          color: tokens.primary,
                        ),
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Wrap(
                          alignment: WrapAlignment.end,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 6,
                          children: [
                            Text(
                              '${SizeFormatter.format(_authServerResponse!.euiccSigned1!.euiccInfo2!.extCardResource?.freeNonVolatileMemory ?? 0)} ${l10n.free.toUpperCase()}',
                              style: tokens.tabularStyle(
                                fontSize: 12.5,
                                weight: FontWeight.w700,
                                color: tokens.primary,
                              ),
                            ),
                            if (MediaQuery.sizeOf(context).width > 400)
                              Text(
                                '${SizeFormatter.format(_authServerResponse!.euiccSigned1!.euiccInfo2!.extCardResource?.freeVolatileMemory ?? 0)} RAM',
                                style: tokens.tabularStyle(
                                  fontSize: 12,
                                  weight: FontWeight.w600,
                                  color: tokens.textSecondary,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (_predictedSize != null) ...[
                    const SizedBox(height: 12),
                    Builder(
                      builder: (context) {
                        final freeBytes =
                            _authServerResponse!
                                .euiccSigned1!
                                .euiccInfo2!
                                .extCardResource
                                ?.freeNonVolatileMemory ??
                            0;
                        final totalRef = freeBytes > 512 * 1024
                            ? freeBytes
                            : 512 * 1024;
                        final remainAfter = (freeBytes - _predictedSize!).clamp(
                          0,
                          totalRef,
                        );
                        final remainPct = totalRef <= 0
                            ? 0
                            : ((remainAfter / totalRef) * 100)
                                  .round()
                                  .clamp(0, 100);
                        final lowSpace = freeBytes < (_predictedSize! * 1.25);
                        final warnSpace = !lowSpace && remainPct < 35;
                        final isZh = Localizations.localeOf(
                          context,
                        ).languageCode.startsWith('zh');
                        final pillTone = lowSpace
                            ? tokens.danger
                            : (warnSpace
                                  ? tokens.warning
                                  : tokens.textSecondary);
                        return Container(
                          padding: const EdgeInsets.all(12),
                          decoration: tokens.recessedBayDecoration(
                            radius: tokens.mediumRadius,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    Icons.analytics_outlined,
                                    size: 15,
                                    color: tokens.primary,
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      '${l10n.estimatedDownloadSize}: ${SizeFormatter.format(_predictedSize!)}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: tokens.tabularStyle(
                                        fontSize: 12,
                                        weight: FontWeight.w700,
                                        color: tokens.textPrimary,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7.5,
                                      vertical: 2.5,
                                    ),
                                    decoration: (lowSpace || warnSpace)
                                        ? tokens.semanticPillDecoration(
                                            pillTone,
                                            radius: 6,
                                          )
                                        : tokens.neutralPillDecoration(
                                            radius: 6,
                                          ),
                                    child: Text(
                                      lowSpace
                                          ? (isZh ? '空间告警' : 'Low NVRAM')
                                          : (isZh
                                                ? '写后余 $remainPct%'
                                                : '$remainPct% left'),
                                      style: tokens.tabularStyle(
                                        fontSize: 11,
                                        weight: FontWeight.w800,
                                        color: pillTone,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              DualColorNvramBar(
                                freeBytes: freeBytes,
                                projectedBytes: _predictedSize!,
                                totalReferenceBytes: totalRef,
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                    if ((_authServerResponse!
                                .euiccSigned1!
                                .euiccInfo2!
                                .extCardResource
                                ?.freeNonVolatileMemory ??
                            0) <
                        (_predictedSize! * 1.25))
                      Container(
                        margin: const EdgeInsets.only(top: 12),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        decoration: tokens.semanticPillDecoration(
                          tokens.danger,
                          radius: tokens.mediumRadius,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.warning_amber_rounded,
                              size: 16,
                              color: tokens.danger,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                l10n.insufficientStorageWarning,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: tokens.danger,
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
          ],
        ],
      ),
    );

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      child: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 600),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildErrorDisplay(context),
              _buildRspStageTimeline(context, tokens, activeStage: 2),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (flagUrl != null) ...[
                    IsoCountryBadge(
                      mcc: mcc,
                      mnc: mnc,
                      iccid: iccidHex,
                      carrierHint: provider,
                    ),
                    const SizedBox(width: 12),
                  ],
                  Flexible(
                    child: Text(
                      name,
                      style: TextStyle(
                        fontSize: 23,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.5,
                        color: tokens.textPrimary,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              infoCard,

              // Certificate Export Section (Developer Mode Only, Non-web)
              if (!kIsWeb &&
                  AppSettings().developerModeEnabled &&
                  _authServerResponse != null) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: tokens.surface,
                    borderRadius: BorderRadius.circular(tokens.cardRadius),
                    border: Border.all(color: tokens.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          PilotIconBox(
                            icon: Icons.terminal_rounded,
                            tone: tokens.primary,
                            size: 28,
                            iconSize: 14,
                          ),
                          const SizedBox(width: 10),
                          Text(
                            l10n.exportCertificates,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: tokens.textPrimary,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      PilotAdaptiveRow(
                        minWidth: 290,
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          _buildInlineFilledButton(
                            context,
                            onPressed:
                                _authServerResponse?.euiccCertificate != null
                                ? () => _exportCert(
                                    _authServerResponse!.euiccCertificate!,
                                    'euiccCertificate',
                                  )
                                : null,
                            icon: Icons.download_rounded,
                            label: l10n.euiccCert,
                          ),
                          _buildInlineFilledButton(
                            context,
                            onPressed:
                                _authServerResponse?.nextCertInChain != null
                                ? () => _exportCert(
                                    _authServerResponse!.nextCertInChain!,
                                    'eumCertificate',
                                  )
                                : null,
                            icon: Icons.download_rounded,
                            label: l10n.eumCert,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],

              if (_isConfirmationCodeRequired) ...[
                const SizedBox(height: 20),
                PilotLabeledField(
                  label: l10n.confirmationCodeLabel,
                  child: TextField(
                    controller: _confirmationCodeController,
                    style: tokens.monoStyle(fontSize: 13.5),
                    decoration: InputDecoration(
                      hintText: l10n.enterConfirmationCode,
                      prefixIcon: const Icon(Icons.lock_outline_rounded),
                    ),
                  ),
                ),
              ],

              const SizedBox(height: 20),
              PilotAdaptiveRow(
                minWidth: 280,
                spacing: 12,
                runSpacing: 8,
                flexes: const [44, 56],
                children: [
                  _buildInlineFilledButton(
                    context,
                    onPressed: _cancelPreview,
                    label: l10n.cancel,
                    isGrey: true,
                  ),
                  _buildInlineFilledButton(
                    context,
                    onPressed: () {
                      if (_isConfirmationCodeRequired) {
                        final code = _confirmationCodeController.text.trim();
                        if (code.isEmpty) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(l10n.confirmationCodeRequired),
                            ),
                          );
                          return;
                        }
                        _session?.setConfirmationCode(code);
                      }
                      _downloadProfile();
                    },
                    label: l10n.download,
                    isPrimary: true,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildElegantInfoRow(
    IconData icon,
    String label,
    String value,
    BuildContext context, {
    bool mono = false,
    Color? tone,
  }) {
    final tokens = PilotThemeTokens.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          PilotIconBox(
            icon: icon,
            tone: tone ?? tokens.primary,
            size: 28,
            iconSize: 14,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: tokens.textSecondary,
                  ),
                ),
                const SizedBox(width: 12),
                Flexible(
                  child: Text(
                    value,
                    style: mono
                        ? tokens.monoStyle(
                            fontSize: 12.5,
                            weight: FontWeight.w700,
                            color: tokens.textPrimary,
                          )
                        : TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: tokens.textPrimary,
                          ),
                    textAlign: TextAlign.right,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInlineFilledButton(
    BuildContext context, {
    required VoidCallback? onPressed,
    required String label,
    IconData? icon,
    bool isPrimary = false,
    bool isGrey = false,
  }) {
    final tokens = PilotThemeTokens.of(context);
    final labelText = Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    if (isPrimary) {
      return SizedBox(
        height: 46,
        child: icon != null
            ? FilledButton.icon(
                onPressed: onPressed,
                icon: Icon(icon, size: 16),
                label: labelText,
              )
            : FilledButton(onPressed: onPressed, child: labelText),
      );
    }
    if (isGrey) {
      return SizedBox(
        height: 46,
        child: OutlinedButton(
          onPressed: onPressed,
          style: OutlinedButton.styleFrom(
            backgroundColor: tokens.surfaceElevated,
            foregroundColor: tokens.textPrimary,
            side: BorderSide(color: tokens.border),
          ),
          child: labelText,
        ),
      );
    }
    return SizedBox(
      height: 44,
      child: icon != null
          ? FilledButton.tonalIcon(
              onPressed: onPressed,
              icon: Icon(icon, size: 16),
              label: labelText,
            )
          : FilledButton.tonal(onPressed: onPressed, child: labelText),
    );
  }

  Widget _buildSuccessView(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final l10n = AppLocalizations.of(context)!;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isSmall = constraints.maxWidth < 600;
        final iconSize = isSmall ? 54.0 : 72.0;
        final titleSize = isSmall ? 22.0 : 26.0;
        final horizontalPadding = isSmall ? 20.0 : 0.0;

        return SingleChildScrollView(
          padding: EdgeInsets.symmetric(
            horizontal: horizontalPadding,
            vertical: 24,
          ),
          child: Container(
            width: double.infinity,
            alignment: Alignment.center,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: _buildRspStageTimeline(
                    context,
                    tokens,
                    activeStage: 4,
                  ),
                ),
                const SizedBox(height: 18),
                SizedBox(height: isSmall ? 8 : 0),
                Container(
                  padding: EdgeInsets.all(isSmall ? 16 : 22),
                  decoration: tokens.semanticPillDecoration(
                    tokens.success,
                    radius: 999,
                  ),
                  child: Icon(
                    Icons.check_circle_outline_rounded,
                    color: tokens.success,
                    size: iconSize,
                  ),
                ),
                SizedBox(height: isSmall ? 16 : 24),
                Text(
                  l10n.installationSuccessful,
                  style: TextStyle(
                    fontSize: titleSize,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.5,
                    color: tokens.textPrimary,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  l10n.installationSuccessMessage,
                  style: TextStyle(
                    fontSize: isSmall ? 13.5 : 15,
                    color: tokens.textSecondary,
                  ),
                  textAlign: TextAlign.center,
                ),
                if (_authServerResponse
                            ?.euiccSigned1
                            ?.euiccInfo2
                            ?.extCardResource !=
                        null &&
                    _finalEuiccInfo2?.extCardResource != null) ...[
                  SizedBox(height: isSmall ? 16 : 24),
                  Builder(
                    builder: (context) {
                      final initialFree =
                          _authServerResponse!
                              .euiccSigned1!
                              .euiccInfo2!
                              .extCardResource
                              ?.freeNonVolatileMemory ??
                          0;
                      final finalFree =
                          _finalEuiccInfo2!
                              .extCardResource
                              ?.freeNonVolatileMemory ??
                          0;
                      final consumed = initialFree - finalFree;
                      final consumedStr = consumed > 0
                          ? SizeFormatter.format(consumed)
                          : l10n.lessThan1Kb;

                      return Container(
                        constraints: const BoxConstraints(maxWidth: 400),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: tokens.cockpitSurface,
                          borderRadius: BorderRadius.circular(
                            tokens.mediumRadius,
                          ),
                          border: Border.all(color: tokens.borderSubtle),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            PilotIconBox(
                              icon: Icons.storage_rounded,
                              tone: tokens.primary,
                              size: 34,
                              iconSize: 17,
                            ),
                            const SizedBox(width: 12),
                            Flexible(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    l10n.consumed,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: tokens.textSecondary,
                                    ),
                                  ),
                                  Text(
                                    consumedStr,
                                    overflow: TextOverflow.ellipsis,
                                    style: tokens.tabularStyle(
                                      fontSize: 14.5,
                                      weight: FontWeight.w800,
                                      color: tokens.textPrimary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 16),
                            Container(
                              width: 1,
                              height: 30,
                              color: tokens.borderSubtle,
                            ),
                            const SizedBox(width: 16),
                            Flexible(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    l10n.free,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: tokens.textSecondary,
                                    ),
                                  ),
                                  Text(
                                    SizeFormatter.format(finalFree),
                                    overflow: TextOverflow.ellipsis,
                                    style: tokens.tabularStyle(
                                      fontSize: 14.5,
                                      weight: FontWeight.w800,
                                      color: tokens.primary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ],
                SizedBox(height: isSmall ? 28 : 40),
                Container(
                  width: isSmall ? double.infinity : 400,
                  constraints: const BoxConstraints(maxWidth: 400),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      FilledButton.icon(
                        onPressed: _isHalDownload
                            ? () => Navigator.pop(context, true)
                            : _handleEnable,
                        icon: const Icon(Icons.flash_on_rounded),
                        label: Text(
                          _isHalDownload
                              ? l10n.seHalReturnToEnable
                              : l10n.enableProfileNow,
                        ),
                      ),
                      const SizedBox(height: 10),
                      FilledButton.tonalIcon(
                        onPressed: _handleRename,
                        icon: const Icon(Icons.edit_outlined),
                        label: Text(l10n.renameProfile),
                      ),
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: () => Navigator.pop(context, true),
                        icon: const Icon(Icons.check_rounded),
                        label: Text(l10n.done),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _handleEnable() async {
    if (_installedIccid == null) return;
    setState(() {
      _isLoading = true;
      _statusMessage = AppLocalizations.of(context)!.enablingProfile;
    });
    try {
      await widget.adapter.connect(widget.reader);
      await widget.profileManager.enableProfile(_installedIccid!);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppLocalizations.of(context)!.profileEnabledSuccessfully)));
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _handleRename() async {
    if (_installedIccid == null) return;
    final controller = TextEditingController(text: _metadata?.profileName);
    String? newName;
    try {
      newName = await showGeneralDialog<String>(
        context: context,
        barrierDismissible: true,
        barrierLabel: AppLocalizations.of(context)!.dismiss,
        barrierColor: PilotThemeTokens.of(context).scrim,
        transitionDuration: PilotThemeTokens.motionDuration(context),
        pageBuilder: (dialogCtx, anim1, anim2) {
          final tokens = PilotThemeTokens.of(dialogCtx);
          final l10n = AppLocalizations.of(dialogCtx)!;
          return SimpleDialogContainer(
            title: l10n.renameProfile,
            secondaryActionLabel: l10n.cancel,
            onSecondaryAction: () => Navigator.pop(dialogCtx),
            primaryActionLabel: l10n.rename,
            onPrimaryAction: () => Navigator.pop(dialogCtx, controller.text),
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    l10n.enterNewProfileName,
                    style: TextStyle(
                      fontSize: 13.5,
                      color: tokens.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 14),
                  PilotLabeledField(
                    label: l10n.profileName,
                    child: TextField(
                      controller: controller,
                      autofocus: true,
                      decoration: InputDecoration(
                        hintText: l10n.profileNameHint,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    } finally {
      Future<void>.delayed(
        const Duration(milliseconds: 350),
        controller.dispose,
      );
    }

    if (!mounted) return;
    if (newName != null && newName.isNotEmpty) {
      setState(() {
        _isLoading = true;
        _statusMessage = AppLocalizations.of(context)!.updatingProfile; // Using existing updatingProfile key
      });
      try {
        await widget.adapter.connect(widget.reader);
        await widget.profileManager.renameProfile(_installedIccid!, newName);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppLocalizations.of(context)!.profileRenamedSuccessfully)));
          Navigator.pop(context, true);
        }
      } catch (e) {
        if (mounted) setState(() => _error = e.toString());
      } finally {
        if (mounted) setState(() => _isLoading = false);
      }
    }
  }

  Widget _buildErrorScreen(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final l10n = AppLocalizations.of(context)!;
    return LayoutBuilder(
      builder: (context, constraints) {
        final isSmall = constraints.maxWidth < 600;
        final iconSize = isSmall ? 54.0 : 72.0;

        return SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          child: Center(
            child: Container(
              constraints: const BoxConstraints(maxWidth: 600),
              padding: EdgeInsets.symmetric(
                horizontal: 20,
                vertical: isSmall ? 32 : 48,
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    padding: EdgeInsets.all(isSmall ? 16 : 22),
                    decoration: tokens.semanticPillDecoration(
                      tokens.danger,
                      radius: 999,
                    ),
                    child: Icon(
                      Icons.error_outline_rounded,
                      color: tokens.danger,
                      size: iconSize,
                    ),
                  ),
                  SizedBox(height: isSmall ? 20 : 28),
                  Text(
                    l10n.downloadFailed,
                    style: TextStyle(
                      fontSize: isSmall ? 22 : 26,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.5,
                      color: tokens.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: tokens.cockpitSurface,
                      borderRadius: BorderRadius.circular(tokens.cardRadius),
                      border: Border.all(
                        color: tokens.danger.withValues(alpha: 0.36),
                      ),
                    ),
                    child: Text(
                      _error!,
                      style: TextStyle(
                        fontSize: 14,
                        color: tokens.textPrimary,
                        height: 1.5,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  if (_rawErrorDetail != null && _rawErrorDetail != _error) ...[
                    const SizedBox(height: 12),
                    PilotCollapsibleSection(
                      flat: true,
                      title: Localizations.localeOf(context).languageCode.startsWith('zh')
                          ? '查看技术详情'
                          : 'Technical details',
                      icon: Icons.terminal_rounded,
                      tone: tokens.textSecondary,
                      children: [
                        SelectableText(
                          _rawErrorDetail!,
                          style: tokens.monoStyle(
                            fontSize: 11.5,
                            color: tokens.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (_isStrictTlsCertificateFailure(_rawErrorDetail ?? _error))
                    _buildStrictTlsFallbackCard(context, tokens, l10n),
                  SizedBox(height: isSmall ? 28 : 40),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Expanded(
                        flex: 44,
                        child: _buildInlineFilledButton(
                          context,
                          onPressed: () async {
                            if (_pendingCancelTransactionIdHex != null) {
                              await _cancelRspSession();
                            } else {
                              final stale = _sessionChannel;
                              _sessionChannel = null;
                              if (stale != null) {
                                unawaited(stale.close().catchError((Object _) {}));
                              }
                              _setHoldsCardSession(false);
                            }
                            if (!mounted) return;
                            setState(() {
                              _error = null;
                              _rawErrorDetail = null;
                              _metadata = null;
                              _session = null;
                              _progress = null;
                            });
                          },
                          label: l10n.tryAgain,
                          isGrey: true,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 56,
                        child: _buildInlineFilledButton(
                          context,
                          onPressed: () {
                            if (_pendingCancelTransactionIdHex != null) {
                              unawaited(_cancelPreview());
                            } else {
                              Navigator.pop(context);
                            }
                          },
                          label: l10n.close,
                          isPrimary: true,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildErrorDisplay(BuildContext context) {
    if (_error == null) return const SizedBox.shrink();
    final tokens = PilotThemeTokens.of(context);
    final l10n = AppLocalizations.of(context)!;

    return Container(
      margin: const EdgeInsets.only(bottom: 18),
      decoration: tokens.semanticPillDecoration(
        tokens.danger,
        radius: tokens.cardRadius,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PilotIconBox(
              icon: Icons.error_outline_rounded,
              tone: tokens.danger,
              size: 34,
              iconSize: 17,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.downloadFailed,
                    style: TextStyle(
                      color: tokens.danger,
                      fontWeight: FontWeight.w800,
                      fontSize: 13.5,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    _error!,
                    style: TextStyle(
                      color: tokens.textPrimary,
                      fontSize: 12.5,
                      height: 1.45,
                    ),
                  ),
                  if (_rawErrorDetail != null && _rawErrorDetail != _error) ...[
                    const SizedBox(height: 8),
                    PilotCollapsibleSection(
                      flat: true,
                      title: Localizations.localeOf(context).languageCode.startsWith('zh')
                          ? '查看技术详情'
                          : 'Technical details',
                      children: [
                        SelectableText(
                          _rawErrorDetail!,
                          style: tokens.monoStyle(
                            fontSize: 11.5,
                            color: tokens.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (_isStrictTlsCertificateFailure(_rawErrorDetail ?? _error))
                    _buildStrictTlsFallbackCard(
                      context,
                      tokens,
                      l10n,
                      compact: true,
                    ),
                ],
              ),
            ),
            IconButton(
              tooltip: l10n.close,
              onPressed: () => setState(() {
                _error = null;
                _rawErrorDetail = null;
              }),
              icon: Icon(Icons.close_rounded, color: tokens.danger, size: 19),
            ),
          ],
        ),
      ),
    );
  }

  bool _isStrictTlsCertificateFailure(String? errorText) {
    if (errorText == null || !AppSettings().strictSmdpTlsVerification) {
      return false;
    }
    return RegExp(
      r'HandshakeException|CERTIFICATE_VERIFY_FAILED|TlsException|'
      r'unable to get local issuer certificate|self[- ]signed certificate|'
      r'certificate verify failed',
      caseSensitive: false,
    ).hasMatch(errorText);
  }

  Widget _buildStrictTlsFallbackCard(
    BuildContext context,
    PilotThemeTokens tokens,
    AppLocalizations l10n, {
    bool compact = false,
  }) {
    return Container(
      width: double.infinity,
      margin: EdgeInsets.only(top: compact ? 10 : 14),
      padding: EdgeInsets.all(compact ? 12 : 14),
      decoration: tokens.semanticPillDecoration(
        tokens.warning,
        radius: tokens.mediumRadius,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.verified_user_outlined,
                size: 17,
                color: tokens.warning,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  l10n.strictSmdpTlsHandshakeHint,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.45,
                    color: tokens.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: () async {
              await AppSettings().setStrictSmdpTlsVerification(false);
              if (!mounted) return;
              setState(() {
                _error = null;
                _metadata = null;
                _session = null;
                _progress = null;
              });
            },
            icon: Icon(
              Icons.shield_outlined,
              size: 16,
              color: tokens.warning,
            ),
            style: OutlinedButton.styleFrom(
              foregroundColor: tokens.textPrimary,
              side: BorderSide(
                color: tokens.warning.withValues(alpha: 0.45),
              ),
              minimumSize: const Size.fromHeight(44),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(tokens.smallRadius),
              ),
            ),
            label: Text(
              l10n.strictSmdpTlsDisableAndRetry,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }



  Future<void> _exportCert(Certificate cert, String prefix) async {
    if (kIsWeb) return;
    
    try {
      final eid = await widget.profileManager.getEid().catchError((_) => 'unknown');
      if (!mounted) return;
      final filename = '$prefix.$eid.der';
      
      final outputFile = await FilePicker.platform.saveFile(
        dialogTitle: AppLocalizations.of(context)!.saveCertificate,
        fileName: filename,
        type: FileType.custom,
        allowedExtensions: ['der'],
      );
      
      if (outputFile != null) {
        await io.File(outputFile).writeAsBytes(cert.encode());
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppLocalizations.of(context)!.savedSuccessfully)));
        }
      }
    } catch (e) {
      _log.severe('Export error: $e');
      if (mounted) {
        final isZh = Localizations.localeOf(
          context,
        ).languageCode.startsWith('zh');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: PilotThemeTokens.of(context).dangerSolid,
            content: Text(isZh ? '导出证书失败：$e' : 'Export error: $e'),
          ),
        );
      }
    }
  }

  Future<void> _notifyInstallationReported({
    required AuthenticateResponseOk? authBefore,
    AuthenticateResponseOk? authAfter,
    String? installResult,
    int? bppSize,
    PendingNotification? notification,
  }) async {
    return PluginManager().notifyInstallationReported(
      InstallationReportContext(
        session: _session,
        authBefore: authBefore,
        authAfter: authAfter,
        installResult: installResult,
        bppSize: bppSize,
        notification: notification,
      ),
    );
  }

  void _handleInstallationFailure(
    dynamic e,
    AuthenticateResponseOk? authBefore, {
    int? bppSize,
    StackTrace? stackTrace,
  }) {
    _log.severe("Download failed: $e", e, stackTrace);
    final leakedChannel = _sessionChannel;
    _sessionChannel = null;
    if (leakedChannel != null) {
      unawaited(leakedChannel.close().catchError((Object _) {}));
    }
    _setHoldsCardSession(false);
    if (mounted) {
      final local = AppLocalizations.of(context)!;
      final (summary, detail) = _humanizeDownloadError(e, local);
      setState(() {
        _isLoading = false;
        _error = summary;
        _rawErrorDetail = detail;
      });
    }

    PendingNotification? notification;
    if (e is InstallationException) {
      notification = e.notification;
    }
    
    if (authBefore != null) {
      _notifyInstallationReported(
        authBefore: authBefore,
        installResult: e.toString(),
        bppSize: bppSize,
        notification: notification,
      );
    }
  }

}
