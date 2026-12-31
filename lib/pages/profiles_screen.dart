import '../adapter/se_hal_adapter.dart';
import '../widgets/glass/glass_surface.dart';
import 'package:flutter/material.dart';
import '../l10n/app_localizations.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'dart:convert';
import 'dart:ui';
import 'dart:async';
import 'dart:io' as io;
import 'package:file_picker/file_picker.dart';
import '../utils/platform_adapter.dart';
import '../plugins/plugin_base.dart';
import '../plugins/plugin_manager.dart';
import '../plugins/build_plugin_registry.dart';

import '../adapter/euicc_adapter.dart';
import '../adapter/composite_adapter.dart';
import '../adapter/remote/remocard_adapter.dart';
import '../adapter/ble/ble_adapter.dart';
import '../adapter/ble/ble_manager.dart';
import '../utils/error_codes.dart';
import '../adapter/nbridge/nbridge_adapter.dart';
import '../adapter/omapi/omapi_adapter.dart';
import '../adapter/omapi/omapi_safety.dart';
import '../adapter/telephony/telephony_adapter.dart';
import '../logic/profile_manager.dart';
import '../logic/profile_state_transition.dart';
import '../utils/apdu_exception.dart';
import '../utils/atr_capabilities.dart';
import '../utils/foreground_card_session.dart';
import '../utils/profile_tag_utils.dart';
import '../utils/profile_redaction.dart';
import '../services/profile_metadata_service.dart';
import '../services/tag_notification_service.dart';
import '../models/activation_code.dart';
import '../theme/app_theme.dart';
import '../settings/app_settings.dart';
import '../services/remote_gateway_service.dart';
import 'notifications_screen.dart';

import '../pages/settings_page.dart';
import 'settings/display_settings_page.dart';
import '../widgets/common/pilot_visuals.dart';
import '../pages/settings/remote_settings_page.dart';
import 'profile_tag_manager_page.dart';
import '../widgets/profiles_screen/ble_scan_dialog.dart' as ble;
import '../widgets/euicc_info_dialog.dart';
import '../widgets/profiles_screen/temporary_session_banner.dart';
import '../widgets/common/simple_dialog_container.dart';
import '../models/euicc_profile.dart';
import '../models/asn1/rsp_definitions.g.dart';
import '../services/notification_service.dart';
import '../services/local_notification_service.dart';

import '../services/database_service.dart';
import '../services/profile_enhancer_service.dart';
import '../services/card_status_cache.dart';
import '../utils/iccid_formatter.dart';
import '../services/operator_icon_service.dart';
import '../services/physical_sim_slot_service.dart';
import '../services/smds_discovery_service.dart';
import '../widgets/profiles_screen/built_in_physical_sim_panel.dart';
import 'package:logging/logging.dart';

import 'download_profile_page.dart';
import 'batch_download_page.dart';
import 'esim_transfer_page.dart';
import 'aram_info_page.dart';
import '../widgets/common/adaptive_context_menu.dart';
import '../widgets/profiles_screen/connect_step_message.dart';
import '../widgets/profiles_screen/profile_loading_overlay.dart';
import '../services/update_notifier.dart';
import '../utils/update_utils.dart';
import '../widgets/profiles_screen/profile_list_section.dart';
import '../widgets/profiles_screen/home_vowifi_card.dart';
import '../widgets/profiles_screen/proxy_node_picker_dialog.dart';
import '../widgets/profiles_screen/location_picker_dialog.dart';
import '../widgets/profiles_screen/reader_helper.dart';
import '../widgets/profiles_screen/remote_card_state_sync.dart';
import '../widgets/profiles_screen/state_messages.dart' hide ColumnStateMessage;
import '../widgets/profiles_screen/error_state.dart';
import '../widgets/profiles_screen/profiles_header.dart';
import '../services/deep_link_service.dart';
import '../widgets/log_console.dart';
import '../vowifi/vowifi_console_page.dart';
import '../vowifi/vowifi_service.dart';
import '../vowifi/session_owner.dart';
import '../services/sim_pin_service.dart';
import '../widgets/sim_pin_dialog.dart';
import '../services/card_ledger_service.dart';
import '../services/card_vault_service.dart';
import '../services/profile_size_prediction_service.dart';
import 'card_ledger_page.dart';
import 'card_tools_hub_page.dart';
import 'dormant_vault_page.dart';
import 'plain_sim_inspector_page.dart';

enum ReaderStatus {
  idle,
  loading,
  ready,
  noCard,
  unsupported,
  araMFailed,
  bleError,
  remoteError,
  error,
}

/// Strips transient reader status suffixes (both localized UI strings and
/// native English OMAPI statuses like `"No SIM card|Card not detected in slot"`)
/// once a reader recovers and loads card data cleanly.
@visibleForTesting
String stripReaderErrorStatusSuffix(
  String readerName, {
  AppLocalizations? l10n,
}) {
  if (!readerName.contains('|')) return readerName;
  final parts = readerName.split('|');
  final firstSuffix = parts.length > 1 ? parts[1].trim() : '';
  final fullSuffix = parts.length > 1 ? parts.sublist(1).join('|').trim() : '';
  const nativeErrorPrefixes = <String>{
    'No SIM card',
    'Card not detected in slot',
    'Access denied',
    'Unsupported card',
  };
  final matchesNative =
      nativeErrorPrefixes.contains(firstSuffix) ||
      nativeErrorPrefixes.contains(fullSuffix);
  final matchesLocalized =
      l10n != null &&
      (firstSuffix == l10n.cardUnsupported ||
          firstSuffix == l10n.accessDenied ||
          firstSuffix == l10n.noCardDetected ||
          fullSuffix == l10n.cardUnsupported ||
          fullSuffix == l10n.accessDenied ||
          fullSuffix == l10n.noCardDetected);
  if (matchesNative || matchesLocalized) {
    return parts.first.trim();
  }
  return readerName;
}

class ReaderState {
  List<EuiccProfile>? profiles;
  String? eid;
  EUICCInfo2? info2;

  /// ES10a addresses. Null when the card did not answer, which is not an error.
  EuiccConfiguredDataResponse? configuredData;
  Object? lastError;
  ReaderStatus status = ReaderStatus.idle;

  bool isAraMFailed = false;
  String? unsupportedOperatorIcon;
  String? unsupportedFallbackDetails;
  bool loading = false; // still needed for overlay
  bool isConnecting = false;
  bool isListingProfiles = false;
  String? operationLoadingMessage;
  String? togglingIccid;
  bool hasBeenLoaded = false;

  // Helpers to match legacy logic
  bool get isNoCard => status == ReaderStatus.noCard;
  set isNoCard(bool val) {
    if (val) {
      status = ReaderStatus.noCard;
    } else if (status == ReaderStatus.noCard) {
      status = ReaderStatus.ready;
    }
  }

  bool get isUnsupported => status == ReaderStatus.unsupported;
  set isUnsupported(bool val) {
    if (val) {
      status = ReaderStatus.unsupported;
    } else if (status == ReaderStatus.unsupported) {
      status = ReaderStatus.ready;
    }
  }

  bool get isBleConnectionError => status == ReaderStatus.bleError;
  set isBleConnectionError(bool val) {
    if (val) {
      status = ReaderStatus.bleError;
    } else if (status == ReaderStatus.bleError) {
      status = ReaderStatus.ready;
    }
  }

  bool get isRemoteConnectionError => status == ReaderStatus.remoteError;
  set isRemoteConnectionError(bool val) {
    if (val) {
      status = ReaderStatus.remoteError;
    } else if (status == ReaderStatus.remoteError) {
      status = ReaderStatus.ready;
    }
  }

  Object? get error => lastError;
  set error(Object? e) => lastError = e;
}

class _UnsupportedCardProbe {
  const _UnsupportedCardProbe({
    required this.operatorIconBase64,
    required this.details,
  });

  final String? operatorIconBase64;
  final String? details;
}

class ProfilesScreen extends StatefulWidget {
  const ProfilesScreen({super.key});

  static bool isSwitchingGlobal = false;

  @override
  State<ProfilesScreen> createState() => _ProfilesScreenState();
}

