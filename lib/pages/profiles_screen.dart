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
import '../services/remote_profile_controller.dart';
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

import '../utils/swallowed_error.dart';
import '../widgets/profiles_screen/profile_search_and_identity_widgets.dart';
export '../widgets/profiles_screen/profile_search_and_identity_widgets.dart'
    show ProfileSearchSortRow;

part 'profiles_screen_reader_and_sync.dart';
part 'profiles_screen_card_ops.dart';
part 'profiles_screen_menus_and_dialogs.dart';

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


final Logger _log = Logger('ProfilesScreen');

class _ProfilesScreenState extends State<ProfilesScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  bool _isPrompting = false;
  void _setScreenState([VoidCallback? fn]) => setState(fn ?? () {});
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
                CrossDomainSearchMatchesCard(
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
              child: CrossDomainSearchMatchesCard(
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
        final hasFloatingDock = MediaQuery.sizeOf(context).width < 840;
        final isWide = constraints.maxWidth >= 840;
        final useDualColumn = constraints.maxWidth >= 600;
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
                      child: Builder(
                        builder: (context) {
                          final showLoadingOverlay =
                              (_loading || _isListingProfiles) &&
                              _readers.isNotEmpty &&
                              !_isSwitching &&
                              !ProfilesScreen.isSwitchingGlobal;
                          return ClipRect(
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                ExcludeFocus(
                                  excluding: showLoadingOverlay,
                                  child: IgnorePointer(
                                    ignoring: showLoadingOverlay,
                                    child: RepaintBoundary(
                                      child: _buildReaderContent(
                                        context,
                                        useDualColumn,
                                        padding,
                                        paddingV,
                                        isLocked,
                                      ),
                                    ),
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
                                            isVisible: showLoadingOverlay,
                                            message: _operationLoadingMessage,
                                            isFetchingNotifications: isFetching,
                                            isProcessingNotifications:
                                                isProcessing,
                                            onCancel: _isConnecting
                                                ? () {
                                                    setState(() {
                                                      _loading = false;
                                                      _isListingProfiles =
                                                          false;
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
                          );
                        },
                      ),
                    ),
                  // Developer-only: leaving developer mode hides the console
                  // again even if it was switched on while in it.
                  if (AppSettings().developerModeEnabled &&
                      AppSettings().showLogConsole)
                    Builder(
                      builder: (context) {
                        final dockClearance = hasFloatingDock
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
