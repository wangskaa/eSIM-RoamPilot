part of 'remote_gateway_service.dart';

bool _isPlaceholderCarrier(String? carrier) {
  if (carrier == null || carrier.trim().isEmpty) return false;
  final lower = carrier.trim().toLowerCase();
  return lower.contains('紧急') ||
      lower.contains('emergency') ||
      lower.contains('无服务') ||
      lower.contains('no service') ||
      lower.contains('仅限') ||
      lower.contains('searching') ||
      lower.contains('正在搜索');
}

extension RemoteGatewayLinkageAndGuard on RemoteGatewayService {
  Future<void> _triggerProxySwitch(
    RemoteProfileEntry target, {
    required int generation,
  }) async {
    final settings = AppSettings();
    if (settings.proxyLinkageEnabled) {
      final group = settings.proxyTargetGroup;
      _proxyLinkage.updateConfig(
        controllerUrl: settings.proxyControllerUrl,
        secret: settings.proxySecret,
      );
      try {
        // Keep the pre-switch node so _revert can put it back.
        if (_proxySnapshot == null || _proxySnapshot!.group != group) {
          final snap = await _proxyLinkage.snapshot(group);
          if (generation != _linkageGeneration) return;
          _proxySnapshot = snap;
        }
        if (generation != _linkageGeneration) return;
        await applyProxyForProfile(
          iccid: target.iccid,
          alias: target.alias,
          expectedGeneration: generation,
        );
      } catch (e) {
        RemoteGatewayService._log.warning('Proxy linkage switch failed: $e');
      }
    }
    if (generation != _linkageGeneration) return;
    if (settings.mockLocationLinkageEnabled) {
      try {
        await applyLocationForProfile(
          iccid: target.iccid,
          alias: target.alias,
          expectedGeneration: generation,
        );
      } catch (e) {
        RemoteGatewayService._log.warning('Mock location switch failed: $e');
      }
    }
  }

  /// Selects the proxy node for one eSIM profile.
  ///
  /// An explicit per-profile binding (set from the profile list) wins over the
  /// country resolver. Also called by the local LPA page after a profile is
  /// enabled directly in the UI, so remote and local switches honour the same
  /// binding.
  Future<ProxySwitchResult?> applyProxyForProfile({
    required String iccid,
    String? alias,
    int? expectedGeneration,
  }) async {
    final settings = AppSettings();
    if (!settings.proxyLinkageEnabled) return null;
    final group = settings.proxyTargetGroup;
    _proxyLinkage.updateConfig(
      controllerUrl: settings.proxyControllerUrl,
      secret: settings.proxySecret,
    );
    try {
      final groupInfo = await _proxyLinkage.getGroup(group);
      if (expectedGeneration != null && expectedGeneration != _linkageGeneration) {
        return null;
      }
      if (groupInfo == null) {
        RemoteGatewayService._log.warning('Proxy linkage: Group "$group" not found');
        return null;
      }
      final bound = settings.proxyCustomRules[iccid]?.trim();
      final ProxyMatchResult match;
      if (bound != null && bound.isNotEmpty && groupInfo.all.contains(bound)) {
        match = ProxyMatchResult(
          matched: true,
          nodeName: bound,
          confidence: 'custom_rule',
          reason: 'Per-profile binding from the profile list',
        );
      } else {
        match = _proxyResolver.resolveNode(
          candidates: groupInfo.all,
          iccid: iccid,
          alias: alias,
          customRules: settings.proxyCustomRules,
        );
      }
      if (!match.matched || match.nodeName == null) {
        RemoteGatewayService._log.info('Proxy linkage: no node for *${RemoteGatewayService._suffix(iccid)}: ${match.reason}');
        return null;
      }
      if (expectedGeneration != null && expectedGeneration != _linkageGeneration) {
        return null;
      }
      final result = await _proxyLinkage.selectNode(group, match.nodeName!);
      if (result.success) {
        _lastLinkedProxyNode = match.nodeName;
        RemoteGatewayService._log.info(
          'Proxy linkage: switched to [${match.nodeName}] for *${RemoteGatewayService._suffix(iccid)} '
          '(${match.reason})',
        );
      }
      return result;
    } catch (e) {
      RemoteGatewayService._log.warning('Proxy linkage switch exception: $e');
      return null;
    }
  }

  /// Injects rootless mock location for one eSIM profile.
  Future<bool> applyLocationForProfile({
    required String iccid,
    String? alias,
    String? mcc,
    int? expectedGeneration,
  }) async {
    final settings = AppSettings();
    if (!settings.mockLocationLinkageEnabled) return false;
    try {
      final match = _locationResolver.resolveLocation(
        iccid: iccid,
        alias: alias,
        mcc: mcc,
        customRules: settings.mockLocationCustomRules,
      );
      if (!match.matched || match.coordinate == null) {
        RemoteGatewayService._log.info('Mock location: no coordinate matched for *${RemoteGatewayService._suffix(iccid)}');
        return false;
      }
      if (expectedGeneration != null && expectedGeneration != _linkageGeneration) {
        return false;
      }
      final coord = match.coordinate!;
      final success = await _mockLocationService.startMockLocation(
        latitude: coord.latitude,
        longitude: coord.longitude,
        mode: settings.mockLocationMode,
        label: coord.cityName,
      );
      if (success) {
        _lastMockLocation = coord;
        _syncMockLocationFlag(true);
        RemoteGatewayService._log.info(
          'Mock location: injected [${coord.cityName}] (${coord.latitude}, ${coord.longitude}) '
          'for *${RemoteGatewayService._suffix(iccid)} (mode=${settings.mockLocationMode}, confidence=${match.confidence})',
        );
      }
      return success;
    } catch (e) {
      RemoteGatewayService._log.warning('Mock location linkage failed: $e');
      return false;
    }
  }

