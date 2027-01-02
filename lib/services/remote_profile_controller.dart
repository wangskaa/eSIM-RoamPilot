import 'dart:async' show unawaited;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show PlatformException;
import 'package:logging/logging.dart';

import '../adapter/composite_adapter.dart';
import '../adapter/euicc_adapter.dart';
import '../adapter/omapi/omapi_safety.dart';
import '../adapter/se_hal_adapter.dart';
import '../logic/profile_manager.dart';
import '../models/euicc_profile.dart';
import '../plugins/build_plugin_registry.dart';
import '../services/network_status_service.dart';
import '../services/notification_service.dart';
import '../services/physical_sim_slot_service.dart';
import '../services/profile_metadata_service.dart';
import '../services/vowifi_platform_service.dart';
import '../settings/app_settings.dart';
import '../utils/apdu_exception.dart';
import '../utils/error_codes.dart';
import '../utils/foreground_card_session.dart';
import '../utils/profile_tag_utils.dart';
import '../utils/swallowed_error.dart';
import '../vowifi/reader_lease.dart';
import '../vowifi/session_owner.dart';
import 'transfer_downloader.dart';

class _LiveReaderSnapshot {
  const _LiveReaderSnapshot({
    this.profiles,
    this.resourceInfo,
    this.isEstkMax,
    required this.revision,
  });

  final List<RemoteProfileEntry>? profiles;
  final RemoteCardResourceInfo? resourceInfo;
  final bool? isEstkMax;
  final int revision;
}

enum _EstkSe1ProbeOutcome {
  supported,
  unsupported,
  inconclusive,
}
class RemoteProfileEntry {
  const RemoteProfileEntry({
    required this.iccid,
    required this.rawIccid,
    required this.alias,
    required this.enabled,
  });

  final String iccid;
  final String rawIccid;
  final String alias;
  final bool enabled;
}

class RemoteCardResourceInfo {
  const RemoteCardResourceInfo({
    this.eid,
    this.freeNonVolatileMemoryBytes,
    this.freeVolatileMemoryBytes,
  });

  final String? eid;
  final int? freeNonVolatileMemoryBytes;
  final int? freeVolatileMemoryBytes;

  Map<String, Object?> toJson() => {
    'eid': eid,
    'freeNonVolatileMemoryBytes': freeNonVolatileMemoryBytes,
    'freeVolatileMemoryBytes': freeVolatileMemoryBytes,
  };
}

class RemoteReaderEntry {
  const RemoteReaderEntry({
    required this.id,
    required this.name,
    required this.selected,
  });

  final String id;
  final String name;
  final bool selected;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'selected': selected,
  };
}

abstract interface class RemoteProfileControl {
  String? get selectedReaderId;
  int? get networkSlotIndex;
  Stream<NetworkStatusUpdate> get networkUpdates;
  Future<void> refreshNetworkStatus();
  Future<List<RemoteProfileEntry>> listProfiles();
  Future<void> enableProfile(String iccid);
  Future<String> downloadProfile(
    String activationCode, {
    String? confirmationCode,
    void Function(String message)? onStatus,
  });
  Future<void> deleteProfile(String iccid);
  Future<void> purgeSwitchNotifications();
  Future<RemoteCardResourceInfo> getCardResourceInfo() async =>
      const RemoteCardResourceInfo();
  Future<void> renameProfile(String iccid, String nickname) async =>
      throw UnsupportedError('renameProfile');
  Future<List<RemoteReaderEntry>> listReaders() async =>
      const <RemoteReaderEntry>[];
  Future<RemoteReaderEntry> selectReader(String selector) async =>
      throw UnsupportedError('selectReader');
  Future<bool> accelerateNetworkSearch() async => false;
  Future<VowifiStatus?> vowifiStatus() async => null;
  Future<VowifiStatus?> setVowifiEnabled(bool enabled) async => null;
  Future<VowifiStatus?> setVowifiMode(VowifiCallingMode mode) async => null;
  Future<VowifiStatus?> setVowifiRoamingEnabled(bool enabled) async => null;
  Future<bool> reloadVowifi() async => false;
}
class LpaRemoteProfileControl implements RemoteProfileControl {
  LpaRemoteProfileControl({
    Adapter? adapter,
    Future<List<ProfileMetadata>> Function()? metadataLoader,
  }) : _adapter = adapter ?? CompositeAdapter(),
       _metadataLoader = metadataLoader {
    _manager = ProfileManager(_adapter);
    for (final plugin in BuildPluginRegistry.createSessionPlugins()) {
      _manager.addSessionPlugin(plugin);
    }
  }

  static final Map<String, _LiveReaderSnapshot> _liveSnapshots =
      <String, _LiveReaderSnapshot>{};
  static int _snapshotRevisionCounter = 0;

  static String chipSlotForAid(String? aid) =>
      aid?.trim().toUpperCase() == _estkAidSe1 ? 'SE1' : 'SE0';

  static RemoteProfileEntry _toRemoteProfileStatic(EuiccProfile profile) =>
      RemoteProfileEntry(
        iccid: profile.iccid,
        rawIccid: profile.rawIccid,
        alias: profile.displayName,
        enabled: profile.enabled,
      );

  static List<RemoteProfileEntry> _overlayVerifiedVoWifiActiveCard(
    String readerId,
    String chipSlot,
    List<RemoteProfileEntry> entries,
  ) {
    if (chipSlot != 'SE0' || entries.isEmpty) return entries;
    final verified = VoWifiSessionOwner.instance.activeCardForReader(readerId);
    if (verified == null || !VoWifiSessionOwner.isLikelyIccid(verified.iccid)) {
      return entries;
    }
    final verifiedKey = VoWifiSessionOwner.canonicalIccid(verified.iccid);
    if (!entries.any(
      (e) => VoWifiSessionOwner.canonicalIccid(e.iccid) == verifiedKey,
    )) {
      return entries;
    }
    return entries
        .map(
          (e) => RemoteProfileEntry(
            iccid: e.iccid,
            rawIccid: e.rawIccid,
            alias: e.alias,
            enabled: VoWifiSessionOwner.canonicalIccid(e.iccid) == verifiedKey,
          ),
        )
        .toList(growable: false);
  }

  static void primeLiveReaderSnapshot({
    required String readerId,
    String? workingAid,
    List<EuiccProfile>? profiles,
    String? eid,
    int? freeNonVolatileMemoryBytes,
    int? freeVolatileMemoryBytes,
    bool? isEstkMax,
  }) {
    if (readerId.isEmpty) return;
    final chipSlot = chipSlotForAid(workingAid);
    final key = '$readerId|$chipSlot';
    final prev = _liveSnapshots[key];
    final mappedProfiles = profiles
        ?.map(_toRemoteProfileStatic)
        .toList(growable: false);
    final cleanEid = (eid != null && eid.isNotEmpty) ? eid : null;
    final mergedEid = cleanEid ?? prev?.resourceInfo?.eid;
    final mergedNvm =
        freeNonVolatileMemoryBytes ??
        prev?.resourceInfo?.freeNonVolatileMemoryBytes;
    final mergedRam =
        freeVolatileMemoryBytes ?? prev?.resourceInfo?.freeVolatileMemoryBytes;
    final hasResource =
        mergedEid != null || mergedNvm != null || mergedRam != null;
    _liveSnapshots[key] = _LiveReaderSnapshot(
      profiles: mappedProfiles ?? prev?.profiles,
      resourceInfo: hasResource
          ? RemoteCardResourceInfo(
              eid: mergedEid,
              freeNonVolatileMemoryBytes: mergedNvm,
              freeVolatileMemoryBytes: mergedRam,
            )
          : prev?.resourceInfo,
      isEstkMax: isEstkMax ?? prev?.isEstkMax,
      revision: ++_snapshotRevisionCounter,
    );
    if (cleanEid != null) {
      unawaited(AppSettings().savePersistedEid(key, cleanEid));
      if (chipSlot == 'SE0') {
        unawaited(AppSettings().savePersistedEid(readerId, cleanEid));
      }
    }
  }

  static int _primeSnapshotFromRemoteEntries({
    required String readerId,
    String? workingAid,
    List<RemoteProfileEntry>? profiles,
    RemoteCardResourceInfo? resourceInfo,
    bool? isEstkMax,
  }) {
    if (readerId.isEmpty) return _snapshotRevisionCounter;
    final chipSlot = chipSlotForAid(workingAid);
    final key = '$readerId|$chipSlot';
    final prev = _liveSnapshots[key];
    final cleanEid =
        (resourceInfo?.eid != null && resourceInfo!.eid!.isNotEmpty)
        ? resourceInfo.eid
        : null;
    final mergedEid = cleanEid ?? prev?.resourceInfo?.eid;
    final mergedNvm =
        resourceInfo?.freeNonVolatileMemoryBytes ??
        prev?.resourceInfo?.freeNonVolatileMemoryBytes;
    final mergedRam =
        resourceInfo?.freeVolatileMemoryBytes ??
        prev?.resourceInfo?.freeVolatileMemoryBytes;
    final hasResource =
        mergedEid != null || mergedNvm != null || mergedRam != null;
    final rev = ++_snapshotRevisionCounter;
    _liveSnapshots[key] = _LiveReaderSnapshot(
      profiles: profiles != null
          ? List<RemoteProfileEntry>.unmodifiable(profiles)
          : prev?.profiles,
      resourceInfo: hasResource
          ? RemoteCardResourceInfo(
              eid: mergedEid,
              freeNonVolatileMemoryBytes: mergedNvm,
              freeVolatileMemoryBytes: mergedRam,
            )
          : prev?.resourceInfo,
      isEstkMax: isEstkMax ?? prev?.isEstkMax,
      revision: rev,
    );
    if (cleanEid != null) {
      unawaited(AppSettings().savePersistedEid(key, cleanEid));
      if (chipSlot == 'SE0') {
        unawaited(AppSettings().savePersistedEid(readerId, cleanEid));
      }
    }
    return rev;
  }

