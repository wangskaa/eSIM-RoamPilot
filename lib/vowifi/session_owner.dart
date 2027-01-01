import 'dart:async';
import 'package:flutter/widgets.dart';
import '../adapter/euicc_adapter.dart';
import 'vowifi_service.dart';

/// Owns the single native engine independently of any navigation route.
/// An active SIM bridge must never be replaced by opening another page.
class VoWifiSessionOwner extends ChangeNotifier with WidgetsBindingObserver {
  VoWifiSessionOwner._({this.createService}) {
    WidgetsBinding.instance.addObserver(this);
  }
  @visibleForTesting
  factory VoWifiSessionOwner.forTesting({
    required VoWifiService Function(Adapter, Reader, String?) createService,
  }) => VoWifiSessionOwner._(createService: createService);

  final VoWifiService Function(Adapter, Reader, String?)? createService;
  static final instance = VoWifiSessionOwner._();
  VoWifiService? _service;
  VoWifiService? get service => _service;
  VoWifiService? get activeService =>
      _service != null && (_service!.active || _service!.busy)
      ? _service
      : null;
  Timer? _poll;
  bool _foreground = _isLifecycleForeground(
    WidgetsBinding.instance.lifecycleState,
  );
  bool _refreshing = false;
  final Map<String, ({String iccid, String alias})> _activeCardsByReader = {};
  final Map<String, String> _aliasesByCanonicalIccid = {};
  final Map<String, List<({String iccid, String alias, bool enabled})>>
  _syncedProfilesByReaderChip = {};

  static String _chipSlotForAid(String? aid) =>
      aid?.trim().toUpperCase() == 'A06573746B6D65FFFF4953442D522031'
      ? 'SE1'
      : 'SE0';

  static bool _isLifecycleForeground(AppLifecycleState? state) =>
      state == null ||
      state == AppLifecycleState.resumed ||
      state == AppLifecycleState.inactive;

  static String canonicalIccid(String iccid) {
    final norm = iccid.replaceAll(RegExp(r'[\s-]'), '').toUpperCase();
    return norm.endsWith('F') ? norm.substring(0, norm.length - 1) : norm;
  }

  static bool isLikelyIccid(String? value) {
    if (value == null) return false;
    final norm = value.replaceAll(RegExp(r'[\s-]'), '').toUpperCase();
    return RegExp(r'^\d{18,20}F?$').hasMatch(norm);
  }

  ({String iccid, String alias})? activeCardForReader(String? readerId) {
    if (readerId == null || readerId.isEmpty) return null;
    return _activeCardsByReader[readerId];
  }

  String? aliasForIccid(String? iccid) {
    if (iccid == null || iccid.trim().isEmpty) return null;
    final key = canonicalIccid(iccid);
    if (key.isEmpty) return null;
    return _aliasesByCanonicalIccid[key];
  }

  List<({String iccid, String alias, bool enabled})>? syncedProfilesForReader(
    String? readerId, {
    String? workingAid,
  }) {
    if (readerId == null || readerId.isEmpty) return null;
    final chipSlot = _chipSlotForAid(workingAid);
    final raw = _syncedProfilesByReaderChip['$readerId|$chipSlot'];
    if (raw == null || raw.isEmpty) return null;
    if (chipSlot != 'SE0') return raw;
    final verified = _activeCardsByReader[readerId];
    if (verified == null || !isLikelyIccid(verified.iccid)) return raw;
    final verifiedKey = canonicalIccid(verified.iccid);
    if (!raw.any((p) => canonicalIccid(p.iccid) == verifiedKey)) return raw;
    return raw
        .map(
          (p) => (
            iccid: p.iccid,
            alias: p.alias,
            enabled: canonicalIccid(p.iccid) == verifiedKey,
          ),
        )
        .toList(growable: false);
  }