  /// Injects a coordinate chosen by hand, independent of any card binding.
  ///
  /// The console page is usable without touching an eSIM at all, so this must
  /// not consult [AppSettings.mockLocationLinkageEnabled] the way
  /// [applyLocationForProfile] does: that switch exists to gate what happens
  /// automatically on a switch, not what the user asked for explicitly.
  Future<bool> applyManualLocation({
    required double latitude,
    required double longitude,
    required String label,
    String? mode,
  }) async {
    final settings = AppSettings();
    final effectiveMode = mode ?? settings.mockLocationMode;
    try {
      final success = await _mockLocationService.startMockLocation(
        latitude: latitude,
        longitude: longitude,
        mode: effectiveMode,
        label: label,
      );
      if (success) {
        _lastMockLocation = LocationCoordinate(
          latitude: latitude,
          longitude: longitude,
          cityName: label,
          countryCode: 'CUSTOM',
        );
        _syncMockLocationFlag(true);
        RemoteGatewayService._log.info(
          'Mock location: manual injection [$label] '
          '($latitude, $longitude) mode=$effectiveMode',
        );
      }
      return success;
    } catch (e) {
      RemoteGatewayService._log.warning('Manual mock location failed: $e');
      return false;
    }
  }

  Future<bool> stopMockLocation() async {
    try {
      final res = await _mockLocationService.stopMockLocation();
      _lastMockLocation = null;
      _syncMockLocationFlag(false);
      RemoteGatewayService._log.info('Mock location stopped');
      return res;
    } catch (e) {
      RemoteGatewayService._log.warning('Stop mock location failed: $e');
      return false;
    }
  }

  /// One snapshot of the virtual-location state, for the HTTP API, the web
  /// dashboard and Telegram.
  ///
  /// The native side is the authority on whether the injection is live: the
  /// Dart fields only remember what was last requested.
  Future<Map<String, Object?>> locationStatus() async {
    final settings = AppSettings();
    MockLocationStatus status;
    try {
      status = await _mockLocationService.getStatus();
    } catch (_) {
      status = const MockLocationStatus(
        isMocking: false,
        mode: 'system',
        latitude: 0,
        longitude: 0,
        accuracy: 0,
        isMockApp: false,
        isShizukuAvailable: false,
      );
    }
    final last = _lastMockLocation;
    _syncMockLocationFlag(status.isMocking);
    return {
      'injecting': status.isMocking,
      'mode': status.mode,
      'latitude': status.isMocking ? status.latitude : last?.latitude,
      'longitude': status.isMocking ? status.longitude : last?.longitude,
      'accuracy': status.accuracy,
      'label': last?.cityName,
      'providers': status.providers,
      'isMockApp': status.isMockApp,
      'isShizukuAvailable': status.isShizukuAvailable,
      'linkageEnabled': settings.mockLocationLinkageEnabled,
      'autoRestore': settings.mockLocationAutoRestore,
      'lastRule': settings.lastMockLocationRule,
    };
  }

  Future<String?> _triggerProxyRestore({
    String? targetDefaultIccid,
    String? targetDefaultAlias,
  }) async {
    final settings = AppSettings();
    if (!settings.proxyLinkageEnabled || !settings.proxyAutoRestore) return null;
    final group = settings.proxyTargetGroup;
    _proxyLinkage.updateConfig(
      controllerUrl: settings.proxyControllerUrl,
      secret: settings.proxySecret,
    );
    String? restoredName;
    try {
      if (_proxySnapshot != null) {
        final res = await _proxyLinkage.restore(_proxySnapshot!);
        if (res.success) {
          restoredName = _proxySnapshot!.node;
          RemoteGatewayService._log.info('Proxy Linkage: Restored original node to [$restoredName]');
          _proxySnapshot = null;
        }
      } else if (targetDefaultAlias != null) {
        final groupInfo = await _proxyLinkage.getGroup(group);
        if (groupInfo != null) {
          final match = _proxyResolver.resolveNode(
            candidates: groupInfo.all,
            iccid: targetDefaultIccid,
            alias: targetDefaultAlias,
            customRules: settings.proxyCustomRules,
          );
          if (match.matched && match.nodeName != null) {
            final res = await _proxyLinkage.selectNode(group, match.nodeName!);
            if (res.success) restoredName = match.nodeName;
          }
        }
      }
    } catch (e) {
      RemoteGatewayService._log.warning('Proxy linkage restore exception: $e');
    }
    _lastLinkedProxyNode = null;
    return restoredName;
  }