  static void clearLiveReaderSnapshot(String readerId, {String? workingAid}) {
    if (readerId.isEmpty) return;
    if (workingAid != null) {
      _liveSnapshots.remove('$readerId|${chipSlotForAid(workingAid)}');
      return;
    }
    _liveSnapshots.remove('$readerId|SE0');
    _liveSnapshots.remove('$readerId|SE1');
  }

  @visibleForTesting
  static void clearAllLiveReaderSnapshots() {
    _liveSnapshots.clear();
  }

  static const Duration _postSwitchResetShieldDuration = Duration(seconds: 15);
  static const Duration _shortReaderDiscoveryCacheTtl = Duration(milliseconds: 1500);

  final Adapter _adapter;
  final Future<List<ProfileMetadata>> Function()? _metadataLoader;
  static final Logger _log = Logger('LpaRemoteProfileControl');
  late final ProfileManager _manager;
  final NetworkStatusService _networkStatus = const NetworkStatusService();
  final VowifiService _vowifi = const VowifiService();
  List<RemoteProfileEntry>? _cachedProfiles;
  RemoteCardResourceInfo? _cachedResourceInfo;
  String? _cachedReaderId;
  String? _cachedWorkingAid;
  DateTime? _profilesCachedAt;
  DateTime? _resourceCachedAt;
  int _cachedProfilesRevision = 0;
  int _cachedResourceRevision = 0;
  List<Reader>? _cachedAdapterReaders;
  DateTime? _adapterReadersCachedAt;
  final Map<String, DateTime> _postSwitchResetUntilByReader =
      <String, DateTime>{};
  final Map<String, String> _lastOpenedAidByReader = {};
  final Map<String, String> _lastOpenedAtrByReader = {};
  final Map<String, String> _lastOpenedEidByReader = {};
  final Map<String, String> _lastOpenedEidByReaderChip = {};
  final Map<String, bool> _estkSe1ProbeCache = {};
  @override
  String? get selectedReaderId => AppSettings().lastSelectedReader;

  @override
  int? get networkSlotIndex => _slotIndex(selectedReaderId);

  @override
  Stream<NetworkStatusUpdate> get networkUpdates => _networkStatus.updates;

  @override
  Future<void> refreshNetworkStatus() async {
    final update = await _networkStatus.refresh();
    if (update != null) _lastSubscriptions = update.subscriptions;
  }

  Future<NetworkStatusUpdate?> snapshotNetworkStatus() async {
    final update = await _networkStatus.snapshot();
    if (update != null) _lastSubscriptions = update.subscriptions;
    return update;
  }

  @override
  Future<bool> accelerateNetworkSearch() =>
      _networkStatus.accelerateNetworkSearch();

  @override
  Future<VowifiStatus?> vowifiStatus() =>
      _vowifi.status(subscriptionId: _vowifiSubscriptionId());

  @override
  Future<VowifiStatus?> setVowifiEnabled(bool enabled) {
    final subId = _vowifiSubscriptionId();
    if (subId == null) return Future<VowifiStatus?>.value(null);
    return _vowifi.setEnabled(subscriptionId: subId, enabled: enabled);
  }

  @override
  Future<VowifiStatus?> setVowifiMode(VowifiCallingMode mode) {
    final subId = _vowifiSubscriptionId();
    if (subId == null) return Future<VowifiStatus?>.value(null);
    return _vowifi.setMode(subscriptionId: subId, mode: mode);
  }

  @override
  Future<VowifiStatus?> setVowifiRoamingEnabled(bool enabled) {
    final subId = _vowifiSubscriptionId();
    if (subId == null) return Future<VowifiStatus?>.value(null);
    return _vowifi.setRoamingEnabled(subscriptionId: subId, enabled: enabled);
  }

  @override
  Future<bool> reloadVowifi() => _vowifi.reloadIms();

  /// The subscription the selected reader is serving.
  ///
  /// VoWiFi is a per-subscription setting, so writing it against the wrong
  /// subscription would silently configure the other SIM. The reader name
  /// carries the slot (`omapi:SIM2`), and the slot maps to the active
  /// subscription; when neither resolves there is no safe default, so the
  /// caller gets null rather than a guess.
  int? _vowifiSubscriptionId() {
    final slot = networkSlotIndex;
    if (slot != null) {
      for (final subscription in _lastSubscriptions) {
        if (subscription.slotIndex == slot) return subscription.subscriptionId;
      }
    }
    return _lastSubscriptions.length == 1
        ? _lastSubscriptions.single.subscriptionId
        : null;
  }

  List<NetworkStatusSubscription> _lastSubscriptions =
      const <NetworkStatusSubscription>[];
  int _ownForegroundHolds = 0;

  void _beginOwnForegroundSession() {
    _ownForegroundHolds++;
    ForegroundCardSession.begin();
  }

  void _endOwnForegroundSession() {
    if (_ownForegroundHolds > 0) _ownForegroundHolds--;
    ForegroundCardSession.end();
  }

  bool get _isHeldByExternalForegroundSession =>
      ForegroundCardSession.holdersCount > _ownForegroundHolds;

  bool _isLeasedByVoWifi([Reader? reader]) =>
      VoWifiReaderLease.isAdapterLeased(_adapter) ||
      (reader != null && VoWifiReaderLease.isAdapterLeased(reader.source));

  bool _isExclusivelyLockedByOther([Reader? reader]) =>
      _isHeldByExternalForegroundSession || _isLeasedByVoWifi(reader);

  bool _isInPostSwitchResetWindow([Reader? reader]) {
    final id = reader?.id ?? AppSettings().lastSelectedReader;
    if (id == null || id.isEmpty) return false;
    final until = _postSwitchResetUntilByReader[id];
    if (until == null) return false;
    if (DateTime.now().isBefore(until)) return true;
    _postSwitchResetUntilByReader.remove(id);
    return false;
  }

  bool _shouldAvoidBlockingOnReader([Reader? reader]) =>
      _isExclusivelyLockedByOther(reader) || _isInPostSwitchResetWindow(reader);

  void _recordOptimisticEnabledProfile({
    required String readerId,
    required String? workingAid,
    required List<RemoteProfileEntry> previousProfiles,
    required String enabledIccid,
  }) {
    final updated = previousProfiles
        .map(
          (p) => RemoteProfileEntry(
            iccid: p.iccid,
            rawIccid: p.rawIccid,
            alias: p.alias,
            enabled: p.iccid == enabledIccid,
          ),
        )
        .toList(growable: false);
    _cachedProfiles = updated;
    _cachedReaderId = readerId;
    _cachedWorkingAid = workingAid;
    _profilesCachedAt = DateTime.now();
    _postSwitchResetUntilByReader[readerId] = DateTime.now().add(
      _postSwitchResetShieldDuration,
    );
    if (identical(_adapter, CompositeAdapter())) {
      _cachedProfilesRevision = _primeSnapshotFromRemoteEntries(
        readerId: readerId,
        workingAid: workingAid,
        profiles: updated,
        resourceInfo: _cachedReaderId == readerId ? _cachedResourceInfo : null,
      );
    } else {
      _cachedProfilesRevision = _snapshotRevisionCounter;
    }
  }

