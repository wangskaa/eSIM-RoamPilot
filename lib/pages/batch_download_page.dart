import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../l10n/app_localizations.dart';
import '../logic/profile_manager.dart';
import '../adapter/euicc_adapter.dart';
import '../models/activation_code.dart';
import '../models/asn1/rsp_definitions.g.dart';
import '../services/es9plus_service.dart';
import '../utils/foreground_card_session.dart';
import '../utils/hex_utils.dart';
import '../utils/crypto_utils.dart';
import '../utils/iccid_formatter.dart';
import '../utils/size_formatter.dart';
import '../utils/swallowed_error.dart';
import '../widgets/styled_header_scaffold.dart';
import '../widgets/common/pilot_visuals.dart';
import '../widgets/common/simple_dialog_container.dart';
import '../theme/pilot_theme_tokens.dart';
import '../logic/profile_download_session.dart';
import '../widgets/lpa_text_editing_controller.dart';
import 'package:logging/logging.dart';
import '../services/notification_service.dart';
import '../settings/app_settings.dart';
import '../services/database_service.dart';
import 'dart:io' as io;
import 'package:file_picker/file_picker.dart';
import '../services/profile_size_prediction_service.dart';
import '../plugins/plugin_base.dart';
import '../plugins/plugin_manager.dart';

typedef BatchEuiccCancelFn =
    Future<Uint8List?> Function(Uint8List transactionId);

typedef BatchSmdpCancelFn =
    Future<void> Function({
      required String smdpAddress,
      required String transactionId,
      required String cancelSessionResponseBase64,
    });

/// Guarantees that an authenticated RSP transaction in [BatchDownloadPage] is
/// cancelled on both the eUICC (`ES10b.CancelSession`) and SM-DP+
/// (`ES9+.CancelSession`) whenever any error or cancellation occurs before
/// `loadBoundProfilePackage` is entered.
class BatchRspCancelGuard {
  BatchRspCancelGuard({
    required Set<String> cancelledTxnIds,
    required BatchEuiccCancelFn euiccCancel,
    required BatchSmdpCancelFn smdpCancel,
    Logger? logger,
  }) : _cancelledTxnIds = cancelledTxnIds,
       _euiccCancel = euiccCancel,
       _smdpCancel = smdpCancel,
       _logger = logger ?? Logger('BatchDownloadPage');

  final Set<String> _cancelledTxnIds;
  final BatchEuiccCancelFn _euiccCancel;
  final BatchSmdpCancelFn _smdpCancel;
  final Logger _logger;

  String? _transactionIdHex;
  String? _smdpAddress;
  bool _bppLoadEntered = false;

  void markSessionAuthenticated({
    required String transactionIdHex,
    required String smdpAddress,
  }) {
    _transactionIdHex = transactionIdHex;
    _smdpAddress = smdpAddress;
  }

  void markBppLoadEntered() {
    _bppLoadEntered = true;
  }

  Future<void> cancelIfPending() async {
    final txnHex = _transactionIdHex;
    final smdp = _smdpAddress;
    if (_bppLoadEntered ||
        txnHex == null ||
        txnHex.isEmpty ||
        smdp == null ||
        !_cancelledTxnIds.add(txnHex)) {
      return;
    }
    Uint8List? euiccEncoded;
    try {
      euiccEncoded = await _euiccCancel(HexUtils.hexToBytes(txnHex));
    } catch (e, st) {
      logSwallowed(_logger, 'Batch ES10b.CancelSession', e, st);
    }
    if (euiccEncoded != null) {
      try {
        await _smdpCancel(
          smdpAddress: smdp,
          transactionId: txnHex,
          cancelSessionResponseBase64: base64Encode(euiccEncoded),
        );
      } catch (e, st) {
        logSwallowed(_logger, 'Batch ES9+.cancelSession', e, st);
      }
    }
  }
}

class BatchDownloadItem {
  final String lpa;
  String status = 'Pending';
  String? iccid;
  int? size;
  bool isSuccess = false;
  bool isError = false;
  String? message;

  String localizedStatus(bool isZh) {
    if (!isZh) return status;
    return switch (status) {
      'Pending' => '待处理',
      'Running' => '写入中',
      'Success' => '已完成',
      'Error' => '失败',
      _ => status,
    };
  }

  BatchDownloadItem({required this.lpa});
}

class _AuthResult {
  final ProfileDownloadSession session;
  final int? initialFreeMemory;
  final AuthenticateResponseOk? authBefore;
  final Uint8List? euiccInfo1; // Needed for re-auth
  _AuthResult(
    this.session,
    this.initialFreeMemory,
    this.authBefore,
    this.euiccInfo1,
  );
}