  /// Turns mobile data (and data roaming) off for the subscription the switch
  /// targets, persisting the pre-switch state on the session so a revert can put
  /// it back. Best effort by design: a device without MODIFY_PHONE_STATE and
  /// without root logs the miss and still performs the card switch.
  Future<void> _applyDataGuard({required int? preferredSlot}) async {
    final settings = AppSettings();
    if (!settings.dataGuardEnabled) return;
    final session = _session;
    if (session == null) return;
    if (session.guardEnforced) {
      // Already enforced for this session; re-assert if the platform re-enabled
      // data after card reset OR if the newly enabled roaming profile registered
      // on the switched slot under a new Android subscriptionId.
      final subId = session.guardSubscriptionId;
      final states = await _dataGuard.status();
      if (!identical(_session, session)) return;
      final candidateSubIds = <int>{
        if (subId != null && subId >= 0) subId,
        for (final s in states)
          if (preferredSlot != null &&
              s.slotIndex == preferredSlot &&
              s.subscriptionId >= 0)
            s.subscriptionId,
        for (final ns
            in _networkStatus?.subscriptions ??
                const <NetworkStatusSubscription>[])
          if (preferredSlot != null &&
              ns.slotIndex == preferredSlot &&
              ns.subscriptionId >= 0)
            ns.subscriptionId,
      };
      for (final targetSubId in candidateSubIds) {
        final state = states
            .where((s) => s.subscriptionId == targetSubId)
            .firstOrNull;
        final needsLockdown = state == null
            ? (targetSubId != subId)
            : (state.dataEnabled == true || state.roamingEnabled == true);
        if (!needsLockdown) continue;
        final again = await _dataGuard.lockdown(targetSubId);
        if (!identical(_session, session)) return;
        if (again.enforced) {
          _lastGuardResult = again;
          RemoteGatewayService._log.info(
            'Data guard re-asserted on sub=$targetSubId after card reset',
          );
        }
      }
      return;
    }

    final subscriptions = _networkStatus?.subscriptions ?? const <NetworkStatusSubscription>[];
    NetworkStatusSubscription? target;
    if (preferredSlot != null) {
      target = subscriptions.where((s) => s.slotIndex == preferredSlot).firstOrNull;
    }
    target ??= subscriptions.length == 1 ? subscriptions.single : null;
    target ??= _selectMatchingSubscription(subscriptions);
    if (target == null || target.subscriptionId < 0) {
      RemoteGatewayService._log.fine('Data guard skipped: no subscription for slot $preferredSlot yet');
      _lastGuardResult = DataGuardResult.skipped(-1);
      if (identical(_session, session)) {
        await _saveSession(session.copyWith(guardEnforced: false));
      }
      return;
    }

    final result = await _dataGuard.lockdown(target.subscriptionId);
    if (!identical(_session, session)) return;
    _lastGuardResult = result;
    _session = session.copyWith(
      guardSubscriptionId: target.subscriptionId,
      guardDataEnabledBefore: result.before?.dataEnabled,
      guardRoamingEnabledBefore: result.before?.roamingEnabled,
      guardEnforced: result.enforced,
    );
    await _saveSession(_session);
    if (result.enforced) {
      RemoteGatewayService._log.info(
        'Data guard ON for sub=${target.subscriptionId} '
        '(slot ${target.slotIndex + 1}, viaApi=${result.viaApi}, viaShell=${result.viaShell})',
      );
    } else {
      RemoteGatewayService._log.warning(
        'Data guard could not disable data for sub=${target.subscriptionId}: '
        '${result.error ?? 'no enforcement path'}',
      );
    }
  }

  /// Puts data/roaming back the way they were before the switch.
  Future<void> _restoreDataGuard({
    required int? subscriptionId,
    required bool? dataEnabled,
    required bool? roamingEnabled,
  }) async {
    if (!AppSettings().dataGuardRestoreOnRevert) return;
    if (subscriptionId == null || subscriptionId < 0) return;
    if (dataEnabled == null && roamingEnabled == null) return;
    final result = await _dataGuard.restore(
      subscriptionId: subscriptionId,
      dataEnabled: dataEnabled,
      roamingEnabled: roamingEnabled,
    );
    RemoteGatewayService._log.info(
      'Data guard restore sub=$subscriptionId '
      '(data=$dataEnabled, roaming=$roamingEnabled) ok=${result.enforced}',
    );
  }

  Future<void> _refreshCachedNetworkSnapshot() async {
    try {
      final profiles = _profiles;
      if (profiles is LpaRemoteProfileControl) {
        final snap = await profiles.snapshotNetworkStatus();
        if (snap != null) {
          _networkStatus = snap;
          return;
        }
      }
      StreamSubscription<NetworkStatusUpdate>? tempSub;
      if (_networkSubscription == null) {
        tempSub = profiles.networkUpdates.listen(
          (update) => _networkStatus = update,
          onError: (Object _) {},
        );
      }
      try {
        await profiles.refreshNetworkStatus();
        await Future<void>.delayed(Duration.zero);
      } finally {
        await tempSub?.cancel();
      }
    } catch (_) {}
  }

  void _ensureNetworkWatch() {
    if ((!_running && _session == null) || _networkSubscription != null) return;
    _networkSubscription = _profiles.networkUpdates.listen(
      _onNetworkStatus,
      onError: (Object _) {},
    );
  }

  Future<void> _stopNetworkWatch() async {
    final sub = _networkSubscription;
    _networkSubscription = null;
    await sub?.cancel();
  }