  @override
  Future<List<RemoteProfileEntry>> listProfiles() async {
    late final Reader reader;
    late final bool avoidedBlocking;
    late final List<RemoteProfileEntry> profiles;
    try {
      reader = await _selectedReader();
      avoidedBlocking = _shouldAvoidBlockingOnReader(reader);
      profiles = await _readProfiles(reader);
    } catch (error) {
      if (_isTransientSwitchError(error)) {
        final fallbackReaderId =
            AppSettings().lastSelectedReader ?? _cachedReaderId;
        if (fallbackReaderId != null && fallbackReaderId.isNotEmpty) {
          final fallback = await _readKnownProfileFallbackForReaderId(
            fallbackReaderId,
          );
          if (fallback != null && fallback.isNotEmpty) {
            _log.info(
              'Serving cached/persisted profile snapshot for $fallbackReaderId '
              'while reader is transiently resetting: $error',
            );
            return fallback;
          }
        }
      }
      rethrow;
    }
    unawaited(
      PhysicalSimSlotService.instance.markReaderEuiccState(
        reader.id,
        isEuicc: true,
      ),
    );
    if (!avoidedBlocking) {
      final workingAid = _manager.getWorkingAid(reader.id)?.toUpperCase();
      _cachedProfiles = profiles;
      _cachedReaderId = reader.id;
      _cachedWorkingAid = workingAid;
      _profilesCachedAt = DateTime.now();
      if (identical(_adapter, CompositeAdapter())) {
        _cachedProfilesRevision = _primeSnapshotFromRemoteEntries(
          readerId: reader.id,
          workingAid: workingAid,
          profiles: profiles,
          resourceInfo: _cachedReaderId == reader.id ? _cachedResourceInfo : null,
        );
      } else {
        _cachedProfilesRevision = _snapshotRevisionCounter;
      }
    }
    return profiles;
  }
  @override
  Future<void> enableProfile(String iccid) async {
    if (_isExclusivelyLockedByOther()) {
      throw const ReaderBusyException();
    }
    _beginOwnForegroundSession();
    try {
      final reader = await _selectedReader();
      _syncEstkWorkingAidFromSettings(reader.id);
      final currentWorkingAid = _manager.getWorkingAid(reader.id)?.toUpperCase();
      final liveSnap =
          _liveSnapshots['${reader.id}|${chipSlotForAid(currentWorkingAid)}'];
      final now = DateTime.now();
      final profiles = (_cachedProfiles != null &&
              _cachedReaderId == reader.id &&
              (_adapter.connectedReader?.id == reader.id ||
                  _isInPostSwitchResetWindow(reader)) &&
              _cachedWorkingAid == currentWorkingAid &&
              _profilesCachedAt != null &&
              now.difference(_profilesCachedAt!) < const Duration(seconds: 15) &&
              (liveSnap == null ||
                  liveSnap.revision <= _cachedProfilesRevision))
          ? _cachedProfiles!
          : await _readProfiles(reader);
      final candidates = profiles.where((profile) => profile.iccid == iccid).toList();
      final target = candidates.isEmpty ? null : candidates.first;
      if (target == null) throw StateError('profile_not_found');
      if (target.enabled) return;

      _postSwitchResetUntilByReader.remove(reader.id);

      if (reader.source is SeHalAdapter) {
        await _adapter.runExclusive(() async {
          await _adapter.connect(reader);
          final updated = await _manager.switchHalProfileAndVerify(target.iccid, true);
          if (!updated.any((profile) => profile.iccid == target.iccid && profile.enabled)) {
            throw StateError('profile_enable_not_verified');
          }
        });
        _recordOptimisticEnabledProfile(
          readerId: reader.id,
          workingAid: currentWorkingAid,
          previousProfiles: profiles,
          enabledIccid: target.iccid,
        );
        return;
      }

      var commandConfirmedByCard = false;

      Future<void> submitEnable() async {
        var refreshRequested = false;
        await _adapter.runExclusive(() async {
          await _adapter.connect(reader);
          _syncEstkWorkingAidFromSettings(reader.id);
          var switchMarkerSet = false;
          try {
            await _adapter.setProfileSwitchInProgress(true);
            switchMarkerSet = true;
            final channel = await _openVerifiedSessionLocked(
              reader,
              allowFallbackOnUnsupported: false,
            );
            try {
              final isRefresh = await _manager.enableProfile(
                target.rawIccid,
                useChannel: channel,
                deferRefreshReopen: true,
              );
              commandConfirmedByCard = true;
              if (isRefresh) {
                refreshRequested = true;
              }
            } finally {
              try {
                await channel.closeImmediate();
              } catch (closeError) {
                if (isOmapiSessionCorruptedError(closeError)) rethrow;
              }
            }
          } finally {
            if (switchMarkerSet) {
              await _adapter.setProfileSwitchInProgress(false);
            }
          }
        });
        if (refreshRequested) {
          await _adapter.proactiveRefresh();
        }
      }

      try {
        await submitEnable();
        _recordOptimisticEnabledProfile(
          readerId: reader.id,
          workingAid: currentWorkingAid,
          previousProfiles: profiles,
          enabledIccid: target.iccid,
        );
        return;
      } catch (error) {
        if (commandConfirmedByCard && !isOmapiSessionCorruptedError(error)) {
          _recordOptimisticEnabledProfile(
            readerId: reader.id,
            workingAid: currentWorkingAid,
            previousProfiles: profiles,
            enabledIccid: target.iccid,
          );
          return;
        }
        if (!_isTransientSwitchError(error)) rethrow;
        // A profile switch power-cycles the SIM, so the SE service answers
        // "Secure Element is not present" for a while afterwards. A fixed 1.5s
        // pause is shorter than that window, so wait for the card itself.
        final recovered = await _waitForSecureElement(reader);
        if (!recovered) {
          throw AppException(
            AppErrorCode.ERROR_OMAPI_READER_NOT_AVAILABLE,
            message: 'The eUICC did not come back after the reset',
            originalError: error,
          );
        }
        try {
          await _adapter.reconnect();
        } catch (reconnectError) {
          if (!_isTransientSwitchError(reconnectError)) rethrow;
        }
        try {
          final current = await _readProfiles(reader, bypassResetShield: true);
          if (current.where((p) => p.iccid == target.iccid).firstOrNull?.enabled == true) {
            _recordOptimisticEnabledProfile(
              readerId: reader.id,
              workingAid: currentWorkingAid,
              previousProfiles: current,
              enabledIccid: target.iccid,
            );
            return;
          }
        } catch (readError) {
          if (!_isTransientSwitchError(readError)) rethrow;
        }
        try {
          await submitEnable();
        } catch (retryErr) {
          if (!commandConfirmedByCard || isOmapiSessionCorruptedError(retryErr)) {
            rethrow;
          }
        }
        _recordOptimisticEnabledProfile(
          readerId: reader.id,
          workingAid: currentWorkingAid,
          previousProfiles: profiles,
          enabledIccid: target.iccid,
        );
      }
    } finally {
      _endOwnForegroundSession();
    }
  }

  @override
  Future<String> downloadProfile(
    String activationCode, {
    String? confirmationCode,
    void Function(String message)? onStatus,
  }) async {
    if (_isHeldByExternalForegroundSession || _isLeasedByVoWifi()) {
      throw const ReaderBusyException();
    }
    _beginOwnForegroundSession();
    try {
      final reader = await _selectedReader();
      _syncEstkWorkingAidFromSettings(reader.id);
      final downloader = TransferDownloader(
        manager: _manager,
        adapter: _adapter,
        reader: reader,
      );
      final result = await downloader.downloadInstallEnable(
        activationCode: activationCode,
        confirmationCode: confirmationCode,
        enableAfterInstall: false,
        openSession: () => _openVerifiedSessionLocked(
          reader,
          allowFallbackOnUnsupported: false,
        ),
        onStatus: onStatus,
      );
      _cachedProfiles = null;
      _cachedResourceInfo = null;
      _resourceCachedAt = null;
      _postSwitchResetUntilByReader.remove(reader.id);
      clearLiveReaderSnapshot(
        reader.id,
        workingAid: _manager.getWorkingAid(reader.id),
      );
      return result.iccid ?? '';
    } finally {
      _endOwnForegroundSession();
    }
  }

  @override
  Future<void> deleteProfile(String iccid) async {
    if (_isHeldByExternalForegroundSession || _isLeasedByVoWifi()) {
      throw const ReaderBusyException();
    }
    _beginOwnForegroundSession();
    try {
      final reader = await _selectedReader();
      final profiles = await _readProfiles(reader, bypassResetShield: true);
      final target = profiles.where((p) => p.iccid == iccid).firstOrNull;
      if (target == null) throw StateError('profile_not_found');
      if (target.enabled) {
        throw StateError('cannot_delete_active_profile');
      }

      await _adapter.runExclusive(() async {
        await _adapter.connect(reader);
        final channel = await _openVerifiedSessionLocked(
          reader,
          allowFallbackOnUnsupported: false,
        );
        try {
          await _manager.deleteProfile(target.rawIccid, useChannel: channel);
          final settings = AppSettings();
          if (settings.notifProcessAfterDeletion &&
              settings.isAnyNotificationProcessingEnabled) {
            try {
              await NotificationService().processPendingNotifications(
                _manager,
                channel,
                readerName: reader.id,
                autoSendInstall: settings.notifAutoSendInstall,
                autoRemoveInstall: settings.notifAutoRemoveInstall,
                autoSendEnable: settings.notifAutoSendEnable,
                autoRemoveEnable: settings.notifAutoRemoveEnable,
                deleteWithoutSendingEnable: settings.notifDeleteWithoutSendingEnable,
                autoSendDisable: settings.notifAutoSendDisable,
                autoRemoveDisable: settings.notifAutoRemoveDisable,
                deleteWithoutSendingDisable: settings.notifDeleteWithoutSendingDisable,
                autoSendDelete: settings.notifAutoSendDelete,
                autoRemoveDelete: settings.notifAutoRemoveDelete,
              );
            } catch (e, st) {
              logSwallowed(_log, 'post-delete notification processing', e, st);
            }
          }
        } finally {
          try {
            await channel.closeImmediate();
          } catch (e, st) {
            logSwallowed(_log, 'deleteProfile channel close', e, st);
          }
        }
      });
      _cachedProfiles = null;
      _cachedResourceInfo = null;
      _resourceCachedAt = null;
      _postSwitchResetUntilByReader.remove(reader.id);
      clearLiveReaderSnapshot(
        reader.id,
        workingAid: _manager.getWorkingAid(reader.id),
      );
    } finally {
      _endOwnForegroundSession();
    }
  }