class _InstallResult {
  final int? freeMemory;
  final AuthenticateResponseOk? authAfter;
  final int bppSize;
  _InstallResult(this.freeMemory, this.authAfter, this.bppSize);
}

class BatchDownloadPage extends StatefulWidget {
  final ProfileManager profileManager;
  final Adapter adapter;
  final Reader reader;

  const BatchDownloadPage({
    super.key,
    required this.profileManager,
    required this.adapter,
    required this.reader,
  });

  @override
  State<BatchDownloadPage> createState() => _BatchDownloadPageState();
}

class _BatchDownloadPageState extends State<BatchDownloadPage> {
  static final Logger _log = Logger('BatchDownloadPage');
  final LpaTextEditingController _inputController = LpaTextEditingController();
  List<BatchDownloadItem> _items = [];
  bool _isProcessing = false;
  bool _isFinished = false;
  int _currentIndex = -1;
  bool _stopRequested = false;
  int? _remainingSpace;
  int _totalPredictedSize = 0;
  String? _eid;

  @override
  void initState() {
    super.initState();
    _updateRemainingSpace();
  }

  @override
  void dispose() {
    _stopRequested = true;
    _inputController.dispose();
    super.dispose();
  }

  Future<void> _updateRemainingSpace() async {
    try {
      await widget.adapter.runExclusive(() async {
        await widget.adapter.connect(widget.reader);
        final channel = await widget.profileManager.openSession();
        try {
          final info2 = await widget.profileManager.getEuiccInfo2(
            useChannel: channel,
          );
          final eid = await widget.profileManager.getEid(useChannel: channel);
          if (mounted) {
            setState(() {
              _remainingSpace = info2.extCardResource?.freeNonVolatileMemory;
              _eid = eid;
            });
            if (!_isProcessing) {
              unawaited(
                _parseInput(),
              ); // Re-parse to update predictions with EID
            }
          }
        } finally {
          await channel.close();
        }
      });
    } catch (e) {
      _log.warning("Failed to update remaining space: $e");
    }
  }

  Future<void> _parseInput() async {
    final text = _inputController.text;
    final lines = text.split('\n');
    final List<BatchDownloadItem> newItems = [];
    final lpaRegex = RegExp(r'LPA:1\$[^\$]+\$[^\$]+');

    int totalPredicted = 0;
    await ProfileSizePredictionService().ensureLoaded();

    for (var line in lines) {
      line = line.trim();
      if (line.isEmpty) continue;
      if (lpaRegex.hasMatch(line)) {
        final item = BatchDownloadItem(lpa: line);
        final ac = ActivationCode.parse(line);
        if (ac != null) {
          final predicted = ProfileSizePredictionService().predictSize(
            eid: _eid,
            smdpAddress: ac.smdpAddress,
          );
          if (predicted != null) {
            item.size = predicted;
            totalPredicted += predicted;
          }
        }
        newItems.add(item);
      }
      if (newItems.length >= 20) break;
    }

    if (mounted) {
      setState(() {
        _items = newItems;
        _totalPredictedSize = totalPredicted;
        _isFinished = false;
      });
    }
  }