  void _startBasebandPolling() {
    _ensureNetworkWatch();
    _basebandPollTimer?.cancel();
    _basebandPollTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      if ((!_running && _session == null) ||
          _session == null ||
          _session!.state != 'waiting_for_service') {
        _basebandPollTimer?.cancel();
        _basebandPollTimer = null;
        unawaited(_stopNetworkWatch());
        return;
      }
      final elapsedSeconds =
          (DateTime.now().millisecondsSinceEpoch - _switchCompletedAtMillis) ~/ 1000;
      if (elapsedSeconds >= 25 && !_basebandKickTriggered) {
        _basebandKickTriggered = true;
        RemoteGatewayService._log.info('Baseband registration wait >25s: triggering network search kick fallback...');
        unawaited(_profiles.accelerateNetworkSearch().then((kicked) {
          if (kicked) {
            RemoteGatewayService._log.info('Baseband search kick successfully dispatched');
          }
        }).catchError((Object e) {
          RemoteGatewayService._log.warning('Baseband search kick error: $e');
        }));
      }
      unawaited(_pollBasebandStatusOnce());
    });
  }

  Future<void> _pollBasebandStatusOnce() async {
    try {
      await _profiles.refreshNetworkStatus();
      final profiles = _profiles;
      if (profiles is LpaRemoteProfileControl &&
          (_running || _session != null) &&
          _session?.state == 'waiting_for_service') {
        final snap = await profiles.snapshotNetworkStatus();
        if (snap != null) {
          _onNetworkStatus(snap);
        }
      }
    } catch (_) {}
  }

  NetworkStatusSubscription? _selectMatchingSubscription(
    List<NetworkStatusSubscription> subscriptions,
  ) {
    if (subscriptions.isEmpty) return null;
    final slotIndex = _profiles.networkSlotIndex;
    if (slotIndex != null) {
      return subscriptions
          .where((item) => item.slotIndex == slotIndex)
          .firstOrNull;
    }
    if (subscriptions.length == 1) return subscriptions.single;
    return subscriptions.where((item) => item.slotIndex == 1).firstOrNull;
  }

  void _onNetworkStatus(NetworkStatusUpdate update) {
    _networkStatus = update;
    final session = _session;
    if (session == null || session.state != 'waiting_for_service') return;
    final subscription = _selectMatchingSubscription(update.subscriptions);
    if (subscription == null ||
        subscription.voiceRegistrationState != VoiceRegistrationState.inService ||
        _isPlaceholderCarrier(subscription.carrierName)) {
      _sawDisconnectAfterSwitch = true;
      return;
    }
    if (_readyNotificationSent) return;
    if (_wasInServiceBeforeSwitch && !_sawDisconnectAfterSwitch) {
      final elapsed = DateTime.now().millisecondsSinceEpoch - _switchCompletedAtMillis;
      if (elapsed < 6000) {
        return;
      }
    }
    _readyNotificationSent = true;
    _basebandPollTimer?.cancel();
    _basebandPollTimer = null;
    unawaited(_stopNetworkWatch());
    _session = session.copyWith(state: 'ready');
    unawaited(_saveSession(_session));
    if (AppSettings().dataGuardEnabled) {
      // The SIM reset can hand data back to the ROM default; make sure the
      // guard still holds before the user starts receiving codes.
      unawaited(
        _applyDataGuard(preferredSlot: _profiles.networkSlotIndex)
            .catchError((Object _) {}),
      );
    }
    final roaming = subscription.roaming == true ? '  <code>漫游中</code>' : '';
    final signal = subscription.signalDbm == null
        ? ''
        : '\n📊 <b>信号强度：</b>${_formatSignalBadge(subscription.signalDbm)}';
    final carrier = subscription.carrierName == null
        ? '未知基站'
        : '<b>${_escapeHtml(_clipDisplay(subscription.carrierName!, maxUnits: 18))}</b>';
    final guardText = AppSettings().dataGuardEnabled
        ? '\n🛡️ <b>流量卫士：</b>${session.guardEnforced ? '🟢 <b>移动数据已锁定关闭</b>' : '🟡 <i>未能自动关闭，请检查系统漫游开关</i>'}'
        : '';
    final proxyStatusText = AppSettings().proxyLinkageEnabled
        ? (_lastLinkedProxyNode != null
            ? '\n🌐 <b>代理联动：</b>🟢 已切换至 <code>${_escapeHtml(_clipDisplay(_lastLinkedProxyNode!, maxUnits: 18))}</code>'
            : '\n🌐 <b>代理联动：</b>🟢 <code>已就绪</code>')
        : '';
    final String readyFooter;
    if (session.deadlineEpochMillis > 0) {
      final remSec = max(
        0,
        (session.deadlineEpochMillis - DateTime.now().millisecondsSinceEpoch) ~/ 1000,
      );
      final remMin = remSec ~/ 60;
      final remLeft = remSec % 60;
      final countdown = remMin > 0 ? '$remMin 分 $remLeft 秒' : '$remLeft 秒';
      readyFooter =
          '⏱️ <i>临时接码已就绪，约</i> <code>$countdown</code> <i>后自动切回主卡</i> <b>${_escapeHtml(_clipDisplay(session.defaultAlias, maxUnits: 16))}</b>';
    } else {
      readyFooter = '🟢 <i>卡片切换完成并已长驻生效。</i>';
    }
    if (_running) {
      unawaited(
        _sendTelegramReplyWithRetry(
          _TelegramReply(
            '📶 <b>SimPilot · 基带驻网就绪</b>  <code>IN SERVICE</code>\n'
            '<blockquote>🟢 <b>驻留网络：</b>$carrier$roaming$signal$guardText$proxyStatusText</blockquote>\n'
            '$readyFooter',
            keyboard: const [
              [
                _TelegramButton('🏠 接码完成 · 立即切回主卡', 'cmd:back', style: 'success'),
              ],
              [
                _TelegramButton('🛰️ 基带态势', 'cmd:status', style: 'primary'),
                _TelegramButton('💠 卡片矩阵', 'cmd:list'),
              ],
            ],
          ),
        ),
      );
    }
    unawaited(
      Future<void>.delayed(const Duration(seconds: 3), () async {
        await _profiles.purgeSwitchNotifications();
      }).catchError((Object _) {}),
    );
  }

  Future<void> _restoreFallback() async {
    _session = await _loadSession();
    final savedDefault = await _loadDefault();
    if (_session != null &&
        savedDefault != null &&
        _session!.defaultIccid != savedDefault.iccid) {
      if (_session!.targetIccid == savedDefault.iccid &&
          _session!.state != 'waiting_for_service') {
        _session = null;
        await _saveSession(null);
      } else {
        _session = _session!.copyWith(
          defaultIccid: savedDefault.iccid,
          defaultAlias: savedDefault.alias,
          defaultReaderId: savedDefault.readerId,
          defaultChipSelector: savedDefault.chipSelector,
        );
        await _saveSession(_session);
      }
    }
    // A process killed mid-switch leaves `state: switching` on disk. Without
    // recovering it here, every subsequent switch is refused with
    // `switch_in_progress` forever.
    if (_session != null && _session!.state == 'switching') {
      bool targetEnabled = false;
      try {
        final profiles = await _profiles.listProfiles();
        targetEnabled = profiles.any(
          (p) => p.iccid == _session!.targetIccid && p.enabled,
        );
      } catch (_) {}
      if (targetEnabled || _session!.deadlineEpochMillis > 0) {
        _session = _session!.copyWith(state: 'waiting_for_service');
        await _saveSession(_session);
      } else {
        _session = null;
        await _saveSession(null);
      }
    }
    final session = _session;
    _syncTemporarySessionFlag();
    _readyNotificationSent = session?.state == 'ready';
    if (session != null && session.state == 'waiting_for_service') {
      _startBasebandPolling();
    }
    if (session == null || session.deadlineEpochMillis == 0) {
      if (PhysicalSimSlotService.instance.tempSession == null) {
        await _smsRelay.cancelGatewayRevert();
      }
      return;
    }
    final deadline = DateTime.fromMillisecondsSinceEpoch(session.deadlineEpochMillis);
    _ensureRecoveryPulseRegistered();
    if (!deadline.isAfter(_clock())) {
      _scheduleLocalFallback(deadline);
      return;
    }
    try {
      await _smsRelay.scheduleGatewayRevert(deadline);
    } catch (_) {
      RemoteGatewayService._log.warning('Exact fallback alarm could not be restored');
    }
    _scheduleLocalFallback(deadline);
  }

  void _checkOverdueSessionIfNeeded() {
    final s = _session;
    if (s == null || s.deadlineEpochMillis <= 0) return;
    if (_revertInFlight || s.state == 'switching' || s.state == 'reverting') {
      return;
    }
    final now = _clock();
    final dueAt =
        _nextRevertAttemptAt ??
        DateTime.fromMillisecondsSinceEpoch(s.deadlineEpochMillis);
    if (!now.isBefore(dueAt)) {
      _scheduleLocalFallback(dueAt);
    }
  }

  void _scheduleLocalFallback(DateTime deadline, {int retryIndex = 0}) {
    _revertTimer?.cancel();
    _nextRevertAttemptAt = deadline;
    final delay = deadline.difference(_clock());
    _revertTimer = Timer(delay.isNegative ? Duration.zero : delay, () {
      unawaited(_serialize(() async {
        if (_session == null || _session!.deadlineEpochMillis <= 0) return;
        _revertInFlight = true;
        try {
          await _revert(auto: true);
        } catch (error) {
          final code = RemoteGatewayService._errorCode(error);
          RemoteGatewayService._log.warning(
            'Automatic profile fallback failed ($code, '
            'attempt ${retryIndex + 1}/${_autoRevertRetryBackoffs.length + 1})',
          );
          if (retryIndex < _autoRevertRetryBackoffs.length &&
              (_running || _session != null)) {
            final nextDeadline = _clock().add(
              _autoRevertRetryBackoffs[retryIndex],
            );
            unawaited(
              _smsRelay
                  .scheduleGatewayRevert(nextDeadline)
                  .catchError((Object _) {}),
            );
            _scheduleLocalFallback(nextDeadline, retryIndex: retryIndex + 1);
            return;
          }
          _nextRevertAttemptAt = null;
          if (PhysicalSimSlotService.instance.tempSession == null) {
            unawaited(
              _smsRelay.cancelGatewayRevert().catchError((Object _) {}),
            );
          }
          final session = _session;
          final targetAlias = _escapeHtml(session?.targetAlias ?? '临时卡');
          final defaultAlias = _escapeHtml(session?.defaultAlias ?? '默认主卡');
          final safeCode = _escapeHtml(code);
          unawaited(
            _sendTelegramReplyWithRetry(
              _TelegramReply(
                '🚨 <b>SimPilot · 自动切回主卡异常</b>  <code>ALERT</code>\n'
                '<blockquote>⚠️ 已连续尝试 <code>${_autoRevertRetryBackoffs.length + 1}</code> 次仍无法从 <b>$targetAlias</b> '
                '切回 <b>$defaultAlias</b>（错误：<code>$safeCode</code>）。</blockquote>\n'
                '<i>设备当前仍停留在临时卡上，请点击下方按钮重试切回或检查读卡器连接。</i>',
                keyboard: [
                  const [
                    _TelegramButton('🏠 立即重试切回主卡', 'cmd:back', style: 'primary'),
                  ],
                  if (code == 'omapi_session_corrupted')
                    const [
                      _TelegramButton('🔓 解锁保护', 'cmd:omapi_unlock_ask', style: 'danger'),
                      _TelegramButton('💳 卡槽芯片', 'cmd:readers'),
                    ],
                  const [
                    _TelegramButton('🛰️ 基带态势', 'cmd:status'),
                    _TelegramButton('💠 卡片矩阵', 'cmd:list'),
                  ],
                ],
              ),
            ),
          );
        } finally {
          _revertInFlight = false;
        }
      }));
    });
  }

  Future<int> _remainingCooldownSeconds() async {
    final prefs = await SharedPreferences.getInstance();
    final previous = prefs.getInt(RemoteGatewayService._lastSwitchKey);
    if (previous == null) return 0;
    final remainingMs =
        RemoteGatewayService.switchCooldown.inMilliseconds -
        (_clock().millisecondsSinceEpoch - previous);
    if (remainingMs <= 0) return 0;
    return ((remainingMs + 999) ~/ 1000).clamp(
      1,
      RemoteGatewayService.switchCooldown.inSeconds,
    );
  }

  Future<void> _checkCooldown() async {
    final prefs = await SharedPreferences.getInstance();
    final previous = prefs.getInt(RemoteGatewayService._lastSwitchKey);
    if (previous == null) return;
    final elapsed = _clock().millisecondsSinceEpoch - previous;
    if (elapsed < RemoteGatewayService.switchCooldown.inMilliseconds) {
      throw const RemoteGatewayException('profile_switch_cooldown');
    }
  }

  Future<void> _recordSwitchTime() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(
      RemoteGatewayService._lastSwitchKey,
      _clock().millisecondsSinceEpoch,
    );
  }

  Future<void> _saveDefault(_RemoteDefault? value) async {
    final prefs = await SharedPreferences.getInstance();
    if (value == null) {
      await prefs.remove(RemoteGatewayService._defaultKey);
    } else {
      await prefs.setString(RemoteGatewayService._defaultKey, jsonEncode(value.toJson()));
    }
  }

  Future<_RemoteDefault?> _loadDefault() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(RemoteGatewayService._defaultKey);
    if (raw == null) return null;
    try {
      return _RemoteDefault.fromJson(jsonDecode(raw));
    } catch (_) {
      await prefs.remove(RemoteGatewayService._defaultKey);
      return null;
    }
  }

  Future<void> _saveSession(_RemoteSession? value) async {
    _syncTemporarySessionFlag();
    final prefs = await SharedPreferences.getInstance();
    if (value == null) {
      await prefs.remove(RemoteGatewayService._sessionKey);
    } else {
      await prefs.setString(RemoteGatewayService._sessionKey, jsonEncode(value.toJson()));
    }
  }

  Future<_RemoteSession?> _loadSession() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(RemoteGatewayService._sessionKey);
    if (raw == null) return null;
    try {
      return _RemoteSession.fromJson(jsonDecode(raw));
    } catch (_) {
      await prefs.remove(RemoteGatewayService._sessionKey);
      return null;
    }
  }

  Future<List<_KeepAliveRule>> _loadKeepAliveRules() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(RemoteGatewayService._keepAliveKey);
    if (raw == null || raw.isEmpty) return <_KeepAliveRule>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <_KeepAliveRule>[];
      return decoded
          .whereType<Map>()
          .map((m) => _KeepAliveRule.fromJson(m))
          .toList();
    } catch (_) {
      await prefs.remove(RemoteGatewayService._keepAliveKey);
      return <_KeepAliveRule>[];
    }
  }

  Future<void> _saveKeepAliveRules(List<_KeepAliveRule> rules) async {
    final prefs = await SharedPreferences.getInstance();
    if (rules.isEmpty) {
      await prefs.remove(RemoteGatewayService._keepAliveKey);
    } else {
      await prefs.setString(
        RemoteGatewayService._keepAliveKey,
        jsonEncode(rules.map((r) => r.toJson()).toList()),
      );
    }
  }

  Future<_PendingKeepAliveRestore?> _loadPendingKeepAliveRestore() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(RemoteGatewayService._pendingKeepAliveRestoreKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final parsed = _PendingKeepAliveRestore.fromJson(jsonDecode(raw));
      if (!parsed.hasTarget) {
        await prefs.remove(RemoteGatewayService._pendingKeepAliveRestoreKey);
        return null;
      }
      return parsed;
    } catch (_) {
      await prefs.remove(RemoteGatewayService._pendingKeepAliveRestoreKey);
      return null;
    }
  }

  Future<void> _savePendingKeepAliveRestore(
    _PendingKeepAliveRestore? value,
  ) async {
    final normalized = (value != null && value.hasTarget) ? value : null;
    final prefs = await SharedPreferences.getInstance();
    if (normalized == null) {
      await prefs.remove(RemoteGatewayService._pendingKeepAliveRestoreKey);
    } else {
      await prefs.setString(
        RemoteGatewayService._pendingKeepAliveRestoreKey,
        jsonEncode(normalized.toJson()),
      );
    }
  }

  @visibleForTesting
  Future<void> runScheduledKeepAliveForTesting() => _checkScheduledKeepAlive();

  Future<void> _restorePendingKeepAliveIfNeeded() => _serialize(() async {
    if (!_running || _session != null) return;
    final pending = await _loadPendingKeepAliveRestore();
    if (pending == null || !pending.hasTarget) return;
    await _restoreReaderAndChipWithRetry(
      targetReader: pending.readerId,
      targetChip: pending.chipSelector,
      rethrowOnFailure: false,
    );
  });

  Future<void> _runPeriodicMaintenance() async {
    if (!_running) return;
    _checkOverdueSessionIfNeeded();
    // The 60-second timer must not start a second run while the first is still
    // working, or the two drift into each other.
    if (_maintenanceInFlight) return;
    _maintenanceInFlight = true;
    try {
      await _checkDeviceHealthAlerts();
      // The retry is deliberately not awaited: one batch can take minutes
      // when the endpoint is unreachable, and keep-alive checks must not
      // wait for it.
      unawaited(_retryFailedSms(automatic: true));
      await _checkScheduledKeepAlive();
      await _checkLedgerExpiryAlerts();
      if (_webhookBoostTimer == null &&
          RemoteGatewayService.shouldSendAdaptiveWebhookHeartbeat(
            lastSentAt: _lastWebhookHeartbeatAt,
            now: DateTime.now(),
            networkType: _lastDeviceNetworkType,
          )) {
        unawaited(_sendWebhookHeartbeat().catchError((Object _) {}));
      }
      // The gateway runs headless, so an update the operator never hears
      // about is an update that never gets installed. The notifier keeps this
      // to one feed read per day.
      unawaited(_checkForUpdateRelease());
    } finally {
      _maintenanceInFlight = false;
    }
  }

  /// Headless daily inspection of the Keep-Alive Ledger: sends at most one
  /// consolidated Telegram V5 alert per calendar day when any card is overdue
  /// or expiring within 7 days, including any bound accounts at risk.
  @visibleForTesting
  Future<bool> checkLedgerExpiryAlertsForTesting({
    List<ProfileLedgerEntry>? ledgersOverride,
    List<BoundServiceEntry>? bindingsOverride,
    DateTime? now,
    Future<void> Function(Map<String, Object?> payload)? onSendPayload,
  }) => _checkLedgerExpiryAlerts(
    ledgersOverride: ledgersOverride,
    bindingsOverride: bindingsOverride,
    now: now,
    onSendPayload: onSendPayload,
  );

  Future<bool> _checkLedgerExpiryAlerts({
    List<ProfileLedgerEntry>? ledgersOverride,
    List<BoundServiceEntry>? bindingsOverride,
    DateTime? now,
    Future<void> Function(Map<String, Object?> payload)? onSendPayload,
  }) async {
    final config = _configuration;
    final hasTelegram =
        config?.telegramToken != null &&
        config!.telegramToken!.isNotEmpty &&
        config.telegramChatId != null &&
        config.telegramChatId!.isNotEmpty;
    if (!hasTelegram && onSendPayload == null) return false;

    try {
      final prefs = await SharedPreferences.getInstance();
      final refNow = now ?? DateTime.now();
      final todayKey =
          '${refNow.year}-${refNow.month.toString().padLeft(2, '0')}-${refNow.day.toString().padLeft(2, '0')}';
      if (prefs.getString(RemoteGatewayService._ledgerExpiryAlertDayKey) == todayKey) {
        return false;
      }

      final ledgers =
          ledgersOverride ?? await CardLedgerService().listLedgers();
      final urgent = <({ProfileLedgerEntry entry, int days})>[];
      var expiredCount = 0;
      for (final entry in ledgers) {
        final days = entry.daysUntilExpiry(now: refNow);
        if (days != null && days <= 7) {
          urgent.add((entry: entry, days: days));
          if (days < 0) expiredCount++;
        }
      }
      if (urgent.isEmpty) return false;
      urgent.sort((a, b) => a.days.compareTo(b.days));

      final bindings =
          bindingsOverride ?? await CardLedgerService().listAllBindings();
      final bindingsByKey = <String, List<BoundServiceEntry>>{};
      for (final b in bindings) {
        final key = CardLedgerService.canonicalIccidKey(b.iccid);
        if (key.isNotEmpty) {
          bindingsByKey.putIfAbsent(key, () => <BoundServiceEntry>[]).add(b);
        }
      }

      final headTag = expiredCount > 0
          ? '🔴 $expiredCount 张已逾期'
          : '🟡 ${urgent.length} 张临期';
      final buf = StringBuffer()
        ..writeln('🛡️ <b>SimPilot · 保号到期预警</b>  <code>$headTag</code>')
        ..writeln('<blockquote>');
      for (final item in urgent.take(5)) {
        final rawLabel = (item.entry.displayLabel?.trim().isNotEmpty ?? false)
            ? item.entry.displayLabel!.trim()
            : RemoteGatewayService._maskIccid(item.entry.iccid);
        final flag = _flagForProfile(rawLabel, item.entry.iccid);
        final safeName = _escapeHtml(_clipDisplay(rawLabel, maxUnits: 20));
        final daysBadge = item.days < 0
            ? '<code>🔴 逾期 ${-item.days}d</code>'
            : (item.days == 0
                  ? '<code>🔴 今日到期</code>'
                  : '<code>🟡 剩 ${item.days}d</code>');
        buf.writeln('• $flag <b>$safeName</b>  $daysBadge');
        final cardBindings =
            bindingsByKey[CardLedgerService.canonicalIccidKey(
              item.entry.iccid,
            )] ??
            const <BoundServiceEntry>[];
        if (cardBindings.isNotEmpty) {
          final svcText = cardBindings
              .take(3)
              .map(
                (b) =>
                    '${_iconForBoundService(b.serviceName)} ${_escapeHtml(_clipDisplay(b.serviceName, maxUnits: 12))}',
              )
              .join(' · ');
          final more = cardBindings.length > 3
              ? ' <i>等${cardBindings.length}项</i>'
              : '';
          buf.writeln('  🔗 <i>绑定：</i>$svcText$more');
        }
      }
      if (urgent.length > 5) {
        buf.writeln('<i>…共 ${urgent.length} 张卡片需保号，请打开账本查看。</i>');
      }
      buf
        ..writeln('</blockquote>')
        ..write('💡 <i>可点击下方启动保号巡航或在账本顺延到期日。</i>');

      final reply = _TelegramReply(
        buf.toString(),
        keyboard: [
          const [
            _TelegramButton('⏱️ 保号巡航', 'cmd:keepalive', style: 'primary'),
            _TelegramButton('📒 保号账本', 'cmd:ledger'),
          ],
          _primaryNavRow('vault'),
        ],
      );
      if (onSendPayload != null) {
        await onSendPayload(
          reply.toPayload(config?.telegramChatId ?? '0'),
        );
      } else {
        await _sendTelegramReply(reply);
      }
      await prefs.setString(RemoteGatewayService._ledgerExpiryAlertDayKey, todayKey);
      return true;
    } catch (error, stackTrace) {
      logSwallowed(RemoteGatewayService._log, 'ledger_expiry_alert', error, stackTrace);
      return false;
    }
  }

  /// Tells the operator over Telegram that a newer release exists.
  Future<void> _checkForUpdateRelease() async {
    final UpdateInfo? update;
    try {
      update = await UpdateNotifier.check();
    } catch (_) {
      return;
    }
    if (update == null) return;
    if (!UpdateNotifier.shouldNotify(update)) return;

    final config = _configuration;
    final canReach =
        config?.telegramToken != null && config?.telegramChatId != null;
    if (canReach) {
      // The notice goes to every chat that talks to the bot, not only to the
      // owner: a release note that only reaches one chat leaves the other
      // users on a build without the fixes.
      try {
        await _announceToEveryone(_formatReleaseNotice(update));
        await UpdateNotifier.markNotified(update);
      } catch (e) {
        RemoteGatewayService._log.warning('Update announcement failed: ${RemoteGatewayService._redactSensitiveText('$e')}');
      }
    }
  }

  /// Resends the SMS that never made it out.
  ///
  /// Only one batch may be outstanding at a time. Two overlapping batches
  /// deliver the same verification code twice, and each one queues behind the
  /// other on the platform side, so the queue only ever grows.
  Future<int> _retryFailedSms({required bool automatic, String? id}) async {
    if (_smsRetryInFlight) return 0;
    final now = DateTime.now();
    if (automatic) {
      if (!shouldRunAutomaticSmsRetry(
        lastAttempt: _lastAutomaticSmsRetry,
        now: now,
        interval: RemoteGatewayService._automaticSmsRetryInterval,
      )) {
        return 0;
      }
      _lastAutomaticSmsRetry = now;
    }
    _smsRetryInFlight = true;
    try {
      return await _smsRelay.retryFailedHistory(id: id);
    } catch (_) {
      return 0;
    } finally {
      _smsRetryInFlight = false;
    }
  }

  Future<void> _checkDeviceHealthAlerts() async {
    try {
      final health = await _smsRelay.getDeviceHealth();
      _lastDeviceNetworkType = health.networkType;
      final now = DateTime.now().millisecondsSinceEpoch;
      final prevCharging = _wasCharging;
      if (health.batteryPercent != null) {
        _wasCharging = health.charging;
      }
      if (prevCharging == true && !health.charging && health.batteryPercent != null) {
        _lastHealthAlertMillis = now;
        final safeNet = _escapeHtml(health.networkType ?? '未知');
        await _sendTelegramReply(
          _TelegramReply(
            '🔌 <b>SimPilot · 宿主机断电告警</b>  <code>POWER LOST</code>\n'
            '<blockquote>⚠️ <b>供电状态：</b>外部充电电源已断开\n'
            '🔋 <b>当前电量：</b><code>${health.batteryPercent}%</code>\n'
            '🌐 <b>网络连接：</b><code>$safeNet</code></blockquote>\n'
            '<i>请及时检查供电线路，防止备用机电量耗尽失联。</i>',
            keyboard: const [
              [_TelegramButton('🛰️ 查看基带与设备态势', 'cmd:status', style: 'primary')],
            ],
          ),
        );
        return;
      }
      if (now - _lastHealthAlertMillis < 30 * 60 * 1000) return;
      if (!health.charging &&
          health.batteryPercent != null &&
          health.batteryPercent! <= 20) {
        _lastHealthAlertMillis = now;
        await _sendTelegramReply(
          _TelegramReply(
            '🪫 <b>SimPilot · 低电量告警</b>  <code>LOW BATTERY</code>\n'
            '<blockquote>🚨 当前电量仅剩 <code>${health.batteryPercent}%</code> 且未接入充电电源，存在关机失联风险！</blockquote>',
            keyboard: const [
              [_TelegramButton('🚨 查看基带与设备态势', 'cmd:status', style: 'danger')],
            ],
          ),
        );
      } else if (health.temperatureCelsius != null &&
          health.temperatureCelsius! >= 45.0) {
        _lastHealthAlertMillis = now;
        await _sendTelegramReply(
          _TelegramReply(
            '🌡️ <b>SimPilot · 设备高温告警</b>  <code>HIGH TEMP</code>\n'
            '<blockquote>🚨 当前电池温度达 <code>${health.temperatureCelsius!.toStringAsFixed(1)}°C</code>，请检查散热环境！</blockquote>',
            keyboard: const [
              [_TelegramButton('🚨 查看基带与设备态势', 'cmd:status', style: 'danger')],
            ],
          ),
        );
      }
    } catch (_) {}
  }

  Future<void> _checkScheduledKeepAlive() async {
    if (!_running || _session != null) return;
    try {
      final rules = await _loadKeepAliveRules();
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final rule in rules) {
        if (now < rule.nextRunEpochMillis) continue;
        final Map<String, Object?> res;
        try {
          res = await runKeepAliveNow(rule.iccid);
        } catch (error) {
          // A deleted profile or a card error leaves the rule due forever. Keep
          // scanning so one broken rule cannot starve every later one, and log
          // instead of swallowing the reason.
          RemoteGatewayService._log.warning(
            'Scheduled keep-alive for ${rule.alias.isNotEmpty ? rule.alias : rule.iccid} '
            'failed (${RemoteGatewayService._errorCode(error)})',
          );
          continue;
        }
        final isAlreadyActive = res['state'] == 'already_active';
        final safeTarget = _escapeHtml('${res['target'] ?? ''}');
        unawaited(
          _sendTelegramReplyWithRetry(
            _TelegramReply(
              isAlreadyActive
                  ? '🛡️ <b>SimPilot · 定时保号巡检</b>  <code>KEEP-ALIVE</code>\n'
                        '<blockquote>🟢 目标卡片 <b>$safeTarget</b> 已处于激活状态，无需重复切卡，已恢复原通道状态。</blockquote>'
                  : '🛡️ <b>SimPilot · 定时保号触发</b>  <code>KEEP-ALIVE</code>\n'
                        '<blockquote>🟢 <b>自动切卡：</b>已按计划（每 <code>${rule.intervalDays}</code> 天）切换至 <b>$safeTarget</b>\n'
                        '⏱️ <b>驻网策略：</b>将在漫游基站驻留 <code>${rule.dwellSeconds ~/ 60}</code> 分钟后自动切回默认主卡</blockquote>',
              keyboard: isAlreadyActive
                  ? const [
                      [
                        _TelegramButton('🛰️ 基带态势', 'cmd:status', style: 'primary'),
                        _TelegramButton('💠 卡片矩阵', 'cmd:list'),
                      ],
                    ]
                  : const [
                      [
                        _TelegramButton('🏠 立即切回主卡', 'cmd:back', style: 'success'),
                        _TelegramButton('🛰️ 基带态势', 'cmd:status', style: 'primary'),
                      ],
                    ],
            ),
          ),
        );
        // Only one switch can be in flight; the rest wait for the next tick.
        if (!isAlreadyActive) break;
      }
      if (_session == null && await _loadPendingKeepAliveRestore() != null) {
        await _restorePendingKeepAliveIfNeeded();
      }
    } catch (_) {}
  }
}