  @override
  Future<void> purgeSwitchNotifications() async {
    final settings = AppSettings();
    if (!settings.notifProcessAfterSwitch ||
        !settings.isAnyNotificationProcessingEnabled ||
        _shouldAvoidBlockingOnReader()) {
      return;
    }
    try {
      final reader = await _selectedReader();
      if (_shouldAvoidBlockingOnReader(reader)) {
        return;
      }
      await _adapter.runExclusive(() async {
        if (_shouldAvoidBlockingOnReader(reader)) return;
        await _adapter.connect(reader);
        final channel = await _openVerifiedSessionLocked(reader);
        try {
          await NotificationService().processPendingNotifications(
            _manager,
            channel,
            readerName: reader.id,
            autoSendInstall: settings.notifAutoSendInstall,
            autoRemoveInstall: settings.notifAutoRemoveInstall,
            autoSendEnable: settings.notifAutoSendEnable,
            autoRemoveEnable: settings.notifAutoRemoveEnable,
            deleteWithoutSendingEnable: settings.notifDeleteWithoutSendingEnable,
            autoSendDisable: settings.notifAutoSendDisable,
            autoRemoveDisable: settings.notifAutoRemoveDisable,
            deleteWithoutSendingDisable: settings.notifDeleteWithoutSendingDisable,
            autoSendDelete: settings.notifAutoSendDelete,
            autoRemoveDelete: settings.notifAutoRemoveDelete,
          );
        } finally {
          try {
            await channel.closeImmediate();
          } catch (e, st) {
            logSwallowed(_log, 'purgeSwitchNotifications channel close', e, st);
          }
        }
      });
    } catch (e, st) {
      logSwallowed(_log, 'purgeSwitchNotifications', e, st);
    }
  }

  @override
  Future<RemoteCardResourceInfo> getCardResourceInfo() async {
    try {
      final reader = await _selectedReader();
      _syncEstkWorkingAidFromSettings(reader.id);
      final currentWorkingAid = _manager.getWorkingAid(reader.id)?.toUpperCase();
      final chipSlot = chipSlotForAid(currentWorkingAid);
      final snap = _liveSnapshots['${reader.id}|$chipSlot'];
      final now = DateTime.now();
      if (_cachedResourceInfo != null &&
          _cachedReaderId == reader.id &&
          _cachedWorkingAid == currentWorkingAid &&
          _resourceCachedAt != null &&
          now.difference(_resourceCachedAt!) < const Duration(seconds: 30) &&
          (snap?.resourceInfo == null ||
              snap!.revision <= _cachedResourceRevision)) {
        return _cachedResourceInfo!;
      }
      if (_shouldAvoidBlockingOnReader(reader)) {
        final hasCached =
            _cachedResourceInfo != null &&
            _cachedReaderId == reader.id &&
            chipSlotForAid(_cachedWorkingAid) == chipSlot;
        if (snap?.resourceInfo != null &&
            (!hasCached || snap!.revision > _cachedResourceRevision)) {
          return snap!.resourceInfo!;
        }
        if (hasCached) {
          return _cachedResourceInfo!;
        }
        if (snap?.resourceInfo != null) return snap!.resourceInfo!;
        final fallbackEid = _resolveFallbackEid(reader, chipSlot);
        if (fallbackEid != null && fallbackEid.isNotEmpty) {
          return RemoteCardResourceInfo(eid: fallbackEid);
        }
        return const RemoteCardResourceInfo();
      }
      return await _adapter.runExclusive(() async {
        await _adapter.connect(reader);
        final channel = await _openVerifiedSessionLocked(reader);
        try {
          final info = await _readResourceInfoOnChannel(channel);
          final resolvedAid = _manager.getWorkingAid(reader.id)?.toUpperCase();
          _cachedResourceInfo = info;
          _cachedReaderId = reader.id;
          _cachedWorkingAid = resolvedAid;
          _resourceCachedAt = DateTime.now();
          if (identical(_adapter, CompositeAdapter())) {
            _cachedResourceRevision = _primeSnapshotFromRemoteEntries(
              readerId: reader.id,
              workingAid: resolvedAid,
              resourceInfo: info,
            );
          } else {
            _cachedResourceRevision = _snapshotRevisionCounter;
          }
          final openedAid = channel.aid?.toUpperCase();
          if (openedAid != null && openedAid.isNotEmpty) {
            _recordLastOpenedChannel(
              reader.id,
              aid: openedAid,
              eid: info.eid,
            );
          }
          return info;
        } finally {
          try {
            await channel.closeImmediate();
          } catch (e, st) {
            logSwallowed(_log, 'getCardResourceInfo channel close', e, st);
          }
        }
      });
    } catch (e, st) {
      logSwallowed(_log, 'getCardResourceInfo', e, st);
      return _cachedResourceInfo ?? const RemoteCardResourceInfo();
    }
  }

  @override
  Future<void> renameProfile(String iccid, String nickname) async {
    final trimmed = nickname.trim();
    if (trimmed.isEmpty) throw StateError('invalid_nickname');
    if (_isHeldByExternalForegroundSession || _isLeasedByVoWifi()) {
      throw const ReaderBusyException();
    }
    _beginOwnForegroundSession();
    try {
      final reader = await _selectedReader();
      await _adapter.runExclusive(() async {
        await _adapter.connect(reader);
        final channel = await _openVerifiedSessionLocked(
          reader,
          allowFallbackOnUnsupported: false,
        );
        try {
          final rawProfiles = await _manager.listProfiles(
            useChannel: channel,
            requireKnownState: true,
          );
          final target = rawProfiles.where((p) => p.iccid == iccid).firstOrNull;
          if (target == null) throw StateError('profile_not_found');
          final parsed = ProfileTagUtils.parse(target.nickname);
          final fullNickname = ProfileTagUtils.format(trimmed, parsed.tags);
          await _manager.renameProfile(
            target.iccid,
            fullNickname,
            useChannel: channel,
          );
          try {
            final metaService = await ProfileMetadataService.getInstance();
            final existing = await metaService.getProfile(target.iccid);
            if (existing != null) {
              await metaService.saveProfile(
                iccid: target.iccid,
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
                eid: existing.eid,
              );
            }
          } catch (e, st) {
            logSwallowed(_log, 'renameProfile metadata sync', e, st);
          }
        } finally {
          try {
            await channel.closeImmediate();
          } catch (e, st) {
            logSwallowed(_log, 'renameProfile channel close', e, st);
          }
        }
      });
      _cachedProfiles = null;
      _postSwitchResetUntilByReader.remove(reader.id);
      clearLiveReaderSnapshot(
        reader.id,
        workingAid: _manager.getWorkingAid(reader.id),
      );
    } finally {
      _endOwnForegroundSession();
    }
  }

  static const String _estkAidSe0 = 'A06573746B6D65FFFF4953442D522030';
  static const String _estkAidSe1 = 'A06573746B6D65FFFF4953442D522031';
  static const String _noAtrFallbackKey = '__NO_ATR__';

  void _clearCachedDataForReader(String readerId) {
    if (_cachedReaderId == readerId) {
      _cachedProfiles = null;
      _cachedResourceInfo = null;
      _cachedWorkingAid = null;
      _profilesCachedAt = null;
      _resourceCachedAt = null;
    }
  }

  void _invalidateLastOpenedCache(String readerId) {
    _lastOpenedAidByReader.remove(readerId);
    _lastOpenedAtrByReader.remove(readerId);
    _lastOpenedEidByReader.remove(readerId);
    _lastOpenedEidByReaderChip.remove('$readerId|SE0');
    _lastOpenedEidByReaderChip.remove('$readerId|SE1');
    _clearCachedDataForReader(readerId);
    clearLiveReaderSnapshot(readerId);
  }

  void _recordLastOpenedChannel(
    String readerId, {
    required String aid,
    String? eid,
  }) {
    final normalizedAid = aid.toUpperCase();
    final previousEid = _lastOpenedEidByReader[readerId]?.toUpperCase();
    _lastOpenedAidByReader[readerId] = normalizedAid;
    final liveAtr = (_adapter.connectedReader?.id == readerId
            ? _adapter.lastAtr
            : null)
        ?.toUpperCase();
    if (liveAtr != null && liveAtr.isNotEmpty) {
      _lastOpenedAtrByReader[readerId] = liveAtr;
    } else {
      _lastOpenedAtrByReader.remove(readerId);
    }
    final normalizedEid = eid?.toUpperCase();
    final chipKey = '$readerId|${chipSlotForAid(normalizedAid)}';
    if (normalizedEid != null && normalizedEid.isNotEmpty) {
      _lastOpenedEidByReader[readerId] = normalizedEid;
      _lastOpenedEidByReaderChip[chipKey] = normalizedEid;
      if (_adapter.connectedReader?.id == readerId) {
        _adapter.currentEid = normalizedEid;
      }
      if (previousEid != null &&
          previousEid.isNotEmpty &&
          previousEid != normalizedEid) {
        _estkSe1ProbeCache.removeWhere(
          (key, _) => key.startsWith('$readerId|'),
        );
      }
    } else {
      _lastOpenedEidByReader.remove(readerId);
      _lastOpenedEidByReaderChip.remove(chipKey);
    }
  }

  /// True when the connected reader's card identity changed or cannot be
  /// verified (for example, on ROMs that omit `session.atr`).
  bool _hasAtrChangedForReader(String readerId) {
    if (_adapter.connectedReader?.id != readerId) return false;
    final liveAtr = (_adapter.lastAtr ?? '').toUpperCase();
    final savedAtr = (_lastOpenedAtrByReader[readerId] ?? '').toUpperCase();
    if (liveAtr.isEmpty) {
      // Without a live ATR we cannot confirm whether the card in this slot was
      // hot-swapped (Adapter.currentEid is not cleared by disconnect()), so
      // force cache invalidation and re-probing.
      return true;
    }
    if (savedAtr.isNotEmpty && liveAtr != savedAtr) {
      return true;
    }
    if (savedAtr.isEmpty && _lastOpenedAidByReader.containsKey(readerId)) {
      return true;
    }
    final liveEid = (_adapter.currentEid ?? '').toUpperCase();
    final savedEid = (_lastOpenedEidByReader[readerId] ?? '').toUpperCase();
    return liveEid.isNotEmpty && savedEid.isNotEmpty && liveEid != savedEid;
  }