class _ProfilesScreenState extends State<ProfilesScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  static final Logger _log = Logger('ProfilesScreen');
  final CompositeAdapter _adapter = CompositeAdapter();
  late ProfileManager _manager;
  final Map<String, ReaderState> _readerStates = {};
  final Set<String> _omapiEuiccNoticesShown = {};
  bool _showingOmapiEuiccNotice = false;
  List<EuiccProfile>? _profiles;
  List<Reader> _readers = [];
  bool _reloadingHalModes = false;
  final Set<int> _pendingHalSettingSlots = {};
  bool _halConnectorEnabled = AppSettings().enableSeHalConnector;
  List<bool> _halBorrowedModes = [
    for (final slot in [1, 2]) AppSettings().halUseBorrowed(slot),
  ];
  Reader? _selectedReader;
  String? _eid;
  EUICCInfo2? _info2;
  EuiccConfiguredDataResponse? _configuredData;
  ReaderStatus _status = ReaderStatus.idle;
  String? _operationLoadingMessage;
  Object? _error;
  String? _unsupportedOperatorIcon;
  String? _unsupportedFallbackDetails;
  bool _isConnecting = false; // Specific flag for 'Connecting to reader' stage

  // Unified state getters
  bool get _loading => _status == ReaderStatus.loading;
  set _loading(bool val) {
    if (val) {
      _status = ReaderStatus.loading;
    } else if (_status == ReaderStatus.loading) {
      _status = ReaderStatus.ready;
    }
  }

  bool get _isNoCard => _status == ReaderStatus.noCard;
  set _isNoCard(bool val) {
    if (val) {
      _status = ReaderStatus.noCard;
    } else if (_status == ReaderStatus.noCard) {
      _status = ReaderStatus.ready;
    }
  }

  bool get _isUnsupported => _status == ReaderStatus.unsupported;
  set _isUnsupported(bool val) {
    if (val) {
      _status = ReaderStatus.unsupported;
    } else if (_status == ReaderStatus.unsupported) {
      _status = ReaderStatus.ready;
    }
  }

  bool get _isAraMFailed => _status == ReaderStatus.araMFailed;
  set _isAraMFailed(bool val) {
    if (val) {
      _status = ReaderStatus.araMFailed;
    } else if (_status == ReaderStatus.araMFailed) {
      _status = ReaderStatus.ready;
    }
  }

  // Search
  String _searchQuery = "";
  final TextEditingController _searchController = TextEditingController();
  List<EuiccProfile>? _filteredProfiles;

  String? _togglingIccid;
  String? _deletingIccid;
  TabController? _tabController;
  bool _autoDiscoveryFinished = false;
  final Set<String> _autoSwitchTriedReaders = {};
  final GlobalKey _remoteReaderButtonKey = GlobalKey();
  bool _isSwitching = false;
  Timer? _switchingTimer;

  /// Height of the developer log console, adjustable by its drag handle.
  double _consoleHeight = 260;
  int _profileSwitchGeneration = 0;
  Future<void> _profileMetadataPersistence = Future<void>.value();
  final GlobalKey _downloadButtonKey = GlobalKey();
  final GlobalKey _downloadButtonKey2 = GlobalKey();

  final Set<String> _restoredReaders =
      {}; // Track restored devices (BLE & Remote)
  bool _hasLoadedRestoredReaders = false;
  bool _isListingProfiles = false; // Prevent infinite loops

  String? _pendingDeepLinkCode;
  Uri? _pendingSigningUri;
  Timer? _simChangeDebounce;
  StreamSubscription<String>? _deepLinkSub;
  StreamSubscription? _simChangeSub;

  bool _isBle(Reader? reader) {
    return reader?.source is BleAdapter;
  }

  bool _isRemote(Reader? reader) {
    if (reader == null) return false;
    return reader.source is RemoCardAdapter;
  }

  bool _isOmapi(Reader? reader) {
    if (reader == null) return false;
    return reader.source is OmapiAdapter ||
        (reader.source is NBridgeAdapter && reader.id.startsWith('omapi:'));
  }

  bool _isTmapi(Reader? reader) {
    if (reader == null) return false;
    return reader.source is TelephonyAdapter ||
        (reader.source is NBridgeAdapter && reader.id.startsWith('tmapi:'));
  }

  bool _isTelephony(Reader? reader) {
    if (reader == null) return false;
    return reader.source is TelephonyAdapter ||
        (reader.source is NBridgeAdapter && reader.id.startsWith('tmapi:'));
  }

  void _handleOperationError(
    Reader? reader,
    Object e, {
    Future<void> Function()? onRetry,
  }) {
    final errStr = e.toString();

    // A refused card command leaves the session perfectly usable, so it does
    // not warrant replacing the profile list with a full-page error. Report it
    // over the list and let the reader carry on.
    if (errStr.contains('DELETE_FAILED:') ||
        errStr.contains('MEMORY_RESET_FAILED:')) {
      if (reader != null) {
        _updateReaderSession(reader.id, (s) {
          s.loading = false;
          s.operationLoadingMessage = null;
          s.error = null;
        });
      }
      if (mounted) {
        final reason = errStr.substring(errStr.indexOf(':') + 1).trim();
        _showPremiumConfirmDialog(
          title: AppLocalizations.of(context)!.failed,
          message: reason,
          confirmLabel: AppLocalizations.of(context)!.retry,
        ).then((retry) {
          if (retry == true && onRetry != null) onRetry();
        });
      }
      return;
    }

    if (e is ConditionOfUseNotSatisfiedException) {
      _setErrorState(
        reader,
        AppException(
          AppErrorCode.ERROR_CONDITION_OF_USE_NOT_SATISFIED,
          // The card will not hand over the ISD-R and nothing here can change
          // that, so ask for the re-plug rather than suggesting a wait.
          message: AppLocalizations.of(context)!.cardNeedsReplugMessage,
          originalError: e,
        ),
        false,
        false,
      );
      return;
    }

    final bool isBleError =
        (e is AppException &&
        (e.code == AppErrorCode.ERROR_BLUETOOTH_DISABLED ||
            e.code == AppErrorCode.ERROR_BLUETOOTH_TIMEOUT));
    final bool isRemoteConnectionError =
        e is RemoCardConnectionException ||
        (e is AppException &&
            e.code == AppErrorCode.ERROR_REMOTE_CONNECTION_FAILED);
    final bool isRemoteTransportError =
        e is RemoCardException && !isRemoteConnectionError;

    if (e is AppException) {
      // Special handling for ERROR_CARD_NOT_PRESENT - use dedicated state
      if (e.code == AppErrorCode.ERROR_CARD_NOT_PRESENT) {
        if (reader != null) {
          unawaited(
            PhysicalSimSlotService.instance.markReaderEuiccState(
              reader.id,
              isEuicc: false,
            ),
          );
          final physSlot = PhysicalSimSlotService.instance.slotForReaderId(reader.id);
          if (physSlot != null && physSlot.cardPresent) {
            reader.name =
                "${reader.name.split('|')[0]}|${physSlot.effectiveCarrierTitle}${physSlot.enabled ? '' : ' (已停用)'}";
          }
          _updateReaderSession(reader.id, (s) {
            s.isNoCard = true;
            s.error = null;
            s.loading = false;
            s.operationLoadingMessage = null;
          });
        }
        return;
      }
      if (e.code == AppErrorCode.ERROR_REMOTE_WRONG_PASSWORD) {
        // NBLESimAdapter handles its own password loop now.
        // It prompts and retries, throwing only if user cancels.
        if (reader != null) {
          _updateReaderSession(reader.id, (s) {
            s.loading = false;
            s.operationLoadingMessage = null;
          });
        }
        return;
      }

      if (e.code == AppErrorCode.ERROR_BLUETOOTH_NOT_CONNECTED) {
        if (mounted) {
          _showPremiumConfirmDialog(
            title: AppLocalizations.of(context)!.bleDisconnectedTitle,
            message: AppLocalizations.of(context)!.bleDisconnectedMessage,
            confirmLabel: AppLocalizations.of(context)!.retry,
          ).then((retry) {
            if (retry == true && onRetry != null) {
              if (reader != null) {
                _updateReaderSession(reader.id, (s) {
                  s.loading = true;
                  s.error = null;
                });
              }
              onRetry();
            } else {
              _setErrorState(reader, e, true, false);
            }
          });
        }
        return;
      }

      final isBle = e.code.name.startsWith("ERROR_BLUETOOTH");
      final isRemote = e.code.name.startsWith("ERROR_REMOTE");

      // Pass the error object directly to be handled by ErrorState widget
      _setErrorState(reader, e, isBle, isRemote);
      return;
    }

    if (e is AppException &&
        (e.code == AppErrorCode.ERROR_TRANSACTION_FAILED ||
            e.message != null)) {
      final reason = e.message ?? "Unknown";
      _showPremiumConfirmDialog(
        title: AppLocalizations.of(context)!.failed,
        message: "Operation failed: $reason",
        details: e.toString(),
        confirmLabel: AppLocalizations.of(context)!.ok,
        showCancel: false,
      );
      if (reader != null) {
        _updateReaderSession(reader.id, (s) {
          s.loading = false;
          s.error = null; // Handled by dialog
        });
      }
      return;
    }

    if (isRemoteTransportError && onRetry != null && mounted) {
      _log.severe("Remote Transport Error: $e");
      _showPremiumConfirmDialog(
        title: AppLocalizations.of(context)!.transportFailed,
        message: AppLocalizations.of(context)!.remoteTransportFailedMessage,
        details: errStr,
        confirmLabel: AppLocalizations.of(context)!.retry,
      ).then((retry) {
        if (retry == true) {
          if (reader != null) {
            _updateReaderSession(reader.id, (s) {
              s.loading = true;
              s.error = null;
            });
          }
          onRetry();
        } else {
          _setErrorState(reader, e, isBleError, isRemoteConnectionError);
        }
      });
      return;
    }

    _setErrorState(reader, e, isBleError, isRemoteConnectionError);
    _log.severe("Operation failed: $e");
  }

  void _setErrorState(
    Reader? reader,
    Object error,
    bool isBleError,
    bool isRemoteError,
  ) {
    if (reader == null) return;

    if (error is AppException &&
        (error.code == AppErrorCode.ERROR_CARD_UNSUPPORTED ||
            error.code == AppErrorCode.ERROR_APPLICATION_NOT_FOUND ||
            error.code == AppErrorCode.ERROR_OMAPI_SECURITYEXCEPTION)) {
      unawaited(
        PhysicalSimSlotService.instance.markReaderEuiccState(
          reader.id,
          isEuicc: false,
        ),
      );
    }

    ReaderStatus status = ReaderStatus.error;
    if (isBleError) {
      status = ReaderStatus.bleError;
    } else if (isRemoteError) {
      status = ReaderStatus.remoteError;
    }

    _updateReaderSession(reader.id, (s) {
      s.lastError = error;
      s.status = status;
      s.loading = false;
      s.isListingProfiles = false;
      s.operationLoadingMessage = null;
    });
  }

  void _setSwitching(bool value) {
    ProfilesScreen.isSwitchingGlobal = value;
    _switchingTimer?.cancel();
    if (mounted) {
      setState(() => _isSwitching = value);
    }
  }

  void _armProfileSwitchDeadline(int generation) {
    _switchingTimer?.cancel();
    // A profile switch on a card that lives in a handset waits for the modem to
    // reset it, which takes tens of seconds and drops the Bluetooth link on the
    // way. 45s cut that short and reported a working switch as a timeout.
    _switchingTimer = Timer(const Duration(seconds: 150), () {
      if (generation != _profileSwitchGeneration) return;
      _log.warning(
        'Profile switch exceeded its deadline; interrupting pending transport.',
      );
      _profileSwitchGeneration++;
      _adapter.interruptPendingOperation();
    });
  }

  void _onBleManagerChanged() {
    if (mounted && !_loading && !_isListingProfiles && !_isConnecting) {
      _loadReaders(skipLoading: true);
    }
  }

  bool get _voWifiOwnsReader =>
      VoWifiSessionOwner.instance.activeService != null;

  bool get _voWifiLocksSelectedReader {
    final active = VoWifiSessionOwner.instance.activeService;
    if (active == null) return false;
    final selected = _selectedReader;
    return selected == null || active.reader.id == selected.id;
  }

  bool _rejectVoWifiConflict() {
    if (!_voWifiOwnsReader) return false;
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppLocalizations.of(context)!.voWifiReaderInUse),
          action: SnackBarAction(
            label: '查看通话',
            onPressed: _openVoWifi,
          ),
        ),
      );
    }
    return true;
  }

  /// SIMHub-style 1-tap "断开并继续" (`stop_and_continue`): instead of blocking
  /// card switching or SIM operations when VoWiFi is running, offer to stop the
  /// active VoWiFi session cleanly and immediately continue the user's action.
  Future<bool> _confirmStopVoWifiAndContinue() async {
    final active = VoWifiSessionOwner.instance.activeService;
    if (active == null) return true;
    if (!mounted) return false;
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final confirmed = await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: AppLocalizations.of(context)!.cancel,
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: Duration(milliseconds: reduceMotion ? 0 : 180),
      pageBuilder: (ctx, anim1, anim2) {
        final tokens = PilotThemeTokens.of(ctx);
        return SimpleDialogContainer(
          title: 'Wi-Fi 通话正在运行',
          secondaryActionLabel: AppLocalizations.of(ctx)!.cancel,
          onSecondaryAction: () => Navigator.of(ctx).pop(false),
          primaryActionLabel: '断开并继续',
          onPrimaryAction: () => Navigator.of(ctx).pop(true),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Text(
              '执行切卡、写卡或读卡操作需要先断开当前 Wi-Fi 通话会话，是否立即断开并继续？',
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
    if (confirmed != true) return false;
    try {
      await active.stop();
      return true;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('断开 Wi-Fi 通话失败：${VoWifiService.describeError(e)}')),
        );
      }
      return false;
    }
  }

  bool _voWifiWasActive = false;
  (bool, String?, String) _lastVoWifiHomeSnapshot = (false, null, '');
  Object? _lastProfileFilterSig;
  Object? _lastProfilesUiSig;

  (bool, String?, String) _computeVoWifiHomeSnapshot() {
    final activeService = VoWifiSessionOwner.instance.activeService;
    final active = activeService != null;
    final canonicalLine =
        activeService != null &&
            VoWifiSessionOwner.isLikelyIccid(activeService.lineKey)
        ? VoWifiSessionOwner.canonicalIccid(activeService.lineKey)
        : '';
    return (active, activeService?.reader.id, canonicalLine);
  }

  void _onVoWifiChanged() {
    final activeService = VoWifiSessionOwner.instance.activeService;
    final active = activeService != null;
    final released = _voWifiWasActive && !active;
    _voWifiWasActive = active;
    final nextSnapshot = _computeVoWifiHomeSnapshot();
    final structuralChange = nextSnapshot != _lastVoWifiHomeSnapshot;
    _lastVoWifiHomeSnapshot = nextSnapshot;
    if (!mounted) return;
    // If VoWiFi just verified the physical SIM's active ICCID on a loaded
    // reader, ensure our in-memory profile list highlights that exact card.
    if (activeService != null &&
        VoWifiSessionOwner.isLikelyIccid(activeService.lineKey)) {
      final readerId = activeService.reader.id;
      final state = _readerStates[readerId];
      final existing = state?.profiles;
      if (existing != null && existing.isNotEmpty) {
        final targetKey = VoWifiSessionOwner.canonicalIccid(
          activeService.lineKey,
        );
        final hasTarget = existing.any(
          (p) => VoWifiSessionOwner.canonicalIccid(p.iccid) == targetKey,
        );
        final mismatch =
            hasTarget &&
            existing.any(
              (p) =>
                  (VoWifiSessionOwner.canonicalIccid(p.iccid) == targetKey) !=
                  p.enabled,
            );
        if (mismatch) {
          final aligned = existing
              .map(
                (p) => p.copyWith(
                  enabled:
                      VoWifiSessionOwner.canonicalIccid(p.iccid) == targetKey,
                ),
              )
              .toList(growable: false);
          _updateReaderSession(readerId, (s) {
            s.profiles = aligned;
          });
          return;
        }
      }
    }
    if (structuralChange) {
      setState(() {});
    }
    if (released) {
      // Resume deferred eSIM notifications outside the SIM reservation zone,
      // and auto-load profiles if the app opened while VoWiFi held the reader.
      Zone.root.run(() {
        if (_profiles == null &&
            _selectedReader != null &&
            AppSettings().autoLoadProfiles &&
            _isAppInForeground) {
          unawaited(_listProfiles());
        } else {
          unawaited(
            _loadPendingNotificationCount().catchError((Object error) {
              _log.warning('Post-Wi-Fi-calling notification refresh failed');
            }),
          );
        }
      });
    }
  }

  void _openVoWifi({
    int initialTab = 0,
    String? initialPeer,
    String? initialMessage,
    String? overrideIccid,
  }) {
    if (!(PlatformX.isIOS || PlatformX.isAndroid)) {
      return;
    }
    final active = VoWifiSessionOwner.instance.activeService;
    final reader = active?.reader ?? _selectedReader;
    String? iccid = overrideIccid;
    if (iccid == null || iccid.isEmpty) {
      for (final profile in _profiles ?? <EuiccProfile>[]) {
        if (profile.enabled) {
          iccid = profile.iccid;
          break;
        }
      }
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VoWifiConsolePage(
          adapter: active?.adapter ?? _adapter,
          initialReader: reader,
          profileIccid: iccid,
          initialTab: initialTab,
          initialPeer: initialPeer,
          initialMessage: initialMessage,
        ),
      ),
    );
  }

  Future<void> _openSimPinManager() async {
    if (!await _confirmStopVoWifiAndContinue()) return;
    if (!mounted) return;
    final reader = _selectedReader;
    if (reader == null ||
        !SimPinService.supportsReader(reader, adapter: _adapter)) {
      return;
    }
    String? iccid;
    for (final profile in _profiles ?? <EuiccProfile>[]) {
      if (profile.enabled) {
        iccid = profile.iccid;
        break;
      }
    }
    await SimPinDialog.show(
      context,
      adapter: _adapter,
      reader: reader,
      iccid: iccid,
    );
  }

  Future<void> _openPlainSimInspector() async {
    if (!await _confirmStopVoWifiAndContinue()) return;
    if (!mounted) return;
    final reader = _selectedReader;
    if (reader == null ||
        !SimPinService.supportsReader(reader, adapter: _adapter)) {
      return;
    }
    final canVoWifi =
        (PlatformX.isIOS || PlatformX.isAndroid) &&
        (_voWifiOwnsReader || VoWifiService.supports(reader));
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlainSimInspectorPage(
          adapter: _adapter,
          reader: reader,
          onOpenVoWifi: canVoWifi ? _openVoWifi : null,
        ),
      ),
    );
  }

  CardToolsLiveContext _buildCardToolsLiveContext() {
    final reader = _selectedReader;
    final canInstall = _eid != null && reader != null;
    final canVoWifi = PlatformX.isIOS || PlatformX.isAndroid;
    final canPin = SimPinService.supportsReader(reader, adapter: _adapter);
    final connected = <ConnectedCardRef>[
      for (final p in _profiles ?? <EuiccProfile>[])
        ConnectedCardRef(iccid: p.iccid, label: p.displayName),
    ];
    for (final s in PhysicalSimSlotService.instance.slots) {
      if (!s.cardPresent || s.isEuicc) continue;
      if (PhysicalSimSlotService.instance.isKnownEuiccSlot(s.slotIndex)) {
        continue;
      }
      final hasLiveEuiccSession = _readers.any((r) {
        if (PhysicalSimSlotService.parseOmapiSlotIndex(r.id) != s.slotIndex) {
          return false;
        }
        if (r.id == _selectedReader?.id && (_eid?.isNotEmpty ?? false)) {
          return true;
        }
        final st = _readerStates[r.id];
        return (st?.eid?.isNotEmpty ?? false) ||
            (st?.profiles?.isNotEmpty ?? false);
      });
      if (hasLiveEuiccSession) continue;
      final key = s.ledgerKey;
      final canon = CardLedgerService.canonicalIccidKey(key);
      if (!connected.any(
        (c) => CardLedgerService.canonicalIccidKey(c.iccid) == canon,
      )) {
        connected.add(
          ConnectedCardRef(
            iccid: key,
            label: '${s.slotLabel} · ${s.effectiveCarrierTitle}',
            phoneNumber: s.phoneNumber,
          ),
        );
      }
    }

    return CardToolsLiveContext(
      connectedCards: connected,
      currentEid: _eid,
      freeNvramBytes: _info2?.extCardResource?.freeNonVolatileMemory,
      onOpenVoWifi: canVoWifi ? _openVoWifi : null,
      onLaunchKeepAliveVoWifi: canVoWifi
          ? (entry) async {
              _openVoWifi(
                initialTab: 1,
                initialPeer: entry.keepaliveSmsPeer,
                initialMessage: entry.keepaliveSmsBody ?? 'Keep alive',
                overrideIccid: entry.iccid,
              );
            }
          : null,
      onManageSimPin: canPin ? () => unawaited(_openSimPinManager()) : null,
      onInspectPlainSim:
          canPin ? () => unawaited(_openPlainSimInspector()) : null,
      onInstallLpa: canInstall
          ? (lpaCode) async {
              if (!await _confirmStopVoWifiAndContinue()) return false;
              if (!mounted) return false;
              final success = await Navigator.push<bool>(
                context,
                MaterialPageRoute(
                  builder: (_) => DownloadProfilePage(
                    profileManager: _manager,
                    adapter: _adapter,
                    reader: reader,
                    initialCode: lpaCode,
                  ),
                ),
              );
              if (success == true) {
                await _listProfiles();
                return true;
              }
              return false;
            }
          : null,
    );
  }

  void _syncLiveCardToolsContext() {
    if (!mounted) return;
    CardToolsHubPage.liveContext.value = _buildCardToolsLiveContext();
  }

  @override
  void initState() {
    super.initState();
    _voWifiWasActive = _voWifiOwnsReader;
    _lastVoWifiHomeSnapshot = _computeVoWifiHomeSnapshot();
    _lastProfileFilterSig = AppSettings().profileFilterSignature;
    _lastProfilesUiSig = AppSettings().profilesScreenUiSignature;
    VoWifiSessionOwner.instance.addListener(_onVoWifiChanged);
    WidgetsBinding.instance.addObserver(this);
    _manager = ProfileManager(_adapter);
    for (var plugin in BuildPluginRegistry.createSessionPlugins()) {
      _manager.addSessionPlugin(plugin);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(CardLedgerService().warmCache());
        ProfileRedaction.warmupOperatorPlaceholders();
        // On headless background cold-boot (e.g. BOOT_COMPLETED / watchdog alarm),
        // defer OMAPI APDU card scanning and foreground UI prompts until the user
        // actually opens MainActivity (`AppLifecycleState.resumed`).
        if (_isAppInForeground) {
          _initialForegroundBootDone = true;
          unawaited(_loadReaders());
          unawaited(_checkForUpdates());
          unawaited(LocalNotificationService().checkPermission());
          unawaited(LocalNotificationService().notifyDueKeepAlivesIfNeeded());
        } else {
          _pendingSimForceReloadOnResume = true;
        }
      }
    });

    AppSettings().addListener(_onSettingsChanged);
    CardLedgerService.revision.addListener(_onLedgerRevisionChanged);
    BleManager().addListener(_onBleManagerChanged);
    NotificationService().isProcessing.addListener(_onProcessingChanged);
    PhysicalSimSlotService.instance.addListener(_onPhysicalSimSlotsChanged);
    unawaited(PhysicalSimSlotService.instance.ensureInitialized());
    _remoteSyncCoordinator = RemoteCardStateSyncCoordinator(
      readLatestEvent: () => RemoteGatewayService.instance.cardStateChange.value,
      isMounted: () => mounted,
      isAppInForeground: () => _isAppInForeground,
      isBusy: () =>
          _isSwitching ||
          ProfilesScreen.isSwitchingGlobal ||
          _loading ||
          ForegroundCardSession.isOpen,
      readReaders: () => _readers,
      readSelectedReader: () => _selectedReader,
      refreshReaders: () => _loadReaders(
        skipLoading: true,
        force: true,
        autoLoad: false,
        persistSelection: false,
        rethrowError: true,
      ),
      onSwitchReader: _applyRemoteReaderSwitch,
      onSyncSelectedReader: _applyRemoteSelectedReaderSync,
      onDeferRetry: _scheduleRemoteSyncRetry,
      onMissingTargetAfterRefresh: (targetReaderId, _) {
        _log.warning(
          'Remote target reader $targetReaderId not found after reader refresh; skipping sync',
        );
      },
      initialHandledVersion:
          RemoteGatewayService.instance.cardStateChange.value.version,
    );
    RemoteGatewayService.instance.cardStateChange.addListener(
      _onRemoteCardStateChanged,
    );

    // _adapter.addListener(_onAdapterEvent);

    // Listen to pendingLpa changes
    DeepLinkService().pendingLpa.addListener(_onPendingLpaChanged);
    DeepLinkService().pendingSigningUri.addListener(
      _onPendingSigningUriChanged,
    );
    DeepLinkService().triggerSelection.addListener(_onTriggerSelectionChanged);

    _deepLinkSub = DeepLinkService().linkStream.listen((code) {
      _log.info("Deep link received via stream in ProfilesScreen: $code");
      if (mounted) {
        setState(() {
          _pendingDeepLinkCode = code;
        });
        // Optionally show a snackbar or scroll to the banner
      }
    });

    // Listen to SIM change events with debouncing
    _simChangeSub = _adapter.simChangeEventStream.listen((event) {
      if (mounted) {
        final type = event['type'] as String?;
        final state = event['state'] as String?;
        if (type == 'se_service_connected' && _readers.isNotEmpty) {
          _log.info(
            'Ignoring se_service_connected UI reset while readers are already loaded',
          );
          return;
        }
        if (state == 'NOT_READY') {
          _log.info(
            'Deferring UI reader reload on transient NOT_READY SIM state',
          );
          return;
        }
        if (!_isAppInForeground) {
          _log.info(
            'Deferring UI SIM change reload while app is in background (state: $state)',
          );
          _simChangeDebounce?.cancel();
          if (state == 'ABSENT') {
            _readerStates.clear();
          }
          _pendingSimForceReloadOnResume = true;
          return;
        }
        _log.info(
          'SIM change event detected in UI (state: $state), debouncing reset',
        );
        _simChangeDebounce?.cancel();
        final switchActive =
            _isSwitching ||
            ProfilesScreen.isSwitchingGlobal ||
            _adapter.isProfileSwitchInProgress ||
            ForegroundCardSession.isOpen;
        final delay = switchActive
            ? const Duration(seconds: 2)
            : const Duration(milliseconds: 300);
        _simChangeDebounce = Timer(delay, () {
          if (!mounted) return;
          if (_isSwitching ||
              ProfilesScreen.isSwitchingGlobal ||
              _adapter.isProfileSwitchInProgress ||
              ForegroundCardSession.isOpen) {
            _log.info(
              'Ignoring transient SIM reset while profile switch recovery is active',
            );
            return;
          }
          _log.info('Executing debounced SIM reset');
          setState(() {
            if (state == 'ABSENT') {
              _log.info('SIM ABSENT detected, clearing all reader states');
              _readerStates.clear();
            }
          });
          unawaited(_loadReaders(skipLoading: true, force: true));
        });
      }
    });

    // Check initial values
    _onPendingLpaChanged();
    _onPendingSigningUriChanged();
  }

  @override
  void dispose() {
    CardToolsHubPage.liveContext.value = null;
    VoWifiSessionOwner.instance.removeListener(_onVoWifiChanged);
    WidgetsBinding.instance.removeObserver(this);
    _deepLinkSub?.cancel();
    DeepLinkService().pendingLpa.removeListener(_onPendingLpaChanged);
    DeepLinkService().pendingSigningUri.removeListener(
      _onPendingSigningUriChanged,
    );
    DeepLinkService().triggerSelection.removeListener(
      _onTriggerSelectionChanged,
    );
    _tabController?.dispose();
    _searchController.dispose();
    _profileSwitchGeneration++;
    if (_isSwitching) _adapter.interruptPendingOperation();
    _switchingTimer?.cancel();
    ProfilesScreen.isSwitchingGlobal = false;
    _simChangeDebounce?.cancel();
    _remoteSyncDebounce?.cancel();
    _simChangeSub?.cancel();
    RemoteGatewayService.instance.cardStateChange.removeListener(
      _onRemoteCardStateChanged,
    );
    BleManager().removeListener(_onBleManagerChanged);
    CardLedgerService.revision.removeListener(_onLedgerRevisionChanged);
    AppSettings().removeListener(_onSettingsChanged);
    NotificationService().isProcessing.removeListener(_onProcessingChanged);
    PhysicalSimSlotService.instance.removeListener(_onPhysicalSimSlotsChanged);
    _readerEids.dispose();
    super.dispose();
  }

  final ValueNotifier<Map<String, String>> _readerEids = ValueNotifier({});

  bool _lastIsProcessing = false;
  void _onPhysicalSimSlotsChanged() {
    if (!mounted) return;
    var changed = false;
    for (final r in _readers) {
      final slot = PhysicalSimSlotService.instance.slotForReaderId(r.id);
      if (slot == null || !slot.cardPresent) continue;
      final hasPersistedEuiccEid =
          PhysicalSimSlotService.instance.isKnownEuiccSlot(slot.slotIndex) ||
          (AppSettings().getPersistedEid(r.id) ?? '').isNotEmpty;
      final rState = _readerStates[r.id]?.status;
      final isSelectedNonEuicc = r.id == _selectedReader?.id &&
          (_status == ReaderStatus.noCard ||
              _status == ReaderStatus.araMFailed ||
              _status == ReaderStatus.unsupported);
      final isCachedNonEuicc = rState == ReaderStatus.noCard ||
          rState == ReaderStatus.araMFailed ||
          rState == ReaderStatus.unsupported;
      final isUnloadedPlainSlot = !slot.isEuicc &&
          !hasPersistedEuiccEid &&
          (_readerStates[r.id]?.profiles == null ||
              _readerStates[r.id]!.profiles!.isEmpty);
      if (isSelectedNonEuicc || isCachedNonEuicc || isUnloadedPlainSlot) {
        final nextName =
            "${r.name.split('|')[0]}|${slot.effectiveCarrierTitle}${slot.enabled ? '' : ' (已停用)'}";
        if (r.name != nextName) {
          r.name = nextName;
          changed = true;
        }
      }
    }
    if (changed ||
        (_selectedReader != null &&
            PhysicalSimSlotService.parseOmapiSlotIndex(_selectedReader!.id) !=
                null)) {
      setState(() {});
    }
  }

  void _onLedgerRevisionChanged() {
    if (!mounted) return;
    if (AppSettings().profileSortType == ProfileSortType.keepAlive) {
      setState(() {
        _filteredProfiles = null;
      });
    }
  }

  void _onProcessingChanged() {
    if (!mounted) return;
    final v = NotificationService().isProcessing.value;
    if (v == _lastIsProcessing) return;
    _lastIsProcessing = v;
    setState(() {});
  }

  void _onSettingsChanged() {
    if (!mounted) return;
    final settings = AppSettings();
    final nextFilterSig = settings.profileFilterSignature;
    final filterChanged = nextFilterSig != _lastProfileFilterSig;
    _lastProfileFilterSig = nextFilterSig;
    final nextUiSig = settings.profilesScreenUiSignature;
    final uiChanged = nextUiSig != _lastProfilesUiSig;
    _lastProfilesUiSig = nextUiSig;
    if (filterChanged || uiChanged) {
      setState(() {
        if (filterChanged) {
          _filteredProfiles = null;
        }
      });
    }
    final modes = [
      for (final slot in [1, 2]) settings.halUseBorrowed(slot),
    ];
    final enabled = settings.enableSeHalConnector;
    for (final slot in [1, 2]) {
      if (enabled != _halConnectorEnabled ||
          modes[slot - 1] != _halBorrowedModes[slot - 1]) {
        _pendingHalSettingSlots.add(slot);
      }
    }
    _halBorrowedModes = modes;
    _halConnectorEnabled = enabled;
    if (_reloadingHalModes || _pendingHalSettingSlots.isEmpty) return;
    final changedSlots = _pendingHalSettingSlots.toList();
    _pendingHalSettingSlots.clear();
    _reloadingHalModes = true;
    unawaited(() async {
      try {
        await _adapter.runExclusive(() async {
          final connected = _adapter.connectedReader;
          if (connected != null &&
              connected.source is SeHalAdapter &&
              changedSlots.contains(SeHalAdapter.slotFor(connected))) {
            await _adapter.disconnect();
          }
          for (final slot in changedSlots) {
            final id = 'hal:SIM$slot';
            _readerStates.remove(id);
            _readerStates.remove('$id:owned');
          }
          final selected = _selectedReader;
          if (mounted &&
              selected != null &&
              selected.source is SeHalAdapter &&
              changedSlots.contains(SeHalAdapter.slotFor(selected))) {
            setState(() {
              _selectedReader = null;
              _profiles = null;
              _eid = null;
              _info2 = null;
              _error = null;
            });
          }
          if (mounted) await _loadReaders(skipLoading: true, force: true);
        });
      } catch (e) {
        _log.warning('Failed to reload SE HAL ownership settings: $e');
      } finally {
        _reloadingHalModes = false;
        _onSettingsChanged();
      }
    }());
  }

  void _onPendingLpaChanged() {
    if (mounted) {
      final newValue = DeepLinkService().pendingLpa.value;
      _log.info(
        "ProfilesScreen: _onPendingLpaChanged fired. New value: $newValue",
      );
      setState(() {
        _pendingDeepLinkCode = newValue;
      });
    }
  }

  void _onPendingSigningUriChanged() {
    if (mounted) {
      final newValue = DeepLinkService().pendingSigningUri.value;
      _log.info(
        "ProfilesScreen: _onPendingSigningUriChanged fired. New value: $newValue",
      );
      setState(() {
        _pendingSigningUri = newValue;
      });
    }
  }

  void _onTriggerSelectionChanged() {
    if (DeepLinkService().triggerSelection.value && mounted) {
      _log.info("ProfilesScreen: _onTriggerSelectionChanged fired.");
      DeepLinkService().triggerSelection.value = false;
      _handleDeepLinkDownload();
    }
  }

  Future<void> _fetchEidForReaderSilently(Reader reader) async {
    if (_voWifiOwnsReader) return;
    try {
      await _adapter.runExclusive(() async {
        // Connect specifically for fetching EID
        await _adapter.connect(reader);
        final channel = await _manager.openSession();
        try {
          final eid = await _manager.getEid(useChannel: channel);
          _adapter.currentEid = eid;
          if (mounted) {
            final newMap = Map<String, String>.from(_readerEids.value);
            newMap[reader.id] = eid;
            _readerEids.value = newMap;

            // Also update state if already initialized
            if (_readerStates.containsKey(reader.id)) {
              _readerStates[reader.id]!.eid = eid;
            }
          }
        } finally {
          await channel.close();
        }
      });
    } catch (e) {
      _log.warning("Silent EID fetch failed for ${reader.name}: $e");

      // Handle NO_CARD error specifically
      if (e is AppException && e.code == AppErrorCode.ERROR_CARD_NOT_PRESENT) {
        if (mounted) {
          setState(() {
            final state = _readerStates[reader.id];
            if (state != null) {
              state.isNoCard = true;
              state.error = null;
            }
            if (_selectedReader?.id == reader.id) {
              _isNoCard = true;
            }
          });
        }
      }
    }
  }

  Future<Reader?> _showReaderPickerDialog() async {
    if (_readers.isEmpty) {
      // If no readers, refresh
      await _loadReaders();
    }

    if (!mounted || _readers.isEmpty) return null;

    // If only one reader, just return it
    if (_readers.length == 1) return _readers.first;

    // Start background fetching EIDs
    for (var r in _readers) {
      if (!_readerEids.value.containsKey(r.id)) {
        unawaited(_fetchEidForReaderSilently(r));
      }
    }

    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    return showGeneralDialog<Reader>(
      context: context,
      barrierDismissible: true,
      barrierLabel: AppLocalizations.of(context)!.cancel,
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: Duration(milliseconds: reduceMotion ? 0 : 180),
      pageBuilder: (dialogCtx, anim1, anim2) =>
          ValueListenableBuilder<Map<String, String>>(
            valueListenable: _readerEids,
            builder: (context, eids, _) {
              final tokens = PilotThemeTokens.of(context);
              final l10n = AppLocalizations.of(context)!;
              return SimpleDialogContainer(
                title: l10n.selectDevice,
                secondaryActionLabel: l10n.cancel,
                onSecondaryAction: () => Navigator.pop(dialogCtx),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var index = 0; index < _readers.length; index++) ...[
                        if (index > 0) const SizedBox(height: 8),
                        Builder(
                          builder: (context) {
                            final reader = _readers[index];
                            final eid = eids[reader.id];
                            final isCurrent = reader.id == _selectedReader?.id;
                            return Material(
                              color: isCurrent
                                  ? tokens.surfaceActive
                                  : tokens.cockpitSurface,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  tokens.mediumRadius,
                                ),
                                side: BorderSide(
                                  color: isCurrent
                                      ? tokens.borderActive
                                      : tokens.borderSubtle,
                                  width: isCurrent ? 1.4 : 1.0,
                                ),
                              ),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(
                                  tokens.mediumRadius,
                                ),
                                onTap: () => Navigator.pop(dialogCtx, reader),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 10,
                                  ),
                                  child: Row(
                                    children: [
                                      PilotIconBox(
                                        icon: ReaderHelper.getIconData(
                                          reader.id,
                                        ),
                                        tone:
                                            ReaderHelper.getIconColor(
                                              reader.id,
                                              context,
                                            ) ??
                                            tokens.primary,
                                        size: 36,
                                        iconSize: 18,
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Flexible(
                                                  child: Text(
                                                    reader.name,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 14,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: isCurrent
                                                          ? tokens.primary
                                                          : tokens.textPrimary,
                                                    ),
                                                  ),
                                                ),
                                                if (isCurrent) ...[
                                                  const SizedBox(width: 6),
                                                  Container(
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal: 6,
                                                          vertical: 1.5,
                                                        ),
                                                    decoration: tokens
                                                        .semanticPillDecoration(
                                                          tokens.primary,
                                                          radius: 5,
                                                        ),
                                                    child: Text(
                                                      isZh ? '当前' : 'ACTIVE',
                                                      style: tokens.tabularStyle(
                                                        fontSize: 11,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color: tokens.primary,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ],
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              reader.id,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: tokens.tabularStyle(
                                                fontSize: 10.5,
                                                color: tokens.textTertiary,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              eid != null
                                                  ? 'EID: $eid'
                                                  : (isZh
                                                        ? 'EID: 正在读取…'
                                                        : 'EID: Retrieving...'),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: tokens.monoStyle(
                                                fontSize: 11,
                                                weight: eid != null
                                                    ? FontWeight.w700
                                                    : FontWeight.w500,
                                                color: eid != null
                                                    ? tokens.textSecondary
                                                    : tokens.textTertiary,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      Icon(
                                        isCurrent
                                            ? Icons.check_circle_rounded
                                            : Icons.chevron_right_rounded,
                                        size: 18,
                                        color: isCurrent
                                            ? tokens.primary
                                            : tokens.textTertiary,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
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

  Future<void> _checkForUpdates() async {
    // The notifier applies the schedule and remembers what was announced, so
    // this stays a single call on every launch.
    final update = await UpdateNotifier.check();
    if (update == null || !mounted) return;
    if (!UpdateNotifier.shouldPrompt(update)) return;
    await showUpdateDialog(context, update);
  }

  /// Refreshes the badge from the database alone, without touching the card.
  Future<void> _refreshPendingCountFromDb() async {
    final eid = _eid;
    if (eid == null) return;

    if (NotificationService().currentEid != eid) {
      NotificationService().currentEid = eid;
      NotificationService().currentNotifications.value = const [];
    }
    final unsent = await DatabaseService().getUnsentCount(eid);
    NotificationService().pendingCount.value = unsent;
  }

  Future<void> _loadPendingNotificationCount() async {
    final eid = _eid;
    if (eid == null) return;

    // Update local count from DB first for speed
    await _refreshPendingCountFromDb();

    if (_voWifiOwnsReader) return;

    // Trigger background sync if card available
    if (_selectedReader != null) {
      if (mounted) {
        unawaited(
          NotificationService()
              .processPendingNotifications(
                _manager,
                null, // No channel
                readerName: _selectedReader!.id,
                eid: eid,
                autoSendInstall: false,
                autoRemoveInstall: false,
                autoSendEnable: false,
                autoRemoveEnable: false,
                deleteWithoutSendingEnable: false,
                autoSendDisable: false,
                autoRemoveDisable: false,
                deleteWithoutSendingDisable: false,
                autoSendDelete: false,
                autoRemoveDelete: false,
              )
              .catchError((e) {
                _log.warning("Background notification check failed: $e");
              }),
        );
      }
    }
  }

  final Map<String, GlobalKey> _keyMap = {};

  GlobalKey _getCardKey(String iccid) {
    final readerId = _selectedReader?.id ?? 'none';
    final key = '$readerId:$iccid';
    if (!_keyMap.containsKey(key)) {
      _keyMap[key] = GlobalKey();
    }
    return _keyMap[key]!;
  }

  late final RemoteCardStateSyncCoordinator _remoteSyncCoordinator;
  static bool _isLifecycleForeground(AppLifecycleState? state) =>
      state == null ||
      state == AppLifecycleState.resumed ||
      state == AppLifecycleState.inactive;

  bool _isAppInForeground = _isLifecycleForeground(
    WidgetsBinding.instance.lifecycleState,
  );
  bool _initialForegroundBootDone = false;
  bool _pendingSimForceReloadOnResume = false;
  String? _pendingRemoteEstkAid;
  Timer? _remoteSyncDebounce;

  void _scheduleRemoteSyncRetry() {
    _remoteSyncDebounce?.cancel();
    _remoteSyncDebounce = Timer(const Duration(seconds: 2), () {
      if (mounted && _isAppInForeground) {
        _applyRemoteCardStateSync();
      }
    });
  }

  void _onRemoteCardStateChanged() {
    if (!mounted) return;
    final event = RemoteGatewayService.instance.cardStateChange.value;
    if (event.version <= _remoteSyncCoordinator.lastHandledVersion) return;
    final remoteAid = event.estkAid;
    if (remoteAid != null &&
        (event.readerId == null ||
            event.readerId!.isEmpty ||
            event.readerId == _selectedReader?.id)) {
      _pendingRemoteEstkAid = remoteAid.isEmpty ? null : remoteAid;
    }
    if (!_isAppInForeground) {
      _remoteSyncCoordinator.pendingSyncOnResume = true;
      return;
    }
    _remoteSyncDebounce?.cancel();
    _remoteSyncDebounce = Timer(const Duration(milliseconds: 900), () {
      if (!mounted) return;
      _applyRemoteCardStateSync();
    });
  }

  void _applyRemoteCardStateSync() {
    _remoteSyncCoordinator.apply();
  }

  void _applyRemoteReaderSwitch(
    Reader matched,
    int matchedIdx,
    RemoteCardStateChange event,
  ) {
    final remoteAid = event.estkAid;
    final preferredWorkingAid = (remoteAid != null && remoteAid.isNotEmpty)
        ? remoteAid
        : null;
    if (preferredWorkingAid != null) {
      _pendingRemoteEstkAid = preferredWorkingAid;
      _manager.setWorkingAid(matched.id, preferredWorkingAid);
      matched.isEstkMax = true;
    } else {
      _pendingRemoteEstkAid = null;
      if (remoteAid != null) {
        _manager.clearWorkingAid(matched.id);
      }
    }
    unawaited(
      _selectReader(
        matched,
        forceRefresh: true,
        preferredWorkingAid: preferredWorkingAid,
        userInitiated: false,
      ),
    );
  }

  void _applyRemoteSelectedReaderSync(
    Reader reader,
    RemoteCardStateChange event,
  ) {
    String? preferredWorkingAid;
    final remoteAid = event.estkAid;
    if (remoteAid != null && remoteAid.isNotEmpty) {
      preferredWorkingAid = remoteAid;
      _pendingRemoteEstkAid = remoteAid;
      _manager.setWorkingAid(reader.id, remoteAid);
      if (!reader.isEstkMax) {
        setState(() {
          reader.isEstkMax = true;
        });
      }
    } else if (remoteAid != null) {
      _pendingRemoteEstkAid = null;
      _manager.clearWorkingAid(reader.id);
    } else if (_adapter.connectedReader?.id == reader.id) {
      final atr = _adapter.lastAtr ?? '';
      final atrKey = atr.isNotEmpty ? atr : '__NO_ATR__';
      final persisted = AppSettings()
          .getPreferredEstkAid(reader.id, atrKey)
          ?.toUpperCase();
      if (persisted != null && persisted.isNotEmpty) {
        preferredWorkingAid = persisted;
        _pendingRemoteEstkAid = persisted;
        _manager.setWorkingAid(reader.id, persisted);
      }
    }
    unawaited(_listProfiles(preferredWorkingAid: preferredWorkingAid));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _isAppInForeground = false;
      _simChangeDebounce?.cancel();
      unawaited(
        _adapter.setAppInBackground(true).catchError((Object error) {
          _log.warning(
            'Unable to close released OMAPI channels on background: $error',
          );
        }),
      );
    }
    if (state == AppLifecycleState.resumed) {
      _isAppInForeground = true;
      final forceSimReload = _pendingSimForceReloadOnResume;
      _pendingSimForceReloadOnResume = false;
      final firstForegroundOpen = !_initialForegroundBootDone;
      _initialForegroundBootDone = true;
      unawaited(_adapter.setAppInBackground(false));
      _log.info("App resumed, refreshing readers and checking for deep links");
      final hasPendingRemote =
          _remoteSyncCoordinator.pendingSyncOnResume ||
          _remoteSyncCoordinator.hasUnhandledEvent();
      // Reload readers when app returns to foreground (e.g. after USB permission dialog).
      // When the engine cold-booted headlessly in the background, show the initial
      // Titanium loading state if no readers have loaded yet, and run deferred
      // foreground startup tasks once.
      _loadReaders(
        skipLoading: !(firstForegroundOpen && _readers.isEmpty),
        force: forceSimReload || firstForegroundOpen,
        autoLoad: !hasPendingRemote,
        persistSelection: !hasPendingRemote,
      );
      if (firstForegroundOpen) {
        _checkForUpdates();
        LocalNotificationService().checkPermission();
        unawaited(LocalNotificationService().notifyDueKeepAlivesIfNeeded());
      }
      if (hasPendingRemote) {
        _remoteSyncDebounce?.cancel();
        _remoteSyncDebounce = Timer(const Duration(milliseconds: 500), () {
          if (mounted && _isAppInForeground) {
            _applyRemoteCardStateSync();
          }
        });
      }
      // Manually check for a deep link in case the OS event was delivered during pause
      DeepLinkService().checkInitialLink();
    }
  }

  void _updateReaderState(
    Reader reader, {
    List<EuiccProfile>? profiles,
    String? eid,
    String? aid,
    bool? isEstkMax,
    EUICCInfo2? info2,
    Object? error,
    bool? isNoCard,
    bool? isUnsupported,
    bool? isAraMFailed,
    bool clearError = false,
  }) {
    _log.info(
      "Updating reader state for ${reader.id}: eid=$eid, aid=$aid, isEstkMax=$isEstkMax",
    );
    final state = _readerStates.putIfAbsent(reader.id, () => ReaderState());
    if (profiles != null) state.profiles = profiles;

    // Update the Reader object itself if new info available
    if (eid != null || aid != null || isEstkMax != null) {
      if (eid != null) reader.eid = eid;
      if (aid != null) reader.aid = aid;
      if (isEstkMax != null) reader.isEstkMax = isEstkMax;
      final updatedReader = reader;

      // Update in _readers list
      final idx = _readers.indexWhere((r) => r.id == reader.id);
      if (idx != -1) {
        _readers[idx] = updatedReader;
      }
      if (_selectedReader?.id == reader.id) {
        _selectedReader = updatedReader;
        if (eid != null) _eid = eid;
      }

      if (eid != null) {
        state.eid = eid;
        if (!_readerEids.value.containsKey(reader.id) ||
            _readerEids.value[reader.id] != eid) {
          final newMap = Map<String, String>.from(_readerEids.value);
          newMap[reader.id] = eid;
          _readerEids.value = newMap;
        }
      }
    }

    if (info2 != null) state.info2 = info2;

    if (clearError ||
        eid != null ||
        (profiles != null && profiles.isNotEmpty)) {
      if (reader.name.contains('|')) {
        reader.name = stripReaderErrorStatusSuffix(
          reader.name,
          l10n: mounted ? AppLocalizations.of(context) : null,
        );
      }
    }

    if (clearError) {
      state.lastError = null;
      state.status = ReaderStatus.ready;
      state.isAraMFailed = false;
      state.unsupportedOperatorIcon = null;
      state.unsupportedFallbackDetails = null;
    } else if (error != null) {
      state.lastError = error;
      state.status = ReaderStatus.error;
    }

    if (isNoCard == true) state.status = ReaderStatus.noCard;
    if (isUnsupported == true) state.status = ReaderStatus.unsupported;
    if (isAraMFailed != null) {
      state.isAraMFailed = isAraMFailed;
      if (isAraMFailed) state.status = ReaderStatus.araMFailed;
    }

    if (reader.id == _selectedReader?.id && mounted) {
      setState(() {
        _profiles = state.profiles;
        _filteredProfiles =
            null; // Fix: Clear search/filter cache on data update
        _eid = state.eid;
        _info2 = state.info2;
        _configuredData = state.configuredData;
        _error = state.lastError;
        _status = state.status;
        _unsupportedOperatorIcon = state.unsupportedOperatorIcon;
        _unsupportedFallbackDetails = state.unsupportedFallbackDetails;
      });
      _syncLiveCardToolsContext();
    }
  }

  Future<_UnsupportedCardProbe?> _probeUnsupportedCardDetails(
    Reader reader,
  ) async {
    if (_isOmapi(reader) || _isTmapi(reader)) {
      return null;
    }
    try {
      // A plugin reads the SIM's own files; with none that can, an unsupported
      // card shows no operator details.
      final info = await PluginManager().probeSim(_adapter, reader);
      if (info == null) return null;
      final imsi = info.imsi.trim();
      final mncLength = info.mncLength == 3 ? 3 : 2;
      String? mcc;
      String? mnc;
      if (imsi.length >= 3 + mncLength) {
        mcc = imsi.substring(0, 3);
        mnc = imsi.substring(3, 3 + mncLength);
      }

      String? operatorIconBase64;
      if (mcc != null && mnc != null) {
        await OperatorIconService().fetchMissingIcons([
          <String, dynamic>{
            'mcc': mcc,
            'mnc': mnc,
            'gid1': info.gid1.isEmpty ? null : info.gid1,
            'gid2': info.gid2.isEmpty ? null : info.gid2,
            'profileName': info.iccid.isNotEmpty ? info.iccid : reader.name,
          },
        ]);
        await Future.delayed(const Duration(milliseconds: 800));
        operatorIconBase64 = await OperatorIconService().getIcon(
          mcc: mcc,
          mnc: mnc,
          gid1: info.gid1.isEmpty ? null : info.gid1,
          gid2: info.gid2.isEmpty ? null : info.gid2,
        );
      }

      final details = <String>[
        if (info.iccid.isNotEmpty) 'ICCID: ${info.iccid}',
        if (info.imsi.isNotEmpty) 'IMSI: ${info.imsi}',
        if (mcc != null && mnc != null) 'PLMN: $mcc-$mnc',
        if (info.gid1.isNotEmpty) 'GID1: ${info.gid1}',
        if (info.gid2.isNotEmpty) 'GID2: ${info.gid2}',
      ].join('\n');

      if (details.isEmpty && operatorIconBase64 == null) {
        return null;
      }
      return _UnsupportedCardProbe(
        operatorIconBase64: operatorIconBase64,
        details: details.isEmpty ? null : details,
      );
    } catch (error) {
      _log.info('Unsupported-card SIM probe failed for ${reader.name}: $error');
      return null;
    }
  }

  Future<void> _loadReaders({
    bool skipLoading = false,
    bool force = false,
    bool autoLoad = true,
    bool persistSelection = true,
    bool rethrowError = false,
  }) async {
    // When VoWiFi already owns a reader on a headless background engine before
    // MainActivity ever opened (_readers is still empty), allow read-only
    // reader discovery to populate SIM tabs & persisted EID without auto-loading
    // APDU profile lists.
    if (_voWifiOwnsReader && _readers.isNotEmpty) return;
    if (!skipLoading && mounted) {
      setState(() {
        _loading = true;
        _operationLoadingMessage = AppLocalizations.of(
          context,
        )!.scanningForReaders;
      });
    }
    try {
      await AppSettings().ensureDeferredInit();
      final readers = (await _adapter.listReaders(force: force))
          .where(
            (r) =>
                r.source is! SeHalAdapter || AppSettings().enableSeHalConnector,
          )
          .map((r) {
            // The borrow setting may have changed while other readers were
            // listed, so HAL readers are rebuilt from the current one.
            if (r.source is SeHalAdapter) {
              final current = (r.source as SeHalAdapter).readerForSlot(
                SeHalAdapter.slotFor(r),
              );
              if (r.id != current.id) r = current;
            }
            final existingIdx = _readers.indexWhere((old) => old.id == r.id);
            if (existingIdx != -1) {
              final existing = _readers[existingIdx];
              existing.name = r.name;
              existing.source = r.source;
              existing.context = r.context;
              return existing;
            }

            final persistedEid = AppSettings().getPersistedEid(r.id);
            if (persistedEid != null) {
              r.eid = persistedEid;
              // Background check for capabilities if we don't have them yet
              if (!r.isEstkMax) {
                unawaited(
                  Future.wait(
                    BuildPluginRegistry.createSessionPlugins().map(
                      (p) => p
                          .probeReaderCapabilities(persistedEid, null)
                          .catchError((Object _) => null),
                    ),
                  ).then((results) {
                    if (!mounted) return;
                    bool changed = false;
                    for (var result in results) {
                      if (result != null &&
                          result['isEstkMax'] == true &&
                          !r.isEstkMax) {
                        r.isEstkMax = true;
                        changed = true;
                      }
                    }
                    if (changed) {
                      setState(() {});
                      // If this was the selected reader, update state too
                      if (_selectedReader?.id == r.id) {
                        unawaited(_selectReader(r));
                      }
                    }
                  }).catchError((Object _) {}),
                );
              }
            }
            return r;
          })
          .toList();

      _log.info(
        "Loaded ${readers.length} readers. Current: ${_readers.length}",
      );
      if (!force && listEquals(_readers, readers)) {
        _log.info("Reader lists are equal, returning.");
        return;
      }
      _log.info("Reader list changed or force=true, updating state.");

      // Preserve states, but clear auto-switch flags
      _autoSwitchTriedReaders.clear();
      _autoDiscoveryFinished = false;

      if (mounted) {
        bool shouldAutoLoad = false;
        setState(() {
          _readers = readers;

          if (readers.isNotEmpty) {
            final lastSelectedId = AppSettings().lastSelectedReader;
            if (!_hasLoadedRestoredReaders) {
              if (lastSelectedId != null) _restoredReaders.add(lastSelectedId);
              _hasLoadedRestoredReaders = true;
            }
            Reader? newSelection;

            if (_selectedReader != null && readers.contains(_selectedReader)) {
              newSelection = _selectedReader;
            } else if (lastSelectedId != null) {
              try {
                newSelection = readers.firstWhere(
                  (r) => r.id == lastSelectedId,
                );
              } catch (_) {
                // Preserve the SIM slot when changing the HAL ownership mode.
                newSelection = readers.firstWhere(
                  (r) =>
                      r.source is SeHalAdapter &&
                      r.id.replaceFirst(':owned', '') ==
                          lastSelectedId.replaceFirst(':owned', ''),
                  orElse: () => readers.first,
                );
              }
            } else {
              newSelection = readers.first;
            }

            final bool selectionChanged =
                _selectedReader?.id != newSelection?.id;
            _selectedReader = newSelection;

            if (selectionChanged) {
              // Clear state or restore from cache
              final state = _readerStates[_selectedReader!.id];
              _profiles = state?.profiles;
              _filteredProfiles =
                  null; // Clear cache on selection change or update
              _eid = state?.eid;
              _info2 = state?.info2;
              _configuredData = state?.configuredData;
              _error = state?.error;
              _isNoCard = state?.isNoCard ?? false;
              _isUnsupported = state?.isUnsupported ?? false;
              _isAraMFailed = state?.isAraMFailed ?? false;
              _unsupportedOperatorIcon = state?.unsupportedOperatorIcon;
              _unsupportedFallbackDetails = state?.unsupportedFallbackDetails;
              if (_status == ReaderStatus.bleError) {
                _status = ReaderStatus.ready; // Reset by default
              }
            }

            if (readers.length != _tabController?.length) {
              _recreateTabController(readers);
            }

            if (persistSelection && _selectedReader != null) {
              AppSettings().setLastSelectedReader(_selectedReader!.id);
            }

            final bool isProfilesEmpty = _profiles?.isEmpty ?? true;
            // Apply restored logic to both BLE and Remote devices
            final bool isSpecialDevice =
                _isBle(_selectedReader) || _isRemote(_selectedReader);
            final bool isRestored =
                isSpecialDevice &&
                _restoredReaders.contains(_selectedReader!.id);

            // If it's a restored special device (BLE/Remote) and we haven't loaded profiles:
            // Force the "Not Connected" / specific error screen to wait for user action.
            if (isRestored && isProfilesEmpty) {
              if (_isBle(_selectedReader)) {
                _status = ReaderStatus.bleError;
              } else {
                _status = ReaderStatus.remoteError;
              }
              _error = null;
            } else if (AppSettings().autoLoadProfiles &&
                (isProfilesEmpty &&
                    !(_readerStates[_selectedReader!.id]?.hasBeenLoaded ??
                        false)) &&
                _error == null &&
                !_isNoCard &&
                !_isListingProfiles) {
              shouldAutoLoad = true;
            }
          } else {
            _selectedReader = null;
            _profiles = null;
            _eid = null;
            _info2 = null;
            _configuredData = null;
            _error = null;
            _isNoCard = false;
            _isUnsupported = false;
            _isAraMFailed = false;
            _unsupportedOperatorIcon = null;
            _unsupportedFallbackDetails = null;
          }
        });
        if (autoLoad && shouldAutoLoad && !_voWifiLocksSelectedReader) {
          await _listProfiles();
        }
      }
    } catch (e) {
      _log.severe("Failed to load readers: $e");
      if (rethrowError) rethrow;
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted && !skipLoading) {
        setState(() {
          _loading = false;
          _operationLoadingMessage = null;
        });
      }
    }
  }

  Future<void> _switchEstkSlot() async {
    if (!await _confirmStopVoWifiAndContinue()) return;
    if (!mounted) return;
    final reader = _selectedReader;
    if (reader == null) return;

    final previousWorkingAid = _manager.getWorkingAid(reader.id);
    final currentAid = (previousWorkingAid ?? "").toUpperCase();
    final aid1 = "A06573746B6D65FFFF4953442D522031";
    final aid0 = "A06573746B6D65FFFF4953442D522030";

    String targetAid;
    if (currentAid == aid1) {
      targetAid = aid0;
    } else {
      targetAid = aid1;
    }

    setState(() {
      _loading = true;
      _operationLoadingMessage = AppLocalizations.of(context)!.switchedEstkSlot;
    });

    try {
      _manager.setWorkingAid(reader.id, targetAid);
      await Future.delayed(const Duration(milliseconds: 300));
      await _listProfiles(preferredWorkingAid: targetAid);

      final activeAid = _adapter.connectedReader?.aid?.toUpperCase();
      final atr = _adapter.lastAtr;
      if (activeAid != targetAid || _error != null) {
        final failedReason = _error ?? 'estk_chip_unavailable';
        if (previousWorkingAid != null && previousWorkingAid.isNotEmpty) {
          _manager.setWorkingAid(reader.id, previousWorkingAid);
        } else {
          _manager.clearWorkingAid(reader.id);
        }
        await _listProfiles(
          disableRetry: true,
          preferredWorkingAid: previousWorkingAid,
        );
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                "${AppLocalizations.of(context)!.switchFailed}: $failedReason",
              ),
            ),
          );
        }
        return;
      }

      final atrKey = (atr != null && atr.isNotEmpty) ? atr : '__NO_ATR__';
      await AppSettings().setPreferredEstkAid(reader.id, atrKey, targetAid);
      await RemoteGatewayService.instance
          .cancelPendingKeepAliveRestoreForUserSelection();
      _log.info("Persisted eSTKme slot for ${reader.id}: $targetAid");

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context)!.switchedEstkSlot),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = "${AppLocalizations.of(context)!.switchFailed}: $e",
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _operationLoadingMessage = null;
        });
      }
    }
  }

  void _recreateTabController(List<Reader> readers) {
    _tabController?.dispose();
    _tabController = TabController(length: readers.length, vsync: this);
    if (_selectedReader != null) {
      final idx = readers.indexOf(_selectedReader!);
      if (idx != -1) _tabController!.index = idx;
    }
    _tabController!.addListener(() {
      final controller = _tabController;
      if (controller == null || controller.indexIsChanging) return;
      // The list behind the tabs can shrink between builds (a BLE reader drops
      // out), and a length-0 controller still fires listeners, so index into it
      // defensively instead of throwing RangeError during teardown.
      if (_readers.isEmpty) return;
      final index = controller.index;
      if (index < 0 || index >= _readers.length) return;
      final newReader = _readers[index];
      if (newReader != _selectedReader) {
        _selectReader(newReader, userInitiated: true);
      }
    });
  }

  Future<void> _selectReader(
    Reader reader, {
    bool forceRefresh = false,
    String? preferredWorkingAid,
    bool userInitiated = false,
  }) async {
    if (userInitiated) {
      unawaited(
        RemoteGatewayService.instance
            .cancelPendingKeepAliveRestoreForUserSelection(),
      );
    }
    _restoredReaders.remove(reader.id);
    if (_selectedReader?.id == reader.id) {
      if (_voWifiOwnsReader) {
        if (_voWifiLocksSelectedReader) {
          _rejectVoWifiConflict();
        } else {
          unawaited(PhysicalSimSlotService.instance.refresh());
        }
        return;
      }
      // Picking the reader that is already selected is how a user retries one
      // that is showing as disconnected, so treat it as a connect request
      // rather than as a no-op.
      final state = _readerStates[reader.id];
      final needsConnect =
          forceRefresh ||
          (state?.profiles?.isEmpty ?? true) ||
          state?.lastError != null ||
          state?.status == ReaderStatus.bleError;
      if (needsConnect && !_loading && !_isConnecting) {
        _log.info(
          'Reader ${reader.id} reselected while ${forceRefresh ? "refresh requested" : "not ready"}; connecting.',
        );
        await _listProfiles(preferredWorkingAid: preferredWorkingAid);
      }
      return;
    }

    if (!_readers.contains(reader)) {
      await _loadReaders(skipLoading: true);
      if (mounted && _readers.contains(reader)) {
        await _selectReader(
          reader,
          forceRefresh: forceRefresh,
          preferredWorkingAid: preferredWorkingAid,
          userInitiated: userInitiated,
        );
      }
      return;
    }

    final state = _readerStates.putIfAbsent(reader.id, () => ReaderState());
    if (forceRefresh) {
      state.error = null;
      state.lastError = null;
      state.isNoCard = false;
      state.isUnsupported = false;
      state.isAraMFailed = false;
    }

    setState(() {
      _selectedReader = reader;
      _error = state.error;
      _profiles = state.profiles;
      _filteredProfiles = null; // Clear cache when switching reader
      _eid = state.eid;
      _info2 = state.info2;
      _configuredData = state.configuredData;
      _isNoCard = state.isNoCard;
      _isUnsupported = state.isUnsupported;
      _isAraMFailed = state.isAraMFailed;
      _loading = state.loading;
      _isConnecting = state.isConnecting;
      _isListingProfiles = state.isListingProfiles;
      if (state.status == ReaderStatus.bleError) {
        _status = ReaderStatus.bleError;
      }
      if (state.status == ReaderStatus.remoteError) {
        _status = ReaderStatus.remoteError;
      }
      _operationLoadingMessage = state.operationLoadingMessage;
    });
    _syncLiveCardToolsContext();

    unawaited(AppSettings().setLastSelectedReader(reader.id));

    if (_tabController != null) {
      final idx = _readers.indexOf(reader);
      if (idx != -1 &&
          idx < _tabController!.length &&
          _tabController!.index != idx) {
        _tabController!.animateTo(idx);
      }
    }

    if (_voWifiOwnsReader) {
      unawaited(PhysicalSimSlotService.instance.refresh(silent: true));
      return;
    }

    if (shouldLoadProfilesOnReaderSelection(
      forceRefresh: forceRefresh,
      autoLoadProfiles: AppSettings().autoLoadProfiles,
      hasCachedProfiles: _profiles?.isNotEmpty ?? false,
      hasError: _error != null,
      isNoCard: _isNoCard,
    )) {
      await _listProfiles(preferredWorkingAid: preferredWorkingAid);
    } else {
      // Connect on an explicit selection, Bluetooth included. Skipping BLE here
      // left a deliberately chosen card sitting at "Bluetooth Not Connected"
      // until something else happened to connect it.
      {
        unawaited(
          _adapter.connect(reader).catchError((e) {
            _log.warning("Silent connect failed: $e");

            // Handle NO_CARD error specifically
            if (e is AppException &&
                e.code == AppErrorCode.ERROR_CARD_NOT_PRESENT) {
              if (mounted) {
                setState(() {
                  final state = _readerStates[reader.id];
                  if (state != null) {
                    state.isNoCard = true;
                    state.error = null;
                  }
                  if (_selectedReader?.id == reader.id) {
                    _isNoCard = true;
                  }
                });
              }
            }
          }),
        );
      }
      if (_eid != null) {
        unawaited(_loadPendingNotificationCount());
      }
    }
  }

  Future<void> _handleDisconnectAndRemove() async {
    if (_rejectVoWifiConflict()) return;
    if (_selectedReader == null) return;
    final reader = _selectedReader!;

    _log.info("Disconnecting and removing reader: ${reader.id}");

    setState(() {
      _loading = true;
      _operationLoadingMessage = AppLocalizations.of(context)!.disconnecting;
    });

    try {
      await _adapter.disconnect();
      _adapter.removeReader(reader.id);

      // Clear local states
      if (mounted) {
        setState(() {
          _readerStates.remove(reader.id);
          _selectedReader = null;
          _profiles = null;
          _eid = null;
          _info2 = null;
          _error = null;
        });
      }

      // Reload the list
      await _loadReaders(skipLoading: true);
    } catch (e) {
      _log.warning("Disconnect failed: $e");
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _operationLoadingMessage = null;
        });
      }
    }
  }

  Future<void> _refreshDeviceList() async {
    if (_rejectVoWifiConflict()) return;
    _autoDiscoveryFinished = false;
    _autoSwitchTriedReaders.clear();

    setState(() {
      _loading = true;
      _operationLoadingMessage = AppLocalizations.of(
        context,
      )!.scanningForUnresponsiveDevices;
    });

    try {
      await _loadReaders();
      if (_selectedReader?.source is SeHalAdapter) {
        await _listProfiles(disableRetry: true);
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => _error =
              "${AppLocalizations.of(context)!.deviceRefreshFailed}: $e",
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _operationLoadingMessage = null;
        });
      }
    }
  }

  void _updateReaderSession(
    String readerId,
    void Function(ReaderState) action,
  ) {
    if (!mounted) return;
    final state = _readerStates.putIfAbsent(readerId, () => ReaderState());
    action(state);
    if (state.profiles != null) {
      VoWifiSessionOwner.instance.syncReaderProfiles(
        readerId,
        state.profiles!.map(
          (p) => (iccid: p.iccid, alias: p.displayName, enabled: p.enabled),
        ),
      );
    }

    if (_selectedReader?.id == readerId) {
      setState(() {
        _profiles = state.profiles;
        _filteredProfiles = null; // Clear filter cache when profiles update
        _eid = state.eid;
        _info2 = state.info2;
        _error = state.lastError;
        _status = state.status;
        _unsupportedOperatorIcon = state.unsupportedOperatorIcon;
        _unsupportedFallbackDetails = state.unsupportedFallbackDetails;
        _loading = state.loading;
        _isConnecting = state.isConnecting;
        _isListingProfiles = state.isListingProfiles;
        _operationLoadingMessage = state.operationLoadingMessage;
      });
    }
  }

  Future<void> _hardReconnect() async {
    if (_rejectVoWifiConflict()) return;
    final reader = _selectedReader;
    if (reader == null) return;

    // Disconnect explicitly to clear any stuck state
    try {
      _updateReaderSession(
        reader.id,
        (s) => s.operationLoadingMessage = AppLocalizations.of(
          context,
        )!.resettingConnection,
      );
      await _adapter.reconnect();
    } catch (e) {
      _log.warning("Hard reconnect: Disconnect failed (ignoring): $e");
    }
    // Re-list profiles which will force a fresh connect()
    await _listProfiles();
  }

  void _maybeShowOmapiEuiccNotice(Reader reader, String? atr) {
    if (!PlatformX.isAndroid ||
        !reader.id.startsWith('omapi:') ||
        AtrCapabilities.supportsEuicc(atr) != true) {
      return;
    }
    final key = '${reader.id}:$atr';
    if (_omapiEuiccNoticesShown.contains(key)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _selectedReader?.id != reader.id ||
          _showingOmapiEuiccNotice ||
          !TickerMode.valuesOf(context).enabled ||
          _omapiEuiccNoticesShown.contains(key) ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      _omapiEuiccNoticesShown.add(key);
      _showingOmapiEuiccNotice = true;
      final l10n = AppLocalizations.of(context)!;
      final reduceMotion =
          MediaQuery.maybeOf(context)?.disableAnimations ?? false;
      unawaited(
        showGeneralDialog<void>(
          context: context,
          barrierDismissible: true,
          barrierLabel: l10n.ok,
          barrierColor: PilotThemeTokens.of(context).scrim,
          transitionDuration: Duration(milliseconds: reduceMotion ? 0 : 180),
          pageBuilder: (dialogCtx, anim1, anim2) {
            final tokens = PilotThemeTokens.of(dialogCtx);
            return SimpleDialogContainer(
              title: l10n.omapiEuiccDetectedTitle,
              primaryActionLabel: l10n.ok,
              onPrimaryAction: () => Navigator.pop(dialogCtx),
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Text(
                  l10n.omapiEuiccSystemDisableWarning,
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.5,
                    color: tokens.textSecondary,
                  ),
                ),
              ),
            );
          },
        ).whenComplete(() => _showingOmapiEuiccNotice = false),
      );
    });
  }

  // _handleReaderSelection removed

  Future<void> _listProfiles({
    int retryCount = 0,
    bool disableRetry = false,
    String? preferredWorkingAid,
  }) async {
    if (_rejectVoWifiConflict()) return;
    final reader = _selectedReader;
    if (reader == null) return;
    final l10n = AppLocalizations.of(context)!;

    _updateReaderSession(reader.id, (s) {
      s.status = ReaderStatus.loading;
      s.loading = true;
      s.isListingProfiles = true;
      s.isConnecting = true;
      s.isAraMFailed = false;
      s.operationLoadingMessage = l10n.connectingToReader;
      s.lastError = null;
    });

    String? eid;
    EUICCInfo2? info2;
    String? connectedAtr;

    try {
      _updateReaderSession(reader.id, (s) => s.isConnecting = true);

      await _adapter.runExclusive(() async {
        // A Bluetooth reader can spend tens of seconds connecting, which one
        // static message makes look like a hang, so show each step it reports.
        void showConnectStep() {
          final progress = _adapter.connectProgress.value;
          if (progress == null) return;
          _updateReaderSession(
            reader.id,
            (s) =>
                s.operationLoadingMessage = connectStepMessage(l10n, progress),
          );
        }

        // A retained ISD-R session can be stale after modem REFRESH.
        final reopenHal =
            _adapter.connectedReader?.id == reader.id &&
            reader.source is SeHalAdapter;

        _adapter.connectProgress.addListener(showConnectStep);
        try {
          // Ensure reader is still the selected one or at least the one we started with
          await _adapter.connect(reader);
          connectedAtr = _adapter.lastAtr;
          if (preferredWorkingAid != null && preferredWorkingAid.isNotEmpty) {
            _manager.setWorkingAid(reader.id, preferredWorkingAid);
            _pendingRemoteEstkAid = null;
          } else if (_pendingRemoteEstkAid != null &&
              _pendingRemoteEstkAid!.isNotEmpty) {
            _manager.setWorkingAid(reader.id, _pendingRemoteEstkAid!);
            _pendingRemoteEstkAid = null;
          }
          if (reopenHal) await _adapter.reconnect();
        } finally {
          _adapter.connectProgress.removeListener(showConnectStep);
        }

        _updateReaderSession(
          reader.id,
          (s) => s.operationLoadingMessage = l10n.connectingToEuicc,
        );
        if (mounted && _selectedReader?.id == reader.id) {
          _updateReaderSession(reader.id, (s) => s.isConnecting = false);
        }

        final channel = await _manager.openSession();
        final updatedReader = _adapter.connectedReader;
        if (updatedReader != null) {
          _updateReaderState(updatedReader);
        }
        try {
          // Both fetches show their own step, but only on screen; the session
          // copy is what a mid-fetch session update puts back, so keep it in
          // step or the message jumps back to connecting.
          // 1. Fetch Basic Info
          _updateReaderSession(
            reader.id,
            (s) => s.operationLoadingMessage = l10n.retrievingEid,
          );
          final (fetchedEid, fetchedInfo2) = await _fetchEuiccData(
            channel,
            reader,
            force: true,
          );
          eid = fetchedEid;
          info2 = fetchedInfo2;

          // 2. Fetch Profiles
          _updateReaderSession(
            reader.id,
            (s) => s.operationLoadingMessage = l10n.retrievingProfiles,
          );
          final profiles = await _fetchProfiles(channel, reader);

          // 3. Save the card-reported state without substituting an expected
          // switch result. Profile toggles verify convergence separately.
          await _saveMetadataAndIcons(profiles, eid, info2, reader);
          if (eid != null && profiles.isNotEmpty) {
            unawaited(
              DatabaseService().preloadProfileSizes(
                eid!,
                profiles.map((profile) => profile.iccid),
              ),
            );
          }

          // 4. Update UI: Unfreeze immediately after profiles are ready
          _updateReaderSession(reader.id, (s) {
            s.profiles = profiles;
            s.eid = eid;
            s.info2 = info2;
            s.status = ReaderStatus.ready;
            s.loading = false;
            s.isListingProfiles = false;
            s.operationLoadingMessage = null;
            s.hasBeenLoaded = true;
          });

          // Notify plugins
          if (eid != null) {
            unawaited(PluginManager().notifyProfilesLoaded(eid!, profiles));
          }
        } finally {
          await channel.close();
        }
      });
      _autoDiscoveryFinished = true;
      _setSwitching(false); // Success! Toggle is done.
      // Start a fresh notification session after releasing the list reservation.
      await _handleNotifications(null, eid, reader);
    } catch (e) {
      if (isOmapiSessionCorruptedError(e)) {
        _setSwitching(false);
        _handleOperationError(reader, e);
        return;
      }

      final bool isRefreshWindowActive =
          _isSwitching ||
          ProfilesScreen.isSwitchingGlobal ||
          _adapter.isProfileSwitchInProgress ||
          ForegroundCardSession.isOpen ||
          (_adapter.refreshingUntil != null &&
              DateTime.now().isBefore(_adapter.refreshingUntil!));

      final bool isConnectivity =
          (e is ProactiveRefreshException) ||
          (e is CardBusyException) ||
          (isRefreshWindowActive && isTransientProfileSwitchError(e)) ||
          (e is AppException &&
              (e.code == AppErrorCode.ERROR_BLUETOOTH_NOT_CONNECTED ||
                  e.code == AppErrorCode.ERROR_REMOTE_CONNECTION_FAILED ||
                  e.code == AppErrorCode.ERROR_OMAPI_READER_NOT_AVAILABLE ||
                  e.code == AppErrorCode.ERROR_CHANNEL_OPEN_FAILED ||
                  e.code == AppErrorCode.ERROR_OMAPI_CHANNEL_OPEN_FAILED ||
                  e.code == AppErrorCode.ERROR_APPLICATION_NOT_FOUND)) ||
          (e is ApduException && e.sw1 == 0x69 && e.sw2 == 0x85);

      final bool isRemoteConnectionFailure =
          (e is RemoCardConnectionException) ||
          (e is AppException &&
              (e.code == AppErrorCode.ERROR_REMOTE_CONNECTION_FAILED ||
                  e.code == AppErrorCode.ERROR_REMOTE_TIMEOUT));

      final bool connectivityError =
          isConnectivity && !isRemoteConnectionFailure;
      final lowerError = e.toString().toLowerCase();
      final bool isNBridgeTransient =
          lowerError.contains('nbridge') &&
          (lowerError.contains('transient') ||
              lowerError.contains('invocationtargetexception'));

      if (e is ConditionOfUseNotSatisfiedException) {
        _log.info("Conditions of use not satisfied, stopping retry loop.");
        _handleOperationError(reader, e, onRetry: () => _listProfiles());
        return;
      }

      final bool canRetry = !disableRetry && connectivityError;
      final int maxRetries = (e is CardBusyException)
          ? 5
          : ((isRefreshWindowActive || isNBridgeTransient) ? 12 : 0);
      final bool shouldWaitAndRetry =
          canRetry &&
          (isRefreshWindowActive ||
              isNBridgeTransient ||
              (e is CardBusyException && retryCount < maxRetries)) &&
          retryCount < maxRetries;

      if (shouldWaitAndRetry) {
        final retryDelay = (isRefreshWindowActive || isNBridgeTransient)
            ? const Duration(milliseconds: 1500)
            : const Duration(seconds: 3);
        _log.info(
          "Connectivity error while switching, retrying in ${retryDelay.inMilliseconds}ms... (attempt ${retryCount + 1}): $e",
        );
        await Future.delayed(retryDelay);
        if (mounted) {
          await _listProfiles(
            retryCount: retryCount + 1,
            preferredWorkingAid: preferredWorkingAid,
          );
        }
        return;
      }

      if (await _handleInvalidPassword(e)) {
        await Future.delayed(const Duration(milliseconds: 300));
        if (mounted) {
          await _listProfiles(preferredWorkingAid: preferredWorkingAid);
        }
        return;
      }

      _handleOperationError(reader, e, onRetry: () => _listProfiles());

      // If it's a NO_CARD error, _handleOperationError already handled it, so return early
      if (e is AppException && e.code == AppErrorCode.ERROR_CARD_NOT_PRESENT) {
        return;
      }

      if (e is PlatformException &&
          (e.code == 'java.lang.NullPointerException' ||
              e.message == 'ArrayList.isEmpty')) {
        _log.warning(
          "Detected OMAPI NPE during list, performing hard reconnect and retry...",
        );
        await _hardReconnect();
        return;
      }

      if (mounted && _selectedReader != null) {
        bool isNoCard = false;
        bool isUnsupported = false;
        bool isAraMFailed = false;

        if (e is AppException) {
          isAraMFailed =
              (e.code == AppErrorCode.ERROR_OMAPI_PERMISSION_DENIED ||
              e.code == AppErrorCode.ERROR_OMAPI_SECURITYEXCEPTION);
          isNoCard = (e.code == AppErrorCode.ERROR_CARD_NOT_PRESENT);
          isUnsupported =
              (e.code == AppErrorCode.ERROR_APPLICATION_NOT_FOUND ||
              e.code == AppErrorCode.ERROR_CHANNEL_OPEN_FAILED ||
              e.code == AppErrorCode.ERROR_OMAPI_CHANNEL_OPEN_FAILED);
        } else if (e is PlatformException) {
          isAraMFailed =
              (e.code == 'SecurityException' ||
              e.code == 'AccessControlException' ||
              e.message == 'no APDU access allowed');
          isNoCard =
              (e.code == 'NO_CARD' ||
              (e.message ?? '').startsWith('Secure Element is not present'));
        } else if (e is ApduException) {
          isUnsupported =
              (e.sw1 == 0x6A && e.sw2 == 0x82) ||
              (e.sw1 == 0x6A && e.sw2 == 0x88);
        }
        final l10n = AppLocalizations.of(context)!;
        await PhysicalSimSlotService.instance.refresh(silent: true);
        if (!mounted || _selectedReader == null) return;
        final physSlot = PhysicalSimSlotService.instance.slotForReaderId(
          _selectedReader!.id,
        );
        if (physSlot != null && physSlot.cardPresent) {
          _selectedReader!.name =
              "${_selectedReader!.name.split('|')[0]}|${physSlot.effectiveCarrierTitle}${physSlot.enabled ? '' : ' (已停用)'}";
        } else if (isAraMFailed) {
          _selectedReader!.name =
              "${_selectedReader!.name.split('|')[0]}|${l10n.accessDenied}";
        } else if (isNoCard) {
          _selectedReader!.name =
              "${_selectedReader!.name.split('|')[0]}|${l10n.noCardDetected}";
        } else if (isUnsupported) {
          _selectedReader!.name =
              "${_selectedReader!.name.split('|')[0]}|${l10n.cardUnsupported}";
        }
        _UnsupportedCardProbe? unsupportedProbe;
        if (isUnsupported) {
          unsupportedProbe = await _probeUnsupportedCardDetails(reader);
        }

        if (((isNoCard || isUnsupported || isAraMFailed) &&
            AppSettings().autoLoadProfiles &&
            _readers.length > 1 &&
            !_autoDiscoveryFinished)) {
          final currentReader = reader;
          _autoSwitchTriedReaders.add(currentReader.id);

          int currentIndex = _readers.indexOf(currentReader);
          Reader? nextReader;

          for (int i = 1; i < _readers.length; i++) {
            int nextIdx = (currentIndex + i) % _readers.length;
            Reader potential = _readers[nextIdx];
            if (!_autoSwitchTriedReaders.contains(potential.id)) {
              nextReader = potential;
              break;
            }
          }

          if (nextReader != null) {
            _log.info(
              "Auto-switching from ${currentReader.name} to ${nextReader.name} due to error.",
            );
            _updateReaderState(
              currentReader,
              isNoCard: isNoCard,
              isUnsupported: isUnsupported,
              isAraMFailed: isAraMFailed,
              error: null,
              profiles: [],
            );
            if (isUnsupported) {
              final currentState = _readerStates[currentReader.id];
              if (currentState != null) {
                currentState.unsupportedOperatorIcon =
                    unsupportedProbe?.operatorIconBase64;
                currentState.unsupportedFallbackDetails =
                    unsupportedProbe?.details;
              }
            }

            unawaited(_selectReader(nextReader));
            return;
          } else {
            _autoDiscoveryFinished = true;
          }
        } else {
          // We explicitly stopped auto-switching, or it found a device
          if (!isNoCard && !isUnsupported && !isAraMFailed) {
            _autoDiscoveryFinished = true;
          }
        }

        _updateReaderState(
          reader,
          isNoCard: isNoCard,
          isUnsupported: isUnsupported,
          isAraMFailed: isAraMFailed,
          error: (isNoCard || isUnsupported || isAraMFailed) ? null : e,
          profiles: [],
        );
        if (isUnsupported) {
          final state = _readerStates[reader.id];
          if (state != null) {
            state.unsupportedOperatorIcon =
                unsupportedProbe?.operatorIconBase64;
            state.unsupportedFallbackDetails = unsupportedProbe?.details;
          }
          if (reader.id == _selectedReader?.id && mounted) {
            setState(() {
              _unsupportedOperatorIcon = unsupportedProbe?.operatorIconBase64;
              _unsupportedFallbackDetails = unsupportedProbe?.details;
            });
          }
        }
      }
    } finally {
      _updateReaderSession(reader.id, (s) {
        s.loading = false;
        s.isListingProfiles = false;
        s.isConnecting = false;
        s.operationLoadingMessage = null;
      });
      _maybeShowOmapiEuiccNotice(reader, connectedAtr);
    }
  }

  Future<(String?, EUICCInfo2?)> _fetchEuiccData(
    Channel channel,
    Reader reader, {
    bool force = false,
  }) async {
    final session = _readerStates[reader.id];
    if (!force &&
        session != null &&
        session.eid != null &&
        session.info2 != null) {
      _log.info("Using cached EID/Info2 for ${reader.id}, skipping fetch.");
      return (session.eid, session.info2);
    }
    String? eid;
    EUICCInfo2? info2;
    try {
      if (mounted && _selectedReader?.id == reader.id) {
        setState(
          () => _operationLoadingMessage = AppLocalizations.of(
            context,
          )!.retrievingEid,
        );
      }
      eid = await _manager.getEid(useChannel: channel);
      _adapter.currentEid = eid;
      info2 = await _manager.getEuiccInfo2(useChannel: channel);

      // ES10a addresses, for the info dialog. Optional: a card that will not
      // answer must not fail the whole read, which is what the rest of this
      // method exists to do.
      try {
        final configured = await _manager.getEuiccConfiguredData(
          useChannel: channel,
        );
        _updateReaderSession(
          reader.id,
          (session) => session.configuredData = configured,
        );
        if (mounted && _selectedReader?.id == reader.id) {
          _configuredData = configured;
        }
      } catch (e) {
        _log.info('Configured addresses unavailable for ${reader.id}: $e');
      }

      final aid = channel.aid;

      bool pluginDetection = false;
      for (var plugin in BuildPluginRegistry.createSessionPlugins()) {
        final caps = await plugin.probeReaderCapabilities(eid, aid);
        if (caps != null && caps['isEstkMax'] == true) {
          pluginDetection = true;
          break;
        }
      }

      final isEstkMax = pluginDetection || (reader.isEstkMax == true);
      if (isEstkMax) {
        unawaited(AppSettings().markAsEstkMax(eid));
      }

      _updateReaderState(reader, eid: eid, aid: aid, isEstkMax: isEstkMax);
      unawaited(AppSettings().savePersistedEid(reader.id, eid));
      if (eid.isNotEmpty) {
        unawaited(
          PhysicalSimSlotService.instance.markReaderEuiccState(
            reader.id,
            isEuicc: true,
          ),
        );
      }
    } catch (e) {
      _log.warning("Failed to get EID/Info2: $e");
      if (e is ConditionOfUseNotSatisfiedException) {
        rethrow;
      }
    }
    return (eid, info2);
  }

  Future<void> _triggerBleReaderScan() async {
    if (_rejectVoWifiConflict()) return;
    if (kIsWeb) {
      final newReaderId = await BleManager().scanAndAddReaderForWeb();
      if (newReaderId != null && mounted) {
        await _loadReaders(skipLoading: true);
        try {
          final reader = _readers.firstWhere((r) => r.id == newReaderId);
          await _selectReader(reader, userInitiated: true);
        } catch (_) {}
      }
    } else {
      final newReaderId = await ble.showBluetoothReaderPicker(context);
      if (newReaderId != null && mounted) {
        await _loadReaders(skipLoading: true);
        try {
          final reader = _readers.firstWhere((r) => r.id == newReaderId);
          await _selectReader(reader, userInitiated: true);
        } catch (_) {}
      }
    }
  }

  void _showQuickWorkbenchSheet() {
    final settings = AppSettings();
    final canPin = SimPinService.supportsReader(
      _selectedReader,
      adapter: _adapter,
    );
    final canBle = !PlatformX.isLinux && settings.enableBleConnector;
    final canRemote = settings.enableRemoteConnector;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        return ListenableBuilder(
          listenable: settings,
          builder: (ctx, _) {
            final platformDark =
                MediaQuery.platformBrightnessOf(ctx) == Brightness.dark;
            final resolvedDark = switch (settings.themeMode) {
              ThemeMode.dark => true,
              ThemeMode.light => false,
              ThemeMode.system => platformDark,
            };
            final tokens = PilotThemeTokens.resolve(
              preset: settings.themePreset,
              isDark: resolvedDark,
            );
            final sheetWidth = MediaQuery.sizeOf(ctx).width;
            final textScale = MediaQuery.textScalerOf(ctx).scale(1.0);
            final gridCols = sheetWidth < 340 ? 1 : 2;
            final tileExtent = (68.0 + (textScale > 1.0 ? (textScale - 1.0) * 34.0 : 0.0))
                .clamp(68.0, 96.0);
            final modeLabel = switch (settings.themeMode) {
              ThemeMode.system => '跟随系统',
              ThemeMode.light => '陶瓷白钛',
              ThemeMode.dark => '黑曜暗钛',
            };
            final modeIcon = switch (settings.themeMode) {
              ThemeMode.system => Icons.brightness_auto_rounded,
              ThemeMode.light => Icons.light_mode_rounded,
              ThemeMode.dark => Icons.dark_mode_rounded,
            };

            final tiles = <({
              IconData icon,
              String title,
              String subtitle,
              Color accent,
              VoidCallback? onTap,
            })>[
              if (canBle)
                (
                  icon: Icons.bluetooth_searching_rounded,
                  title: '蓝牙读卡器',
                  subtitle: '外置 BLE 读卡',
                  accent: tokens.primary,
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    unawaited(_triggerBleReaderScan());
                  },
                ),
              if (canRemote)
                (
                  icon: Icons.cloud_rounded,
                  title: '远程云读卡器',
                  subtitle: settings.remoCardUrls.isEmpty
                      ? '配置云端通道'
                      : '已配 ${settings.remoCardUrls.length} 个端点',
                  accent: tokens.cyan,
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    if (settings.remoCardUrls.isNotEmpty) {
                      unawaited(_connectRemoteReaders());
                    } else {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const RemoteSettingsPage(),
                        ),
                      );
                    }
                  },
                ),
              (
                icon: Icons.pin_rounded,
                title: 'SIM PIN / PUK',
                subtitle: canPin ? '管理卡片 PIN' : '需实体读卡器',
                accent: canPin ? tokens.gold : tokens.textDisabled,
                onTap: canPin
                    ? () {
                        Navigator.pop(sheetCtx);
                        unawaited(_openSimPinManager());
                      }
                    : null,
              ),
              (
                icon: Icons.sim_card_rounded,
                title: '实体卡探测',
                subtitle: canPin ? 'EF 与芯片短信' : '需实体读卡器',
                accent: canPin ? tokens.secondary : tokens.textDisabled,
                onTap: canPin
                    ? () {
                        Navigator.pop(sheetCtx);
                        unawaited(_openPlainSimInspector());
                      }
                    : null,
              ),
              (
                icon: modeIcon,
                title: '明暗外观',
                subtitle: '$modeLabel · 切换',
                accent: tokens.violet,
                onTap: () {
                  final next = switch (settings.themeMode) {
                    ThemeMode.system => ThemeMode.dark,
                    ThemeMode.dark => ThemeMode.light,
                    ThemeMode.light => ThemeMode.system,
                  };
                  settings.setThemeMode(next);
                },
              ),
              (
                icon: Icons.settings_rounded,
                title: '系统设置',
                subtitle: '通道与高级设置',
                accent: tokens.success,
                onTap: () {
                  Navigator.pop(sheetCtx);
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const SettingsPage()),
                  );
                },
              ),
            ];

            return SafeArea(
              top: false,
              child: Container(
                margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
                decoration: BoxDecoration(
                  color: tokens.surface,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: tokens.border),
                  boxShadow: [
                    BoxShadow(
                      color: tokens.cardShadow,
                      blurRadius: 28,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                    Center(
                      child: Container(
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(
                          color: tokens.border,
                          borderRadius: BorderRadius.circular(99),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Text(
                          '快捷工作台',
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            color: tokens.textPrimary,
                            letterSpacing: -0.2,
                          ),
                        ),
                        const Spacer(),
                        TextButton.icon(
                          onPressed: () {
                            Navigator.pop(sheetCtx);
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const DisplaySettingsPage(),
                              ),
                            );
                          },
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                          ),
                          icon: Icon(
                            Icons.tune_rounded,
                            size: 15,
                            color: tokens.primary,
                          ),
                          label: Text(
                            '外观与排版',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: tokens.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: tokens.recessedBayDecoration(
                        radius: tokens.mediumRadius,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '三态外观直选舱',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: tokens.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 7),
                          PilotSegmentedBar(
                            compact: true,
                            selectedIndex: switch (settings.themeMode) {
                              ThemeMode.dark => 0,
                              ThemeMode.light => 1,
                              ThemeMode.system => 2,
                            },
                            onChanged: (idx) {
                              settings.setThemeMode(switch (idx) {
                                0 => ThemeMode.dark,
                                1 => ThemeMode.light,
                                _ => ThemeMode.system,
                              });
                            },
                            items: const [
                              PilotSegmentItem(
                                label: '黑曜暗钛',
                                icon: Icons.dark_mode_rounded,
                              ),
                              PilotSegmentItem(
                                label: '陶瓷白钛',
                                icon: Icons.light_mode_rounded,
                              ),
                              PilotSegmentItem(
                                label: '跟随系统',
                                icon: Icons.brightness_auto_rounded,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: tiles.length,
                      gridDelegate:
                          SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: gridCols,
                            mainAxisSpacing: 8,
                            crossAxisSpacing: 8,
                            mainAxisExtent: tileExtent,
                          ),
                      itemBuilder: (ctx, i) {
                        final item = tiles[i];
                        final enabled = item.onTap != null;
                        return Material(
                          color: enabled
                              ? tokens.cockpitSurface
                              : tokens.surfaceSubtle,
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
                            onTap: item.onTap,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 9,
                              ),
                              child: Row(
                                children: [
                                  PilotIconBox(
                                    icon: item.icon,
                                    tone: item.accent,
                                    size: 36,
                                    iconSize: 18,
                                  ),
                                  const SizedBox(width: 9),
                                  Expanded(
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          item.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w700,
                                            color: enabled
                                                ? tokens.textPrimary
                                                : tokens.textDisabled,
                                          ),
                                        ),
                                        const SizedBox(height: 1.5),
                                        Text(
                                          item.subtitle,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: enabled
                                                ? tokens.textSecondary
                                                : tokens.textDisabled,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  List<Widget> _buildAppBarActions(
    BuildContext context,
    double screenWidth,
    bool isExtremelySmall,
  ) {
    final settings = AppSettings();
    final tokens = PilotThemeTokens.of(context);
    final revealIdentifiers =
        settings.revealSensitiveProfileData ||
        settings.hasNoRedactionsConfigured;
    final isWideWorkbench = screenWidth >= 840;

    Widget actionIcon({
      Key? buttonKey,
      required IconData icon,
      required String tooltip,
      required VoidCallback onPressed,
      bool highlighted = false,
    }) {
      return IconButton(
        key: buttonKey,
        tooltip: tooltip,
        visualDensity: isExtremelySmall
            ? VisualDensity.compact
            : VisualDensity.standard,
        style: highlighted
            ? IconButton.styleFrom(
                backgroundColor: tokens.surfaceActive,
                side: BorderSide(
                  color: tokens.borderActive.withValues(alpha: 0.65),
                  width: 1.2,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              )
            : null,
        icon: Icon(
          icon,
          size: 20,
          color: highlighted ? tokens.primary : tokens.textSecondary,
        ),
        onPressed: onPressed,
      );
    }

    // 3+1 Clean Titanium Workbench:
    // Eliminates icons that duplicate primary bottom/left navigation tabs
    // (VoWiFi, Proxy, Location, Card Tools Hub) while keeping high-frequency
    // viewport toggles 1-tap away and consolidating hardware utilities into
    // the 2×3 Quick Workbench sheet.
    return <Widget>[
      if (!isExtremelySmall)
        actionIcon(
          icon: settings.compactProfileCards
              ? Icons.view_agenda_rounded
              : Icons.view_stream_outlined,
          tooltip: settings.compactProfileCards ? '切换为标准座舱视图' : '切换为高密度单行视图',
          highlighted: settings.compactProfileCards,
          onPressed: () =>
              settings.setCompactProfileCards(!settings.compactProfileCards),
        ),
      if (!isExtremelySmall &&
          (_eid != null || _isUnsupported || _isAraMFailed))
        actionIcon(
          icon: revealIdentifiers
              ? Icons.visibility_rounded
              : Icons.visibility_off_outlined,
          tooltip: revealIdentifiers ? '隐藏敏感标识' : '显示完整标识',
          highlighted: revealIdentifiers,
          onPressed: _handleIdentifierVisibilityToggle,
        ),
      if (isWideWorkbench &&
          !PlatformX.isLinux &&
          settings.enableBleConnector)
        actionIcon(
          icon: Icons.bluetooth_searching_rounded,
          tooltip: AppLocalizations.of(context)!.scanBluetooth,
          onPressed: () => unawaited(_triggerBleReaderScan()),
        ),
      if (isWideWorkbench && settings.enableRemoteConnector)
        actionIcon(
          buttonKey: _remoteReaderButtonKey,
          icon: Icons.cloud_outlined,
          tooltip: AppLocalizations.of(context)!.remoteReaders,
          onPressed: _showRemoteReaderMenu,
        ),
      actionIcon(
        icon: Icons.refresh_rounded,
        tooltip: AppLocalizations.of(context)!.refreshDevices,
        onPressed: _refreshDeviceList,
      ),
      actionIcon(
        icon: Icons.tune_rounded,
        tooltip: '快捷工作台与设置',
        onPressed: _showQuickWorkbenchSheet,
      ),
      const SizedBox(width: 6),
    ];
  }

  void _handleIdentifierVisibilityToggle() async {
    final settings = AppSettings();
    if (settings.revealSensitiveProfileData) {
      settings.setRevealSensitiveProfileData(false);
      return;
    }
    if (settings.hasNoRedactionsConfigured) {
      await settings.applyQuickRedactionPreset();
    } else {
      settings.setRevealSensitiveProfileData(true);
    }
    if (mounted) {
      setState(() {});
    }
  }

  Future<List<EuiccProfile>> _fetchProfiles(
    Channel channel,
    Reader reader,
  ) async {
    if (mounted && _selectedReader?.id == reader.id) {
      setState(
        () => _operationLoadingMessage = AppLocalizations.of(
          context,
        )!.retrievingProfiles,
      );
    }
    var allProfiles = await _manager.listProfiles(useChannel: channel);

    final existingProfiles = _readerStates[reader.id]?.profiles;
    if (allProfiles.isEmpty &&
        existingProfiles != null &&
        existingProfiles.isNotEmpty) {
      _log.warning(
        "Card returned zero profiles after previously having ${existingProfiles.length}. Possible transient state after refresh, retrying in 1.5s...",
      );
      await Future.delayed(const Duration(milliseconds: 1500));
      allProfiles = await _manager.listProfiles(useChannel: channel);
      if (allProfiles.isNotEmpty) {
        _log.info("Successfully recovered profiles on retry.");
      } else {
        _log.warning("Card still returns zero profiles after retry.");
      }
    }

    // Deduplicate profiles by ICCID to prevent duplicate GlobalKey/ValueKey errors
    final seenIccids = <String>{};
    final profiles = allProfiles.where((p) => seenIccids.add(p.iccid)).toList();

    if (profiles.isEmpty && allProfiles.isNotEmpty) {
      _log.warning(
        "Filtered out all profiles due to duplicate ICCIDs? Original: ${allProfiles.length}",
      );
    }

    if (!reader.id.startsWith('omapi:')) {
      final enabledProfile = profiles.where((p) => p.enabled).firstOrNull;
      if (enabledProfile != null) {
        try {
          final msisdn = await _manager.readActiveMsisdn();
          if (msisdn != null) {
            unawaited(
              DatabaseService().saveMsisdn(enabledProfile.iccid, msisdn),
            );
          }
        } catch (e) {
          _log.warning("Tricky MSISDN query failed: $e");
        }
      }
    }
    return profiles;
  }

  Future<void> _saveMetadataAndIcons(
    List<EuiccProfile> profiles,
    String? eid,
    EUICCInfo2? info2,
    Reader reader, {
    bool showProgress = true,
    bool allowInteractivePrompts = true,
    bool refreshNotificationCount = true,
    bool allowAfterDispose = false,
  }) async {
    if (!mounted && !allowAfterDispose) return;

    // Fire and forget enhancement
    for (final p in profiles) {
      unawaited(
        ProfileEnhancerService().enhanceProfile(p.iccid).catchError((e) {
          _log.warning("Enhancer failed for ${p.iccid}: $e");
          return null;
        }),
      );
    }

    // Preload card status cache to avoid UI freezing
    final iccids = profiles.map((p) => p.iccid).toList();
    unawaited(
      CardStatusCache().preloadCardStatuses(iccids).catchError((e) {
        _log.warning("Failed to preload card statuses: $e");
        return null;
      }),
    );

    _updateReaderState(
      reader,
      profiles: profiles,
      eid: eid,
      info2: info2,
      clearError: true,
    );
    if (showProgress && mounted && _selectedReader?.id == reader.id) {
      setState(() {
        _operationLoadingMessage = AppLocalizations.of(
          context,
        )!.savingProfileMetadata;
      });
    }

    final metadataService = await ProfileMetadataService.getInstance();
    final operatorsMap = <String, Map<String, dynamic>>{};

    for (final profile in profiles) {
      final existing = await metadataService.getProfile(profile.iccid);

      // Sync custom icon from DB to in-memory profile
      if (existing?.customIcon != null) {
        profile.customIcon = existing!.customIcon;
      }

      if (existing != null &&
          allowInteractivePrompts &&
          AppSettings().enableScheduledNotifications &&
          mounted) {
        final cardTag = profile.tags
            .map((s) => ProfileTag.parse(s))
            .whereType<DateTag>()
            .firstOrNull;
        final dbTag = existing.tags
            .map((s) => ProfileTag.parse(s))
            .whereType<DateTag>()
            .firstOrNull;

        if (cardTag?.raw != dbTag?.raw) {
          if (cardTag != null) {
            await TagNotificationService().promptAndReschedule(
              context,
              profile.iccid,
              dbTag,
              cardTag,
              profileName: profile.name,
              profileNickname: profile.nickname,
            );
          } else if (dbTag != null) {
            await TagNotificationService().promptAndRemove(
              context,
              profile.iccid,
              dbTag,
              profileName: profile.name,
              profileNickname: profile.nickname,
            );
          }
        }
      }

      await metadataService.saveProfile(
        iccid: profile.iccid,
        nickname: profile.nickname,
        name: profile.name,
        providerName: profile.serviceProviderName,
        mcc: profile.mcc,
        mnc: profile.mnc,
        enabled: profile.enabled,
        profileClass: profile.profileClass,
        gid1: profile.gid1,
        gid2: profile.gid2,
        tags: profile.tags,
        eid: eid,
        customIcon: profile
            .customIcon, // Pass it back to ensure it persists if we overwrite everything
      );

      if (profile.mcc != null && profile.mnc != null) {
        final key =
            '${profile.mcc}-${profile.mnc}-${profile.gid1 ?? ""}-${profile.gid2 ?? ""}';
        operatorsMap[key] = {
          'mcc': profile.mcc!,
          'mnc': profile.mnc!,
          'gid1': profile.gid1,
          'gid2': profile.gid2,
          'profileName': profile.name,
          'serviceProviderName': profile.serviceProviderName,
        };
      }
    }

    if (operatorsMap.isNotEmpty) {
      unawaited(
        OperatorIconService().fetchMissingIcons(operatorsMap.values.toList()),
      );
    }

    // Update notification count now that we have _eid, but only if still current
    if (refreshNotificationCount &&
        mounted &&
        _selectedReader?.id == reader.id) {
      await _refreshPendingCountFromDb();
    }
  }

  Future<void> _handleNotifications(
    Channel? channel,
    String? eid,
    Reader reader,
  ) async {
    if (_voWifiOwnsReader) return;
    final settings = AppSettings();
    final process =
        settings.notifProcessInitialLoad &&
        settings.isAnyNotificationProcessingEnabled;
    await NotificationService().processPendingNotifications(
      _manager,
      channel,
      readerName: reader.id,
      eid: eid,
      autoSendInstall: process && settings.notifAutoSendInstall,
      autoRemoveInstall: process && settings.notifAutoRemoveInstall,
      autoSendEnable: process && settings.notifAutoSendEnable,
      autoRemoveEnable: process && settings.notifAutoRemoveEnable,
      deleteWithoutSendingEnable:
          process && settings.notifDeleteWithoutSendingEnable,
      autoSendDisable: process && settings.notifAutoSendDisable,
      autoRemoveDisable: process && settings.notifAutoRemoveDisable,
      deleteWithoutSendingDisable:
          process && settings.notifDeleteWithoutSendingDisable,
      autoSendDelete: process && settings.notifAutoSendDelete,
      autoRemoveDelete: process && settings.notifAutoRemoveDelete,
    );
  }

  bool _isProfileSwitchTransientError(Object error) {
    if (isTransientProfileSwitchError(error)) return true;
    // During an OMAPI profile switch on Android, the modem resets the SIM slot
    // and android.se.omapi.Reader.openSession throws "Secure Element is not
    // present" (ERROR_CARD_NOT_PRESENT) for a few seconds until
    // SIM_STATE_CHANGED=LOADED arrives. Riding that reset out ensures
    // verification finishes and highlights the newly enabled profile.
    if (error is AppException &&
        (error.code == AppErrorCode.ERROR_CARD_NOT_PRESENT ||
            error.code == AppErrorCode.ERROR_CONDITION_OF_USE_NOT_SATISFIED ||
            error.code == AppErrorCode.ERROR_CHANNEL_OPEN_FAILED)) {
      return true;
    }
    return false;
  }

  Future<void> _toggleProfile(EuiccProfile p, bool enable) async {
    final isProcessingNotifs = NotificationService().isProcessing.value;
    final isSwitching = _isSwitching || ProfilesScreen.isSwitchingGlobal;

    if (isProcessingNotifs || isSwitching || _loading) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isProcessingNotifs
                  ? AppLocalizations.of(context)!.notificationProcessingError
                  : AppLocalizations.of(context)!.operationInProgressError,
            ),
          ),
        );
      }
      return;
    }

    final reader = _selectedReader;
    if (reader == null) return;

    if (!await _confirmStopVoWifiAndContinue()) return;
    if (!mounted) return;

    if (reader.source is SeHalAdapter) {
      final l10n = AppLocalizations.of(context)!;
      final reduceMotion =
          MediaQuery.maybeOf(context)?.disableAnimations ?? false;
      final confirmed =
          await showGeneralDialog<bool>(
            context: context,
            barrierDismissible: false,
            barrierLabel: l10n.cancel,
            barrierColor: PilotThemeTokens.of(context).scrim,
            transitionDuration: Duration(milliseconds: reduceMotion ? 0 : 180),
            pageBuilder: (dialogCtx, anim1, anim2) {
              final tokens = PilotThemeTokens.of(dialogCtx);
              return SimpleDialogContainer(
                title: enable ? l10n.seHalSwitchTitle : l10n.seHalDisableTitle,
                secondaryActionLabel: l10n.cancel,
                onSecondaryAction: () => Navigator.pop(dialogCtx, false),
                primaryActionLabel: enable
                    ? l10n.seHalAcceptSwitch
                    : l10n.seHalAcceptDisable,
                isPrimaryDestructive: !enable,
                onPrimaryAction: () => Navigator.pop(dialogCtx, true),
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(11),
                        decoration: BoxDecoration(
                          color: tokens.cockpitSurface,
                          borderRadius: BorderRadius.circular(
                            tokens.smallRadius,
                          ),
                          border: Border.all(color: tokens.borderSubtle),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              p.displayName,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: tokens.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              'ICCID: ${p.iccid}',
                              style: tokens.monoStyle(
                                fontSize: 11.5,
                                color: tokens.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        enable
                            ? l10n.seHalEnableWarning
                            : l10n.seHalDisableWarning,
                        style: TextStyle(
                          fontSize: 13.5,
                          height: 1.5,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ) ??
          false;
      if (!confirmed || !mounted) return;
      _setSwitching(true);
      setState(() {
        _loading = true;
        _togglingIccid = p.iccid;
        _error = null;
      });
      try {
        await _adapter.runExclusive(() async {
          await _adapter.connect(reader);
          final profiles = await _manager.switchHalProfileAndVerify(
            p.iccid,
            enable,
          );
          _updateReaderState(
            reader,
            profiles: profiles,
            eid: reader.eid,
            clearError: true,
          );
          try {
            final channel = await _manager.openSession();
            try {
              await NotificationService().processPendingNotifications(
                _manager,
                channel,
                autoSendInstall: true,
                autoRemoveInstall: false,
                autoSendEnable: true,
                autoRemoveEnable: false,
                deleteWithoutSendingEnable: false,
                autoSendDisable: true,
                autoRemoveDisable: false,
                deleteWithoutSendingDisable: false,
                autoSendDelete: false,
                autoRemoveDelete: false,
              );
            } finally {
              await channel.close();
            }
          } catch (e) {
            _log.warning(
              'HAL notification reporting failed; use the notification screen: $e',
            );
          }
        });
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(l10n.seHalStateChanged)));
        }
      } catch (e) {
        final errorStr = e.toString();
        if (!mounted) return;
        if (errorStr.contains('ENABLE_FAILED:') ||
            errorStr.contains('DISABLE_FAILED:')) {
          // The card refused, so the profile list is still accurate.
          _showFailureModal(enable ? 'enable' : 'disable', errorStr);
        } else {
          _updateReaderState(
            reader,
            profiles: [],
            error: l10n.seHalStateUnknown(errorStr),
          );
        }
      } finally {
        _setSwitching(false);
        if (mounted) {
          setState(() {
            _loading = false;
            _togglingIccid = null;
          });
        }
      }
      return;
    }

    setState(() {
      _loading = true;
      _togglingIccid = p.iccid;
      _operationLoadingMessage = enable
          ? AppLocalizations.of(context)!.enablingProfile
          : AppLocalizations.of(context)!.disablingProfile;
      _error = null;
    });

    final switchGeneration = ++_profileSwitchGeneration;
    _setSwitching(true);
    _armProfileSwitchDeadline(switchGeneration);

    await Future.delayed(const Duration(milliseconds: 100));

    List<EuiccProfile>? verifiedProfiles;
    var retryAfterPassword = false;
    void ensureCurrentSwitch() {
      if (switchGeneration != _profileSwitchGeneration) {
        throw AppException(
          AppErrorCode.ERROR_BLUETOOTH_TIMEOUT,
          message: 'Profile switch deadline exceeded',
        );
      }
    }

    try {
      final result =
          await ProfileStateTransition(
            maxCommandAttempts: 2,
            // The host's reset takes ~30s and the card is unreadable for most
            // of it, so verification needs to outlast that rather than give up
            // in the first few seconds.
            maxVerificationAttempts: 14,
            verificationDelay: const Duration(seconds: 4),
            maxTransientVerificationFailuresWithoutRead: 10,
          ).run(
            targetEnabled: enable,
            submit: (attempt) async {
              ensureCurrentSwitch();
              if (mounted && _selectedReader?.id == reader.id) {
                setState(() {
                  _operationLoadingMessage = enable
                      ? AppLocalizations.of(context)!.enablingProfile
                      : AppLocalizations.of(context)!.disablingProfile;
                });
              }

              var refreshRequested = false;
              await _adapter.runExclusive(() async {
                await _adapter.connect(reader);
                var switchMarkerSet = false;
                try {
                  await _adapter.setProfileSwitchInProgress(true);
                  switchMarkerSet = true;
                  final channel = await _manager.openSession();
                  var commandCompleted = false;
                  try {
                    final isRefresh = enable
                        ? await _manager.enableProfile(
                            p.rawIccid,
                            useChannel: channel,
                          )
                        : await _manager.disableProfile(
                            p.rawIccid,
                            useChannel: channel,
                          );
                    commandCompleted = true;
                    if (enable) {
                      unawaited(
                        RemoteGatewayService.instance
                            .cancelPendingKeepAliveRestoreForUserSelection(),
                      );
                      unawaited(
                        RemoteGatewayService.instance
                            .cancelTemporarySessionForManualSwitch(
                              enabledIccid: p.iccid,
                              enabledAlias: p.displayName,
                            )
                            .catchError((Object _) {}),
                      );
                    }
                    if (isRefresh) {
                      refreshRequested = true;
                      _log.info(
                        'Profile switch requested a refresh; going off the air '
                        'until the host has reset the card.',
                      );
                    }
                  } finally {
                    if (commandCompleted &&
                        switchGeneration == _profileSwitchGeneration) {
                      try {
                        await channel.close();
                      } catch (closeError) {
                        _log.warning(
                          'Failed to close profile switch channel: $closeError',
                        );
                        if (isOmapiSessionCorruptedError(closeError)) rethrow;
                      }
                    } else {
                      _log.info(
                        'Skipping stale profile switch channel close; the next '
                        'fresh session will clean it up.',
                      );
                    }
                  }
                } finally {
                  if (switchMarkerSet) {
                    await _adapter.setProfileSwitchInProgress(false);
                  }
                }
              });

              if (refreshRequested) {
                // The enable succeeded and the card is now holding a REFRESH
                // for the handset's modem, which owns it. Anything sent from
                // here -- even just opening a channel to verify the switch --
                // is answered 6985, and from that point the eUICC refuses its
                // ISD-R until the SIM is physically re-seated.
                //
                // Measured from an APDU trace of both clients switching the
                // same card: the command-line tool closes its channel and
                // sends nothing at all, and the card is back in ~30s. The app
                // used to re-open a session 60ms later (channel cleanup,
                // TERMINAL CAPABILITY, MANAGE CHANNEL, SELECT AID) and the
                // SELECT came back 6985 every time.
                ensureCurrentSwitch();
                await _adapter.proactiveRefresh();
              }
            },
            reconnect: () async {
              ensureCurrentSwitch();
              _log.info(
                'Reconnecting Bluetooth transport before profile verification.',
              );
              await _adapter.reconnect();
            },
            readActualState: () async {
              ensureCurrentSwitch();
              if (mounted && _selectedReader?.id == reader.id) {
                setState(() {
                  _operationLoadingMessage = AppLocalizations.of(
                    context,
                  )!.refreshingProfiles;
                });
              }

              final listedProfiles = await _adapter.runExclusive(() async {
                await _adapter.connect(reader);
                final channel = await _manager.openSession();
                var readCompleted = false;
                try {
                  final profiles = await _fetchProfiles(channel, reader);
                  readCompleted = true;
                  return profiles;
                } finally {
                  if (readCompleted &&
                      switchGeneration == _profileSwitchGeneration) {
                    try {
                      await channel.close();
                    } catch (closeError) {
                      _log.warning(
                        'Failed to close profile verification channel: $closeError',
                      );
                      if (isOmapiSessionCorruptedError(closeError)) rethrow;
                    }
                  } else {
                    _log.info(
                      'Skipping stale profile verification channel close; '
                      'the next fresh session will clean it up.',
                    );
                  }
                }
              });
              ensureCurrentSwitch();

              final seenIccids = <String>{};
              verifiedProfiles = listedProfiles
                  .where((profile) => seenIccids.add(profile.iccid))
                  .toList();
              return verifiedProfiles
                  ?.where((profile) => profile.iccid == p.iccid)
                  .firstOrNull
                  ?.enabled;
            },
            isTransient: (error) =>
                switchGeneration == _profileSwitchGeneration &&
                !isOmapiSessionCorruptedError(error) &&
                _isProfileSwitchTransientError(error),
          );
      ensureCurrentSwitch();

      final profiles = verifiedProfiles;
      if (profiles == null) {
        throw StateError('Verified profile list was not retained');
      }

      _log.info(
        'Profile state verified after ${result.commandAttempts} command '
        'attempt(s) and ${result.verificationAttempts} fresh list attempt(s).',
      );

      _updateReaderSession(reader.id, (state) {
        state.profiles = profiles;
        state.status = ReaderStatus.ready;
        state.loading = false;
        state.isListingProfiles = false;
        state.isConnecting = false;
        state.operationLoadingMessage = null;
        state.lastError = null;
        state.hasBeenLoaded = true;
      });
      unawaited(HapticFeedback.mediumImpact());
      final verifiedEid = _eid;
      final verifiedInfo2 = _info2;
      if (verifiedEid != null) {
        unawaited(PluginManager().notifyProfilesLoaded(verifiedEid, profiles));
      }
      _queueVerifiedProfilePersistence(
        profiles,
        verifiedEid,
        verifiedInfo2,
        reader,
      );
      unawaited(_processNotificationsAfterVerifiedSwitch(reader));
      if (enable) {
        // A switch made directly in the profile list must honour the same
        // per-profile node binding as a remote /use command.
        unawaited(
          RemoteGatewayService.instance
              .applyProxyForProfile(iccid: p.iccid, alias: p.displayName)
              .catchError((Object _) => null),
        );
        unawaited(
          RemoteGatewayService.instance
              .applyLocationForProfile(iccid: p.iccid, alias: p.displayName, mcc: p.mcc)
              .catchError((Object _) => false),
        );
      }
    } catch (e) {
      if (isOmapiSessionCorruptedError(e)) {
        // OMAPI is unusable until the device reboots, so offer no retry.
        _handleOperationError(reader, e);
      } else if (await _handleInvalidPassword(e)) {
        retryAfterPassword = true;
      } else {
        final errorStr = e.toString();
        if (errorStr.contains('ENABLE_FAILED:') ||
            errorStr.contains('DISABLE_FAILED:') ||
            e is ProfileStateVerificationException) {
          _showFailureModal(enable ? 'enable' : 'disable', errorStr);
        } else {
          _handleOperationError(
            reader,
            e,
            onRetry: () => _toggleProfile(p, enable),
          );
        }
      }
    } finally {
      _setSwitching(false);
      if (switchGeneration == _profileSwitchGeneration) {
        _profileSwitchGeneration++;
      }
      if (mounted) {
        _updateReaderSession(reader.id, (state) {
          state.loading = false;
          state.isListingProfiles = false;
          state.isConnecting = false;
          state.operationLoadingMessage = null;
          state.togglingIccid = null;
        });
        setState(() {
          _loading = false;
          _togglingIccid = null;
          _operationLoadingMessage = null;
        });
      }
    }

    if (retryAfterPassword && mounted) {
      await _toggleProfile(p, enable);
    }
  }

  Future<void> _persistVerifiedProfileState(
    List<EuiccProfile> profiles,
    String? eid,
    EUICCInfo2? info2,
    Reader reader,
  ) async {
    try {
      await _saveMetadataAndIcons(
        profiles,
        eid,
        info2,
        reader,
        showProgress: false,
        allowInteractivePrompts: false,
        refreshNotificationCount: false,
        allowAfterDispose: true,
      );
    } catch (metadataError) {
      _log.warning(
        'Profile state was verified, but metadata persistence failed: '
        '$metadataError',
      );
    }
  }

  void _queueVerifiedProfilePersistence(
    List<EuiccProfile> profiles,
    String? eid,
    EUICCInfo2? info2,
    Reader reader,
  ) {
    final previous = _profileMetadataPersistence;
    _profileMetadataPersistence = () async {
      try {
        await previous;
      } catch (error) {
        _log.warning('Earlier profile metadata persistence failed: $error');
      }
      await _persistVerifiedProfileState(profiles, eid, info2, reader);
    }();
  }

  Future<void> _processNotificationsAfterVerifiedSwitch(Reader reader) async {
    if (_voWifiOwnsReader) return;
    try {
      final settings = AppSettings();
      if (!settings.notifProcessAfterSwitch ||
          !settings.isAnyNotificationProcessingEnabled) {
        return;
      }
      await Future<void>.delayed(const Duration(seconds: 12));
      if (!mounted ||
          _isSwitching ||
          ForegroundCardSession.isOpen ||
          _selectedReader?.id != reader.id) {
        return;
      }

      await _adapter.runExclusive(() async {
        if (!mounted ||
            _isSwitching ||
            ForegroundCardSession.isOpen ||
            _selectedReader?.id != reader.id) {
          return;
        }
        await _adapter.connect(reader);
        final channel = await _manager.openSession();
        try {
          await NotificationService().processPendingNotifications(
            _manager,
            channel,
            readerName: reader.id,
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
        } finally {
          await channel.close();
        }
      });
    } catch (error) {
      _log.warning(
        'Notification processing after verified switch failed: $error',
      );
    }
  }

  /// The reset bits offered by the purge dialog.
  ///
  /// Defaults mirror what a purge is normally expected to do: take everything
  /// the card is willing to give up. lpac's fixed set leaves the provisioning
  /// and pre-loaded test profiles behind, which on some cards is every profile
  /// they have, so those are on by default here too.
  static const List<({
    String key,
    String label,
    String labelZh,
    String detail,
    String detailZh,
  })>
  _purgeOptionRows = [
    (
      key: 'operational',
      label: 'Operational profiles',
      labelZh: '正式商用套餐卡片 (Operational)',
      detail: 'Downloaded carrier profiles',
      detailZh: '已下载写入的运营商 eSIM Profile',
    ),
    (
      key: 'fieldLoadedTest',
      label: 'Field-loaded test profiles',
      labelZh: '后载入测试卡片 (Field-loaded test)',
      detail: 'Test profiles downloaded after issue',
      detailZh: '出厂后下载安装的测试类 Profile',
    ),
    (
      key: 'preLoadedTest',
      label: 'Pre-loaded test profiles',
      labelZh: '预置测试卡片 (Pre-loaded test)',
      detail: 'Test profiles shipped on the card',
      detailZh: '芯片出厂自带的预置测试 Profile',
    ),
    (
      key: 'provisioning',
      label: 'Provisioning profiles',
      labelZh: '引导配置卡片 (Provisioning)',
      detail: 'Bootstrap profiles shipped on the card',
      detailZh: '芯片出厂内置的 Bootstrap 引导 Profile',
    ),
    (
      key: 'resetDefaultSmdp',
      label: 'Reset default SM-DP+',
      labelZh: '重置默认 SM-DP+ 地址',
      detail: 'Clears the configured default server',
      detailZh: '清空芯片内已配置的默认 SM-DP+ 服务器',
    ),
  ];

  /// Lets the operator choose which reset bits the purge asks for.
  ///
  /// Returns null when cancelled. Continue stays disabled while nothing is
  /// ticked, because an empty BIT STRING is not a request the card can act on.
  Future<Map<String, bool>?> _showPurgeOptionsDialog() {
    final selected = {for (final o in _purgeOptionRows) o.key: true};
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    return showGeneralDialog<Map<String, bool>>(
      context: context,
      barrierDismissible: true,
      barrierLabel: AppLocalizations.of(context)!.cancel,
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: Duration(milliseconds: reduceMotion ? 0 : 180),
      pageBuilder: (ctx, anim1, anim2) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final tokens = PilotThemeTokens.of(ctx);
          final anySelected = selected.values.any((v) => v);
          return SimpleDialogContainer(
            title: isZh ? '抹除重置 eUICC 芯片' : 'Purge eUICC',
            secondaryActionLabel: AppLocalizations.of(ctx)!.cancel,
            onSecondaryAction: () => Navigator.of(ctx).pop(),
            primaryActionLabel: isZh ? '继续抹除' : 'Purge',
            isPrimaryDestructive: true,
            onPrimaryAction: anySelected
                ? () => Navigator.of(ctx).pop(Map.of(selected))
                : null,
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    isZh
                        ? '请选择需要从物理 eUICC 芯片永久擦除的内容项：'
                        : 'Choose what the card should erase:',
                    style: TextStyle(
                      fontSize: 13,
                      color: tokens.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 10),
                  for (final option in _purgeOptionRows)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 7),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: tokens.cockpitSurface,
                          borderRadius: BorderRadius.circular(
                            tokens.smallRadius,
                          ),
                          border: Border.all(
                            color: (selected[option.key] ?? false)
                                ? tokens.danger.withValues(alpha: 0.36)
                                : tokens.borderSubtle,
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    isZh ? option.labelZh : option.label,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: tokens.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    isZh ? option.detailZh : option.detail,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: tokens.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            PilotSwitch(
                              value: selected[option.key] ?? false,
                              semanticLabel: isZh
                                  ? option.labelZh
                                  : option.label,
                              onChanged: (v) =>
                                  setLocal(() => selected[option.key] = v),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  /// Developer-mode only: ES10c EuiccMemoryReset.
  ///
  /// Two confirmations, the second with its buttons swapped so the destructive
  /// choice is not under the finger that just tapped confirm. Every profile on
  /// the card goes, so the second dialog spells out the count and the EID.
  Future<void> _purgeEuicc() async {
    if (_rejectVoWifiConflict()) return;
    final reader = _selectedReader;
    if (reader == null) return;
    final profileCount = _profiles?.length ?? 0;
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');

    final options = await _showPurgeOptionsDialog();
    if (options == null) return;
    if (!mounted) return;

    final chosen = _purgeOptionRows
        .where((o) => options[o.key] ?? false)
        .map((o) => isZh ? o.labelZh : o.label.toLowerCase())
        .join('\n• ');
    final secondConfirmed = await _showPremiumConfirmDialog(
      title: isZh ? '二次确认：彻底抹除 eUICC？' : 'Purge eUICC — are you sure?',
      message: isZh
          ? '最后确认！该操作将在 ${_eid ?? reader.name} 上永久擦除以下内容：\n\n• $chosen\n\n当前芯片共有 $profileCount 张卡片，擦除后无法恢复。'
          : 'Last chance. On ${_eid ?? reader.name} this erases '
                'permanently:\n\n• $chosen\n\n'
                '$profileCount profile(s) are currently installed. There is no way '
                'to recover them.',
      confirmLabel: isZh ? '彻底清空芯片' : 'Erase everything',
      isDestructive: true,
      swapButtons: true,
    );
    if (secondConfirmed != true) return;
    if (!mounted) return;

    setState(() {
      _operationLoadingMessage = isZh ? '正在抹除重置 eUICC…' : 'Purging eUICC...';
      _error = null;
    });

    try {
      await _adapter.runExclusive(() async {
        await _adapter.connect(reader);
        final channel = await _manager.openSession();
        try {
          final result = await _manager.resetEuiccMemory(
            deleteOperationalProfiles: options['operational'] ?? false,
            deleteFieldLoadedTestProfiles: options['fieldLoadedTest'] ?? false,
            resetDefaultSmdpAddress: options['resetDefaultSmdp'] ?? false,
            deletePreLoadedTestProfiles: options['preLoadedTest'] ?? false,
            deleteProvisioningProfiles: options['provisioning'] ?? false,
            useChannel: channel,
          );
          _log.warning("eUICC memory reset returned ${result.name}");

          final profiles = await _fetchProfiles(channel, reader);
          final (eid, info2) = await _fetchEuiccData(
            channel,
            reader,
            force: true,
          );
          if (mounted && _selectedReader?.id == reader.id) {
            await _saveMetadataAndIcons(profiles, eid, info2, reader);
            _updateReaderState(
              reader,
              profiles: profiles,
              eid: eid,
              info2: info2,
            );
          }
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  result == EuiccMemoryResetResponse_resetResult.nothingToDelete
                      ? (isZh ? 'eUICC 芯片内无待擦除内容' : 'eUICC was already empty')
                      : (isZh ? 'eUICC 芯片已完成抹除重置' : 'eUICC purged'),
                ),
                duration: const Duration(seconds: 2),
              ),
            );
          }
        } finally {
          await channel.close();
        }
      });
    } catch (e) {
      _handleOperationError(reader, e, onRetry: _purgeEuicc);
    } finally {
      if (mounted) {
        setState(() => _operationLoadingMessage = null);
      }
    }
  }

  Future<void> _deleteProfile(EuiccProfile p) async {
    if (_rejectVoWifiConflict()) return;
    List<BoundServiceEntry> boundServices = const [];
    var bindingReadFailed = false;
    try {
      boundServices = await CardLedgerService().listBindingsForIccid(p.iccid);
    } catch (e) {
      bindingReadFailed = true;
      _log.warning('Failed to check bound services before profile delete: $e');
    }
    if (!mounted) return;

    final baseDeleteMessage = AppLocalizations.of(
      context,
    )!.deleteProfileConfirmation(p.displayName);

    final confirmed = await _showRichDeleteProfileDialog(
      profile: p,
      baseDeleteMessage: baseDeleteMessage,
      boundServices: boundServices,
      bindingReadFailed: bindingReadFailed,
      step: 1,
    );

    if (confirmed != true) return;
    if (!mounted) return;

    final secondConfirmed = await _showRichDeleteProfileDialog(
      profile: p,
      baseDeleteMessage: baseDeleteMessage,
      boundServices: boundServices,
      bindingReadFailed: bindingReadFailed,
      step: 2,
    );

    if (secondConfirmed != true) return;
    if (!mounted) return;

    final reader = _selectedReader;
    if (reader == null) return;

    setState(() {
      _deletingIccid = p.iccid;
      _operationLoadingMessage = AppLocalizations.of(context)!.deletingProfile;
      _error = null;
    });

    try {
      await _adapter.runExclusive(() async {
        await _adapter.connect(reader);
        final channel = await _manager.openSession();
        try {
          if (p.enabled) {
            await _manager.disableProfile(p.rawIccid, useChannel: channel);
          }
          await _manager.deleteProfile(p.rawIccid, useChannel: channel);
          if (mounted && _selectedReader?.id == reader.id) {
            setState(() {
              _operationLoadingMessage = AppLocalizations.of(
                context,
              )!.refreshingProfiles;
            });
          }

          final profiles = await _fetchProfiles(channel, reader);
          final (eid, info2) = await _fetchEuiccData(
            channel,
            reader,
            force: true,
          );
          if (mounted && _selectedReader?.id == reader.id) {
            await _saveMetadataAndIcons(profiles, eid, info2, reader);
            _updateReaderState(
              reader,
              profiles: profiles,
              eid: eid,
              info2: info2,
            );
          }
        } finally {
          await channel.close();
        }
      });
      final settings = AppSettings();
      if (reader.source is SeHalAdapter) {
        await NotificationService().processPendingNotifications(
          _manager,
          null,
          autoSendInstall: true,
          autoRemoveInstall: false,
          autoSendEnable: true,
          autoRemoveEnable: false,
          deleteWithoutSendingEnable: false,
          autoSendDisable: true,
          autoRemoveDisable: false,
          deleteWithoutSendingDisable: false,
          autoSendDelete: true,
          autoRemoveDelete: false,
        );
      } else if (settings.notifProcessAfterDeletion &&
          settings.isAnyNotificationProcessingEnabled) {
        await NotificationService().processPendingNotifications(
          _manager,
          null, // Use fresh session
          readerName: reader.id,
          autoSendInstall: settings.notifAutoSendInstall,
          autoRemoveInstall: settings.notifAutoRemoveInstall,
          autoSendEnable: settings.notifAutoSendEnable,
          autoRemoveEnable: settings.notifAutoRemoveEnable,
          deleteWithoutSendingEnable: settings.notifDeleteWithoutSendingEnable,
          autoSendDisable: settings.notifAutoSendDisable,
          autoRemoveDisable: settings.notifAutoRemoveDisable,
          deleteWithoutSendingDisable:
              settings.notifDeleteWithoutSendingDisable,
          autoSendDelete: settings.notifAutoSendDelete,
          autoRemoveDelete: settings.notifAutoRemoveDelete,
        );
      }
    } catch (e) {
      if (reader.source is SeHalAdapter) {
        final errorStr = e.toString().replaceFirst(
          RegExp(r'^(Exception|StateError):\s*'),
          '',
        );
        if (mounted) {
          if (errorStr.contains('DELETE_FAILED:')) {
            _showFailureModal('delete', errorStr);
          } else {
            _updateReaderState(
              reader,
              profiles: const [],
              error: AppLocalizations.of(context)!.seHalDeleteUnknown(errorStr),
            );
          }
        }
      } else {
        _handleOperationError(reader, e, onRetry: () => _deleteProfile(p));
      }
    } finally {
      if (mounted) {
        setState(() {
          _deletingIccid = null;
          _operationLoadingMessage = null;
        });
      }
    }
  }

  Future<void> _showProfileContextMenu(
    EuiccProfile profile, {
    GlobalKey? anchorKey,
    Offset? position,
  }) async {
    if (NotificationService().isProcessing.value) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppLocalizations.of(context)!.notificationProcessingError,
          ),
        ),
      );
      return;
    }

    bool hasUsage = false;
    try {
      final status = await DatabaseService().getCardStatus(profile.iccid);
      if (status != null && status['data'] != null) {
        final data = jsonDecode(status['data'] as String);
        if (data is Map && data.containsKey('packages')) {
          final pkgs = data['packages'];
          if (pkgs is List && pkgs.isNotEmpty) {
            hasUsage = true;
          }
        }
      }
    } catch (_) {}

    if (!mounted) return;

    final pluginActions = PluginManager().getProfileActions(
      context,
      profile,
      actionContext: ReaderActionContext(
        adapter: _adapter,
        reader: _selectedReader,
        profiles: _profiles,
        manager: _manager,
      ),
    );

    final hasRevertablePrimary =
        (_profiles?.where((p) => p.enabled && p.iccid != profile.iccid).length ??
                0) ==
            1 ||
        RemoteGatewayService.instance.hasActiveTemporarySession.value;

    final tokens = PilotThemeTokens.of(context);
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final l10n = AppLocalizations.of(context)!;
    final boundProxy = AppSettings().proxyNodeForIccid(profile.iccid);
    final rawLoc = AppSettings().mockLocationForIccid(profile.iccid);
    String? shortLoc;
    if (rawLoc != null && rawLoc.trim().isNotEmpty) {
      final parts = rawLoc.split(',');
      final city = parts.length > 2
          ? parts.sublist(2).join(',').trim()
          : rawLoc.trim();
      shortLoc = city.length > 6 ? '${city.substring(0, 5)}…' : city;
    }
    final shortProxy = boundProxy == null || boundProxy.trim().isEmpty
        ? null
        : (boundProxy.trim().length > 7
              ? '${boundProxy.trim().substring(0, 6)}…'
              : boundProxy.trim());
    final ledgerSnap = CardLedgerService.badgeForIccid(profile.iccid);
    final ledgerBadge = ledgerSnap.isEmpty
        ? null
        : [
            if (ledgerSnap.daysUntilExpiry != null)
              ledgerSnap.daysUntilExpiry! < 0
                  ? (isZh ? '过期${-ledgerSnap.daysUntilExpiry!}d' : 'Expired')
                  : '${ledgerSnap.daysUntilExpiry}d',
            if (ledgerSnap.boundServiceCount > 0)
              isZh
                  ? '${ledgerSnap.boundServiceCount}项'
                  : '${ledgerSnap.boundServiceCount}',
          ].join(' · ');

    final result = await AdaptiveContextMenu.show<String>(
      context: context,
      anchorKey: anchorKey,
      position: position,
      title: profile.displayName,
      headerPod: _ProfileMenuIdentityPod(
        profile: profile,
        onCopyIccid: () => _copyIccid(profile),
      ),
      quickActions: [
        if (!profile.enabled && hasRevertablePrimary)
          AdaptiveContextMenuItem(
            label: isZh ? '5分接码' : '5m OTP',
            icon: Icons.bolt_rounded,
            value: 'temp_otp_5min',
            color: tokens.warning,
          )
        else
          AdaptiveContextMenuItem(
            label: l10n.details,
            icon: Icons.info_outline_rounded,
            value: 'details',
            color: tokens.info,
          ),
        AdaptiveContextMenuItem(
          label: shortProxy != null
              ? (isZh ? '代理·$shortProxy' : shortProxy)
              : (isZh ? '专属代理' : 'Proxy'),
          icon: Icons.language_rounded,
          value: 'proxy_node',
          color: tokens.cyan,
        ),
        AdaptiveContextMenuItem(
          label: shortLoc != null
              ? (isZh ? '定位·$shortLoc' : shortLoc)
              : (isZh ? '虚拟定位' : 'Location'),
          icon: Icons.location_on_rounded,
          value: 'mock_location',
          color: tokens.secondary,
        ),
      ],
      items: [
        if (hasUsage)
          AdaptiveContextMenuItem(
            label: l10n.dataUsage,
            icon: Icons.data_usage_rounded,
            value: 'usage',
            color: tokens.cyan,
          ),
        ...pluginActions.asMap().entries.map(
          (e) => AdaptiveContextMenuItem(
            label: e.value.label,
            icon: e.value.icon,
            value: 'plugin_${e.key}',
            color: tokens.secondary,
          ),
        ),
        if (!profile.enabled && hasRevertablePrimary)
          AdaptiveContextMenuItem(
            label: l10n.details,
            icon: Icons.info_outline_rounded,
            value: 'details',
            color: tokens.info,
          ),
        AdaptiveContextMenuItem(
          label: l10n.rename,
          icon: Icons.edit_rounded,
          value: 'rename',
          color: tokens.primary,
        ),
        AdaptiveContextMenuItem(
          label: l10n.changeIcon,
          icon: Icons.palette_outlined,
          value: 'change_icon',
          color: tokens.violet,
        ),
        AdaptiveContextMenuItem(
          label: l10n.manageTags,
          icon: Icons.label_outline_rounded,
          value: 'tags',
          color: tokens.rose,
        ),
        AdaptiveContextMenuItem(
          label: isZh ? '保号账本与防误删绑定' : 'Keep-Alive & Bindings',
          icon: Icons.account_balance_wallet_rounded,
          value: 'card_ledger',
          color: tokens.gold,
          trailingBadge: ledgerBadge,
        ),
        AdaptiveContextMenuItem(
          label: l10n.copyIccid,
          icon: Icons.copy_rounded,
          value: 'copy_iccid',
          color: tokens.slate,
        ),
        if (profile.profileClass == 2)
          AdaptiveContextMenuItem(
            label: l10n.transferTitle,
            icon: Icons.swap_horiz_rounded,
            value: 'transfer',
            color: tokens.success,
          ),
        AdaptiveContextMenuItem(
          label: l10n.delete,
          icon: Icons.delete_outline_rounded,
          value: 'delete',
          enabled: !profile.enabled,
          isDestructive: true,
        ),
      ],
    );

    if (!mounted || result == null) return;
    if (result == 'temp_otp_5min') await _startTemporaryOtpSwitch(profile);
    if (result == 'usage') unawaited(_showDataUsageDialog(profile));
    if (result.startsWith('plugin_')) {
      final index = int.tryParse(result.substring(7));
      if (index != null && index < pluginActions.length) {
        pluginActions[index].onTap();
      }
    }
    if (result == 'details') _showProfileDetails(profile);
    if (result == 'rename') await _renameProfile(profile);
    if (result == 'change_icon') await _changeProfileIcon(profile);
    if (result == 'tags') _openTagManager(profile);
    if (result == 'proxy_node') await _showProxyNodeBindingDialog(profile);
    if (result == 'mock_location') await _showLocationBindingDialog(profile);
    if (result == 'card_ledger') await _openCardLedgerForProfile(profile);
    if (result == 'copy_iccid') _copyIccid(profile);
    if (result == 'transfer') await _handleTransfer(profile);
    if (result == 'delete') await _deleteProfile(profile);
  }

  Future<void> _startTemporaryOtpSwitch(EuiccProfile profile) async {
    final l10n = AppLocalizations.of(context)!;
    final isProcessingNotifs = NotificationService().isProcessing.value;
    final isSwitching = _isSwitching || ProfilesScreen.isSwitchingGlobal;
    if (isProcessingNotifs || isSwitching || _loading) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isProcessingNotifs
                  ? l10n.notificationProcessingError
                  : l10n.operationInProgressError,
            ),
          ),
        );
      }
      return;
    }

    final reader = _selectedReader;
    if (reader == null) return;

    if (!await _confirmStopVoWifiAndContinue()) return;
    if (!mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    unawaited(HapticFeedback.lightImpact());
    setState(() {
      _loading = true;
      _togglingIccid = profile.iccid;
      _operationLoadingMessage = l10n.enablingProfile;
      _error = null;
    });
    _setSwitching(true);

    try {
      await AppSettings().setLastSelectedReader(reader.id);
      await RemoteGatewayService.instance.startLocalTemporarySwitch(
        profile.iccid,
      );
      unawaited(HapticFeedback.mediumImpact());
      await _listProfiles();
      if (!mounted) return;
      final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
      final guardOn = AppSettings().dataGuardEnabled;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            isZh
                ? '已开启 5 分钟临时接码（${profile.displayName}）${guardOn ? '，流量卫士已锁定保护' : ''}，到期自动切回主卡'
                : '5-min temporary OTP switch started (${profile.displayName})${guardOn ? ' with Data Guard active' : ''}; will auto-revert to primary',
          ),
        ),
      );
    } catch (e, st) {
      _log.info('Temporary 5-min OTP switch failed', e, st);
      if (!mounted) return;
      final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            isZh
                ? '临时切卡接码启动失败，请确认当前有一张驻网主卡后重试'
                : 'Could not start 5-min temporary OTP switch. Ensure one primary profile is enabled.',
          ),
        ),
      );
    } finally {
      _setSwitching(false);
      if (mounted) {
        setState(() {
          _loading = false;
          _togglingIccid = null;
          _operationLoadingMessage = null;
        });
      }
    }
  }

  Future<void> _openCardLedgerForProfile(EuiccProfile profile) async {
    final canVoWifi = PlatformX.isIOS || PlatformX.isAndroid;
    final connected = <ConnectedCardRef>[
      ConnectedCardRef(iccid: profile.iccid, label: profile.displayName),
      for (final p in _profiles ?? <EuiccProfile>[])
        if (p.iccid != profile.iccid)
          ConnectedCardRef(iccid: p.iccid, label: p.displayName),
    ];
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CardLedgerPage(
          connectedCards: connected,
          initialTab: 0,
          onLaunchKeepAliveVoWifi: canVoWifi
              ? (entry) async {
                  _openVoWifi(
                    initialTab: 1,
                    initialPeer: entry.keepaliveSmsPeer,
                    initialMessage: entry.keepaliveSmsBody ?? 'Keep alive',
                    overrideIccid: entry.iccid,
                  );
                }
              : null,
        ),
      ),
    );
  }

  Future<void> _showLocationBindingDialog(EuiccProfile profile) async {
    final settings = AppSettings();
    final picked = await showDialog<String>(
      context: context,
      builder: (context) => LocationPickerDialog(
        profileName: profile.displayName,
        iccid: profile.iccid,
        currentLocationRule: settings.mockLocationForIccid(profile.iccid),
        settings: settings,
      ),
    );
    if (picked == null) return;
    await settings.setMockLocationForIccid(
      profile.iccid,
      picked.isEmpty ? null : picked,
    );

    var message = picked.isEmpty
        ? '已清除【${profile.displayName}】的定向定位，切卡时按国别自动匹配。'
        : '已绑定【${profile.displayName}】虚拟定位 → $picked';
    if (picked.isNotEmpty && profile.enabled && settings.mockLocationLinkageEnabled) {
      final applied = await RemoteGatewayService.instance
          .applyLocationForProfile(
            iccid: profile.iccid,
            alias: profile.displayName,
            mcc: profile.mcc,
          )
          .catchError((Object _) => false);
      message += applied
          ? '，并已立即注入定位！'
          : '（下次切卡时生效）。';
    }
    if (!settings.mockLocationLinkageEnabled) {
      message += '\n虚拟定位联动未启用：请到「短信转发」→「虚拟定位联动」开启。';
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
    setState(() {});
  }

  /// Binds one eSIM profile to one FlClash / Mihomo node. The binding is keyed
  /// by ICCID and is read by RemoteGatewayService.applyProxyForProfile on every
  /// switch, so both remote commands and local switches honour it.
  Future<void> _showProxyNodeBindingDialog(EuiccProfile profile) async {
    final settings = AppSettings();
    final picked = await showDialog<String>(
      context: context,
      builder: (context) => ProxyNodePickerDialog(
        profileName: profile.displayName,
        iccid: profile.iccid,
        currentNode: settings.proxyNodeForIccid(profile.iccid),
        settings: settings,
      ),
    );
    if (picked == null) return;
    await settings.setProxyNodeForIccid(
      profile.iccid,
      picked.isEmpty ? null : picked,
    );

    var message = picked.isEmpty
        ? '已清除【${profile.displayName}】的定向节点，切卡时按国别自动匹配。'
        : '已绑定【${profile.displayName}】→ $picked';
    if (picked.isNotEmpty &&
        profile.enabled &&
        settings.proxyLinkageEnabled) {
      final applied = await RemoteGatewayService.instance
          .applyProxyForProfile(
            iccid: profile.iccid,
            alias: profile.displayName,
          )
          .catchError((Object _) => null);
      message += applied?.success == true
          ? '，并已立即切换节点。'
          : '（控制器未连接，下次切卡时生效）。';
    }
    if (!settings.proxyLinkageEnabled) {
      message += '\n代理联动未启用：请到「短信转发」→「切卡自动化」开启。';
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
    setState(() {});
  }

  /// Launches the TS.43 carrier-managed transfer wizard for [profile] and
  /// refreshes the profile list afterwards.
  Future<void> _handleTransfer(EuiccProfile profile) async {
    if (_rejectVoWifiConflict()) return;
    final reader = _selectedReader;
    if (reader == null) return;
    if (NotificationService().isProcessing.value) {
      _showPremiumInfoDialog(
        title: AppLocalizations.of(context)!.operationRestricted,
        message: AppLocalizations.of(
          context,
        )!.notificationProcessingDownloadError,
        isError: true,
      );
      return;
    }
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (context) => EsimTransferPage(
          manager: _manager,
          adapter: _adapter,
          reader: reader,
          profile: profile,
        ),
      ),
    );
    if (mounted) await _listProfiles();
  }

  void _copyIccid(EuiccProfile profile) {
    Clipboard.setData(ClipboardData(text: profile.iccid));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(AppLocalizations.of(context)!.iccidCopied(profile.iccid)),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _openTagManager(EuiccProfile profile) async {
    if (_selectedReader == null) return;

    final isDesktop =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.macOS ||
            defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.linux);

    bool? changed;
    if (isDesktop) {
      changed = await showGeneralDialog<bool>(
        context: context,
        barrierDismissible: true,
        barrierLabel: AppLocalizations.of(context)!.close,
        barrierColor: PilotThemeTokens.of(context).scrim,
        transitionDuration: PilotThemeTokens.motionDuration(context, 200),
        pageBuilder: (context, anim1, anim2) {
          final tokens = PilotThemeTokens.of(context);
          return Center(
            child: Container(
              width: 500,
              height: 600,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: tokens.surface,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: tokens.border),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(
                      alpha: tokens.isDark ? 0.5 : 0.16,
                    ),
                    blurRadius: 36,
                    offset: const Offset(0, 14),
                  ),
                ],
              ),
              child: ProfileTagManagerPage(
                profile: profile,
                manager: _manager,
                reader: _selectedReader!,
              ),
            ),
          );
        },
        transitionBuilder: (context, anim1, anim2, child) {
          return FadeTransition(
            opacity: anim1,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.95, end: 1.0).animate(anim1),
              child: child,
            ),
          );
        },
      );
    } else {
      changed = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (context) => ProfileTagManagerPage(
            profile: profile,
            manager: _manager,
            reader: _selectedReader!,
          ),
        ),
      );
    }

    if (changed == true && mounted) {
      await _listProfiles();
      unawaited(CardLedgerService().warmCache());
    }
  }

  Widget _buildDeepLinkBanner() {
    final l10n = AppLocalizations.of(context)!;

    final hasLpa = _pendingDeepLinkCode != null;
    final hasSigning = _pendingSigningUri != null;

    if (!hasLpa && !hasSigning) return const SizedBox.shrink();

    final String title = hasLpa
        ? l10n.readyToInstallProfile
        : l10n.authorizeSigning;
    final IconData icon = hasLpa
        ? Icons.sim_card_download_rounded
        : Icons.security_rounded;

    // Show where the request came from rather than the raw link. The SM-DP+
    // address is what the user is being asked to trust; the matching ID is
    // noise, and the full code only ever rendered as truncated mono text.
    final String source = hasLpa
        ? (ActivationCode.parse(_pendingDeepLinkCode!)?.smdpAddress ??
              _pendingDeepLinkCode!)
        : (_pendingSigningUri!.queryParameters['smdp'] ??
              _pendingSigningUri!.host);

    void dismiss() {
      setState(() {
        if (hasLpa) {
          _pendingDeepLinkCode = null;
          DeepLinkService().consumeCode();
        }
        if (hasSigning) {
          _pendingSigningUri = null;
          DeepLinkService().clearPendingSigning();
        }
      });
    }

    final tokens = PilotThemeTokens.of(context);
    return LayoutBuilder(
      builder: (bannerContext, constraints) {
        final isCompact = constraints.maxWidth < 430;
        final actionRow = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hasLpa)
              TextButton(
                onPressed: () async {
                  final raw = _pendingDeepLinkCode;
                  if (raw == null) return;
                  final parsed = LpaClipboardParser.parse(raw);
                  if (parsed == null) return;
                  final vault = CardVaultService();
                  final existing = await vault.findByLpa(parsed.canonical);
                  if (existing == null) {
                    final sizeService = ProfileSizePredictionService();
                    await sizeService.ensureLoaded();
                    final carrier = sizeService.inferCarrierForSmdp(
                      parsed.smdpAddress,
                    );
                    final predicted = sizeService.predictSize(
                      eid: _eid,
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
                        confirmationCode: parsed.confirmationCodeHint,
                        carrierName: carrier,
                        predictedSizeBytes: predicted,
                        createdAtMs: now,
                        updatedAtMs: now,
                      ),
                    );
                  }
                  dismiss();
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        existing == null
                            ? '已将 DeepLink 激活码暂存到未启用卡片库'
                            : '该激活码已在未启用卡片库中（${existing.nickname}）',
                      ),
                    ),
                  );
                },
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  minimumSize: const Size(0, 34),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                child: const Text('暂存入库', style: TextStyle(fontSize: 12)),
              ),
            if (_readers.isEmpty)
              TextButton(
                onPressed: _refreshDeviceList,
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  minimumSize: const Size(0, 34),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                child: Text(
                  l10n.refreshDevices,
                  style: const TextStyle(fontSize: 12),
                ),
              )
            else
              FilledButton(
                onPressed: hasLpa
                    ? _handleDeepLinkDownload
                    : _handlePendingSigning,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  minimumSize: const Size(0, 34),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(tokens.smallRadius),
                  ),
                ),
                child: Text(
                  hasLpa ? l10n.downloadHere : l10n.sign,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
          ],
        );

        return Container(
          width: double.infinity,
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
          decoration: AppTheme.bannerDecoration(context),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  PilotIconBox(
                    icon: icon,
                    tone: tokens.primary,
                    size: 34,
                    iconSize: 17,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: tokens.textPrimary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          source,
                          style: tokens.monoStyle(
                            fontSize: 11,
                            color: tokens.textSecondary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  if (!isCompact) ...[
                    const SizedBox(width: 8),
                    actionRow,
                  ],
                  IconButton(
                    tooltip: AppLocalizations.of(context)!.close,
                    visualDensity: VisualDensity.compact,
                    iconSize: 18,
                    color: tokens.textTertiary,
                    icon: const Icon(Icons.close_rounded),
                    onPressed: dismiss,
                  ),
                ],
              ),
              if (isCompact) ...[
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: actionRow,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  void _handleDeepLinkDownload() async {
    if (!await _confirmStopVoWifiAndContinue()) return;
    if (!mounted) return;
    final code = _pendingDeepLinkCode;
    if (code == null) return;

    Reader? targetReader = _selectedReader;

    // Prompt user to select a device if there are multiple, or if none selected.
    if (_readers.length > 1) {
      targetReader = await _showReaderPickerDialog();
    } else if (_readers.length == 1) {
      targetReader = _readers.first;
    } else {
      // No readers found, try refreshing once
      await _loadReaders();
      if (_readers.length > 1) {
        targetReader = await _showReaderPickerDialog();
      } else if (_readers.length == 1) {
        targetReader = _readers.first;
      }
    }

    if (targetReader == null) return;
    final Reader reader = targetReader;

    // Ensure it's selected
    if (_selectedReader?.id != reader.id) {
      await _selectReader(reader, userInitiated: true);
    }

    if (mounted) {
      setState(() {
        _pendingDeepLinkCode = null;
        DeepLinkService().consumeCode();
      });
    }

    if (!mounted) return;

    final success = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (context) => DownloadProfilePage(
          profileManager: _manager,
          adapter: _adapter,
          reader: reader,
          initialCode: code,
          autoStart: true,
        ),
      ),
    );

    if (success == true) {
      await _listProfiles();
    }
  }

  void _handlePendingSigning() async {
    if (_rejectVoWifiConflict()) return;
    final uri = _pendingSigningUri;
    if (uri == null) return;

    // Reset banner first
    setState(() {
      _pendingSigningUri = null;
    });
    // Clear in service too
    await DeepLinkService().clearPendingSigning();

    // Re-trigger the logic in DeepLinkService but now it will find readers
    DeepLinkService().handleUri(uri);
  }

  List<EuiccProfile> _getFilteredSortedProfiles() {
    if (_profiles == null) return [];
    if (_filteredProfiles != null) return _filteredProfiles!;

    var result = List<EuiccProfile>.from(_profiles!);

    // Filter
    if (_searchQuery.isNotEmpty) {
      final query = _searchQuery.toLowerCase();
      result = result.where((p) {
        final iccid = p.iccid.toLowerCase();
        final name = (p.name ?? "").toLowerCase();
        final nickname = (p.nickname ?? "").toLowerCase();
        final spName = (p.serviceProviderName ?? "").toLowerCase();
        final mcc = (p.mcc ?? "").toLowerCase();
        final mnc = (p.mnc ?? "").toLowerCase();
        final isdpAid = (p.isdpAid ?? "").toLowerCase();

        return iccid.contains(query) ||
            name.contains(query) ||
            nickname.contains(query) ||
            spName.contains(query) ||
            mcc.contains(query) ||
            mnc.contains(query) ||
            isdpAid.contains(query);
      }).toList();
    }

    // Sort
    final sortType = AppSettings().profileSortType;
    final ascending = AppSettings().sortAscending;

    if (sortType != ProfileSortType.none) {
      result.sort((a, b) {
        if (sortType == ProfileSortType.keepAlive) {
          final daysA = _effectiveKeepAliveDays(a);
          final daysB = _effectiveKeepAliveDays(b);
          if (daysA == null && daysB == null) {
            return a.displayName.toLowerCase().compareTo(
              b.displayName.toLowerCase(),
            );
          }
          if (daysA == null) return 1;
          if (daysB == null) return -1;
          final cmpDays = daysA.compareTo(daysB);
          if (cmpDays != 0) return ascending ? cmpDays : -cmpDays;
          return a.displayName.toLowerCase().compareTo(
            b.displayName.toLowerCase(),
          );
        }
        int cmp = 0;
        switch (sortType) {
          case ProfileSortType.iccid:
            cmp = a.iccid.compareTo(b.iccid);
            break;
          case ProfileSortType.country:
            final cA = a.mcc ?? "ZZZ";
            final cB = b.mcc ?? "ZZZ";
            cmp = cA.compareTo(cB);
            break;
          case ProfileSortType.nickname:
            final nA = (a.nickname ?? "").toLowerCase();
            final nB = (b.nickname ?? "").toLowerCase();
            if (nA.isEmpty && nB.isNotEmpty) {
              cmp = 1;
            } else if (nA.isNotEmpty && nB.isEmpty) {
              cmp = -1;
            } else {
              cmp = nA.compareTo(nB);
            }
            break;
          default:
            return 0;
        }
        return ascending ? cmp : -cmp;
      });
    }

    _filteredProfiles = result;
    return result;
  }

  static int? _effectiveKeepAliveDays(EuiccProfile p) {
    int? best = CardLedgerService.badgeForIccid(p.iccid).daysUntilExpiry;
    for (final raw in p.tags) {
      final parsed = ProfileTag.parse(raw);
      if (parsed is DateTag) {
        final d = parsed.countdown.isNegative
            ? (parsed.countdown.inDays - 1)
            : parsed.countdown.inDays;
        if (best == null || d < best) best = d;
      }
    }
    return best;
  }

  void _handleDownload() async {
    if (_rejectVoWifiConflict()) return;
    if (_selectedReader == null) return;
    if (NotificationService().isProcessing.value) {
      _showPremiumInfoDialog(
        title: AppLocalizations.of(context)!.operationRestricted,
        message: AppLocalizations.of(
          context,
        )!.notificationProcessingDownloadError,
        isError: true,
      );
      return;
    }
    final success = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (context) => DownloadProfilePage(
          profileManager: _manager,
          adapter: _adapter,
          reader: _selectedReader!,
        ),
      ),
    );

    if (success == true) {
      await _listProfiles();
    }
  }

  void _handleBatchDownload(GlobalKey anchorKey) async {
    if (_rejectVoWifiConflict()) return;
    final reader = _selectedReader;
    if (reader == null) return;
    if (NotificationService().isProcessing.value) {
      _showPremiumInfoDialog(
        title: AppLocalizations.of(context)!.operationRestricted,
        message: AppLocalizations.of(
          context,
        )!.notificationProcessingDownloadError,
        isError: true,
      );
      return;
    }

    final result = await AdaptiveContextMenu.show<String>(
      context: context,
      anchorKey: anchorKey,
      items: [
        AdaptiveContextMenuItem(
          label: AppLocalizations.of(context)!.batchDownloadTitle,
          icon: Icons.layers_outlined,
          value: 'batch',
        ),
        AdaptiveContextMenuItem(
          label: AppLocalizations.of(context)!.discoverProfiles,
          icon: Icons.travel_explore_rounded,
          value: 'discovery',
        ),
      ],
    );

    if (result == 'batch') {
      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => BatchDownloadPage(
            profileManager: _manager,
            adapter: _adapter,
            reader: _selectedReader!,
          ),
        ),
      );

      await _listProfiles();
    } else if (result == 'discovery') {
      await _handleDiscovery();
    }
  }

  /// Runs SM-DS (ES11) discovery on the selected reader, lets the user pick a
  /// pending profile, then downloads it through the normal download flow.
  Future<void> _handleDiscovery() async {
    if (_rejectVoWifiConflict()) return;
    final reader = _selectedReader;
    if (reader == null) return;

    final l10n = AppLocalizations.of(context)!;
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    // Progress dialog while we talk to the card + SM-DS.
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierLabel: l10n.discoveringProfiles,
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: Duration(milliseconds: reduceMotion ? 0 : 180),
      pageBuilder: (dialogCtx, anim1, anim2) {
        final tokens = PilotThemeTokens.of(dialogCtx);
        return PopScope(
          canPop: false,
          child: SimpleDialogContainer(
            title: l10n.discoverProfiles,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
              child: Row(
                children: [
                  SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: tokens.primary,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      l10n.discoveringProfiles,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );

    List<DiscoveredEvent> events;
    try {
      final imei = await AppSettings().getImei();
      final service = SmdsDiscoveryService(
        manager: _manager,
        adapter: _adapter,
        reader: reader,
      );
      events = await service.discover(
        smdsAddress: kRootSmdsAddress,
        imei: imei,
      );
    } catch (e) {
      if (mounted) Navigator.pop(context); // dismiss progress
      if (mounted) {
        _showPremiumInfoDialog(
          title: l10n.transferTitle,
          message: l10n.transferFailed(e.toString()),
          isError: true,
        );
      }
      return;
    }
    if (mounted) Navigator.pop(context); // dismiss progress
    if (!mounted) return;

    if (events.isEmpty) {
      _showPremiumInfoDialog(
        title: l10n.discoverProfiles,
        message: l10n.discoveryNoProfiles,
        isError: false,
      );
      return;
    }

    final chosen = events.length == 1
        ? events.first
        : await _selectDiscoveredEvent(events);
    if (chosen == null || !mounted) return;

    final success = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (context) => DownloadProfilePage(
          profileManager: _manager,
          adapter: _adapter,
          reader: reader,
          initialCode: chosen.activationCode,
          autoStart: true,
        ),
      ),
    );
    if (success == true) {
      await _listProfiles();
    }
  }

  Future<DiscoveredEvent?> _selectDiscoveredEvent(
    List<DiscoveredEvent> events,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    return showGeneralDialog<DiscoveredEvent>(
      context: context,
      barrierDismissible: true,
      barrierLabel: l10n.cancel,
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: Duration(milliseconds: reduceMotion ? 0 : 180),
      pageBuilder: (ctx, anim1, anim2) {
        final tokens = PilotThemeTokens.of(ctx);
        return SimpleDialogContainer(
          title: l10n.transferSelectProfile,
          secondaryActionLabel: l10n.cancel,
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
                                  l10n.transferProfileOnServer(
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

  void _showProfileDetails(EuiccProfile profile) {
    String classStr = AppLocalizations.of(context)!.operational;
    if (profile.profileClass == 0) {
      classStr = AppLocalizations.of(context)!.test;
    }
    if (profile.profileClass == 1) {
      classStr = AppLocalizations.of(context)!.provisioning;
    }
    final displayIccid = IccidFormatter.forDisplay(profile.iccid);

    final l10n = AppLocalizations.of(context)!;
    _showPremiumInfoDialog(
      title: l10n.profileDetails,
      message: l10n.profileDetailsSubtitle,
      details:
          "${l10n.iccid}: $displayIccid\n"
          "${l10n.provider}: ${profile.serviceProviderName ?? l10n.unavailable}\n"
          "${l10n.state}: ${profile.enabled ? l10n.enabled : l10n.disabled}\n"
          "${l10n.profileClass}: $classStr\n"
          "${l10n.aid}: ${profile.isdpAid ?? l10n.unavailable}",
    );
  }

  Future<void> _renameProfile(EuiccProfile profile) async {
    if (_rejectVoWifiConflict()) return;
    final parsed = ProfileTagUtils.parse(profile.nickname);
    final TextEditingController nameController = TextEditingController(
      text: parsed.name,
    );

    final result = await showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: AppLocalizations.of(context)!.dismiss,
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: PilotThemeTokens.motionDuration(context),
      pageBuilder: (context, anim1, anim2) {
        final tokens = PilotThemeTokens.of(context);
        return RepaintBoundary(
          child: SimpleDialogContainer(
            title: AppLocalizations.of(context)!.renameProfile,
            primaryActionLabel: AppLocalizations.of(context)!.save,
            secondaryActionLabel: AppLocalizations.of(context)!.cancel,
            onPrimaryAction: () =>
                Navigator.pop(context, nameController.text.trim()),
            onSecondaryAction: () => Navigator.pop(context),
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  PilotLabeledField(
                    label: AppLocalizations.of(context)!.nickname,
                    child: TextField(
                      controller: nameController,
                      autofocus: true,
                      decoration: InputDecoration(
                        hintText: AppLocalizations.of(
                          context,
                        )!.enterProfileNickname,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    AppLocalizations.of(context)!.tagsManagedSeparately,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: tokens.textTertiary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ).whenComplete(
      () => Future<void>.delayed(
        const Duration(milliseconds: 350),
        nameController.dispose,
      ),
    );

    if (!mounted) return;
    if (result == null || result == parsed.name) return;

    final fullNickname = ProfileTagUtils.format(result, parsed.tags);

    final reader = _selectedReader;
    if (reader == null) return;

    setState(() {
      _loading = true;
      _operationLoadingMessage = AppLocalizations.of(context)!.updatingProfile;
    });

    try {
      await _adapter.runExclusive(() async {
        await _adapter.connect(reader);
        final channel = await _manager.openSession();
        try {
          await _manager.renameProfile(
            profile.iccid,
            fullNickname,
            useChannel: channel,
          );

          // Also update metadata in DB
          final metaService = await ProfileMetadataService.getInstance();
          final existing = await metaService.getProfile(profile.iccid);
          if (existing != null) {
            await metaService.saveProfile(
              iccid: profile.iccid,
              nickname: fullNickname,
              name: existing.name,
              providerName: existing.providerName,
              mcc: existing.mcc,
              mnc: existing.mnc,
              enabled: existing.enabled,
              profileClass: existing.profileClass,
              profileSize: existing.profileSize,
              gid1: existing.gid1,
              gid2: existing.gid2,
              tags: parsed.tags.map((t) => t.raw).toList(),
              eid: _eid,
            );
          }

          // Keep CardLedgerService displayLabel aligned if it was blank or
          // still held the previous profile name before rename.
          try {
            final ledger = await CardLedgerService().getLedger(profile.iccid);
            if (ledger != null && result.trim().isNotEmpty) {
              final curLabel = ledger.displayLabel?.trim() ?? '';
              if (curLabel.isEmpty ||
                  curLabel == parsed.name.trim() ||
                  curLabel == profile.displayName.trim()) {
                await CardLedgerService().upsertLedger(
                  ledger.copyWith(displayLabel: result.trim()),
                  eid: _eid,
                );
              }
            }
          } catch (_) {}

          // Refresh list and sync metadata (ensures custom icon is preserved)
          final profiles = await _fetchProfiles(channel, reader);
          final (eid, info2) = await _fetchEuiccData(
            channel,
            reader,
            force: true,
          );
          if (mounted && _selectedReader?.id == reader.id) {
            await _saveMetadataAndIcons(profiles, eid, info2, reader);
          }
        } finally {
          await channel.close();
        }
      });
    } catch (e) {
      _handleOperationError(
        _selectedReader,
        e,
        onRetry: () => _renameProfile(profile),
      );
    } finally {
      final readerId = _selectedReader?.id;
      if (readerId != null) {
        _updateReaderSession(readerId, (s) => s.loading = false);
      }
    }
  }

  Future<void> _changeProfileIcon(EuiccProfile profile) async {
    final settings = AppSettings();
    final hasProfileIcon = profile.icon != null && profile.icon!.isNotEmpty;
    final hasNekokoIcon =
        settings.useNekokoIcons && profile.mcc != null && profile.mnc != null;
    final hasCustomIcon =
        profile.customIcon != null && profile.customIcon!.isNotEmpty;

    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final result = await showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: AppLocalizations.of(context)!.cancel,
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: Duration(milliseconds: reduceMotion ? 0 : 180),
      pageBuilder: (dialogCtx, anim1, anim2) {
        final tokens = PilotThemeTokens.of(dialogCtx);
        final l10n = AppLocalizations.of(dialogCtx)!;
        Widget buildOption({
          required IconData icon,
          required String title,
          String? subtitle,
          required String value,
          bool destructive = false,
        }) {
          final tone = destructive ? tokens.danger : tokens.primary;
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Material(
              color: tokens.cockpitSurface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(tokens.mediumRadius),
                side: BorderSide(color: tokens.borderSubtle),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(tokens.mediumRadius),
                onTap: () => Navigator.pop(dialogCtx, value),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      PilotIconBox(
                        icon: icon,
                        tone: tone,
                        size: 34,
                        iconSize: 17,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: destructive
                                    ? tokens.danger
                                    : tokens.textPrimary,
                              ),
                            ),
                            if (subtitle != null) ...[
                              const SizedBox(height: 2),
                              Text(
                                subtitle,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: tokens.textSecondary,
                                ),
                              ),
                            ],
                          ],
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
          );
        }

        return SimpleDialogContainer(
          title: l10n.changeProfileIcon,
          secondaryActionLabel: l10n.cancel,
          onSecondaryAction: () => Navigator.pop(dialogCtx),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                buildOption(
                  icon: Icons.photo_library_outlined,
                  title: l10n.selectFromGallery,
                  value: 'gallery',
                ),
                if (hasNekokoIcon)
                  buildOption(
                    icon: Icons.cloud_outlined,
                    title: l10n.useRemoteIcon,
                    subtitle: l10n.nekokoOperatorIcon,
                    value: 'remote',
                  ),
                if (hasProfileIcon)
                  buildOption(
                    icon: Icons.sim_card_outlined,
                    title: l10n.useProfileIcon,
                    subtitle: l10n.iconFromEsim,
                    value: 'profile',
                  ),
                if (hasCustomIcon)
                  buildOption(
                    icon: Icons.delete_outline_rounded,
                    title: l10n.removeCustomIcon,
                    value: 'remove',
                    destructive: true,
                  ),
              ],
            ),
          ),
        );
      },
    );

    if (result == null) return;

    try {
      final metaService = await ProfileMetadataService.getInstance();
      final existing = await metaService.getProfile(profile.iccid);

      switch (result) {
        case 'gallery':
          await _selectIconFromGallery(profile, metaService, existing);
          break;
        case 'remote':
          await _useRemoteIcon(profile, metaService, existing);
          break;
        case 'profile':
          await _useProfileIcon(profile, metaService, existing);
          break;
        case 'remove':
          await _removeCustomIcon(profile, metaService, existing);
          break;
      }
    } catch (e) {
      _log.severe("Failed to update icon: $e");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AppLocalizations.of(context)!.updateIconFailed(e.toString()),
            ),
          ),
        );
      }
    }
  }

  Future<void> _selectIconFromGallery(
    EuiccProfile profile,
    ProfileMetadataService metaService,
    ProfileMetadata? existing,
  ) async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.image,
        allowMultiple: false,
      );

      if (result == null || result.files.isEmpty) return;

      final file = result.files.first;
      Uint8List? imageBytes;

      if (kIsWeb) {
        imageBytes = file.bytes;
      } else if (file.path != null) {
        imageBytes = await io.File(file.path!).readAsBytes();
      }

      if (imageBytes == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(AppLocalizations.of(context)!.failedToReadImage),
            ),
          );
        }
        return;
      }

      // Decode and resize image to 256x256
      final codec = await instantiateImageCodec(
        imageBytes,
        targetWidth: 256,
        targetHeight: 256,
      );
      ByteData? resizedData;
      try {
        final frame = await codec.getNextFrame();
        try {
          resizedData = await frame.image.toByteData(
            format: ImageByteFormat.png,
          );
        } finally {
          frame.image.dispose();
        }
      } finally {
        codec.dispose();
      }

      if (resizedData == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(AppLocalizations.of(context)!.failedToProcessImage),
            ),
          );
        }
        return;
      }

      final resizedBytes = resizedData.buffer.asUint8List();
      final base64Image = base64Encode(resizedBytes);

      // Update in memory and database
      profile.customIcon = base64Image;
      await _saveProfileMetadata(
        profile,
        metaService,
        existing,
        customIcon: base64Image,
      );

      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppLocalizations.of(context)!.customIconSet)),
        );
      }
    } catch (e) {
      rethrow;
    }
  }

  Future<void> _useRemoteIcon(
    EuiccProfile profile,
    ProfileMetadataService metaService,
    ProfileMetadata? existing,
  ) async {
    if (profile.mcc == null || profile.mnc == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppLocalizations.of(context)!.noMccMnc)),
        );
      }
      return;
    }

    // Show loading indicator
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 12),
              Text(AppLocalizations.of(context)!.fetchingRemoteIcon),
            ],
          ),
          duration: Duration(seconds: 30),
        ),
      );
    }

    try {
      // Try to get from cache/DB first
      String? base64Icon = await OperatorIconService().getIcon(
        mcc: profile.mcc!,
        mnc: profile.mnc!,
        gid1: profile.gid1,
        gid2: profile.gid2,
      );

      // If not in cache, fetch from server
      if (base64Icon == null) {
        await OperatorIconService().fetchMissingIcons([
          {
            'mcc': profile.mcc!,
            'mnc': profile.mnc!,
            'gid1': profile.gid1,
            'gid2': profile.gid2,
            'profileName': profile.name,
          },
        ]);

        // Wait a bit for the download to complete
        await Future.delayed(const Duration(seconds: 2));

        // Try to get again
        base64Icon = await OperatorIconService().getIcon(
          mcc: profile.mcc!,
          mnc: profile.mnc!,
          gid1: profile.gid1,
          gid2: profile.gid2,
        );
      }

      if (base64Icon == null || base64Icon.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).clearSnackBars();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(AppLocalizations.of(context)!.noRemoteIcon)),
          );
        }
        return;
      }

      // Save as custom icon
      profile.customIcon = base64Icon;
      await _saveProfileMetadata(
        profile,
        metaService,
        existing,
        customIcon: base64Icon,
      );

      if (mounted) {
        ScaffoldMessenger.of(context).clearSnackBars();
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context)!.remoteIconSaved),
          ),
        );
      }
    } catch (e) {
      _log.severe("Failed to fetch remote icon: $e");
      if (mounted) {
        ScaffoldMessenger.of(context).clearSnackBars();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AppLocalizations.of(context)!.fetchRemoteIconFailed(e.toString()),
            ),
          ),
        );
      }
    }
  }

  Future<void> _useProfileIcon(
    EuiccProfile profile,
    ProfileMetadataService metaService,
    ProfileMetadata? existing,
  ) async {
    if (profile.icon == null || profile.icon!.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppLocalizations.of(context)!.noProfileIcon)),
        );
      }
      return;
    }

    // Convert profile icon to base64 and save as custom icon
    final base64Icon = base64Encode(profile.icon!);
    profile.customIcon = base64Icon;
    await _saveProfileMetadata(
      profile,
      metaService,
      existing,
      customIcon: base64Icon,
    );

    if (mounted) {
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppLocalizations.of(context)!.profileIconSaved)),
      );
    }
  }

  Future<void> _removeCustomIcon(
    EuiccProfile profile,
    ProfileMetadataService metaService,
    ProfileMetadata? existing,
  ) async {
    // Clear custom icon - pass empty string to explicitly clear it in database
    profile.customIcon = null;
    await _saveProfileMetadata(profile, metaService, existing, customIcon: '');

    if (mounted) {
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppLocalizations.of(context)!.customIconRemoved),
        ),
      );
    }
  }

  Future<void> _saveProfileMetadata(
    EuiccProfile profile,
    ProfileMetadataService metaService,
    ProfileMetadata? existing, {
    String? customIcon,
  }) async {
    await metaService.saveProfile(
      iccid: profile.iccid,
      nickname: existing?.nickname ?? profile.nickname,
      name: existing?.name ?? profile.name,
      providerName: existing?.providerName ?? profile.serviceProviderName,
      mcc: existing?.mcc ?? profile.mcc,
      mnc: existing?.mnc ?? profile.mnc,
      enabled: existing?.enabled ?? profile.enabled,
      profileClass: existing?.profileClass ?? profile.profileClass,
      gid1: existing?.gid1 ?? profile.gid1,
      gid2: existing?.gid2 ?? profile.gid2,
      tags: existing?.tags ?? profile.tags,
      eid: _eid,
      customIcon: customIcon,
    );
  }

  void _showFailureModal(String action, String reason) {
    // Clean up reason
    String cleanReason = reason;
    if (cleanReason.startsWith("Exception: ")) {
      cleanReason = cleanReason.substring("Exception: ".length);
    }
    if (cleanReason.contains(':')) {
      final parts = cleanReason.split(':');
      if (parts.length > 1) {
        cleanReason = parts[1];
      }
    }

    _showPremiumInfoDialog(
      title: AppLocalizations.of(context)!.failed,
      message: AppLocalizations.of(context)!.euiccError(action),
      details: cleanReason,
      isError: true,
    );
  }

  Future<bool?> _showRichDeleteProfileDialog({
    required EuiccProfile profile,
    required String baseDeleteMessage,
    required List<BoundServiceEntry> boundServices,
    required bool bindingReadFailed,
    required int step,
  }) {
    final swapButtons = step == 2;
    final l10n = AppLocalizations.of(context)!;
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final cleaned = IccidFormatter.forDisplay(profile.iccid).trim();
    final tail = cleaned.length > 4
        ? '…${cleaned.substring(cleaned.length - 4)}'
        : cleaned;
    final title = swapButtons
        ? (isZh ? '第 2/2 步 · 最终抹除确认' : 'Step 2/2 · Final Erase')
        : (bindingReadFailed
              ? (isZh ? '第 1/2 步 · 请核对绑定服务' : 'Step 1/2 · Check Bindings')
              : (boundServices.isEmpty
                    ? l10n.deleteProfile
                    : (isZh ? '第 1/2 步 · 绑定账号熔断警示' : 'Step 1/2 · Bound Services')));
    final confirmLabel = swapButtons
        ? (isZh ? '永久抹除' : l10n.delete)
        : (isZh ? '进入第 2 步' : l10n.delete);
    final cancelLabel = isZh ? '保留卡片' : l10n.cancel;

    return showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: l10n.dismiss,
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: PilotThemeTokens.motionDuration(context),
      pageBuilder: (dialogCtx, anim1, anim2) {
        final tokens = PilotThemeTokens.of(dialogCtx);
        return SimpleDialogContainer(
          title: title,
          headerAction: Container(
            padding: const EdgeInsets.symmetric(horizontal: 7.5, vertical: 3),
            decoration: tokens.keycapDecoration(radius: 7),
            child: Text(
              tail,
              style: tokens.tabularStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: tokens.danger,
              ),
            ),
          ),
          isPrimaryDestructive: !swapButtons,
          isSecondaryDestructive: swapButtons,
          secondaryActionLabel: swapButtons ? confirmLabel : cancelLabel,
          onSecondaryAction: swapButtons
              ? () => Navigator.pop(dialogCtx, true)
              : () => Navigator.pop(dialogCtx, false),
          primaryActionLabel: swapButtons ? cancelLabel : confirmLabel,
          onPrimaryAction: swapButtons
              ? () => Navigator.pop(dialogCtx, false)
              : () => Navigator.pop(dialogCtx, true),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (swapButtons) ...[
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 8,
                    ),
                    decoration: tokens.semanticPillDecoration(
                      tokens.danger,
                      radius: tokens.smallRadius,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.swap_horiz_rounded,
                          size: 16,
                          color: tokens.danger,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            isZh
                                ? '防连点保护：「永久抹除」已移至左下角，右侧蓝键为安全保留'
                                : 'Anti-double-tap: Destructive button moved to left',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: tokens.danger,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                if (bindingReadFailed || boundServices.isNotEmpty) ...[
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: tokens.recessedBayDecoration(
                      radius: tokens.mediumRadius,
                      borderColor: tokens.warning.withValues(alpha: 0.45),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.warning_amber_rounded,
                              size: 16,
                              color: tokens.warning,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                bindingReadFailed
                                    ? (isZh
                                          ? '未能读取服务绑定台账，请人工确认已换绑'
                                          : 'Could not verify service bindings')
                                    : (isZh
                                          ? '该卡绑定了 ${boundServices.length} 项核心服务，删卡后将无法收码：'
                                          : '${boundServices.length} bound services will lose OTP access:'),
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: tokens.warning,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (boundServices.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final b in boundServices)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: tokens.surfaceActive,
                                    borderRadius: BorderRadius.circular(7),
                                    border: Border.all(
                                      color: tokens.borderActive.withValues(
                                        alpha: 0.55,
                                      ),
                                    ),
                                  ),
                                  child: Text(
                                    b.accountHint != null &&
                                            b.accountHint!.trim().isNotEmpty
                                        ? '${b.serviceName} (${b.accountHint})'
                                        : b.serviceName,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: tokens.primary,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
                Text(
                  baseDeleteMessage,
                  style: TextStyle(
                    fontSize: 13.5,
                    color: tokens.textSecondary,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<bool?> _showPremiumConfirmDialog({
    required String title,
    required String message,
    required String confirmLabel,
    String? details,
    bool isDestructive = false,
    bool showCancel = true,
    bool swapButtons = false,
  }) {
    return showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: AppLocalizations.of(context)!.dismiss,
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: PilotThemeTokens.motionDuration(context),
      pageBuilder: (context, anim1, anim2) {
        final tokens = PilotThemeTokens.of(context);
        return SimpleDialogContainer(
          title: title,
          isPrimaryDestructive: isDestructive && !swapButtons,
          isSecondaryDestructive: isDestructive && swapButtons,
          secondaryActionLabel: showCancel
              ? (swapButtons
                    ? confirmLabel
                    : AppLocalizations.of(context)!.cancel)
              : null,
          onSecondaryAction: showCancel
              ? (swapButtons
                    ? () => Navigator.pop(context, true)
                    : () => Navigator.pop(context, false))
              : null,
          primaryActionLabel: swapButtons
              ? AppLocalizations.of(context)!.cancel
              : confirmLabel,
          onPrimaryAction: swapButtons
              ? () => Navigator.pop(context, false)
              : () => Navigator.pop(context, true),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  message,
                  style: TextStyle(
                    fontSize: 13.5,
                    color: tokens.textSecondary,
                    height: 1.5,
                  ),
                ),
                if (details != null) ...[
                  const SizedBox(height: 14),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: tokens.cockpitSurface,
                      borderRadius: BorderRadius.circular(tokens.smallRadius),
                      border: Border.all(color: tokens.borderSubtle),
                    ),
                    child: SelectableText(
                      details,
                      style: tokens.monoStyle(
                        fontSize: 12,
                        color: tokens.textPrimary,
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
  }

  Future<void> _showDataUsageDialog(EuiccProfile profile) async {
    // Fetch fresh data
    Map<String, dynamic>? data;
    try {
      final status = await DatabaseService().getCardStatus(profile.iccid);
      if (status != null && status['data'] != null) {
        data = jsonDecode(status['data'] as String);
      }
    } catch (_) {}

    if (data == null || !data.containsKey('packages')) return;

    if (!mounted) return;

    final packages = data['packages'] as List;
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;

    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: AppLocalizations.of(context)!.close,
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: Duration(milliseconds: reduceMotion ? 0 : 180),
      pageBuilder: (dialogCtx, anim1, anim2) {
        final tokens = PilotThemeTokens.of(dialogCtx);
        final l10n = AppLocalizations.of(dialogCtx)!;
        return SimpleDialogContainer(
          title: l10n.dataUsage,
          headerAction: PilotIconBox(
            icon: Icons.data_usage_rounded,
            tone: tokens.primary,
            size: 32,
            iconSize: 16,
          ),
          primaryActionLabel: l10n.close,
          onPrimaryAction: () => Navigator.pop(dialogCtx),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var index = 0; index < packages.length; index++) ...[
                  if (index > 0) ...[
                    const SizedBox(height: 12),
                    Divider(height: 1, color: tokens.borderSubtle),
                    const SizedBox(height: 12),
                  ],
                  Builder(
                    builder: (context) {
                      final pkg = packages[index] as Map;
                      final double total =
                          (pkg['totalGB'] as num?)?.toDouble() ?? 0.0;
                      final double used =
                          (pkg['usedGB'] as num?)?.toDouble() ?? 0.0;
                      final String label = pkg['label'] ?? l10n.dataPlan;
                      final String? validity = pkg['validity'];
                      final double percentage = total > 0
                          ? (used / total).clamp(0.0, 1.0)
                          : 0.0;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            label,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: tokens.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 8),
                          LinearProgressIndicator(
                            value: percentage,
                            backgroundColor: tokens.cockpitSurface,
                            valueColor: AlwaysStoppedAnimation<Color>(
                              percentage > 0.9 ? tokens.danger : tokens.primary,
                            ),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Flexible(
                                child: Text(
                                  '$used GB ${l10n.used}',
                                  overflow: TextOverflow.ellipsis,
                                  style: tokens.tabularStyle(
                                    fontSize: 12,
                                    color: tokens.textSecondary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  '$total GB ${l10n.total}',
                                  overflow: TextOverflow.ellipsis,
                                  style: tokens.tabularStyle(
                                    fontSize: 12,
                                    color: tokens.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (validity != null) ...[
                            const SizedBox(height: 4),
                            Text(
                              l10n.expires(validity),
                              style: tokens.tabularStyle(
                                fontSize: 11.5,
                                color: tokens.textTertiary,
                              ),
                            ),
                          ],
                        ],
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  void _showPremiumInfoDialog({
    required String title,
    required String message,
    String? details,
    bool isError = false,
  }) {
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: AppLocalizations.of(context)!.dismiss,
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: PilotThemeTokens.motionDuration(context),
      pageBuilder: (context, anim1, anim2) {
        final tokens = PilotThemeTokens.of(context);
        final tone = isError ? tokens.danger : tokens.primary;
        return SimpleDialogContainer(
          title: title,
          headerAction: PilotIconBox(
            icon: isError
                ? Icons.error_outline_rounded
                : Icons.info_outline_rounded,
            tone: tone,
            size: 32,
            iconSize: 16,
          ),
          primaryActionLabel: AppLocalizations.of(context)!.ok,
          onPrimaryAction: () => Navigator.pop(context),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  message,
                  style: TextStyle(
                    fontSize: 13.5,
                    color: tokens.textSecondary,
                    height: 1.5,
                  ),
                ),
                if (details != null) ...[
                  const SizedBox(height: 14),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: isError
                        ? tokens.semanticPillDecoration(
                            tokens.danger,
                            radius: tokens.smallRadius,
                          )
                        : BoxDecoration(
                            color: tokens.cockpitSurface,
                            borderRadius: BorderRadius.circular(
                              tokens.smallRadius,
                            ),
                            border: Border.all(color: tokens.borderSubtle),
                          ),
                    child: SelectableText(
                      details,
                      style: tokens.monoStyle(
                        fontSize: 12,
                        color: isError ? tokens.danger : tokens.textPrimary,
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
  }

  Future<void> _showEidContextMenu(GlobalKey anchorKey) async {
    final extraActions = _selectedReader?.source.extraActions ?? [];
    _log.info(
      "Opening EID context menu for ${_selectedReader?.name}. Source: ${_selectedReader?.source.runtimeType}. Extra actions: ${extraActions.length}",
    );
    final items = [
      ...extraActions.map(
        (action) => AdaptiveContextMenuItem(
          label: action.label,
          icon: action.icon,
          value: 'extra_${action.key}',
        ),
      ),
      AdaptiveContextMenuItem(
        label: AppLocalizations.of(context)!.euiccInfo,
        icon: Icons.info_outline,
        value: 'info',
      ),
      if (_eid != null &&
          _eid!.startsWith('89043051') &&
          _manager.nxpInfos.containsKey(_eid))
        AdaptiveContextMenuItem(
          label: Localizations.localeOf(context).languageCode.startsWith('zh')
              ? 'NXP 芯片内存诊断'
              : 'NXP memory Info',
          icon: Icons.memory_rounded,
          value: 'nxp_info',
        ),
      AdaptiveContextMenuItem(
        label: AppLocalizations.of(context)!.copyEid,
        icon: Icons.copy,
        value: 'copy',
      ),
      if (AppSettings().developerModeEnabled)
        AdaptiveContextMenuItem(
          label: Localizations.localeOf(context).languageCode.startsWith('zh')
              ? '抹除重置 eUICC'
              : 'Purge eUICC',
          icon: Icons.delete_forever_rounded,
          value: 'purge',
          isDestructive: true,
        ),
      ...PluginManager()
          .getEidActions(context, _eid, aid: _selectedReader?.aid)
          .map(
            (action) => AdaptiveContextMenuItem(
              label: action.label,
              icon: action.icon,
              value: 'plugin_${action.label}',
            ),
          ),
    ];
    _log.info("Menu items: ${items.map((i) => i.label).join(', ')}");

    final result = await AdaptiveContextMenu.show<String>(
      context: context,
      anchorKey: anchorKey,
      title: AppLocalizations.of(context)!.euiccOptions,
      items: items,
    );

    if (!mounted) return;

    if (result == 'info') _showEuiccInfoDialog();
    if (result == 'nxp_info') _showNxpInfoDialog();
    if (result == 'copy' && _eid != null) {
      await Clipboard.setData(ClipboardData(text: _eid!));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context)!.eidCopied),
            duration: const Duration(seconds: 1),
          ),
        );
      }
      return;
    }

    // Exclusive with the plugin/extra dispatch below, and returning here keeps
    // the awaited purge from putting an async gap in front of their context use.
    if (result == 'purge') {
      await _purgeEuicc();
      return;
    }

    if (result?.startsWith('plugin_') ?? false) {
      final label = result!.substring(7);
      final actions = PluginManager().getEidActions(
        context,
        _eid,
        aid: _selectedReader?.aid,
      );
      final action = actions.firstWhere((a) => a.label == label);
      action.onTap();
    }

    if (result?.startsWith('extra_') ?? false) {
      final key = result!.substring(6);
      final actions = _selectedReader?.source.extraActions ?? [];
      final action = actions.firstWhere((a) => a.key == key);
      await action.onPressed(context);
    }
  }

  void _showEuiccInfoDialog() {
    if (_rejectVoWifiConflict()) return;
    if (_info2 == null) return;
    EuiccInfoDialog.show(context, _info2!, configured: _configuredData);
  }

  void _showNxpInfoDialog() {
    if (_rejectVoWifiConflict()) return;
    if (_eid == null || !_manager.nxpInfos.containsKey(_eid)) return;
    final nxpInfo = _manager.nxpInfos[_eid]!;
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');

    final osInfoStr = nxpInfo.osInformation != null
        ? (isZh
              ? "\n\n系统信息 (OS Info):\n${nxpInfo.osInformation}"
              : "\n\nOS Information:\n${nxpInfo.osInformation}")
        : "";

    _showPremiumInfoDialog(
      title: isZh ? "NXP 芯片内存诊断" : "NXP Memory Info",
      message: isZh
          ? "芯片型号：${nxpInfo.modelName}\n固件版本：${nxpInfo.firmwareVersion}"
          : "Detected model: ${nxpInfo.modelName}\n"
                "Firmware version: ${nxpInfo.firmwareVersion}",
      details: isZh
          ? "可用闪存：${nxpInfo.availableBytes} bytes\n"
                "总计容量：${nxpInfo.totalOrUnknownBytes} bytes\n"
                "易失内存：${nxpInfo.volatileBytes} bytes\n"
                "保留区块：${nxpInfo.reservedBlocks}"
                "$osInfoStr"
          : "Available: ${nxpInfo.availableBytes} bytes\n"
                "Total memory: ${nxpInfo.totalOrUnknownBytes} bytes\n"
                "Volatile: ${nxpInfo.volatileBytes} bytes\n"
                "Reserved blocks: ${nxpInfo.reservedBlocks}"
                "$osInfoStr",
      isError: false,
    );
  }

  Future<void> _showRemoteReaderMenu() async {
    _log.info("_showRemoteReaderMenu called");
    final hasRemotes = AppSettings().remoCardUrls.isNotEmpty;
    _log.info("hasRemotes: $hasRemotes, count: ${AppSettings().remoCardUrls.length}");

    final result = await AdaptiveContextMenu.show<String>(
      context: context,
      anchorKey: _remoteReaderButtonKey,
      title: AppLocalizations.of(context)!.remoteReaders,
      items: [
        if (hasRemotes)
          AdaptiveContextMenuItem(
            label: AppLocalizations.of(context)!.connectRemotes,
            icon: Icons.link,
            value: 'connect',
          ),
        AdaptiveContextMenuItem(
          label: AppLocalizations.of(context)!.configureRemotes,
          icon: Icons.settings_outlined,
          value: 'manage',
        ),
      ],
    );

    if (!mounted || result == null) return;
    if (result == 'connect') {
      await _connectRemoteReaders();
    } else if (result == 'manage') {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (context) => const RemoteSettingsPage()),
      );
    }
  }

  Future<void> _connectRemoteReaders({bool silent = false}) async {
    if (_rejectVoWifiConflict()) return;
    // Non-blocking background loading
    if (!silent && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppLocalizations.of(context)!.connectingToRemoteReaders,
          ),
        ),
      );
    }

    try {
      final remoteReaders = await _adapter.loadRemoteReaders();

      if (remoteReaders.isEmpty) {
        if (!silent && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(AppLocalizations.of(context)!.noRemoteReadersFound),
            ),
          );
        }
      } else {
        // Add remote readers to the current list safely
        if (mounted) {
          setState(() {
            final updatedReaders = List<Reader>.from(_readers);
            bool changed = false;
            for (final remote in remoteReaders) {
              if (!updatedReaders.any((r) => r.id == remote.id)) {
                updatedReaders.add(remote);
                changed = true;
              }
            }

            if (changed) {
              _readers = updatedReaders;
              // Recreate tab controller if using tabs
              if (_readers.length < 3) {
                _recreateTabController(_readers);
              }
            }
          });

          if (!silent) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  AppLocalizations.of(
                    context,
                  )!.connectedRemoteReaders(remoteReaders.length),
                ),
              ),
            );
          }
        }
      }
    } catch (e) {
      if (await _handleInvalidPassword(e)) {
        await Future.delayed(const Duration(milliseconds: 300));
        if (mounted) await _connectRemoteReaders(silent: silent);
        return;
      }
      if (!silent && mounted) {
        if (mounted) {
          setState(
            () => _error = AppLocalizations.of(
              context,
            )!.failedToConnectRemoteReaders(e.toString()),
          );
        }
      }
    }
  }

  Future<String?> _promptForRemotePassword({String? url}) async {
    if (!mounted) return null;

    // Ensure we are in a stable state
    await Future.delayed(Duration.zero);
    if (!mounted) return null;

    String password = "";
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;

    return showGeneralDialog<String>(
      context: context,
      barrierDismissible: false,
      useRootNavigator: true,
      barrierLabel: AppLocalizations.of(context)!.cancel,
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: Duration(milliseconds: reduceMotion ? 0 : 180),
      pageBuilder: (dialogCtx, anim1, anim2) {
        final tokens = PilotThemeTokens.of(dialogCtx);
        final l10n = AppLocalizations.of(dialogCtx)!;
        return SimpleDialogContainer(
          title: l10n.remoteReaderPassword,
          headerAction: url != null
              ? InkWell(
                  borderRadius: BorderRadius.circular(tokens.smallRadius),
                  onTap: () => Navigator.pop(dialogCtx, "DELETE_CONNECTION"),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 5,
                    ),
                    decoration: tokens.semanticPillDecoration(
                      tokens.danger,
                      radius: tokens.smallRadius,
                    ),
                    child: Text(
                      l10n.deleteConnection,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: tokens.danger,
                      ),
                    ),
                  ),
                )
              : null,
          secondaryActionLabel: l10n.cancel,
          onSecondaryAction: () => Navigator.pop(dialogCtx, null),
          primaryActionLabel: l10n.connect,
          onPrimaryAction: () => Navigator.pop(dialogCtx, password),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (url != null) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.cockpitSurface,
                      borderRadius: BorderRadius.circular(tokens.smallRadius),
                      border: Border.all(color: tokens.borderSubtle),
                    ),
                    child: Text(
                      "${l10n.server}: $url",
                      style: tokens.monoStyle(
                        fontSize: 11.5,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                Text(
                  l10n.remoteReaderPasswordSubtitle,
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.45,
                    color: tokens.textSecondary,
                  ),
                ),
                const SizedBox(height: 14),
                PilotLabeledField(
                  label: l10n.password,
                  child: TextField(
                    obscureText: true,
                    autofocus: true,
                    onChanged: (val) => password = val,
                    onSubmitted: (val) => Navigator.pop(dialogCtx, val),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  bool _isPrompting = false;

  Future<bool> _handleInvalidPassword(Object e) async {
    final errorStr = e.toString();

    if (e is RemoCardInvalidPasswordException ||
        errorStr.contains('RemoCardInvalidPasswordException') ||
        errorStr.contains('401')) {
      if (mounted && !_isPrompting) {
        _isPrompting = true;

        // Hide loading so it doesn't overlap with dialog
        if (mounted) {
          setState(() {
            _loading = false;
            _operationLoadingMessage = null;
          });
        }

        final baseUrl = (e is RemoCardInvalidPasswordException) ? e.url : null;
        String? targetUrl = baseUrl;
        if (targetUrl == null) {
          try {
            if (errorStr.contains('at ')) {
              final parts = errorStr.split('at ');
              if (parts.length > 1) {
                targetUrl = parts[1].split(' ').first.split(': ').first;
              }
            }
          } catch (_) {}
        }

        try {
          String? result;
          result = await _promptForRemotePassword(url: targetUrl);

          if (result == "DELETE_CONNECTION") {
            if (targetUrl != null) {
              await AppSettings().removeRemoCardUrl(targetUrl);
              await _loadReaders(skipLoading: true);
            }
            return false;
          }

          final password = result;
          if (password != null && password.isNotEmpty) {
            if (targetUrl != null) {
              try {
                final uri = Uri.parse(targetUrl);
                final newUri = uri.replace(userInfo: ':$password');
                final newUrl = newUri.toString();

                await AppSettings().removeRemoCardUrl(targetUrl);
                await AppSettings().addRemoCardUrl(newUrl);

                if (_selectedReader != null &&
                    (_selectedReader!.id.contains(targetUrl))) {
                  final newId = _selectedReader!.id.replaceFirst(
                    targetUrl,
                    newUrl,
                  );
                  _selectedReader = Reader(
                    id: newId,
                    name: _selectedReader!.name,
                    source: _selectedReader!.source,
                    context: _selectedReader!.context,
                    eid: _selectedReader!.eid,
                    aid: _selectedReader!.aid,
                    isEstkMax: _selectedReader!.isEstkMax,
                  );
                }
                await _loadReaders(skipLoading: true);
                return true;
              } catch (e) {
                _log.warning("Failed to update remote URL: $e");
              }
            }
          }
        } finally {
          _isPrompting = false;
        }
      }
    }
    return false;
  }

  Widget _buildReaderContent(
    BuildContext context,
    bool isWide,
    double padding,
    double paddingV,
    bool isLocked,
  ) {
    final tokens = PilotThemeTokens.of(context);
    final reader = _selectedReader;

    if (_status == ReaderStatus.loading &&
        _profiles == null &&
        _error == null) {
      return _buildLoadingSkeleton(tokens, padding, paddingV);
    }

    switch (_status) {
      case ReaderStatus.unsupported:
      case ReaderStatus.araMFailed:
      case ReaderStatus.noCard:
        final builtInSlot = PhysicalSimSlotService.instance.slotForReaderId(
          reader?.id,
        );
        if (builtInSlot != null && builtInSlot.cardPresent) {
          return BuiltInPhysicalSimPanel(
            slotIndex: builtInSlot.slotIndex,
            onRetryEuicc: _listProfiles,
            onAboutAram: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (context) => const AramInfoPage()),
            ),
          );
        }
        if (_status == ReaderStatus.araMFailed) {
          return AramFailedState(
            onRetry: _listProfiles,
            onAboutAram: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (context) => const AramInfoPage()),
            ),
          );
        }
        if (_status == ReaderStatus.noCard) {
          return NoCardDetectedState(onRefresh: _listProfiles);
        }
        return UnsupportedCardState(
          isTelephony: reader != null && _isTelephony(reader),
          isOmapi: reader != null && _isOmapi(reader),
          operatorIconBase64: _unsupportedOperatorIcon,
          fallbackDetails: _unsupportedFallbackDetails,
          onOpenVoWifi:
              (PlatformX.isIOS || PlatformX.isAndroid) &&
                  (_voWifiOwnsReader || VoWifiService.supports(reader))
              ? _openVoWifi
              : null,
          onManageSimPin:
              SimPinService.supportsReader(reader, adapter: _adapter)
              ? () => unawaited(_openSimPinManager())
              : null,
          onInspectPlainSim:
              SimPinService.supportsReader(reader, adapter: _adapter)
              ? () => unawaited(_openPlainSimInspector())
              : null,
          onRetry: _listProfiles,
          onAboutAram: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (context) => const AramInfoPage()),
          ),
        );
      case ReaderStatus.bleError:
        return BluetoothConnectionErrorState(
          error: _error?.toString(),
          onRetry: _listProfiles,
          onRemove: () {
            if (_rejectVoWifiConflict()) return;
            if (reader != null) {
              _adapter.removeReader(reader.id);
              _loadReaders(skipLoading: true);
              _updateReaderSession(reader.id, (s) {
                s.status = ReaderStatus.idle;
                s.lastError = null;
              });
            }
          },
        );
      case ReaderStatus.remoteError:
        return RemoteConnectionErrorState(
          error: _error?.toString(),
          onRetry: _listProfiles,
          onChangeSettings: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (context) => const RemoteSettingsPage()),
          ).then((_) => _loadReaders(skipLoading: true)),
        );
      case ReaderStatus.error:
        if (_error != null) {
          return _buildErrorState(
            context,
            _error!,
            onRetry: _listProfiles,
            onClear: () => setState(() => _error = null),
          );
        }
        break;
      default:
        break;
    }

    if (!_isSwitching && (_profiles == null && !_loading || _eid == null)) {
      if (_voWifiLocksSelectedReader &&
          reader != null &&
          (PlatformX.isAndroid || PlatformX.isIOS) &&
          VoWifiService.supports(reader)) {
        return Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(padding, 10, padding, 6),
              child: HomeVoWifiCard(
                adapter: _adapter,
                reader: reader,
                profiles: const <EuiccProfile>[],
                isSwitchingProfile: _isSwitching,
                onOpenConsole: _openVoWifi,
              ),
            ),
            Expanded(
              child: NotLoadedState(
                onLoad: () async {
                  if (await _confirmStopVoWifiAndContinue()) {
                    await _listProfiles();
                  }
                },
              ),
            ),
          ],
        );
      }
      final unloadedBuiltInSlot =
          PhysicalSimSlotService.instance.slotForReaderId(reader?.id);
      final hasPersistedEuiccEid = reader != null &&
          ((unloadedBuiltInSlot != null &&
                  PhysicalSimSlotService.instance.isKnownEuiccSlot(
                    unloadedBuiltInSlot.slotIndex,
                  )) ||
              (AppSettings().getPersistedEid(reader.id) ?? '').isNotEmpty);
      if (unloadedBuiltInSlot != null &&
          unloadedBuiltInSlot.cardPresent &&
          !unloadedBuiltInSlot.isEuicc &&
          !hasPersistedEuiccEid) {
        return BuiltInPhysicalSimPanel(
          slotIndex: unloadedBuiltInSlot.slotIndex,
          onRetryEuicc: _listProfiles,
          onAboutAram: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (context) => const AramInfoPage()),
          ),
        );
      }
      return NotLoadedState(onLoad: _listProfiles);
    }

    if (_profiles!.isEmpty) {
      return NoProfilesState(
        onRefresh: _listProfiles,
        onDownloadProfile: _eid != null ? _handleDownload : null,
      );
    }

    final filteredProfiles = _getFilteredSortedProfiles();
    if (filteredProfiles.isEmpty) {
      return Center(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: padding),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.search_off_rounded,
                size: 44,
                color: tokens.textTertiary,
              ),
              const SizedBox(height: 12),
              Text(
                AppLocalizations.of(context)!.noProfilesMatch,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: tokens.textSecondary,
                ),
              ),
              if (_searchQuery.isNotEmpty) ...[
                const SizedBox(height: 14),
                _CrossDomainSearchMatchesCard(
                  query: _searchQuery,
                  onOpenVault: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => DormantVaultPage(
                        currentEid: _eid,
                        freeNvramBytes:
                            _info2?.extCardResource?.freeNonVolatileMemory,
                        onInstallLpa: _buildCardToolsLiveContext().onInstallLpa,
                      ),
                    ),
                  ),
                  onOpenBindings: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => CardLedgerPage(
                        connectedCards:
                            _buildCardToolsLiveContext().connectedCards,
                        initialTab: 2,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: () {
                    _searchController.clear();
                    setState(() {
                      _searchQuery = '';
                      _filteredProfiles = null;
                    });
                  },
                  icon: const Icon(Icons.close_rounded, size: 16),
                  label: const Text('清除搜索条件'),
                ),
              ],
            ],
          ),
        ),
      );
    }

    final showInlineVoWifi =
        (PlatformX.isAndroid || PlatformX.isIOS) &&
        reader != null &&
        VoWifiService.supports(reader);
    final compactMode = AppSettings().compactProfileCards;
    final hasActiveHero =
        !compactMode && filteredProfiles.any((p) => p.enabled);
    final activeVoWifi = VoWifiSessionOwner.instance.activeService;
    final crossReaderVoWifi =
        activeVoWifi != null &&
        reader != null &&
        activeVoWifi.reader.id != reader.id;
    final hasActiveSearch =
        _searchQuery.isNotEmpty ||
        AppSettings().profileSortType != ProfileSortType.none;

    return ProfileListSection(
      key: const PageStorageKey('profile_list'),
      profiles: filteredProfiles,
      totalProfileCount: _profiles?.length,
      hasActiveSearch: hasActiveSearch,
      searchBar: AppSettings().showProfileSearch
          ? ProfileSearchSortRow(
              padding: 0,
              controller: _searchController,
              hasQuery: _searchQuery.isNotEmpty,
              onClear: () {
                _searchController.clear();
                setState(() {
                  _searchQuery = '';
                  _filteredProfiles = null;
                });
              },
              onSearchChanged: (v) {
                setState(() {
                  _searchQuery = v;
                  _filteredProfiles = null;
                });
              },
            )
          : null,
      eid: _eid,
      togglingIccid: _togglingIccid,
      deletingIccid: _deletingIccid,
      isWide: isWide,
      padding: padding,
      paddingV: paddingV,
      getCardKey: _getCardKey,
      isLocked: isLocked,
      onToggle: _toggleProfile,
      onMenu: (p, key) => _showProfileContextMenu(p, anchorKey: key),
      onMenuAt: (p, key, pos) =>
          _showProfileContextMenu(p, anchorKey: key, position: pos),
      onTagTap: _openTagManager,
      onRefresh: _listProfiles,
      heroVoWifiBayBuilder: (showInlineVoWifi && hasActiveHero)
          ? (heroProfile) {
              final bottomData = PluginManager().getMergedProfileCardBottomData(
                heroProfile,
              );
              return HomeVoWifiCard(
                adapter: _adapter,
                reader: reader,
                profiles: _profiles ?? filteredProfiles,
                isSwitchingProfile:
                    _isSwitching || ProfilesScreen.isSwitchingGlobal,
                embeddedInHeroCard: true,
                hideDuplicatePhone: bottomData?.phoneNumber != null,
                onOpenConsole:
                    ({int initialTab = 0, String? overrideIccid}) =>
                        _openVoWifi(
                          initialTab: initialTab,
                          overrideIccid: overrideIccid,
                        ),
              );
            }
          : null,
      topCard: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TemporaryOtpSessionBanner(onReverted: _listProfiles),
          if (_searchQuery.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _CrossDomainSearchMatchesCard(
                query: _searchQuery,
                onOpenVault: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => DormantVaultPage(
                      currentEid: _eid,
                      freeNvramBytes:
                          _info2?.extCardResource?.freeNonVolatileMemory,
                      onInstallLpa: _buildCardToolsLiveContext().onInstallLpa,
                    ),
                  ),
                ),
                onOpenBindings: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => CardLedgerPage(
                      connectedCards:
                          _buildCardToolsLiveContext().connectedCards,
                      initialTab: 2,
                    ),
                  ),
                ),
              ),
            ),
          if (crossReaderVoWifi)
            _buildCrossReaderVoWifiStrip(tokens, activeVoWifi),
          if (showInlineVoWifi && !hasActiveHero)
            HomeVoWifiCard(
              adapter: _adapter,
              reader: reader,
              profiles: _profiles ?? filteredProfiles,
              isSwitchingProfile:
                  _isSwitching || ProfilesScreen.isSwitchingGlobal,
              onOpenConsole: ({int initialTab = 0, String? overrideIccid}) =>
                  _openVoWifi(
                    initialTab: initialTab,
                    overrideIccid: overrideIccid,
                  ),
            ),
        ],
      ),
    );
  }

  Widget _buildCrossReaderVoWifiStrip(
    PilotThemeTokens tokens,
    VoWifiService activeVoWifi,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: tokens.surfaceActive,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.mediumRadius),
          side: BorderSide(color: tokens.success.withValues(alpha: 0.45)),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(tokens.mediumRadius),
          onTap: () => _openVoWifi(initialTab: 0),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8.5),
            child: Row(
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: tokens.success,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '后台 Wi-Fi 通话运行中 · ${activeVoWifi.reader.name.split('|').first.trim()}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: tokens.textPrimary,
                    ),
                  ),
                ),
                Text(
                  '查看通话 ›',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: tokens.success,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLoadingSkeleton(
    PilotThemeTokens tokens,
    double padding,
    double paddingV,
  ) {
    Widget bar(double width, double height) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: tokens.surfaceElevated,
        borderRadius: BorderRadius.circular(5),
      ),
    );

    return IgnorePointer(
      child: ListView(
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(padding, paddingV + 4, padding, 24),
        children: [
          Container(
            height: 116,
            margin: const EdgeInsets.only(bottom: 14),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: tokens.surface.withValues(alpha: 0.72),
              borderRadius: BorderRadius.circular(tokens.cardRadius),
              border: Border.all(color: tokens.borderSubtle),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                bar(92, 16),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: tokens.surfaceElevated,
                        borderRadius: BorderRadius.circular(11),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        bar(148, 14),
                        const SizedBox(height: 8),
                        bar(196, 11),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
          for (var i = 0; i < 3; i++)
            Container(
              height: 66,
              margin: const EdgeInsets.only(bottom: 9),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: tokens.surface.withValues(alpha: 0.65),
                borderRadius: BorderRadius.circular(tokens.cardRadius),
                border: Border.all(color: tokens.borderSubtle),
              ),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: tokens.surfaceElevated,
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      bar(132, 13),
                      const SizedBox(height: 6),
                      bar(176, 10),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = AppSettings();
    return LayoutBuilder(
      builder: (bannerContext, constraints) {
        final isWide = constraints.maxWidth > 800;
        final isMobileNarrow = PlatformX.isMobile && constraints.maxWidth < 600;
        bool useTabs =
            isMobileNarrow &&
            _readers.isNotEmpty &&
            _readers.length <= 2 &&
            !settings.forceDeviceDropdown &&
            !PlatformX.isMacOS &&
            _readers.every((r) => _isOmapi(r) || _isTmapi(r));

        final isExtremelySmall = constraints.maxWidth < 300;
        final padding = isWide
            ? 24.0
            : isExtremelySmall
            ? 8.0
            : 16.0;
        final paddingV = isExtremelySmall ? 2.0 : 6.0;

        final isLocked =
            _voWifiLocksSelectedReader ||
            _isSwitching ||
            ProfilesScreen.isSwitchingGlobal ||
            _loading ||
            NotificationService().isProcessing.value;

        final reader = _selectedReader;
        String? currentModeText;
        String? alternativeModeText;
        VoidCallback? onSwitchMode;

        if (reader != null) {
          if (reader.isEstkMax) {
            final workingAid = (_manager.getWorkingAid(reader.id) ?? "")
                .toUpperCase();
            if (workingAid.endsWith("31")) {
              currentModeText = "SE1";
              alternativeModeText = "SE0";
            } else {
              currentModeText = "SE0";
              alternativeModeText = "SE1";
            }
            onSwitchMode = _switchEstkSlot;
          }
        }

        final actionContext = ReaderActionContext(
          adapter: _adapter,
          reader: _selectedReader,
          profiles: _profiles,
        );

        final tokens = PilotThemeTokens.of(context);
        final glassUi = AppSettings().enableGlassUi || tokens.isGlass;

        return Stack(
          children: [
            if (glassUi) const Positioned.fill(child: GlassBackdrop()),
            Scaffold(
              backgroundColor: glassUi ? Colors.transparent : tokens.background,
              appBar: PreferredSize(
                preferredSize: isExtremelySmall
                    ? const Size.fromHeight(42)
                    : const Size.fromHeight(56),
                child: AppBar(
                  leadingWidth: isExtremelySmall ? 96 : 168,
                  leading: Padding(
                    padding: EdgeInsets.only(
                      left: isWide ? 20 : 16,
                      top: isExtremelySmall ? 4 : 6,
                      right: 0,
                      bottom: 4,
                    ),
                    child: Row(
                      children: [
                        const SimPilotBrandMark(size: 30),
                        if (!AppSettings().isOnline)
                          Padding(
                            padding: const EdgeInsets.only(left: 4),
                            child: Icon(
                              Icons.cloud_off_rounded,
                              size: 14,
                              color: tokens.danger,
                            ),
                          ),
                        if (!isExtremelySmall)
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.only(left: 10),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    AppSettings().appName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTheme.defaultFont(
                                      fontSize: 16.5,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: -0.35,
                                      color: tokens.textPrimary,
                                      height: 1.05,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    AppSettings().versionDisplay,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: tokens.tabularStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w600,
                                      color: tokens.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  backgroundColor: Colors.transparent,
                  surfaceTintColor: Colors.transparent,
                  elevation: 0,
                  actions: _buildAppBarActions(
                    context,
                    constraints.maxWidth,
                    isExtremelySmall,
                  ),
                  bottom: null,
                ),
              ),
              body: Column(
                children: [
                  ProfilesHeader(
                    isWide: isWide,
                    useTabs: useTabs,
                    isExtremelySmall: isExtremelySmall,
                    padding: padding,
                    paddingV: paddingV,
                    readers: _readers,
                    selectedReader: _selectedReader,
                    tabController: _tabController,
                    eid: _eid,
                    status: () {
                      final physSlot = PhysicalSimSlotService.instance
                          .slotForReaderId(_selectedReader?.id);
                      if (physSlot != null && physSlot.cardPresent) {
                        return null;
                      }
                      return _isUnsupported
                          ? AppLocalizations.of(context)!.cardUnsupported
                          : (_isAraMFailed
                                ? AppLocalizations.of(context)!.accessDenied
                                : null);
                    }(),
                    info2: _info2,
                    showFullEid:
                        AppSettings().revealSensitiveProfileData ||
                        AppSettings().hasNoRedactionsConfigured,
                    downloadButtonKey1: _downloadButtonKey,
                    downloadButtonKey2: _downloadButtonKey2,
                    onReaderChanged: (reader) =>
                        _selectReader(reader, userInitiated: true),
                    onReaderRemove: (r) {
                      if (_rejectVoWifiConflict()) return;
                      _adapter.removeReader(r.id);
                      _loadReaders(skipLoading: true);
                    },
                    onReaderOpen: () => _loadReaders(skipLoading: true),
                    onDisconnect: _handleDisconnectAndRemove,
                    onToggleEidVisibility: _handleIdentifierVisibilityToggle,
                    onEidContextMenu: _showEidContextMenu,
                    onSwitchMode: onSwitchMode,
                    isLocked: isLocked,
                    currentMode: currentModeText,
                    alternativeMode: alternativeModeText,
                    onDownload: _eid != null ? _handleDownload : null,
                    onBatchDownload:
                        _eid != null && _selectedReader?.source is! SeHalAdapter
                        ? (key) => _handleBatchDownload(key)
                        : null,
                    onNotifications: _eid != null
                        ? () async {
                            if (_rejectVoWifiConflict()) return;
                            if (_selectedReader != null) {
                              await Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (context) => NotificationsScreen(
                                    reader: _selectedReader!,
                                    initialEid: _eid,
                                  ),
                                ),
                              );
                              await _loadPendingNotificationCount();
                            }
                          }
                        : null,
                    extraActions: _selectedReader == null || _voWifiOwnsReader
                        ? []
                        : PluginManager().buildReaderActions(
                            context,
                            actionContext,
                          ),
                    onRefreshNotifications: _loadPendingNotificationCount,
                  ),

                  // Fallback Search Bar when active query yields 0 matching profiles
                  if (_searchQuery.isNotEmpty &&
                      (_getFilteredSortedProfiles().isEmpty) &&
                      AppSettings().showProfileSearch)
                    RepaintBoundary(
                      child: ProfileSearchSortRow(
                        padding: padding,
                        controller: _searchController,
                        hasQuery: true,
                        onClear: () {
                          _searchController.clear();
                          setState(() {
                            _searchQuery = "";
                            _filteredProfiles = null;
                          });
                        },
                        onSearchChanged: (v) {
                          setState(() {
                            _searchQuery = v;
                            _filteredProfiles = null;
                          });
                        },
                      ),
                    ),

                  if (_pendingDeepLinkCode != null) _buildDeepLinkBanner(),

                  // Unified Messaging / Content Area
                  if (_selectedReader == null)
                    Expanded(
                      child: (_error != null && !_loading)
                          ? _buildErrorState(
                              context,
                              _error!,
                              onRetry: _loadReaders,
                              onClear: () => setState(() => _error = null),
                            )
                          : NoReadersState(
                              isLoading: _loading,
                              operationLoadingMessage: _operationLoadingMessage,
                              onConnectRemote: _connectRemoteReaders,
                              onReaderSelected: (id) async {
                                _log.info("onReaderSelected called for $id");
                                // Retry selection a few times as reader list might take a moment to propagate
                                for (int i = 0; i < 3; i++) {
                                  final reader = _readers
                                      .where((r) => r.id == id)
                                      .firstOrNull;
                                  if (reader != null) {
                                    _log.info("Found reader $id, selecting...");
                                    await _selectReader(
                                      reader,
                                      userInitiated: true,
                                    );
                                    return;
                                  }
                                  _log.info(
                                    "Reader $id not found, reloading (attempt $i)...",
                                  );
                                  await _loadReaders(
                                    skipLoading: true,
                                    force: true,
                                  );
                                  await Future.delayed(
                                    Duration(milliseconds: 300 * (i + 1)),
                                  );
                                }
                                _log.warning(
                                  "Could not find reader $id after retries",
                                );
                              },
                              onReadersLoaded: () =>
                                  _loadReaders(skipLoading: true, force: true),
                              onScanStarted: () {
                                setState(() {
                                  _loading = true;
                                  _operationLoadingMessage =
                                      AppLocalizations.of(
                                        context,
                                      )!.initializing;
                                });
                              },
                            ),
                    )
                  else
                    Expanded(
                      child: ClipRect(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            RepaintBoundary(
                              child: _buildReaderContent(
                                context,
                                isWide,
                                padding,
                                paddingV,
                                isLocked,
                              ),
                            ),
                            Positioned.fill(
                              child: ValueListenableBuilder<bool>(
                                valueListenable:
                                    NotificationService().isFetching,
                                builder: (context, isFetching, _) {
                                  return ValueListenableBuilder<bool>(
                                    valueListenable:
                                        NotificationService().isProcessing,
                                    builder: (context, isProcessing, _) {
                                      return ProfileLoadingOverlay(
                                        isVisible:
                                            (_loading || _isListingProfiles) &&
                                            _readers.isNotEmpty &&
                                            !_isSwitching &&
                                            !ProfilesScreen.isSwitchingGlobal,
                                        message: _operationLoadingMessage,
                                        isFetchingNotifications: isFetching,
                                        isProcessingNotifications: isProcessing,
                                        onCancel: _isConnecting
                                            ? () {
                                                setState(() {
                                                  _loading = false;
                                                  _isListingProfiles = false;
                                                  _isConnecting = false;
                                                  _operationLoadingMessage =
                                                      null;
                                                });
                                                // Try to break stuck operation by disconnecting
                                                _adapter
                                                    .disconnect()
                                                    .catchError((_) {});
                                              }
                                            : null,
                                        onRetry: _listProfiles,
                                      );
                                    },
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  // Developer-only: leaving developer mode hides the console
                  // again even if it was switched on while in it.
                  if (AppSettings().developerModeEnabled &&
                      AppSettings().showLogConsole)
                    Builder(
                      builder: (context) {
                        final dockClearance = !isWide
                            ? MediaQuery.paddingOf(context).bottom + 78.0
                            : 0.0;
                        final maxConsole =
                            (constraints.maxHeight - 140 - dockClearance).clamp(
                              120.0,
                              double.infinity,
                            );
                        final height = _consoleHeight.clamp(120.0, maxConsole);
                        return Padding(
                          padding: EdgeInsets.only(bottom: dockClearance),
                          child: SizedBox(
                            height: height,
                            child: LogConsole(
                              onClose: () async {
                                await AppSettings().setShowLogConsole(false);
                                if (mounted) setState(() {});
                              },
                              onResize: (dy) => setState(() {
                                // Dragging the handle up grows the console.
                                _consoleHeight = (height - dy).clamp(
                                  120.0,
                                  maxConsole,
                                );
                              }),
                            ),
                          ),
                        );
                      },
                    ),
                ],
              ),
              floatingActionButton: null,
            ),
          ],
        );
      },
    );
  }

  Future<void> _handleResetOmapiSafetyGuard({
    VoidCallback? onRetry,
    VoidCallback? onClear,
  }) async {
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final confirmed = await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '取消',
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: Duration(milliseconds: reduceMotion ? 0 : 180),
      pageBuilder: (dialogCtx, anim1, anim2) {
        final tokens = PilotThemeTokens.of(dialogCtx);
        return SimpleDialogContainer(
          title: '重置 OMAPI 安全保护锁？',
          secondaryActionLabel: '取消',
          onSecondaryAction: () => Navigator.of(dialogCtx).pop(false),
          primaryActionLabel: '确认重置并重连',
          onPrimaryAction: () => Navigator.of(dialogCtx).pop(true),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Text(
              '如果是覆盖安装更新或系统后台强杀触发的保护锁，重置后会立即清掉安全标记并重新连接内置卡槽，无需重启手机。\n\n'
              '如果刚才确实在切换/写入 eSIM 途中发生通道故障，仍建议重启手机后再试。',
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

    try {
      final ok = await _adapter.resetOmapiSafetyGuard();
      if (!mounted) return;
      if (!ok) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('重置 OMAPI 安全锁失败，请尝试重启手机后重试。')),
        );
        return;
      }
      onClear?.call();
      setState(() => _error = null);
      if (onRetry != null) {
        onRetry();
      } else {
        await _loadReaders();
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('重置失败：$e')));
    }
  }

  Widget _buildErrorState(
    BuildContext context,
    Object error, {
    VoidCallback? onRetry,
    VoidCallback? onClear,
  }) {
    // Use the new ErrorState widget
    return ErrorState(
      error: error,
      onRetry: onRetry ?? () {},
      onResetOmapiSafetyGuard: PlatformX.isAndroid &&
              isOmapiSessionCorruptedError(error)
          ? () => _handleResetOmapiSafetyGuard(
                onRetry: onRetry,
                onClear: onClear,
              )
          : null,
    );
  }
}

class ProfileSearchSortRow extends StatelessWidget {
  final double padding;
  final TextEditingController? controller;
  final bool hasQuery;
  final VoidCallback? onClear;
  final ValueChanged<String> onSearchChanged;

  const ProfileSearchSortRow({
    super.key,
    required this.padding,
    this.controller,
    this.hasQuery = false,
    this.onClear,
    required this.onSearchChanged,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final l10n = AppLocalizations.of(context)!;
    final barRadius = tokens.smallRadius;

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: padding, vertical: 2),
      child: Row(
        children: [
          Expanded(
            child: SizedBox(
              height: 44,
              child: TextField(
                controller: controller,
                onChanged: onSearchChanged,
                textAlignVertical: TextAlignVertical.center,
                decoration: InputDecoration(
                  hintText: l10n.searchProfiles,
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    size: 16,
                    color: tokens.textSecondary,
                  ),
                  prefixIconConstraints: const BoxConstraints(
                    minWidth: 40,
                    minHeight: 44,
                  ),
                  suffixIcon: hasQuery && onClear != null
                      ? IconButton(
                          tooltip: l10n.clear,
                          icon: const Icon(Icons.close_rounded, size: 16),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 48,
                            minHeight: 48,
                          ),
                          onPressed: onClear,
                        )
                      : null,
                  suffixIconConstraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 44,
                  ),
                  contentPadding: EdgeInsets.zero,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(barRadius),
                    borderSide: BorderSide(color: tokens.border),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(barRadius),
                    borderSide: BorderSide(color: tokens.border),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(barRadius),
                    borderSide: BorderSide(
                      color: tokens.primary,
                      width: 1.4,
                    ),
                  ),
                  filled: true,
                  fillColor: tokens.surface,
                  isDense: true,
                ),
                style: AppTheme.defaultFont(
                  fontSize: 13,
                  color: tokens.textPrimary,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          ListenableBuilder(
            listenable: AppSettings(),
            builder: (context, _) {
              final currentSort = AppSettings().profileSortType;
              final isAscending = AppSettings().sortAscending;
              final keepAliveLabel = l10n.sortKeepAlive;

              String sortLabel;
              switch (currentSort) {
                case ProfileSortType.none:
                  sortLabel = l10n.sortDefault;
                  break;
                case ProfileSortType.keepAlive:
                  sortLabel = keepAliveLabel;
                  break;
                case ProfileSortType.nickname:
                  sortLabel = l10n.sortNickname;
                  break;
                case ProfileSortType.country:
                  sortLabel = l10n.sortCountry;
                  break;
                case ProfileSortType.iccid:
                  sortLabel = l10n.sortIccid;
                  break;
              }

              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (currentSort != ProfileSortType.none) ...[
                    Material(
                      color: tokens.surface,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(barRadius),
                        side: BorderSide(color: tokens.border),
                      ),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(barRadius),
                        onTap: () =>
                            AppSettings().setSortAscending(!isAscending),
                        child: SizedBox(
                          height: 48,
                          width: 48,
                          child: Icon(
                            isAscending
                                ? Icons.north_rounded
                                : Icons.south_rounded,
                            size: 16,
                            color: tokens.primary,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  PopupMenuButton<ProfileSortType>(
                    initialValue: currentSort,
                    tooltip: l10n.sortBy,
                    onSelected: (v) => AppSettings().setProfileSortType(v),
                    child: Container(
                      height: 48,
                      constraints: const BoxConstraints(maxWidth: 126),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: currentSort != ProfileSortType.none
                            ? tokens.surfaceActive
                            : tokens.surface,
                        borderRadius: BorderRadius.circular(barRadius),
                        border: Border.all(
                          color: currentSort != ProfileSortType.none
                              ? tokens.borderActive
                              : tokens.border,
                          width: currentSort != ProfileSortType.none ? 1.3 : 1.0,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.swap_vert_rounded,
                            size: 16,
                            color: tokens.primary,
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              sortLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTheme.defaultFont(
                                fontSize: 12,
                                fontWeight: currentSort != ProfileSortType.none
                                    ? FontWeight.w700
                                    : FontWeight.w600,
                                color: currentSort != ProfileSortType.none
                                    ? tokens.primary
                                    : tokens.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    itemBuilder: (context) => [
                      _buildSortItem(
                        ProfileSortType.none,
                        l10n.sortDefault,
                        currentSort,
                        tokens,
                      ),
                      _buildSortItem(
                        ProfileSortType.keepAlive,
                        keepAliveLabel,
                        currentSort,
                        tokens,
                      ),
                      _buildSortItem(
                        ProfileSortType.nickname,
                        l10n.sortNickname,
                        currentSort,
                        tokens,
                      ),
                      _buildSortItem(
                        ProfileSortType.country,
                        l10n.sortCountry,
                        currentSort,
                        tokens,
                      ),
                      _buildSortItem(
                        ProfileSortType.iccid,
                        l10n.sortIccid,
                        currentSort,
                        tokens,
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  PopupMenuItem<ProfileSortType> _buildSortItem(
    ProfileSortType value,
    String label,
    ProfileSortType currentSort,
    PilotThemeTokens tokens,
  ) {
    final isSelected = value == currentSort;
    return PopupMenuItem<ProfileSortType>(
      value: value,
      child: Row(
        children: [
          Icon(
            isSelected
                ? Icons.radio_button_checked_rounded
                : Icons.radio_button_off_rounded,
            size: 18,
            color: isSelected ? tokens.primary : tokens.textTertiary,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                color: isSelected ? tokens.primary : tokens.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Top Identity Pod inside the V3 Single-Card Context Drawer (`AdaptiveContextMenu`),
/// featuring `IsoCountryBadge`, display name, keep-alive/binding summary, and a
/// mechanical 1-tap ICCID tail keycap (`…XXXX`) with instant copied feedback.
class _ProfileMenuIdentityPod extends StatefulWidget {
  const _ProfileMenuIdentityPod({
    required this.profile,
    required this.onCopyIccid,
  });

  final EuiccProfile profile;
  final VoidCallback onCopyIccid;

  @override
  State<_ProfileMenuIdentityPod> createState() =>
      _ProfileMenuIdentityPodState();
}

class _ProfileMenuIdentityPodState extends State<_ProfileMenuIdentityPod> {
  bool _copied = false;
  Timer? _resetTimer;

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  void _handleCopy() {
    widget.onCopyIccid();
    setState(() => _copied = true);
    _resetTimer?.cancel();
    _resetTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final displayName = ProfileRedaction.displayName(widget.profile);
    final cleaned = IccidFormatter.forDisplay(
      ProfileRedaction.redactIccid(widget.profile.iccid),
    ).trim();
    final tail = cleaned.length > 4
        ? '…${cleaned.substring(cleaned.length - 4)}'
        : cleaned;
    final snap = CardLedgerService.badgeForIccid(widget.profile.iccid);
    final metaParts = <String>[
      if (widget.profile.enabled) (isZh ? '当前驻网' : 'Active'),
      if (snap.daysUntilExpiry != null)
        snap.daysUntilExpiry! < 0
            ? (isZh ? '保号过期 ${-snap.daysUntilExpiry!}d' : 'Expired')
            : (isZh
                  ? '保号剩 ${snap.daysUntilExpiry}d'
                  : 'Keep-alive ${snap.daysUntilExpiry}d'),
      if (snap.boundServiceCount > 0)
        isZh
            ? '已绑 ${snap.boundServiceCount} 项'
            : '${snap.boundServiceCount} bound',
    ];
    final subtitle = metaParts.isNotEmpty
        ? metaParts.join(' · ')
        : (ProfileRedaction.operatorSummary(widget.profile) ?? 'eSIM Profile');

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: tokens.recessedBayDecoration(radius: 13),
      child: Row(
        children: [
          IsoCountryBadge(
            isoCode: ProfileRedaction.countryCode(widget.profile),
            mcc: widget.profile.mcc,
            mnc: widget.profile.mnc,
            iccid: widget.profile.iccid,
            carrierHint:
                widget.profile.serviceProviderName ??
                widget.profile.displayName,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: tokens.textPrimary,
                    letterSpacing: -0.2,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tokens.tabularStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: tokens.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: _handleCopy,
              child: Container(
                constraints: const BoxConstraints(minHeight: 36),
                padding: const EdgeInsets.symmetric(
                  horizontal: 9,
                  vertical: 6,
                ),
                decoration: tokens.keycapDecoration(
                  radius: 8,
                  active: _copied,
                  accent: tokens.success,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _copied ? Icons.check_rounded : Icons.copy_rounded,
                      size: 13,
                      color: _copied ? tokens.success : tokens.primary,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      _copied ? (isZh ? '已复制' : 'Copied') : tail,
                      style: tokens.tabularStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: _copied ? tokens.success : tokens.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Cross-domain instant search matches across Dormant LPA Vault & Bound Services
/// shown whenever the user searches on the home profile matrix.
class _CrossDomainSearchMatchesCard extends StatefulWidget {
  const _CrossDomainSearchMatchesCard({
    required this.query,
    required this.onOpenVault,
    required this.onOpenBindings,
  });

  final String query;
  final VoidCallback onOpenVault;
  final VoidCallback onOpenBindings;

  @override
  State<_CrossDomainSearchMatchesCard> createState() =>
      _CrossDomainSearchMatchesCardState();
}

class _CrossDomainSearchMatchesCardState
    extends State<_CrossDomainSearchMatchesCard> {
  List<DormantEsimEntry> _vaultHits = const [];
  List<BoundServiceEntry> _bindingHits = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_queryCrossDomains());
  }

  @override
  void didUpdateWidget(covariant _CrossDomainSearchMatchesCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.query != widget.query) {
      unawaited(_queryCrossDomains());
    }
  }

  Future<void> _queryCrossDomains() async {
    final q = widget.query.trim().toLowerCase();
    if (q.isEmpty) {
      if (mounted) {
        setState(() {
          _vaultHits = const [];
          _bindingHits = const [];
        });
      }
      return;
    }
    try {
      final results = await Future.wait([
        CardVaultService().listEntries(status: DormantEsimEntry.statusDormant),
        CardLedgerService().listAllBindings(),
      ]);
      if (!mounted) return;
      final dormant = (results[0] as List<DormantEsimEntry>)
          .where(
            (e) =>
                e.nickname.toLowerCase().contains(q) ||
                e.smdpAddress.toLowerCase().contains(q) ||
                (e.carrierName?.toLowerCase().contains(q) ?? false) ||
                (e.countryCode?.toLowerCase().contains(q) ?? false),
          )
          .take(3)
          .toList(growable: false);
      final bindings = (results[1] as List<BoundServiceEntry>)
          .where(
            (b) =>
                b.serviceName.toLowerCase().contains(q) ||
                (b.accountHint?.toLowerCase().contains(q) ?? false) ||
                b.iccid.toLowerCase().contains(q),
          )
          .take(3)
          .toList(growable: false);
      setState(() {
        _vaultHits = dormant;
        _bindingHits = bindings;
      });
    } catch (_) {
      // Non-fatal in mock/unit-test environments without SQLite initialized.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_vaultHits.isEmpty && _bindingHits.isEmpty) {
      return const SizedBox.shrink();
    }
    final tokens = PilotThemeTokens.of(context);
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: tokens.elevatedCardDecoration(
        radius: tokens.mediumRadius + 2,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            isZh ? '跨囤卡库与服务绑定匹配' : 'Vault & Service Binding Matches',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              color: tokens.primary,
            ),
          ),
          const SizedBox(height: 8),
          for (final b in _bindingHits)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: widget.onOpenBindings,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: tokens.recessedBayDecoration(radius: 10),
                  child: Row(
                    children: [
                      Icon(Icons.link_rounded, size: 15, color: tokens.cyan),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${b.serviceName}${b.accountHint != null ? " (${b.accountHint})" : ""} · …${b.iccid.length > 4 ? b.iccid.substring(b.iccid.length - 4) : b.iccid}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: tokens.tabularStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: tokens.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        isZh ? '查看绑定 ›' : 'Bindings ›',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: tokens.primary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          for (final d in _vaultHits)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: widget.onOpenVault,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: tokens.recessedBayDecoration(radius: 10),
                  child: Row(
                    children: [
                      Icon(
                        Icons.inventory_2_outlined,
                        size: 15,
                        color: tokens.gold,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${d.nickname} · ${d.smdpAddress}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: tokens.tabularStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: tokens.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        isZh ? '去写卡 ›' : 'Vault ›',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: tokens.primary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