  Future<void> _startBatch() async {
    await _parseInput();
    if (!mounted || _items.isEmpty) return;

    setState(() {
      _isProcessing = true;
      _isFinished = false;
      _currentIndex = 0;
      _stopRequested = false;
    });

    ForegroundCardSession.begin();
    try {
      for (int i = 0; i < _items.length; i++) {
      if (_stopRequested || !mounted) break;

      setState(() {
        _currentIndex = i;
        _items[i].status = 'Running';
      });

      try {
        await _downloadSingle(i);
        if (mounted) {
          setState(() {
            _items[i].status = 'Success';
            _items[i].message = null; // Clear any transient status
            _items[i].isSuccess = true;
          });
        }
        await _updateRemainingSpace();
      } catch (e) {
        _log.severe("Batch item $i failed: $e");
        if (mounted) {
          setState(() {
            _items[i].status = 'Error';
            _items[i].isError = true;
            _items[i].message = e.toString();
          });
        }

        // Reporting failure happens inside _downloadSingle or via specialized handler soon

        // Check for insufficient space error
        final errMsg = e.toString().toLowerCase();
        if (errMsg.contains('mem') ||
            errMsg.contains('space') ||
            errMsg.contains('6a84') ||
            errMsg.contains('6985')) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  AppLocalizations.of(context)!.insufficientSpaceStoppingBatch,
                ),
                backgroundColor: PilotThemeTokens.of(context).dangerSolid,
              ),
            );
          }
          break;
        }
      }
    }

    if (mounted) {
      // Items that are NOT success are put back into the input field
      final uncompleted = _items
          .where((item) => !item.isSuccess)
          .map((e) => e.lpa)
          .toList();

      if (uncompleted.isNotEmpty) {
        _inputController.text = uncompleted.join('\n');
      } else {
        _inputController.clear();
      }

      setState(() {
        _isProcessing = false;
        _isFinished = true;
        _currentIndex = -1;
      });
    }
    } finally {
      ForegroundCardSession.end();
    }
  }

  Future<void> _downloadSingle(int index) async {
    final item = _items[index];
    final l10n = AppLocalizations.of(context)!;
    final ac = ActivationCode.parse(item.lpa);
    if (ac == null) throw Exception("Invalid LPA format");

    _AuthResult? authResult;
    int? finalFree;
    AuthenticateResponseOk? authAfter;
    final rspCancelGuard = _createRspCancelGuard();

    try {
      // Step 1: Authentication & Metadata
      authResult = await _authenticate(ac, index, rspCancelGuard);
      final session = authResult.session;
      final initialFreeMemory = authResult.initialFreeMemory;

      final metadata = session.getProfileMetadata();
      if (metadata == null) throw Exception("Failed to retrieve metadata");

      final String? rawIccid = metadata.iccid != null
          ? IccidFormatter.forDisplay(
              HexUtils.swapNibbles(HexUtils.bytesToHex(metadata.iccid!)),
            )
          : null;
      item.iccid = rawIccid;

      // Step 2: Confirmation Code Handling
      final signed2 = session.getSmdpSigned2();
      if (signed2?.ccRequiredFlag == true) {
        if (!mounted) throw Exception("Batch download cancelled");
        setState(() => item.status = l10n.confirmationCodeRequired);
        final code = await _promptConfirmationCode(index, ac.smdpAddress);
        if (code == null) throw Exception("Confirmation code required");
        session.setConfirmationCode(code);
      } else if (ac.confirmationCode != null && ac.confirmationCode != '1') {
        session.setConfirmationCode(ac.confirmationCode!);
      }

      // Step 3: Download & Install
      final installResult = await _install(
        session,
        ac,
        index,
        authResult.euiccInfo1,
        rspCancelGuard,
      );
      finalFree = installResult.freeMemory;
      authAfter = installResult.authAfter;
      final bppSize = installResult.bppSize;

      // Step 4: Calculate Consumed Storage (for UI)
      if (initialFreeMemory != null && finalFree != null) {
        final consumed = initialFreeMemory - finalFree;
        if (consumed > 0) {
          if (mounted) setState(() => item.size = consumed);

          // Save to Database for recognition in profile list
          try {
            await widget.adapter.runExclusive(() async {
              final channel = await widget.profileManager.openSession();
              try {
                final eid = await widget.profileManager.getEid(
                  useChannel: channel,
                );
                if (rawIccid != null) {
                  await DatabaseService().saveProfileSize(
                    eid,
                    rawIccid,
                    consumed,
                    info2Before: authResult!.authBefore != null
                        ? base64Encode(authResult.authBefore!.encode())
                        : null,
                    info2After: authAfter != null
                        ? base64Encode(authAfter.encode())
                        : null,
                    bppLength: bppSize,
                  );
                }
              } finally {
                await channel.close();
              }
            });
          } catch (e) {
            _log.warning("Failed to save profile size to DB: $e");
          }
        }
      }

      if (authResult.authBefore != null) {
        await _notifyInstallationReported(
          session: session,
          authBefore: authResult.authBefore,
          authAfter: authAfter,
          bppSize: bppSize,
        );
      }
    } catch (e) {
      await rspCancelGuard.cancelIfPending();
      if (authResult?.authBefore != null) {
        unawaited(
          _notifyInstallationReported(
            session: authResult?.session,
            authBefore: authResult?.authBefore,
            installResult: e.toString(),
            bppSize: null,
          ).catchError((Object _) {}),
        );
      }
      rethrow;
    }
  }

  final Set<String> _cancelledTxnIds = <String>{};

  BatchRspCancelGuard _createRspCancelGuard() => BatchRspCancelGuard(
    cancelledTxnIds: _cancelledTxnIds,
    logger: _log,
    euiccCancel: (txnBytes) => widget.adapter.runExclusive(() async {
      await widget.adapter.connect(widget.reader);
      final resp = await widget.profileManager.cancelSession(
        transactionId: txnBytes,
        reason: CancelSessionReason.endUserRejection,
      );
      return resp.encode();
    }),
    smdpCancel: ({
      required smdpAddress,
      required transactionId,
      required cancelSessionResponseBase64,
    }) => Es9PlusService().cancelSession(
      smdpAddress: smdpAddress,
      transactionId: transactionId,
      cancelSessionResponse: cancelSessionResponseBase64,
    ),
  );

  Future<_AuthResult> _authenticate(
    ActivationCode ac,
    int index,
    BatchRspCancelGuard rspCancelGuard,
  ) => widget.adapter.runExclusive(
    () => _authenticateLocked(ac, index, rspCancelGuard),
  );

  Future<_AuthResult> _authenticateLocked(
    ActivationCode ac,
    int index,
    BatchRspCancelGuard rspCancelGuard,
  ) async {
    final item = _items[index];
    final l10n = AppLocalizations.of(context)!;

    if (mounted) setState(() => item.status = l10n.connectingToEuicc);
    await widget.adapter.connect(widget.reader);
    final channel = await widget.profileManager.openSession();
    try {
      if (mounted) {
        setState(() => item.status = l10n.gettingChallenge);
      }
      final challengeBytes = await widget.profileManager.getEuiccChallenge(
        useChannel: channel,
      );
      final info1Bytes = await widget.profileManager.getEuiccInfo1(
        useChannel: channel,
      );

      // Try to get initial free memory for size calculation
      int? initialFree;
      AuthenticateResponseOk? authBefore;
      try {
        final info2 = await widget.profileManager.getEuiccInfo2(
          useChannel: channel,
        );
        initialFree = info2.extCardResource?.freeNonVolatileMemory;
      } catch (_) {}

      final session = ProfileDownloadSession(
        smdpAddress: ac.smdpAddress,
        matchingId: ac.matchingId,
      );
      session.processEuiccInfo1(info1Bytes);
      session.processEuiccChallenge(challengeBytes);

      if (mounted) {
        setState(() => item.status = l10n.authenticatingWithSmdp);
      }
      final initAuthReq = session.getInitiateAuthenticationRequest();
      final initAuthResp = await Es9PlusService().initiateAuthentication(
        smdpAddress: ac.smdpAddress,
        euiccChallenge: base64Encode(initAuthReq.euiccChallenge!),
        euiccInfo1: base64Encode(initAuthReq.euiccInfo1!.encode()),
        clientTransactionId: "batch_$index",
      );

      final serverSigned1 = base64Decode(initAuthResp['serverSigned1']);
      final serverSignature1 = base64Decode(initAuthResp['serverSignature1']);
      final euiccCiPKId = base64Decode(initAuthResp['euiccCiPKIdToBeUsed']);
      final serverCert = base64Decode(initAuthResp['serverCertificate']);
      final txnId = initAuthResp['transactionId'] as String;

      session.processInitiateAuthenticationResponse(
        'Executed-Success',
        txnId,
        serverCert,
      );

      if (mounted) {
        setState(() => item.status = l10n.verifyingSignatures);
      }
      final authServerResp = await widget.profileManager.authenticateServer(
        serverSigned1: serverSigned1,
        serverSignature1: serverSignature1,
        euiccCiPKIdToBeUsed: euiccCiPKId,
        serverCertificate: serverCert,
        matchingId: ac.matchingId,
        useChannel: channel,
      );
      authBefore = authServerResp;
      session.processAuthenticateServerResponse(authServerResp);
      final authenticatedTxnHex = session.getTransactionIdHex();
      if (authenticatedTxnHex != null && authenticatedTxnHex.isNotEmpty) {
        rspCancelGuard.markSessionAuthenticated(
          transactionIdHex: authenticatedTxnHex,
          smdpAddress: ac.smdpAddress,
        );
      }

      if (mounted) {
        setState(() => item.status = l10n.retrievingMetadata);
      }
      final authClientReq = session.getAuthenticateClientRequest();
      final clientResp = await Es9PlusService().authenticateClient(
        smdpAddress: ac.smdpAddress,
        transactionId: txnId,
        authenticateServerResponse: base64Encode(
          authClientReq.authenticateServerResponse!.encode(),
        ),
      );

      if (clientResp['profileMetadata'] != null) {
        final metadataBytes = base64Decode(clientResp['profileMetadata']);
        final metadata = StoreMetadataRequest.decode(metadataBytes);

        final authClientResponse = AuthenticateClientResponseEs9(
          authenticateClientOk: AuthenticateClientOk(
            transactionId: session.getTransactionId(),
            profileMetadata: metadata,
            smdpSigned2: clientResp['smdpSigned2'] != null
                ? SmdpSigned2.decode(base64Decode(clientResp['smdpSigned2']))
                : null,
            smdpSignature2: clientResp['smdpSignature2'] != null
                ? base64Decode(clientResp['smdpSignature2'])
                : null,
            smdpCertificate: clientResp['smdpCertificate'] != null
                ? Certificate.decode(
                    base64Decode(clientResp['smdpCertificate']),
                  )
                : null,
          ),
        );

        session.processAuthenticateClientResponse(
          'Executed-Success',
          authClientResponse,
        );
        return _AuthResult(session, initialFree, authBefore, info1Bytes);
      } else {
        throw Exception("No profile metadata returned.");
      }
    } finally {
      await channel.close();
    }
  }

  Future<_InstallResult> _install(
    ProfileDownloadSession session,
    ActivationCode ac,
    int index,
    Uint8List? euiccInfo1,
    BatchRspCancelGuard rspCancelGuard,
  ) => widget.adapter.runExclusive(
    () => _installLocked(session, ac, index, euiccInfo1, rspCancelGuard),
  );

  Future<_InstallResult> _installLocked(
    ProfileDownloadSession session,
    ActivationCode ac,
    int index,
    Uint8List? euiccInfo1,
    BatchRspCancelGuard rspCancelGuard,
  ) async {
    final item = _items[index];
    final l10n = AppLocalizations.of(context)!;
    final channel = await widget.profileManager.openSession();
    try {
      final smdpSigned2 = session.getSmdpSigned2()!;
      final smdpSignature2 = session.getSmdpSignature2()!;
      final serverCert = session.getServerCertificate()!;
      final txnId = session.getTransactionIdHex()!;

      Uint8List? hashCc;
      if (session.confirmationCode != null) {
        hashCc = CryptoUtils.computeHashCc(
          session.confirmationCode!,
          session.getTransactionId()!,
        );
      }

      if (mounted) {
        setState(() => item.status = l10n.preparingEuicc);
      }
      final settings = AppSettings();
      if (settings.notifProcessBeforeDownload &&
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
          _log.warning("Pre-download notification processing failed: $e");
        }
      }

      final prepareDownloadResp = await widget.profileManager.prepareDownload(
        smdpSigned2: smdpSigned2.encode(),
        smdpSignature2: smdpSignature2,
        smdpCertificate: serverCert,
        hashCc: hashCc,
        useChannel: channel,
      );

      if (mounted) {
        setState(() => item.status = l10n.fetchingProfilePackage);
      }
      final bppResp = await Es9PlusService().getBoundProfilePackage(
        smdpAddress: ac.smdpAddress,
        transactionId: txnId,
        prepareDownloadResponse: base64Encode(prepareDownloadResp.encode()),
      );

      if (bppResp['boundProfilePackage'] == null) {
        throw Exception("No boundProfilePackage returned from SM-DP+");
      }

      final bppBytes = base64Decode(bppResp['boundProfilePackage']);
      if (mounted) {
        setState(() {
          item.status = l10n.installing(0, bppBytes.length);
        });
      }

      rspCancelGuard.markBppLoadEntered();
      await widget.profileManager.loadBoundProfilePackage(
        bppBytes,
        useChannel: channel,
        onProgress: (sent, total) {
          if (mounted) {
            setState(() {
              item.status = l10n.installing(sent, total);
            });
          }
        },
      );

      if (mounted) {
        setState(() => item.status = l10n.finalizing);
      }
      if (settings.notifProcessAfterInstall &&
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
        } catch (_) {}
      }

      // Post-installation: Get updated free space via re-auth (normal behavior)
      int? finalFree;
      AuthenticateResponseOk? authAfter;
      try {
        if (euiccInfo1 != null) {
          final newChallenge = await widget.profileManager.getEuiccChallenge(
            useChannel: channel,
          );
          final tempSession = ProfileDownloadSession(
            smdpAddress: ac.smdpAddress,
            matchingId: ac.matchingId,
          );
          tempSession.processEuiccInfo1(euiccInfo1);
          tempSession.processEuiccChallenge(newChallenge);

          final initAuthReq = tempSession.getInitiateAuthenticationRequest();
          final initAuthResp = await Es9PlusService().initiateAuthentication(
            smdpAddress: ac.smdpAddress,
            euiccChallenge: base64Encode(initAuthReq.euiccChallenge!),
            euiccInfo1: base64Encode(initAuthReq.euiccInfo1!.encode()),
            clientTransactionId: "batch_final_$index",
          );

          if (initAuthResp['serverSigned1'] != null) {
            final serverSigned1 = base64Decode(initAuthResp['serverSigned1']);
            final serverSignature1 = base64Decode(
              initAuthResp['serverSignature1'],
            );
            final euiccCiPKId = base64Decode(
              initAuthResp['euiccCiPKIdToBeUsed'],
            );
            final serverCert = base64Decode(initAuthResp['serverCertificate']);

            authAfter = await widget.profileManager.authenticateServer(
              serverSigned1: serverSigned1,
              serverSignature1: serverSignature1,
              euiccCiPKIdToBeUsed: euiccCiPKId,
              serverCertificate: serverCert,
              matchingId: ac.matchingId,
              useChannel: channel,
            );
            finalFree = authAfter
                .euiccSigned1
                ?.euiccInfo2
                ?.extCardResource
                ?.freeNonVolatileMemory;
          }
        }

        if (finalFree == null) {
          final info2 = await widget.profileManager.getEuiccInfo2(
            useChannel: channel,
          );
          finalFree = info2.extCardResource?.freeNonVolatileMemory;
        }
      } catch (e) {
        _log.warning("Failed to fetch fresh info after install: $e");
      }

      return _InstallResult(finalFree, authAfter, bppBytes.length);
    } finally {
      await channel.close();
    }
  }

  Future<void> _notifyInstallationReported({
    required ProfileDownloadSession? session,
    required AuthenticateResponseOk? authBefore,
    AuthenticateResponseOk? authAfter,
    String? installResult,
    int? bppSize,
    PendingNotification? notification,
  }) async {
    return PluginManager().notifyInstallationReported(
      InstallationReportContext(
        session: session,
        authBefore: authBefore,
        authAfter: authAfter,
        installResult: installResult,
        bppSize: bppSize,
        notification: notification,
      ),
    );
  }

  Future<String?> _promptConfirmationCode(int index, String smdp) async {
    final item = _items[index];
    final TextEditingController ccController = TextEditingController();
    Animation<double>? routeAnim;
    try {
      return await showGeneralDialog<String>(
        context: context,
        barrierDismissible: false,
        barrierLabel: AppLocalizations.of(context)!.cancel,
        barrierColor: PilotThemeTokens.of(context).scrim,
        transitionDuration: PilotThemeTokens.motionDuration(context),
        pageBuilder: (dialogCtx, anim1, anim2) {
          routeAnim = anim1;
          final tokens = PilotThemeTokens.of(dialogCtx);
          final l10n = AppLocalizations.of(dialogCtx)!;
          return SimpleDialogContainer(
            title: l10n.confirmationCodeRequired,
            secondaryActionLabel: l10n.cancel,
            onSecondaryAction: () => Navigator.pop(dialogCtx),
            primaryActionLabel: l10n.ok,
            onPrimaryAction: () =>
                Navigator.pop(dialogCtx, ccController.text.trim()),
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: tokens.cockpitSurface,
                      borderRadius: BorderRadius.circular(tokens.smallRadius),
                      border: Border.all(color: tokens.borderSubtle),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          "${l10n.lpa}: ${item.lpa}",
                          style: tokens.monoStyle(
                            fontSize: 11.5,
                            color: tokens.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          "${l10n.smdp}: $smdp",
                          style: tokens.monoStyle(
                            fontSize: 11.5,
                            color: tokens.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  PilotLabeledField(
                    label: l10n.confirmationCode,
                    child: TextField(
                      controller: ccController,
                      autofocus: true,
                      style: tokens.monoStyle(fontSize: 13.5),
                      decoration: InputDecoration(
                        hintText: l10n.enterConfirmationCode,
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
      disposeControllersAfterModal(routeAnim, [ccController]);
    }
  }

  void _exportCsv() async {
    if (_items.isEmpty) return;

    final StringBuffer csv = StringBuffer();
    csv.writeln("#,LPA,Status,ICCID,Size,Message");
    for (int i = 0; i < _items.length; i++) {
      final item = _items[i];
      csv.writeln(
        "${i + 1},\"${item.lpa}\",\"${item.status}${item.message != null ? ': ${item.message}' : ''}\",\"${item.iccid ?? ''}\",${item.size ?? ''}",
      );
    }

    try {
      final String timestamp = DateTime.now().millisecondsSinceEpoch.toString();
      final String filename = "batch_download_$timestamp.csv";

      final String? path = await FilePicker.platform.saveFile(
        dialogTitle: AppLocalizations.of(context)!.exportResults,
        fileName: filename,
        type: FileType.custom,
        allowedExtensions: ['csv'],
      );

      if (path != null) {
        final io.File file = io.File(path);
        await file.writeAsString(csv.toString());
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(AppLocalizations.of(context)!.exportedSuccessfully),
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AppLocalizations.of(context)!.exportFailed(e.toString()),
            ),
            backgroundColor: PilotThemeTokens.of(context).dangerSolid,
          ),
        );
      }
    }
  }

  void _removeItem(int index) {
    if (_isProcessing && index <= _currentIndex) return;
    setState(() {
      _items.removeAt(index);
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final l10n = AppLocalizations.of(context)!;
    final overCapacity =
        _remainingSpace != null && _totalPredictedSize > _remainingSpace!;

    return StyledHeaderScaffold(
      title: l10n.batchDownloadTitle,
      subtitle: '最多同时批量写入 20 张 LPA 激活码 · 实时 NVRAM 余量比对',
      actions: [
        if (_items.isNotEmpty)
          IconButton(
            icon: Icon(
              Icons.file_download_outlined,
              color: tokens.textSecondary,
            ),
            tooltip: l10n.exportCsv,
            onPressed: _exportCsv,
          ),
      ],
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: tokens.surface,
                borderRadius: BorderRadius.circular(tokens.cardRadius),
                border: Border.all(color: tokens.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_remainingSpace != null || _totalPredictedSize > 0) ...[
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (_remainingSpace != null)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              NvramSegmentedBar(
                                freeBytes: _remainingSpace!,
                                compact: true,
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  '${l10n.remainingSpace}: ${SizeFormatter.format(_remainingSpace!)}',
                                  style: tokens.tabularStyle(
                                    color: tokens.textPrimary,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12.5,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        if (_totalPredictedSize > 0)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2.5,
                            ),
                            decoration: overCapacity
                                ? tokens.semanticPillDecoration(
                                    tokens.danger,
                                    radius: 6,
                                  )
                                : tokens.neutralPillDecoration(radius: 6),
                            child: Text(
                              '${l10n.estimatedDownloadSize}: ${SizeFormatter.format(_totalPredictedSize)}',
                              style: tokens.tabularStyle(
                                color: overCapacity
                                    ? tokens.danger
                                    : tokens.textSecondary,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                      ],
                    ),
                    if (overCapacity)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          l10n.insufficientStorageWarning,
                          style: TextStyle(
                            color: tokens.danger,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    const SizedBox(height: 12),
                  ],
                  PilotLabeledField(
                    label: '批量 LPA 激活码队列（每行 1 条 LPA:1\$ 激活码）',
                    child: TextField(
                      controller: _inputController,
                      minLines: 3,
                      maxLines: 5,
                      enabled: !_isProcessing,
                      style: tokens.tabularStyle(
                        fontSize: 12.5,
                        height: 1.4,
                        color: tokens.textPrimary,
                      ),
                      decoration: InputDecoration(
                        hintText: l10n.batchDownloadHint,
                      ),
                      onChanged: (_) {
                        if (!_isFinished) {
                          _parseInput();
                        }
                      },
                    ),
                  ),
                  const SizedBox(height: 12),
                  LayoutBuilder(
                    builder: (context, box) {
                      final stack =
                          box.maxWidth < 310 ||
                          MediaQuery.textScalerOf(context).scale(1.0) > 1.22;
                      final countText = Text(
                        l10n.foundLpaCodes(_items.length),
                        style: tokens.tabularStyle(
                          color: tokens.textSecondary,
                          fontWeight: FontWeight.w600,
                          fontSize: 12.5,
                        ),
                      );
                      final actionBtn = SizedBox(
                        width: stack ? double.infinity : null,
                        height: 44,
                        child: _isProcessing
                            ? FilledButton.icon(
                                onPressed: _stopRequested
                                    ? null
                                    : () => setState(
                                        () => _stopRequested = true,
                                      ),
                                icon: const Icon(Icons.stop_rounded, size: 18),
                                label: Text(
                                  _stopRequested
                                      ? l10n.stopping
                                      : l10n.stopBatch,
                                ),
                                style: FilledButton.styleFrom(
                                  backgroundColor: tokens.dangerSolid,
                                  foregroundColor: tokens.switchThumbOn,
                                ),
                              )
                            : FilledButton.icon(
                                onPressed: _items.isEmpty ? null : _startBatch,
                                style: FilledButton.styleFrom(
                                  backgroundColor: tokens.primarySolid,
                                  foregroundColor: tokens.switchThumbOn,
                                ),
                                icon: const Icon(
                                  Icons.play_arrow_rounded,
                                  size: 18,
                                ),
                                label: Text(l10n.startBatch),
                              ),
                      );
                      if (stack) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            countText,
                            const SizedBox(height: 10),
                            actionBtn,
                          ],
                        );
                      }
                      return Row(
                        children: [
                          Expanded(child: countText),
                          actionBtn,
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
          Divider(height: 1, color: tokens.borderSubtle),
          Expanded(
            child: _items.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: PilotEmptyState(
                        icon: Icons.list_alt_rounded,
                        tone: tokens.textTertiary,
                        title: l10n.noLpaCodesFound,
                      ),
                    ),
                  )
                : Padding(
                    padding: const EdgeInsets.only(
                      bottom: 32,
                      left: 16,
                      right: 16,
                    ),
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        return SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              minWidth: constraints.maxWidth,
                            ),
                            child: SingleChildScrollView(
                              child: DataTable(
                                columnSpacing: 24,
                                horizontalMargin: 24,
                                columns: [
                                  DataColumn(
                                    label: Text(
                                      "#",
                                      style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                        color: tokens.primary,
                                      ),
                                    ),
                                  ),
                                  DataColumn(
                                    label: Text(
                                      l10n.lpa,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                        color: tokens.primary,
                                      ),
                                    ),
                                  ),
                                  DataColumn(
                                    label: Text(
                                      l10n.status,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                        color: tokens.primary,
                                      ),
                                    ),
                                  ),
                                  DataColumn(
                                    label: Text(
                                      l10n.iccid,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                        color: tokens.primary,
                                      ),
                                    ),
                                  ),
                                  DataColumn(
                                    label: Text(
                                      l10n.size,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                        color: tokens.primary,
                                      ),
                                    ),
                                  ),
                                  const DataColumn(
                                    label: Text(""),
                                  ), // For actions
                                ],
                                rows: List.generate(_items.length, (index) {
                                  final isZh = Localizations.localeOf(
                                    context,
                                  ).languageCode.startsWith('zh');
                                  final item = _items[index];
                                  final isCurrent = index == _currentIndex;
                                  final isPending =
                                      !_isProcessing || index > _currentIndex;
                                  final statusLabel = item.localizedStatus(
                                    isZh,
                                  );

                                  return DataRow(
                                    selected: isCurrent,
                                    cells: [
                                      DataCell(
                                        Text(
                                          "${index + 1}",
                                          style: tokens.tabularStyle(
                                            fontSize: 12.5,
                                          ),
                                        ),
                                      ),
                                      DataCell(
                                        ConstrainedBox(
                                          constraints: const BoxConstraints(
                                            maxWidth: 200,
                                          ),
                                          child: Text(
                                            item.lpa,
                                            overflow: TextOverflow.ellipsis,
                                            style: tokens.monoStyle(
                                              fontSize: 12,
                                            ),
                                          ),
                                        ),
                                      ),
                                      DataCell(
                                        ConstrainedBox(
                                          constraints: const BoxConstraints(
                                            maxWidth: 300,
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              if (item.isSuccess)
                                                Icon(
                                                  Icons.check_circle_rounded,
                                                  color: tokens.success,
                                                  size: 18,
                                                )
                                              else if (item.isError)
                                                Icon(
                                                  Icons.cancel_rounded,
                                                  color: tokens.danger,
                                                  size: 18,
                                                )
                                              else if (isCurrent)
                                                SizedBox(
                                                  width: 14,
                                                  height: 14,
                                                  child:
                                                      CircularProgressIndicator(
                                                        strokeWidth: 2,
                                                        color: tokens.primary,
                                                      ),
                                                )
                                              else
                                                Icon(
                                                  Icons.schedule_rounded,
                                                  color: tokens.textTertiary,
                                                  size: 18,
                                                ),
                                              const SizedBox(width: 8),
                                              Expanded(
                                                child: Text(
                                                  item.message != null
                                                      ? "$statusLabel: ${item.message}"
                                                      : statusLabel,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  maxLines: 2,
                                                  style: TextStyle(
                                                    fontSize: 12.5,
                                                    color: item.isError
                                                        ? tokens.danger
                                                        : tokens.textPrimary,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      DataCell(
                                        Text(
                                          item.iccid ?? '-',
                                          style: tokens.monoStyle(
                                            fontSize: 12,
                                            color: tokens.textSecondary,
                                          ),
                                        ),
                                      ),
                                      DataCell(
                                        Text(
                                          item.size != null
                                              ? SizeFormatter.format(item.size!)
                                              : '-',
                                          style: tokens.tabularStyle(
                                            fontSize: 12.5,
                                          ),
                                        ),
                                      ),
                                      DataCell(
                                        isPending
                                            ? IconButton(
                                                icon: Icon(
                                                  Icons.remove_circle_outline,
                                                  color: tokens.danger,
                                                  size: 20,
                                                ),
                                                onPressed: () =>
                                                    _removeItem(index),
                                                tooltip: l10n.remove,
                                              )
                                            : const SizedBox.shrink(),
                                      ),
                                    ],
                                  );
                                }),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