  String? _validLastOpenedAid(String readerId) {
    if (_hasAtrChangedForReader(readerId)) {
      _invalidateLastOpenedCache(readerId);
      return null;
    }
    return _lastOpenedAidByReader[readerId];
  }

  String? _syncEstkWorkingAidFromSettings(String readerId) {
    final connected = _adapter.connectedReader?.id == readerId;
    final liveAtr = connected ? (_adapter.lastAtr ?? '').toUpperCase() : '';
    final rememberedAtr = (_lastOpenedAtrByReader[readerId] ?? '').toUpperCase();
    final atr = liveAtr.isNotEmpty
        ? liveAtr
        : (!connected ? rememberedAtr : '');
    final atrKey = atr.isNotEmpty ? atr : _noAtrFallbackKey;
    final persisted =
        (AppSettings().getPreferredEstkAid(readerId, atrKey) ??
                (!connected && atrKey != _noAtrFallbackKey
                    ? AppSettings().getPreferredEstkAid(
                        readerId,
                        _noAtrFallbackKey,
                      )
                    : null))
            ?.toUpperCase();
    final currentWorking = _manager.getWorkingAid(readerId)?.toUpperCase();
    if (persisted != null &&
        (persisted == _estkAidSe0 || persisted == _estkAidSe1)) {
      final lastOpened = _validLastOpenedAid(readerId)?.toUpperCase();
      if (currentWorking != persisted ||
          (lastOpened != null && lastOpened != persisted)) {
        _manager.setWorkingAid(readerId, persisted);
        _lastOpenedAidByReader[readerId] = persisted;
        if (atr.isNotEmpty) {
          _lastOpenedAtrByReader[readerId] = atr;
        } else {
          _lastOpenedAtrByReader.remove(readerId);
        }
        _lastOpenedEidByReader.remove(readerId);
        _cachedProfiles = null;
        _cachedResourceInfo = null;
        _cachedWorkingAid = null;
        _profilesCachedAt = null;
        _resourceCachedAt = null;
      }
      return persisted;
    }
    if (connected && _hasAtrChangedForReader(readerId)) {
      _invalidateLastOpenedCache(readerId);
      if (currentWorking == _estkAidSe0 || currentWorking == _estkAidSe1) {
        _manager.clearWorkingAid(readerId);
      }
      return null;
    }
    if (currentWorking == _estkAidSe0 || currentWorking == _estkAidSe1) {
      return currentWorking;
    }
    return null;
  }

  Future<bool> _isEstkMaxByPluginOrSettings(String? eid, String? aid) async {
    final normalizedAid = aid?.toUpperCase();
    if (normalizedAid == _estkAidSe0 || normalizedAid == _estkAidSe1) {
      return true;
    }
    if (eid == null || eid.isEmpty) return false;
    if (AppSettings().isEstkMax(eid)) return true;
    for (final plugin in BuildPluginRegistry.createSessionPlugins()) {
      final caps = await plugin.probeReaderCapabilities(eid, aid);
      if (caps != null && caps['isEstkMax'] == true) {
        return true;
      }
    }
    return false;
  }

  static bool _isDefinitiveAidNotFoundError(Object error) {
    if (error is AppException) {
      if (error.code == AppErrorCode.ERROR_APPLICATION_NOT_FOUND ||
          error.code == AppErrorCode.ERROR_ESTK_MAX_NOT_FOUND ||
          error.code == AppErrorCode.ERROR_CARD_UNSUPPORTED) {
        return true;
      }
      final original = error.originalError;
      if (original is Object) {
        return _isDefinitiveAidNotFoundError(original);
      }
      return false;
    }
    if (error is ApduException) {
      return error.sw1 == 0x6A && (error.sw2 == 0x82 || error.sw2 == 0x81);
    }
    if (error is PlatformException) {
      final details = error.details;
      if (details is Map && details['reason'] == 'AID_NOT_FOUND') {
        return true;
      }
      if (error.code == 'CHANNEL_FAILED') {
        final msg = (error.message ?? '').toLowerCase();
        if (msg.contains('nosuchelement') ||
            msg.contains('no such element') ||
            msg.contains('application not found') ||
            msg.contains('applet not found') ||
            msg.contains('aid not found') ||
            msg.contains('6a82') ||
            msg.contains('6a81')) {
          return true;
        }
      }
      return false;
    }
    if (error is StateError) {
      final msg = error.message.toLowerCase();
      return msg == 'estk_chip_unavailable' ||
          msg.startsWith('no_matching_aid:');
    }
    return false;
  }

  Future<_EstkSe1ProbeOutcome> _probeEstkSe1Locked(
    Reader reader, {
    bool ensureConnected = true,
  }) async {
    if (ensureConnected || _adapter.connectedReader?.id != reader.id) {
      try {
        await _adapter.connect(reader);
      } catch (_) {
        return _EstkSe1ProbeOutcome.inconclusive;
      }
    }
    try {
      final probe = await _adapter.openChannel(aids: const [_estkAidSe1]);
      try {
        return probe.aid?.toUpperCase() == _estkAidSe1
            ? _EstkSe1ProbeOutcome.supported
            : _EstkSe1ProbeOutcome.unsupported;
      } finally {
        try {
          await probe.closeImmediate();
        } catch (e, st) { logSwallowed(_log, '_probeEstkSe1Locked', e, st); }
      }
    } catch (error) {
      return _isDefinitiveAidNotFoundError(error)
          ? _EstkSe1ProbeOutcome.unsupported
          : _EstkSe1ProbeOutcome.inconclusive;
    }
  }

  Future<bool> _detectEstkOnReader(
    Reader reader, {
    bool allowLiveProbeDuringReset = false,
  }) async {
    if (reader.source is SeHalAdapter) return false;
    if (reader.isEstkMax) return true;
    final avoidBlocking = allowLiveProbeDuringReset
        ? _isExclusivelyLockedByOther(reader)
        : _shouldAvoidBlockingOnReader(reader);
    if (avoidBlocking &&
        (_liveSnapshots['${reader.id}|SE0']?.isEstkMax == true ||
            _liveSnapshots['${reader.id}|SE1']?.isEstkMax == true)) {
      return true;
    }

    if (_adapter.connectedReader?.id != reader.id &&
        !avoidBlocking &&
        reader.id.toLowerCase().startsWith('omapi:')) {
      // Lightweight session connect for local built-in OMAPI slots when no
      // card transaction is running. Never auto-connect BLE or remote readers.
      try {
        await _adapter.runExclusive(() async {
          await _adapter.connect(reader);
        });
      } catch (e, st) { logSwallowed(_log, '_detectEstkOnReader', e, st); }
    }

    final connected = _adapter.connectedReader?.id == reader.id;
    final atr = connected ? (_adapter.lastAtr ?? '').toUpperCase() : '';
    final atrChanged = _hasAtrChangedForReader(reader.id);
    if (atr.contains('6573746B')) {
      return true;
    }

    final activeAid =
        (_validLastOpenedAid(reader.id) ??
                (connected && !atrChanged ? _adapter.connectedReader?.aid : null) ??
                (atrChanged ? null : _manager.getWorkingAid(reader.id)) ??
                '')
            .toUpperCase();
    if (activeAid == _estkAidSe0 || activeAid == _estkAidSe1) {
      return true;
    }

    final rememberedAtr = (_lastOpenedAtrByReader[reader.id] ?? '').toUpperCase();
    final lookupAtrKey = atr.isNotEmpty
        ? atr
        : (rememberedAtr.isNotEmpty ? rememberedAtr : _noAtrFallbackKey);
    final persistedAid =
        (AppSettings().getPreferredEstkAid(reader.id, lookupAtrKey) ??
                AppSettings().getPreferredEstkAid(reader.id, _noAtrFallbackKey))
            ?.toUpperCase();
    if (avoidBlocking &&
        (persistedAid == _estkAidSe0 || persistedAid == _estkAidSe1)) {
      return true;
    }

    final candidateEid = (atrChanged && !avoidBlocking)
        ? null
        : ((avoidBlocking
                  ? (_liveSnapshots['${reader.id}|SE0']?.resourceInfo?.eid ??
                        _liveSnapshots['${reader.id}|SE1']?.resourceInfo?.eid)
                  : null) ??
              (_cachedReaderId == reader.id ? _cachedResourceInfo?.eid : null) ??
              (connected ? _adapter.currentEid : null) ??
              reader.eid ??
              AppSettings().getPersistedEid(reader.id));
    if (await _isEstkMaxByPluginOrSettings(candidateEid, activeAid)) {
      return true;
    }

    // Some Android ROMs hide session.atr (empty) or ESTK MAX runs with a
    // standard/masked ATR that does not contain "estk". Probe SE1 AID once per
    // reader/ATR/EID when ATR is available; when ATR is empty, re-probe the
    // live card because ATR cannot detect hot-swaps.
    if (!avoidBlocking &&
        reader.id.toLowerCase().startsWith('omapi:')) {
      final canCacheInitialProbe = atr.isNotEmpty;
      final initialProbeKey = '${reader.id}|$atr|${candidateEid ?? ''}';
      if (canCacheInitialProbe) {
        final cachedProbe = _estkSe1ProbeCache[initialProbeKey];
        if (cachedProbe != null) return cachedProbe;
      }
      var probeOutcome = _EstkSe1ProbeOutcome.inconclusive;
      try {
        probeOutcome = await _adapter.runExclusive(
          () => _probeEstkSe1Locked(reader),
        );
      } catch (_) {
        probeOutcome = _EstkSe1ProbeOutcome.inconclusive;
      }
      final effectiveAtr =
          (_adapter.connectedReader?.id == reader.id ? _adapter.lastAtr : null)
              ?.toUpperCase() ??
          atr;
      final canCacheProbe = effectiveAtr.isNotEmpty;
      final probeKey = '${reader.id}|$effectiveAtr|${candidateEid ?? ''}';
      if (probeOutcome == _EstkSe1ProbeOutcome.supported) {
        if (canCacheProbe) {
          _estkSe1ProbeCache[probeKey] = true;
        }
        if (candidateEid != null && candidateEid.isNotEmpty) {
          await AppSettings().markAsEstkMax(candidateEid);
        }
        return true;
      }
      if (probeOutcome == _EstkSe1ProbeOutcome.unsupported) {
        if (canCacheProbe) {
          _estkSe1ProbeCache[probeKey] = false;
        }
        if (atrChanged || effectiveAtr.isEmpty) {
          final working = _manager.getWorkingAid(reader.id)?.toUpperCase();
          if (working == _estkAidSe0 || working == _estkAidSe1) {
            _manager.clearWorkingAid(reader.id);
          }
          if (effectiveAtr.isEmpty) {
            await AppSettings().clearPreferredEstkAid(
              reader.id,
              _noAtrFallbackKey,
            );
          }
        }
        return false;
      }
      // Transient communication failure (for example during SIM reset):
      // never cache a negative probe result and preserve any saved ESTK
      // selection so subsequent reads stay on the chosen chip and can retry.
      final atrKey = effectiveAtr.isNotEmpty ? effectiveAtr : _noAtrFallbackKey;
      final persisted = AppSettings()
          .getPreferredEstkAid(reader.id, atrKey)
          ?.toUpperCase();
      if (persisted == _estkAidSe0 || persisted == _estkAidSe1) {
        return true;
      }
      if (!atrChanged || effectiveAtr.isEmpty) {
        final working = _manager.getWorkingAid(reader.id)?.toUpperCase();
        if (working == _estkAidSe0 || working == _estkAidSe1) {
          return true;
        }
      }
      return false;
    }

    return false;
  }