  /// Called by `ProfilesScreen` whenever a reader's profile list is loaded or
  /// switched so `VoWifiConsolePage` stays reactively aligned with Home.
  void syncReaderProfiles(
    String readerId,
    Iterable<({String iccid, String alias, bool enabled})> profiles, {
    String? workingAid,
  }) {
    final chipSlot = _chipSlotForAid(workingAid);
    final snapshotList = List<({String iccid, String alias, bool enabled})>.unmodifiable(
      profiles,
    );
    var changed = false;
    final prevList = _syncedProfilesByReaderChip['$readerId|$chipSlot'];
    if (snapshotList.isEmpty) {
      if (_syncedProfilesByReaderChip.remove('$readerId|$chipSlot') != null) {
        changed = true;
      }
      if (workingAid == null &&
          _syncedProfilesByReaderChip.remove('$readerId|SE1') != null) {
        changed = true;
      }
    } else {
      if (prevList == null ||
          prevList.length != snapshotList.length ||
          !Iterable<int>.generate(snapshotList.length).every(
            (i) =>
                prevList[i].iccid == snapshotList[i].iccid &&
                prevList[i].alias == snapshotList[i].alias &&
                prevList[i].enabled == snapshotList[i].enabled,
          )) {
        changed = true;
      }
      _syncedProfilesByReaderChip['$readerId|$chipSlot'] = snapshotList;
    }

    ({String iccid, String alias})? nextActive;
    for (final p in snapshotList) {
      final key = canonicalIccid(p.iccid);
      final cleanAlias = p.alias.trim();
      if (key.isNotEmpty &&
          cleanAlias.isNotEmpty &&
          cleanAlias != 'Unnamed Profile' &&
          cleanAlias != 'Unknown Profile') {
        if (_aliasesByCanonicalIccid[key] != cleanAlias) {
          _aliasesByCanonicalIccid[key] = cleanAlias;
          changed = true;
        }
      }
      if (p.enabled && p.iccid.trim().isNotEmpty) {
        nextActive = (iccid: p.iccid.trim(), alias: cleanAlias);
      }
    }
    if (chipSlot == 'SE0') {
      final prev = _activeCardsByReader[readerId];
      if (nextActive == null) {
        if (prev != null) {
          _activeCardsByReader.remove(readerId);
          changed = true;
        }
      } else if (prev?.iccid != nextActive.iccid ||
          prev?.alias != nextActive.alias) {
        _activeCardsByReader[readerId] = nextActive;
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }

  /// Called by `VoWifiService` once `readCard` confirms the actual physical SIM
  /// ICCID on [readerId], guaranteeing both VoWiFi UI and Home highlight match.
  void reportVerifiedSimActiveIccid(
    String readerId,
    String iccid, {
    String? alias,
  }) {
    final trimmed = iccid.trim();
    if (!isLikelyIccid(trimmed)) return;
    final key = canonicalIccid(trimmed);
    var resolvedAlias = (alias ?? '').trim();
    if (resolvedAlias.isNotEmpty &&
        resolvedAlias != 'Unnamed Profile' &&
        resolvedAlias != 'Unknown Profile') {
      _aliasesByCanonicalIccid[key] = resolvedAlias;
    } else {
      resolvedAlias = _aliasesByCanonicalIccid[key] ?? '';
    }
    final prev = _activeCardsByReader[readerId];
    if (prev == null ||
        canonicalIccid(prev.iccid) != key ||
        (resolvedAlias.isNotEmpty && prev.alias != resolvedAlias)) {
      _activeCardsByReader[readerId] = (iccid: trimmed, alias: resolvedAlias);
      notifyListeners();
    }
  }

  VoWifiService obtain(Adapter adapter, Reader reader, String? iccid) {
    final current = _service;
    if (current != null && (current.active || current.busy)) return current;
    _poll?.cancel();
    _poll = null;
    current?.removeListener(_onServiceChanged);
    current?.dispose();
    final service =
        createService?.call(adapter, reader, iccid) ??
        VoWifiService(adapter: adapter, reader: reader, profileIccid: iccid);
    _service = service;
    service.addListener(_onServiceChanged);
    notifyListeners();
    _syncPollTimer();
    return service;
  }

  void _onServiceChanged() {
    _syncPollTimer();
    notifyListeners();
  }

  void _syncPollTimer() {
    final svc = _service;
    final shouldPoll = _foreground && svc != null && (svc.active || svc.busy);
    if (shouldPoll && _poll == null) {
      // Native OnEvent pushes every state transition immediately; a 5s
      // foreground-only fallback avoids redundant cross-channel JSON polling
      // and stops completely in standby / when disconnected.
      _poll = Timer.periodic(const Duration(seconds: 5), (_) => _refresh());
    } else if (!shouldPoll && _poll != null) {
      _poll?.cancel();
      _poll = null;
    }
  }

  Future<void> _refresh() async {
    if (!_foreground || _refreshing) return;
    _refreshing = true;
    try {
      await _service?.refreshStatus();
    } finally {
      _refreshing = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = _isLifecycleForeground(state);
    _syncPollTimer();
    if (_foreground && _service != null && (_service!.active || _service!.busy)) {
      unawaited(_refresh());
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    _poll = null;
    WidgetsBinding.instance.removeObserver(this);
    _service?.removeListener(_onServiceChanged);
    _service?.dispose();
    super.dispose();
  }
}