  Future<RemoteReaderEntry> _selectEstkChip(
    Reader current, {
    required bool isSe1,
  }) async {
    if (_isExclusivelyLockedByOther(current)) {
      throw const ReaderBusyException();
    }
    final targetAid = isSe1 ? _estkAidSe1 : _estkAidSe0;
    final previousAid = _manager.getWorkingAid(current.id);
    _beginOwnForegroundSession();
    try {
      await _adapter.runExclusive(() async {
        await _adapter.connect(current);
        // Bind working AID AFTER connect() so it pairs with the reader's live
        // ATR even when the card uses a standard/masked ATR without "estk".
        _manager.setWorkingAid(current.id, targetAid);
        final channel = await _manager.openSession();
        try {
          final openedAid = channel.aid?.toUpperCase();
          if (openedAid != targetAid) {
            throw StateError('estk_chip_unavailable');
          }
          String? openedEid;
          try {
            openedEid = await _manager.getEid(useChannel: channel);
          } catch (e, st) { logSwallowed(_log, '_selectEstkChip', e, st); }
          _recordLastOpenedChannel(
            current.id,
            aid: targetAid,
            eid: openedEid,
          );
        } finally {
          try {
            await channel.closeImmediate();
          } catch (e, st) { logSwallowed(_log, '_selectEstkChip', e, st); }
        }
      });
    } catch (_) {
      if (previousAid != null) {
        _manager.setWorkingAid(current.id, previousAid);
      } else {
        _manager.clearWorkingAid(current.id);
      }
      _cachedProfiles = null;
      _cachedResourceInfo = null;
      _cachedWorkingAid = null;
      _profilesCachedAt = null;
      _resourceCachedAt = null;
      rethrow;
    } finally {
      _endOwnForegroundSession();
    }
    final atr = _adapter.connectedReader?.id == current.id
        ? _adapter.lastAtr
        : null;
    final atrKey = (atr != null && atr.isNotEmpty) ? atr : _noAtrFallbackKey;
    await AppSettings().setPreferredEstkAid(current.id, atrKey, targetAid);
    _cachedProfiles = null;
    _cachedResourceInfo = null;
    _cachedWorkingAid = null;
    _profilesCachedAt = null;
    _resourceCachedAt = null;
    _postSwitchResetUntilByReader.remove(current.id);
    return RemoteReaderEntry(
      id: isSe1 ? 'estk:SE1' : 'estk:SE0',
      name: isSe1 ? 'SE1 (副芯片)' : 'SE0 (主芯片)',
      selected: true,
    );
  }

  Future<List<Reader>> _listAdapterReaders({bool force = false}) async {
    final now = DateTime.now();
    if (!force &&
        _cachedAdapterReaders != null &&
        _cachedAdapterReaders!.isNotEmpty &&
        _adapterReadersCachedAt != null &&
        now.difference(_adapterReadersCachedAt!) <
            _shortReaderDiscoveryCacheTtl) {
      return _cachedAdapterReaders!;
    }
    final live = await _adapter.listReaders(force: true);
    if (live.isNotEmpty) {
      _cachedAdapterReaders = live;
      _adapterReadersCachedAt = DateTime.now();
      return live;
    }
    if (_cachedAdapterReaders != null &&
        _cachedAdapterReaders!.isNotEmpty &&
        _isInPostSwitchResetWindow()) {
      return _cachedAdapterReaders!;
    }
    _cachedAdapterReaders = live;
    _adapterReadersCachedAt = DateTime.now();
    return live;
  }

  @override
  Future<List<RemoteReaderEntry>> listReaders() async {
    final readers = await _listAdapterReaders();
    String? selectedId = AppSettings().lastSelectedReader;
    if ((selectedId == null || !readers.any((r) => r.id == selectedId)) &&
        readers.isNotEmpty) {
      try {
        final current = await _selectedReader();
        selectedId = current.id;
      } catch (e, st) {
        logSwallowed(_log, 'listReaders.selectedReader', e, st);
      }
    }
    final entries = readers
        .map(
          (r) => RemoteReaderEntry(
            id: r.id,
            name: r.name,
            selected: r.id == selectedId,
          ),
        )
        .toList();
    final selectedReader = selectedId == null
        ? null
        : readers.where((r) => r.id == selectedId).firstOrNull;
    if (selectedReader != null && await _detectEstkOnReader(selectedReader)) {
      final syncedAid = _syncEstkWorkingAidFromSettings(selectedReader.id);
      final connectedAid =
          (_validLastOpenedAid(selectedReader.id) ??
                  (_adapter.connectedReader?.id == selectedReader.id
                      ? _adapter.connectedReader?.aid
                      : null))
              ?.toUpperCase();
      final workingAid =
          (syncedAid ??
                  ((connectedAid == _estkAidSe0 || connectedAid == _estkAidSe1)
                      ? connectedAid
                      : null) ??
                  _estkAidSe0)
              .toUpperCase();
      entries.add(
        RemoteReaderEntry(
          id: 'estk:SE0',
          name: 'SE0 (主芯片)',
          selected: workingAid == _estkAidSe0,
        ),
      );
      entries.add(
        RemoteReaderEntry(
          id: 'estk:SE1',
          name: 'SE1 (副芯片)',
          selected: workingAid == _estkAidSe1,
        ),
      );
    }
    return entries;
  }

  @override
  Future<RemoteReaderEntry> selectReader(String selector) async {
    final normalized = selector.trim();
    if (normalized.isEmpty) throw StateError('reader_not_found');
    final lower = normalized.toLowerCase();
    if (lower == 'estk:se0' ||
        lower == 'se0' ||
        lower == 'estk:se1' ||
        lower == 'se1') {
      final current = await _selectedReader();
      if (!await _detectEstkOnReader(
        current,
        allowLiveProbeDuringReset: true,
      )) {
        throw StateError('reader_not_found');
      }
      return _selectEstkChip(current, isSe1: lower.endsWith('se1'));
    }
    final readers = await _listAdapterReaders(force: true);
    if (readers.isEmpty) throw StateError('selected_reader_unavailable');
    Reader? matched;
    final index = int.tryParse(normalized);
    if (index != null) {
      if (index >= 1 && index <= readers.length) {
        matched = readers[index - 1];
      } else if (index == readers.length + 1 || index == readers.length + 2) {
        final current = await _selectedReader();
        if (await _detectEstkOnReader(
          current,
          allowLiveProbeDuringReset: true,
        )) {
          return _selectEstkChip(current, isSe1: index == readers.length + 2);
        }
      }
    }
    matched ??= readers
        .where((r) => r.id.toLowerCase() == normalized.toLowerCase())
        .firstOrNull;
    matched ??= readers
        .where(
          (r) =>
              r.id.toLowerCase().contains(normalized.toLowerCase()) ||
              r.name.toLowerCase().contains(normalized.toLowerCase()),
        )
        .firstOrNull;
    if (matched == null) throw StateError('reader_not_found');
    await AppSettings().setLastSelectedReader(matched.id);
    _cachedProfiles = null;
    _cachedResourceInfo = null;
    _cachedReaderId = null;
    _cachedWorkingAid = null;
    _profilesCachedAt = null;
    _resourceCachedAt = null;
    _cachedAdapterReaders = null;
    _adapterReadersCachedAt = null;
    _postSwitchResetUntilByReader.remove(matched.id);
    try {
      await _networkStatus.refresh();
    } catch (e, st) {
      logSwallowed(_log, 'selectReader network refresh', e, st);
    }
    return RemoteReaderEntry(
      id: matched.id,
      name: matched.name,
      selected: true,
    );
  }

  Future<Reader> _selectedReader() async {
    final readerId = AppSettings().lastSelectedReader;
    var readers = await _listAdapterReaders();
    if (readerId != null && readerId.isNotEmpty) {
      var matches = readers.where((reader) => reader.id == readerId).toList();
      if (matches.length == 1) return matches.single;
      readers = await _listAdapterReaders(force: true);
      matches = readers.where((reader) => reader.id == readerId).toList();
      if (matches.length == 1) return matches.single;
      // Never silently hijack an explicitly selected slot onto a different
      // physical slot (e.g. non-eUICC SIM 1 while eUICC SIM 2 is resetting).
      throw AppException(
        AppErrorCode.ERROR_OMAPI_READER_NOT_AVAILABLE,
        message:
            'Selected reader $readerId did not answer; the SIM may still be resetting',
      );
    }
    final knownEuicc = readers.where((r) {
      final idx = _slotIndex(r.id);
      return idx != null && PhysicalSimSlotService.instance.isKnownEuiccSlot(idx);
    }).toList();
    if (knownEuicc.isNotEmpty) {
      final r = knownEuicc.first;
      await AppSettings().setLastSelectedReader(r.id);
      return r;
    }
    final sim2 = readers.where((r) => r.id.toLowerCase().contains('sim2') || r.name.toLowerCase().contains('sim 2')).toList();
    if (sim2.isNotEmpty) {
      final r = sim2.first;
      await AppSettings().setLastSelectedReader(r.id);
      return r;
    }
    if (readers.isNotEmpty) {
      final r = readers.first;
      await AppSettings().setLastSelectedReader(r.id);
      return r;
    }
    // The eUICC is briefly absent while the SIM resets after a profile switch.
    // A StateError here is not retryable, so the revert path would give up
    // immediately; a reader-unavailable AppException is classified transient.
    throw AppException(
      AppErrorCode.ERROR_OMAPI_READER_NOT_AVAILABLE,
      message: 'No reader answered; the SIM may still be resetting',
    );
  }

  Future<RemoteCardResourceInfo> _readResourceInfoOnChannel(Channel channel) async {
    String? eid;
    int? freeNvm;
    int? freeRam;
    try {
      eid = await _manager.getEid(useChannel: channel);
    } catch (e, st) { logSwallowed(_log, '_readResourceInfoOnChannel', e, st); }
    try {
      final info2 = await _manager.getEuiccInfo2(useChannel: channel);
      freeNvm = info2.extCardResource?.freeNonVolatileMemory;
      freeRam = info2.extCardResource?.freeVolatileMemory;
    } catch (e, st) { logSwallowed(_log, '_readResourceInfoOnChannel', e, st); }
    return RemoteCardResourceInfo(
      eid: eid,
      freeNonVolatileMemoryBytes: freeNvm,
      freeVolatileMemoryBytes: freeRam,
    );
  }

  Future<Channel> _openVerifiedSessionLocked(
    Reader reader, {
    bool allowFallbackOnUnsupported = true,
  }) async {
    final desiredAid = _syncEstkWorkingAidFromSettings(reader.id)
        ?.toUpperCase();
    final liveAtr = (_adapter.lastAtr ?? '').toUpperCase();
    final channel = await _manager.openSession();
    final openedAid = channel.aid?.toUpperCase();

    if (desiredAid != _estkAidSe1 || openedAid == _estkAidSe1) {
      return channel;
    }

    // openSession() fell back away from the selected SE1 chip (typically to
    // standard ISD-R, which exposes SE0). Never operate on SE0 while SE1 is
    // selected: probe SE1 explicitly to distinguish hot-swap from transient
    // unavailability.
    try {
      await channel.closeImmediate();
    } catch (e, st) { logSwallowed(_log, '_openVerifiedSessionLocked', e, st); }

    final outcome = await _probeEstkSe1Locked(
      reader,
      ensureConnected: false,
    );
    if (outcome == _EstkSe1ProbeOutcome.unsupported) {
      _manager.clearWorkingAid(reader.id);
      if (liveAtr.isEmpty) {
        await AppSettings().clearPreferredEstkAid(
          reader.id,
          _noAtrFallbackKey,
        );
      } else {
        await AppSettings().clearPreferredEstkAid(reader.id, liveAtr);
      }
      if (!allowFallbackOnUnsupported) {
        throw AppException(
          AppErrorCode.ERROR_ESTK_MAX_NOT_FOUND,
          message: 'Selected SE1 chip is not available on this card',
        );
      }
      return _manager.openSession();
    }
    if (outcome == _EstkSe1ProbeOutcome.supported) {
      _manager.setWorkingAid(reader.id, _estkAidSe1);
      final se1Channel = await _adapter.openChannel(
        aids: const [_estkAidSe1],
      );
      if (se1Channel.aid?.toUpperCase() != _estkAidSe1) {
        try {
          await se1Channel.closeImmediate();
        } catch (e, st) { logSwallowed(_log, '_openVerifiedSessionLocked', e, st); }
        throw AppException(
          AppErrorCode.ERROR_OMAPI_CHANNEL_OPEN_FAILED,
          message: 'Selected SE1 chip channel did not open SE1',
        );
      }
      reader.aid = _estkAidSe1;
      _adapter.updateConnectedReader(reader);
      return se1Channel;
    }
    // SE1 is still transiently unavailable: keep SE1 selected and report a
    // retryable error instead of falling back to SE0.
    _manager.setWorkingAid(reader.id, _estkAidSe1);
    throw AppException(
      AppErrorCode.ERROR_OMAPI_CHANNEL_OPEN_FAILED,
      message: 'Selected SE1 chip is temporarily unavailable',
    );
  }

  String? _resolveFallbackEidByReaderId(
    String readerId,
    String chipSlot, {
    Reader? reader,
  }) {
    final snapEid = _liveSnapshots['$readerId|$chipSlot']?.resourceInfo?.eid;
    if (snapEid != null && snapEid.isNotEmpty) return snapEid;
    final slotPersisted = AppSettings().getPersistedEid('$readerId|$chipSlot');
    if (slotPersisted != null && slotPersisted.isNotEmpty) return slotPersisted;
    final lastOpenedChipEid = _lastOpenedEidByReaderChip['$readerId|$chipSlot'];
    if (lastOpenedChipEid != null && lastOpenedChipEid.isNotEmpty) {
      return lastOpenedChipEid;
    }
    if (chipSlot == 'SE1') return null;
    if (reader?.eid != null &&
        reader!.eid!.isNotEmpty &&
        chipSlotForAid(reader.aid) == 'SE0') {
      return reader.eid;
    }
    return AppSettings().getPersistedEid(readerId);
  }

  String? _resolveFallbackEid(Reader reader, String chipSlot) =>
      _resolveFallbackEidByReaderId(reader.id, chipSlot, reader: reader);

  Future<List<RemoteProfileEntry>?> _readPersistedMetadataFallbackById(
    String readerId,
    String chipSlot, {
    Reader? reader,
  }) async {
    final activeCard = chipSlot == 'SE0'
        ? VoWifiSessionOwner.instance.activeCardForReader(readerId)
        : null;
    var candidateEid = _resolveFallbackEidByReaderId(
      readerId,
      chipSlot,
      reader: reader,
    );
    if ((candidateEid == null || candidateEid.isEmpty) && activeCard == null) {
      return null;
    }
    try {
      final loader = _metadataLoader;
      final allMeta = loader != null
          ? await loader()
          : await (await ProfileMetadataService.getInstance()).getAllProfiles();
      if ((candidateEid == null || candidateEid.isEmpty) && activeCard != null) {
        final verifiedKey = VoWifiSessionOwner.canonicalIccid(activeCard.iccid);
        candidateEid = allMeta
            .where(
              (m) =>
                  VoWifiSessionOwner.canonicalIccid(m.iccid) == verifiedKey &&
                  m.eid != null &&
                  m.eid!.isNotEmpty,
            )
            .map((m) => m.eid)
            .firstOrNull;
      }
      if (candidateEid == null || candidateEid.isEmpty) return null;
      final targetEidUpper = candidateEid.toUpperCase();
      final matched = allMeta
          .where((m) => (m.eid ?? '').toUpperCase() == targetEidUpper)
          .toList(growable: false);
      if (matched.isEmpty) return null;
      final verifiedActiveKey =
          (activeCard != null && VoWifiSessionOwner.isLikelyIccid(activeCard.iccid))
          ? VoWifiSessionOwner.canonicalIccid(activeCard.iccid)
          : null;
      final hasVerifiedInMatched =
          verifiedActiveKey != null &&
          matched.any(
            (m) =>
                VoWifiSessionOwner.canonicalIccid(m.iccid) == verifiedActiveKey,
          );
      return matched
          .map(
            (m) => RemoteProfileEntry(
              iccid: m.iccid,
              rawIccid: m.iccid,
              alias: m.displayName,
              enabled: hasVerifiedInMatched
                  ? VoWifiSessionOwner.canonicalIccid(m.iccid) ==
                        verifiedActiveKey
                  : (m.enabled == true),
            ),
          )
          .toList(growable: false);
    } catch (e, st) {
      logSwallowed(_log, '_readPersistedMetadataFallback', e, st);
      return null;
    }
  }

  Future<List<RemoteProfileEntry>?> _readPersistedMetadataFallback(
    Reader reader,
    String chipSlot,
  ) => _readPersistedMetadataFallbackById(reader.id, chipSlot, reader: reader);

  Future<List<RemoteProfileEntry>?> _readKnownProfileFallbackForReaderId(
    String readerId, {
    Reader? reader,
  }) async {
    _syncEstkWorkingAidFromSettings(readerId);
    final currentWorkingAid = _manager.getWorkingAid(readerId)?.toUpperCase();
    final chipSlot = chipSlotForAid(currentWorkingAid);
    final snap = _liveSnapshots['$readerId|$chipSlot'];
    final hasCached =
        _cachedProfiles != null &&
        _cachedReaderId == readerId &&
        chipSlotForAid(_cachedWorkingAid) == chipSlot;
    if (snap?.profiles != null &&
        (!hasCached || snap!.revision > _cachedProfilesRevision)) {
      return _overlayVerifiedVoWifiActiveCard(
        readerId,
        chipSlot,
        snap!.profiles!,
      );
    }
    if (hasCached) {
      return _overlayVerifiedVoWifiActiveCard(
        readerId,
        chipSlot,
        _cachedProfiles!,
      );
    }
    if (snap?.profiles != null) {
      return _overlayVerifiedVoWifiActiveCard(
        readerId,
        chipSlot,
        snap!.profiles!,
      );
    }
    final syncedOwnerProfiles = VoWifiSessionOwner.instance
        .syncedProfilesForReader(readerId, workingAid: currentWorkingAid);
    if (syncedOwnerProfiles != null && syncedOwnerProfiles.isNotEmpty) {
      return syncedOwnerProfiles
          .map(
            (p) => RemoteProfileEntry(
              iccid: p.iccid,
              rawIccid: p.iccid,
              alias: p.alias.trim().isEmpty ? 'Unknown Profile' : p.alias,
              enabled: p.enabled,
            ),
          )
          .toList(growable: false);
    }
    return _readPersistedMetadataFallbackById(
      readerId,
      chipSlot,
      reader: reader,
    );
  }

  Future<List<RemoteProfileEntry>> _readProfiles(
    Reader reader, {
    bool bypassResetShield = false,
  }) async {
    _syncEstkWorkingAidFromSettings(reader.id);
    final avoidTouch = bypassResetShield
        ? _isExclusivelyLockedByOther(reader)
        : _shouldAvoidBlockingOnReader(reader);
    if (avoidTouch) {
      final currentWorkingAid = _manager.getWorkingAid(reader.id)?.toUpperCase();
      final chipSlot = chipSlotForAid(currentWorkingAid);
      final snap = _liveSnapshots['${reader.id}|$chipSlot'];
      final hasCached =
          _cachedProfiles != null &&
          _cachedReaderId == reader.id &&
          chipSlotForAid(_cachedWorkingAid) == chipSlot;
      if (snap?.profiles != null &&
          (!hasCached || snap!.revision > _cachedProfilesRevision)) {
        return _overlayVerifiedVoWifiActiveCard(
          reader.id,
          chipSlot,
          snap!.profiles!,
        );
      }
      if (hasCached) {
        return _overlayVerifiedVoWifiActiveCard(
          reader.id,
          chipSlot,
          _cachedProfiles!,
        );
      }
      if (snap?.profiles != null) {
        return _overlayVerifiedVoWifiActiveCard(
          reader.id,
          chipSlot,
          snap!.profiles!,
        );
      }
      final syncedOwnerProfiles = VoWifiSessionOwner.instance
          .syncedProfilesForReader(reader.id, workingAid: currentWorkingAid);
      if (syncedOwnerProfiles != null && syncedOwnerProfiles.isNotEmpty) {
        return syncedOwnerProfiles
            .map(
              (p) => RemoteProfileEntry(
                iccid: p.iccid,
                rawIccid: p.iccid,
                alias: p.alias.trim().isEmpty ? 'Unknown Profile' : p.alias,
                enabled: p.enabled,
              ),
            )
            .toList(growable: false);
      }
      final persisted = await _readPersistedMetadataFallback(reader, chipSlot);
      if (persisted != null && persisted.isNotEmpty) {
        return persisted;
      }
      if (_isExclusivelyLockedByOther(reader)) {
        throw const ReaderBusyException();
      }
    }
    return _adapter.runExclusive(() async {
      await _adapter.connect(reader);
      final channel = await _openVerifiedSessionLocked(reader);
      final liveAtr = (_adapter.lastAtr ?? '').toUpperCase();
      final openedAid = channel.aid?.toUpperCase();
      final isEstkAid =
          openedAid == _estkAidSe0 || openedAid == _estkAidSe1;
      late final List<RemoteProfileEntry> result;
      try {
        final profiles = await _manager.listProfiles(
          useChannel: channel,
          requireKnownState: true,
        );
        _cachedResourceInfo = await _readResourceInfoOnChannel(channel);
        _cachedReaderId = reader.id;
        _resourceCachedAt = DateTime.now();
        final eid = _cachedResourceInfo?.eid;
        if (openedAid != null && openedAid.isNotEmpty) {
          _recordLastOpenedChannel(reader.id, aid: openedAid, eid: eid);
        }
        if (eid != null && eid.isNotEmpty && openedAid == _estkAidSe1) {
          await AppSettings().markAsEstkMax(eid);
        }
        result = profiles.map(_toRemoteProfile).toList(growable: false);
        if (identical(_adapter, CompositeAdapter())) {
          final rev = _primeSnapshotFromRemoteEntries(
            readerId: reader.id,
            workingAid:
                _manager.getWorkingAid(reader.id)?.toUpperCase() ?? openedAid,
            profiles: result,
            resourceInfo: _cachedResourceInfo,
            isEstkMax: isEstkAid ? true : null,
          );
          _cachedProfilesRevision = rev;
          _cachedResourceRevision = rev;
        } else {
          _cachedProfilesRevision = _snapshotRevisionCounter;
          _cachedResourceRevision = _snapshotRevisionCounter;
        }
      } finally {
        try {
          await channel.closeImmediate();
        } catch (e, st) {
          logSwallowed(_log, '_readProfiles channel.close', e, st);
        }
      }
      if (!isEstkAid && liveAtr.isEmpty) {
        final savedNoAtrAid = AppSettings()
            .getPreferredEstkAid(reader.id, _noAtrFallbackKey)
            ?.toUpperCase();
        if (savedNoAtrAid == _estkAidSe0 || savedNoAtrAid == _estkAidSe1) {
          final outcome = await _probeEstkSe1Locked(
            reader,
            ensureConnected: false,
          );
          if (outcome == _EstkSe1ProbeOutcome.unsupported) {
            await AppSettings().clearPreferredEstkAid(
              reader.id,
              _noAtrFallbackKey,
            );
          }
        }
      }
      return result;
    });
  }

  RemoteProfileEntry _toRemoteProfile(EuiccProfile profile) => RemoteProfileEntry(
    iccid: profile.iccid,
    rawIccid: profile.rawIccid,
    alias: profile.displayName,
    enabled: profile.enabled,
  );

  bool _isTransientSwitchError(Object error) =>
      isTransientProfileSwitchError(error) ||
      (error is AppException &&
          error.code == AppErrorCode.ERROR_CARD_NOT_PRESENT) ||
      (error is PlatformException && error.code == 'NO_CARD');

  /// Blocks until the eUICC answers again, or [timeout] elapses.
  ///
  /// Switching a profile resets the SIM, and the platform reports
  /// `CONNECTION_FAILED: Secure Element is not present` until the card is
  /// re-enumerated. Retrying before that only burns attempts, so this waits for
  /// the card instead of guessing a fixed delay.
  Future<bool> _waitForSecureElement(
    Reader reader, {
    Duration timeout = const Duration(seconds: 35),
  }) async {
    final deadline = DateTime.now().add(timeout);
    var first = true;
    while (DateTime.now().isBefore(deadline)) {
      try {
        await _adapter.runExclusive(() async {
          // connect() short-circuits while the adapter still believes it is
          // attached, which is exactly the state a mid-transaction failure
          // leaves behind, so drop the cached session before probing.
          if (first) {
            try {
              await _adapter.disconnect();
            } catch (e, st) { logSwallowed(_log, '_waitForSecureElement', e, st); }
          }
          await _adapter.connect(reader);
        });
        return true;
      } catch (error) {
        first = false;
        if (!_isTransientSwitchError(error)) return false;
        await Future<void>.delayed(const Duration(milliseconds: 900));
      }
    }
    return false;
  }
  static int? _slotIndex(String? readerId) {
    if (readerId == null) return null;
    final match = RegExp(r'(?:SIM|slot)[^0-9]*([1-9][0-9]*)', caseSensitive: false)
        .firstMatch(readerId);
    final slot = int.tryParse(match?.group(1) ?? '');
    return slot == null ? null : slot - 1;
  }
}
