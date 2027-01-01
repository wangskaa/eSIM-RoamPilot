part of 'remote_gateway_service.dart';

class _GatewayHttpRoute {
  const _GatewayHttpRoute(
    this.handler, {
    this.requiresAuth = true,
  });

  final Future<void> Function(HttpRequest request) handler;
  final bool requiresAuth;
}

extension _RemoteGatewayHttpRoutes on RemoteGatewayService {
  Map<(String, String), _GatewayHttpRoute> _buildHttpRouteTable() {
    return <(String, String), _GatewayHttpRoute>{
      ('GET', '/'): _GatewayHttpRoute(
        _handleRootDashboardHtml,
        requiresAuth: false,
      ),
      ('GET', '/api/v1/status'): _GatewayHttpRoute(_handleStatusGet),
      ('GET', '/api/v1/profiles'): _GatewayHttpRoute(_handleProfilesGet),
      ('POST', '/api/v1/default'): _GatewayHttpRoute(_handleDefaultPost),
      ('POST', '/api/v1/switch'): _GatewayHttpRoute(_handleSwitchPost),
      ('POST', '/api/v1/network/kick'): _GatewayHttpRoute(
        _handleNetworkKickPost,
      ),
      ('GET', '/api/v1/vowifi'): _GatewayHttpRoute(_handleVowifiGet),
      ('POST', '/api/v1/vowifi/enabled'): _GatewayHttpRoute(
        _handleVowifiEnabledPost,
      ),
      ('POST', '/api/v1/vowifi/mode'): _GatewayHttpRoute(_handleVowifiModePost),
      ('POST', '/api/v1/vowifi/reload'): _GatewayHttpRoute(
        _handleVowifiReloadPost,
      ),
      ('POST', '/api/v1/rename'): _GatewayHttpRoute(_handleRenamePost),
      ('GET', '/api/v1/readers'): _GatewayHttpRoute(_handleReadersGet),
      ('POST', '/api/v1/reader'): _GatewayHttpRoute(_handleReaderPost),
      ('GET', '/api/v1/keepalive'): _GatewayHttpRoute(_handleKeepAliveGet),
      ('POST', '/api/v1/keepalive'): _GatewayHttpRoute(_handleKeepAlivePost),
      ('POST', '/api/v1/sms/retry'): _GatewayHttpRoute(_handleSmsRetryPost),
      ('POST', '/api/v1/download'): _GatewayHttpRoute(_handleDownloadPost),
      ('POST', '/api/v1/delete/request'): _GatewayHttpRoute(
        _handleDeleteRequestPost,
      ),
      ('POST', '/api/v1/delete/confirm'): _GatewayHttpRoute(
        _handleDeleteConfirmPost,
      ),
      ('POST', '/api/v1/delete/cancel'): _GatewayHttpRoute(
        _handleDeleteCancelPost,
      ),
      ('POST', '/api/v1/back'): _GatewayHttpRoute(_handleBackPost),
      ('GET', '/api/v1/proxy'): _GatewayHttpRoute(_handleProxyGet),
      ('POST', '/api/v1/proxy/test'): _GatewayHttpRoute(_handleProxyTestPost),
      ('POST', '/api/v1/proxy/config'): _GatewayHttpRoute(
        _handleProxyConfigPost,
      ),
      ('POST', '/api/v1/proxy/switch'): _GatewayHttpRoute(
        _handleProxySwitchPost,
      ),
      ('GET', '/api/v1/location'): _GatewayHttpRoute(_handleLocationGet),
      ('POST', '/api/v1/location'): _GatewayHttpRoute(_handleLocationPost),
      ('DELETE', '/api/v1/location'): _GatewayHttpRoute(_handleLocationDelete),
      ('GET', '/api/v1/dashboard'): _GatewayHttpRoute(_handleDashboardGet),
      ('GET', '/api/v1/sms/history'): _GatewayHttpRoute(_handleSmsHistoryGet),
      ('POST', '/api/v1/dataguard'): _GatewayHttpRoute(_handleDataGuardPost),
      ('POST', '/api/v1/dataguard/apply'): _GatewayHttpRoute(
        _handleDataGuardApplyPost,
      ),
      ('POST', '/api/v1/bot'): _GatewayHttpRoute(_handleBotPost),
      ('POST', '/api/v1/webhook/configure'): _GatewayHttpRoute(
        _handleWebhookConfigurePost,
      ),
      ('GET', '/api/v1/vowifi/external/status'): _GatewayHttpRoute(
        _handleExternalVoWifiStatusGet,
      ),
      ('POST', '/api/v1/vowifi/external/connect'): _GatewayHttpRoute(
        _handleExternalVoWifiConnectPost,
      ),
      ('POST', '/api/v1/vowifi/external/disconnect'): _GatewayHttpRoute(
        _handleExternalVoWifiDisconnectPost,
      ),
      ('POST', '/api/v1/vowifi/external/sms'): _GatewayHttpRoute(
        _handleExternalVoWifiSmsPost,
      ),
      ('POST', '/api/v1/vowifi/external/ussd'): _GatewayHttpRoute(
        _handleExternalVoWifiUssdPost,
      ),
      ('GET', '/api/v1/cards/ledger'): _GatewayHttpRoute(
        _handleCardsLedgerGet,
      ),
      ('POST', '/api/v1/cards/ledger/keepalive'): _GatewayHttpRoute(
        _handleCardsLedgerKeepAlivePost,
      ),
      ('GET', '/api/v1/logs'): _GatewayHttpRoute(_handleLogsGet),
    };
  }

  Future<void> _dispatchHttpRequest(HttpRequest request) async {
    try {
      final route = _httpRouteTable[(request.method, request.uri.path)];
      if (route != null && !route.requiresAuth) {
        await route.handler(request);
        return;
      }
      if (!await _authorized(request)) {
        await _writeJson(request.response, HttpStatus.unauthorized, {
          'error': 'unauthorized',
        });
        return;
      }
      if (route == null) {
        await _writeJson(request.response, HttpStatus.notFound, {
          'error': 'not_found',
        });
        return;
      }
      await route.handler(request);
    } catch (error) {
      final code = RemoteGatewayService._errorCode(error);
      final statusCode =
          (error is RemoteGatewayException || error is ReaderBusyException)
          ? HttpStatus.conflict
          : HttpStatus.internalServerError;
      _recordFailure(request.uri.path, error, code);
      try {
        await _writeJson(request.response, statusCode, {
          'error': code,
          'detail': RemoteGatewayService._redactSensitiveText(error.toString()),
        });
      } catch (_) {
        try {
          await request.response.close();
        } catch (_) {}
      }
    }
  }

  Future<void> _handleRootDashboardHtml(HttpRequest request) async {
    request.response
      ..statusCode = HttpStatus.ok
      ..headers.contentType = ContentType.html
      ..headers.set(HttpHeaders.serverHeader, 'SimPilot Gateway')
      ..headers.set(HttpHeaders.cacheControlHeader, 'no-store')
      ..headers.set('X-Content-Type-Options', 'nosniff')
      ..headers.set('X-Frame-Options', 'DENY')
      ..headers.set('Referrer-Policy', 'no-referrer')
      ..headers.set(
        'Content-Security-Policy',
        "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; img-src 'self' data:; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
      )
      ..add(RemoteGatewayService._dashboardHtmlBytes);
    await request.response.close();
  }

  Future<void> _handleStatusGet(HttpRequest request) async {
    await _writeJson(request.response, HttpStatus.ok, await status());
  }

  Future<void> _handleProfilesGet(HttpRequest request) async {
    final profiles = (await listProfiles())
        .map(_redactHttpProfileMap)
        .toList(growable: false);
    await _writeJson(request.response, HttpStatus.ok, {'profiles': profiles});
  }

  Future<void> _handleDefaultPost(HttpRequest request) async {
    await _writeJson(
      request.response,
      HttpStatus.ok,
      await setDefaultProfile(),
    );
  }

  Future<void> _handleSwitchPost(HttpRequest request) async {
    final body = await _readJsonBody(request);
    final profile = body['profile'];
    if (profile is! String) {
      throw const RemoteGatewayException('profile_required');
    }
    final tempMin = body['temporaryMinutes'];
    final duration = tempMin is num && tempMin > 0
        ? Duration(minutes: tempMin.toInt().clamp(1, 120))
        : null;
    await _writeJson(
      request.response,
      HttpStatus.ok,
      await switchProfile(profile, duration: duration),
    );
  }

  Future<void> _handleNetworkKickPost(HttpRequest request) async {
    final ok = await _profiles.accelerateNetworkSearch();
    await _writeJson(request.response, HttpStatus.ok, {
      'status': 'kicked',
      'success': ok,
    });
  }

  Future<void> _handleVowifiGet(HttpRequest request) async {
    final vowifi = await _profiles.vowifiStatus();
    await _writeJson(request.response, HttpStatus.ok, {
      'available': vowifi?.available ?? false,
      'enabled': vowifi?.enabled ?? false,
      'mode': vowifi?.mode.value,
      'roamingEnabled': vowifi?.roamingEnabled ?? false,
      'roamingMode': vowifi?.roamingMode.value,
      'error': vowifi?.error,
    });
  }

  Future<void> _handleVowifiEnabledPost(HttpRequest request) async {
    final body = await _readJsonBody(request);
    final enabled = body['enabled'];
    if (enabled is! bool) {
      throw const RemoteGatewayException('enabled_required');
    }
    final vowifi = await _profiles.setVowifiEnabled(enabled);
    await _writeJson(request.response, HttpStatus.ok, {
      'success': vowifi != null,
      'enabled': vowifi?.enabled ?? false,
      'mode': vowifi?.mode.value,
    });
  }

  Future<void> _handleVowifiModePost(HttpRequest request) async {
    final body = await _readJsonBody(request);
    final raw = body['mode'];
    if (raw is! num) throw const RemoteGatewayException('mode_required');
    final mode = VowifiCallingMode.fromValue(raw.toInt());
    if (mode == VowifiCallingMode.unknown) {
      throw const RemoteGatewayException('mode_invalid');
    }
    final vowifi = await _profiles.setVowifiMode(mode);
    await _writeJson(request.response, HttpStatus.ok, {
      'success': vowifi != null,
      'enabled': vowifi?.enabled ?? false,
      'mode': vowifi?.mode.value,
    });
  }

  Future<void> _handleVowifiReloadPost(HttpRequest request) async {
    final ok = await _profiles.reloadVowifi();
    await _writeJson(request.response, HttpStatus.ok, {'success': ok});
  }

  Future<void> _handleRenamePost(HttpRequest request) async {
    final body = await _readJsonBody(request);
    final profile = body['profile'];
    final alias = body['alias'];
    if (profile is! String) {
      throw const RemoteGatewayException('profile_required');
    }
    if (alias is! String) throw const RemoteGatewayException('alias_required');
    await _writeJson(
      request.response,
      HttpStatus.ok,
      _redactHttpActionMap(await renameProfile(profile, alias)),
    );
  }

  Future<void> _handleReadersGet(HttpRequest request) async {
    await _writeJson(request.response, HttpStatus.ok, {
      'readers': await listReaders(),
    });
  }

  Future<void> _handleReaderPost(HttpRequest request) async {
    final body = await _readJsonBody(request);
    final reader = body['reader'];
    if (reader is! String) {
      throw const RemoteGatewayException('reader_not_found');
    }
    await _writeJson(
      request.response,
      HttpStatus.ok,
      await selectReader(reader),
    );
  }

  Future<void> _handleKeepAliveGet(HttpRequest request) async {
    final rules = (await listKeepAliveRules())
        .map(_redactHttpKeepAliveMap)
        .toList(growable: false);
    await _writeJson(request.response, HttpStatus.ok, {'rules': rules});
  }

  Future<void> _handleKeepAlivePost(HttpRequest request) async {
    final body = await _readJsonBody(request);
    final profile = body['profile'];
    if (profile is! String) {
      throw const RemoteGatewayException('profile_required');
    }
    final runNow = RemoteGatewayService._optionalBoolField(
      body,
      'runNow',
      errorCode: 'invalid_run_now',
    );
    if (runNow == true) {
      await _writeJson(
        request.response,
        HttpStatus.ok,
        _redactHttpActionMap(await runKeepAliveNow(profile)),
      );
    } else {
      final rawDays = body['intervalDays'];
      if (rawDays != null && rawDays is! num) {
        throw const RemoteGatewayException('invalid_interval_days');
      }
      final rawDwell = body['dwellSeconds'];
      if (rawDwell != null && rawDwell is! num) {
        throw const RemoteGatewayException('invalid_dwell_seconds');
      }
      final days = (rawDays as num?)?.toInt() ?? 90;
      final dwell = (rawDwell as num?)?.toInt() ?? 180;
      await _writeJson(
        request.response,
        HttpStatus.ok,
        _redactHttpActionMap(
          await setKeepAliveRule(
            profile,
            intervalDays: days,
            dwellSeconds: dwell,
          ),
        ),
      );
    }
  }

  Future<void> _handleSmsRetryPost(HttpRequest request) async {
    final delivered = await _retryFailedSms(automatic: false);
    await _writeJson(request.response, HttpStatus.ok, {
      'deliveredCount': delivered,
    });
  }

  Future<void> _handleDownloadPost(HttpRequest request) async {
    final body = await _readJsonBody(request);
    final code = body['activationCode'];
    if (code is! String) {
      throw const RemoteGatewayException('activation_code_required');
    }
    final cc = RemoteGatewayService._optionalStringField(
      body,
      'confirmationCode',
      errorCode: 'invalid_confirmation_code',
    );
    await _writeJson(
      request.response,
      HttpStatus.ok,
      _redactHttpActionMap(await downloadProfile(code, confirmationCode: cc)),
    );
  }

  Future<void> _handleDeleteRequestPost(HttpRequest request) async {
    final body = await _readJsonBody(request);
    final profile = body['profile'];
    if (profile is! String) {
      throw const RemoteGatewayException('profile_required');
    }
    await _writeJson(
      request.response,
      HttpStatus.ok,
      _redactHttpActionMap(await requestDeleteProfile(profile)),
    );
  }

  Future<void> _handleDeleteConfirmPost(HttpRequest request) async {
    final body = await _readJsonBody(request);
    final token = body['token'];
    if (token is! String) throw const RemoteGatewayException('token_required');
    final rawProfile = body['profile'];
    if (rawProfile == null) {
      throw const RemoteGatewayException('profile_required');
    }
    if (rawProfile is! String) {
      throw const RemoteGatewayException('invalid_profile');
    }
    final expectedProfile = rawProfile.trim();
    if (expectedProfile.isEmpty) {
      throw const RemoteGatewayException('profile_required');
    }
    await _writeJson(
      request.response,
      HttpStatus.ok,
      _redactHttpActionMap(
        await confirmDeleteProfile(token, expectedProfile: expectedProfile),
      ),
    );
  }

  Future<void> _handleDeleteCancelPost(HttpRequest request) async {
    _pendingDeletion = null;
    await _writeJson(request.response, HttpStatus.ok, {'status': 'cancelled'});
  }

  Future<void> _handleBackPost(HttpRequest request) async {
    await _writeJson(request.response, HttpStatus.ok, await revertProfile());
  }

  Future<void> _handleProxyGet(HttpRequest request) async {
    final settings = AppSettings();
    _proxyLinkage.updateConfig(
      controllerUrl: settings.proxyControllerUrl,
      secret: settings.proxySecret,
    );
    final currentNode = await _proxyLinkage.getCurrentNode(
      settings.proxyTargetGroup,
    );
    final groups = await _proxyLinkage.getSelectorGroups();
    final targetGroupInfo =
        groups.where((g) => g.name == settings.proxyTargetGroup).firstOrNull ??
        (groups.isNotEmpty ? groups.first : null);
    await _writeJson(request.response, HttpStatus.ok, {
      'enabled': settings.proxyLinkageEnabled,
      'controllerUrl': settings.proxyControllerUrl,
      'targetGroup': settings.proxyTargetGroup,
      'autoRestore': settings.proxyAutoRestore,
      'currentNode': currentNode,
      'lastLinkedNode': _lastLinkedProxyNode,
      'snapshotNode': _proxySnapshot?.node,
      'selectorGroups': groups.map((g) => g.name).toList(),
      if (targetGroupInfo != null)
        'group': {
          'name': targetGroupInfo.name,
          'type': targetGroupInfo.type,
          'now': targetGroupInfo.now,
          'all': targetGroupInfo.all,
        },
      'customRules': _redactHttpProxyRules(settings.proxyCustomRules),
    });
  }

  Future<void> _handleProxyTestPost(HttpRequest request) async {
    final body = await _readJsonBody(
      request,
    ).catchError((_) => <String, Object?>{});
    final settings = AppSettings();
    final rawControllerUrl = body['controllerUrl'];
    if (rawControllerUrl != null && rawControllerUrl is! String) {
      throw const RemoteGatewayException('invalid_controller_url');
    }
    final savedUrl = ProxyLinkageService.normalizeControllerUrl(
      settings.proxyControllerUrl,
    );
    final testUrl =
        rawControllerUrl is String && rawControllerUrl.trim().isNotEmpty
        ? ProxyLinkageService.normalizeControllerUrl(rawControllerUrl)
        : savedUrl;
    if (!ProxyLinkageService.isLoopbackControllerUrl(testUrl)) {
      throw const RemoteGatewayException('invalid_controller_url');
    }
    final rawSecret = RemoteGatewayService._optionalStringField(
      body,
      'secret',
      errorCode: 'invalid_secret',
    );
    final explicitSecret = rawSecret != null && rawSecret.trim().isNotEmpty
        ? rawSecret.trim()
        : null;
    final testSecret =
        explicitSecret ?? (testUrl == savedUrl ? settings.proxySecret : null);
    final testService = ProxyLinkageService(
      controllerUrl: testUrl,
      secret: testSecret,
    );
    try {
      final conn = await testService.testConnection();
      final groups = conn.alive
          ? await testService.getSelectorGroups()
          : const <ProxyGroupInfo>[];
      await _writeJson(request.response, HttpStatus.ok, {
        'alive': conn.alive,
        'version': conn.version,
        'error': conn.error == null
            ? null
            : RemoteGatewayService._redactSensitiveText(conn.error!),
        'groups': groups
            .map((g) => {'name': g.name, 'now': g.now, 'all': g.all})
            .toList(),
      });
    } finally {
      testService.close();
    }
  }

  Future<void> _handleProxyConfigPost(HttpRequest request) async {
    final body = await _readJsonBody(request);
    final settings = AppSettings();
    if (body.containsKey('controllerUrl')) {
      if (body['controllerUrl'] is! String ||
          !ProxyLinkageService.isLoopbackControllerUrl(
            body['controllerUrl'] as String,
          )) {
        throw const RemoteGatewayException('invalid_controller_url');
      }
    }
    final secretVal = RemoteGatewayService._optionalStringField(
      body,
      'secret',
      errorCode: 'invalid_secret',
    );
    final targetGroupVal = RemoteGatewayService._optionalStringField(
      body,
      'targetGroup',
      errorCode: 'invalid_target_group',
    );
    final enabledVal = RemoteGatewayService._optionalBoolField(
      body,
      'enabled',
      errorCode: 'invalid_enabled',
    );
    if (body.containsKey('enabled') && enabledVal == null) {
      throw const RemoteGatewayException('invalid_enabled');
    }
    final autoRestoreVal = RemoteGatewayService._optionalBoolField(
      body,
      'autoRestore',
      errorCode: 'invalid_auto_restore',
    );
    if (body.containsKey('autoRestore') && autoRestoreVal == null) {
      throw const RemoteGatewayException('invalid_auto_restore');
    }
    Map<String, String>? validatedCustomRules;
    if (body.containsKey('customRules')) {
      final rawRules = body['customRules'];
      if (rawRules is! Map) {
        throw const RemoteGatewayException('invalid_custom_rules');
      }
      if (rawRules.length > RemoteGatewayService._maxProxyCustomRules) {
        throw const RemoteGatewayException('custom_rules_too_large');
      }
      final opaqueToIccid = <String, String>{};
      final hasOpaqueKey = rawRules.keys.any(
        (k) =>
            k is String &&
            RemoteGatewayService._opaqueIdPattern.hasMatch(k.trim()),
      );
      if (hasOpaqueKey) {
        for (final existingKey in settings.proxyCustomRules.keys) {
          final trimmedExisting = existingKey.trim();
          if (RemoteGatewayService._rawIccidPattern.hasMatch(trimmedExisting)) {
            opaqueToIccid[_opaqueProfileId(trimmedExisting)] = trimmedExisting;
          }
        }
        final knownProfiles = await _profiles.listProfiles().catchError(
          (Object _) => const <RemoteProfileEntry>[],
        );
        for (final profile in knownProfiles) {
          opaqueToIccid[_opaqueProfileId(profile.iccid)] = profile.iccid;
        }
      }
      final map = <String, String>{};
      for (final entry in rawRules.entries) {
        final k = entry.key;
        final v = entry.value;
        if (k is! String || v is! String) {
          throw const RemoteGatewayException('invalid_custom_rules');
        }
        final cleanKey = k.trim();
        final cleanVal = v.trim();
        if (cleanKey.isEmpty ||
            cleanVal.isEmpty ||
            cleanKey.length > RemoteGatewayService._maxProxyRuleFieldLength ||
            cleanVal.length > RemoteGatewayService._maxProxyRuleFieldLength) {
          throw const RemoteGatewayException('invalid_custom_rules');
        }
        final String resolvedKey;
        if (RemoteGatewayService._opaqueIdPattern.hasMatch(cleanKey)) {
          final matchedIccid = opaqueToIccid[cleanKey.toLowerCase()];
          if (matchedIccid == null) {
            throw const RemoteGatewayException('profile_not_found');
          }
          resolvedKey = matchedIccid;
        } else {
          resolvedKey = cleanKey;
        }
        map[resolvedKey] = cleanVal;
      }
      validatedCustomRules = map;
    }
    if (enabledVal != null) {
      await settings.setProxyLinkageEnabled(enabledVal);
    }
    if (body['controllerUrl'] is String) {
      await settings.setProxyControllerUrl(
        ProxyLinkageService.normalizeControllerUrl(
          body['controllerUrl'] as String,
        ),
      );
    }
    if (body.containsKey('secret')) {
      await settings.setProxySecret(secretVal);
    }
    if (targetGroupVal != null) {
      await settings.setProxyTargetGroup(targetGroupVal);
    }
    if (autoRestoreVal != null) {
      await settings.setProxyAutoRestore(autoRestoreVal);
    }
    if (validatedCustomRules != null) {
      await settings.setProxyCustomRules(validatedCustomRules);
    }
    _proxyLinkage.updateConfig(
      controllerUrl: settings.proxyControllerUrl,
      secret: settings.proxySecret,
    );
    await _writeJson(request.response, HttpStatus.ok, {'status': 'saved'});
  }

  Future<void> _handleProxySwitchPost(HttpRequest request) async {
    final body = await _readJsonBody(request);
    final settings = AppSettings();
    _proxyLinkage.updateConfig(
      controllerUrl: settings.proxyControllerUrl,
      secret: settings.proxySecret,
    );
    final group =
        RemoteGatewayService._optionalStringField(
          body,
          'group',
          errorCode: 'invalid_target_group',
        ) ??
        settings.proxyTargetGroup;
    final node = body['node'];
    if (node is! String) throw const RemoteGatewayException('node_required');
    final res = await _proxyLinkage.selectNode(group, node);
    if (res.success) {
      _lastLinkedProxyNode = node;
    }
    await _writeJson(request.response, HttpStatus.ok, res.toJson());
  }

  Future<void> _handleLocationGet(HttpRequest request) async {
    await _writeJson(
      request.response,
      HttpStatus.ok,
      await locationStatus(),
    );
  }

  Future<void> _handleLocationPost(HttpRequest request) async {
    final body = await _readJsonBody(request);
    final rawLat = body['latitude'];
    final rawLng = body['longitude'];
    final latitude = rawLat is num ? rawLat.toDouble() : null;
    final longitude = rawLng is num ? rawLng.toDouble() : null;
    if (latitude == null ||
        longitude == null ||
        !latitude.isFinite ||
        !longitude.isFinite) {
      throw const RemoteGatewayException('coordinates_required');
    }
    if (latitude < -90 || latitude > 90) {
      throw const RemoteGatewayException('latitude_out_of_range');
    }
    if (longitude < -180 || longitude > 180) {
      throw const RemoteGatewayException('longitude_out_of_range');
    }
    final label = RemoteGatewayService._optionalStringField(
      body,
      'label',
      errorCode: 'invalid_label',
    )?.trim();
    final mode = RemoteGatewayService._optionalStringField(
      body,
      'mode',
      errorCode: 'invalid_mode',
    );
    final ok = await applyManualLocation(
      latitude: latitude,
      longitude: longitude,
      label: label == null || label.isEmpty ? '远程指定位置' : label,
      mode: mode,
    );
    await _writeJson(
      request.response,
      ok ? HttpStatus.ok : HttpStatus.conflict,
      {
        'success': ok,
        if (!ok) 'error': 'injection_failed',
        ...await locationStatus(),
      },
    );
  }

  Future<void> _handleLocationDelete(HttpRequest request) async {
    final ok = await stopMockLocation();
    await _writeJson(request.response, HttpStatus.ok, {
      'success': ok,
      ...await locationStatus(),
    });
  }

  Future<void> _handleDashboardGet(HttpRequest request) async {
    await _writeJson(
      request.response,
      HttpStatus.ok,
      await _dashboardPayload(),
    );
  }

  Future<void> _handleSmsHistoryGet(HttpRequest request) async {
    final limit =
        int.tryParse(request.uri.queryParameters['limit'] ?? '') ?? 50;
    final entries = await _smsRelay.loadHistory().catchError(
      (Object _) => const <SmsHistoryEntry>[],
    );
    final sorted = entries.toList()
      ..sort((a, b) => b.receivedAtMillis.compareTo(a.receivedAtMillis));
    await _writeJson(request.response, HttpStatus.ok, {
      'messages': sorted
          .take(limit.clamp(1, 200))
          .map(
            (entry) => {
              'id': entry.id,
              'sender': entry.sender,
              'body': entry.body,
              if (entry.otp != null) 'otp': entry.otp,
              'slotIndex': entry.slotIndex,
              'carrierName': entry.carrierName,
              'receivedAtMillis': entry.receivedAtMillis,
              'mode': entry.mode,
              'delivered': entry.delivered,
              if (entry.errorCode != null) 'errorCode': entry.errorCode,
            },
          )
          .toList(growable: false),
    });
  }

  Future<void> _handleDataGuardPost(HttpRequest request) async {
    final body = await _readJsonBody(request);
    final settings = AppSettings();
    final enabledVal = RemoteGatewayService._optionalBoolField(
      body,
      'enabled',
      errorCode: 'invalid_enabled',
    );
    if (body.containsKey('enabled') && enabledVal == null) {
      throw const RemoteGatewayException('invalid_enabled');
    }
    final restoreOnRevertVal = RemoteGatewayService._optionalBoolField(
      body,
      'restoreOnRevert',
      errorCode: 'invalid_restore_on_revert',
    );
    if (body.containsKey('restoreOnRevert') && restoreOnRevertVal == null) {
      throw const RemoteGatewayException('invalid_restore_on_revert');
    }
    if (enabledVal != null) {
      await settings.setDataGuardEnabled(enabledVal);
    }
    if (restoreOnRevertVal != null) {
      await settings.setDataGuardRestoreOnRevert(restoreOnRevertVal);
    }
    final capabilities = await _dataGuard.capabilities();
    await _writeJson(request.response, HttpStatus.ok, {
      'enabled': settings.dataGuardEnabled,
      'restoreOnRevert': settings.dataGuardRestoreOnRevert,
      'capabilities': capabilities.toJson(),
    });
  }

  Future<void> _handleDataGuardApplyPost(HttpRequest request) async {
    final body = await _readJsonBody(request);
    final rawSub = body['subscriptionId'];
    if (rawSub != null && rawSub is! num) {
      throw const RemoteGatewayException('invalid_subscription_id');
    }
    final requested = rawSub is num ? rawSub.toInt() : null;
    if (requested == null && _session?.guardSubscriptionId == null) {
      await _refreshCachedNetworkSnapshot();
    }
    final subId =
        requested ??
        _session?.guardSubscriptionId ??
        (_networkStatus?.subscriptions ?? const <NetworkStatusSubscription>[])
            .map((s) => s.subscriptionId)
            .firstWhere((id) => id >= 0, orElse: () => -1);
    if (subId < 0) {
      throw const RemoteGatewayException('subscription_not_found');
    }
    final result = await _dataGuard.lockdown(subId);
    _lastGuardResult = result;
    await _writeJson(request.response, HttpStatus.ok, result.toJson());
  }

  Future<void> _handleBotPost(HttpRequest request) async {
    final body = await _readJsonBody(request);
    final payload = await _executeLocalBotCommand(
      text: RemoteGatewayService._optionalStringField(
        body,
        'text',
        errorCode: 'invalid_text',
      ),
      callbackData: RemoteGatewayService._optionalStringField(
        body,
        'callbackData',
        errorCode: 'invalid_callback_data',
      ),
    );
    await _writeJson(request.response, HttpStatus.ok, payload);
  }

  Future<void> _handleWebhookConfigurePost(HttpRequest request) async {
    final bearerAuthenticated = _hasValidBearerToken(request);
    final body = await _readJsonBody(request);
    final endpoint = RemoteGatewayService._optionalStringField(
      body,
      'endpoint',
      errorCode: 'invalid_endpoint',
    )?.trim();
    final token = RemoteGatewayService._optionalStringField(
      body,
      'token',
      errorCode: 'token_required',
    )?.trim();
    final enabled =
        RemoteGatewayService._optionalBoolField(
          body,
          'enabled',
          errorCode: 'invalid_enabled',
        ) ??
        true;
    if (endpoint == null || !SmsRelayService.isSecureEndpoint(endpoint)) {
      throw const RemoteGatewayException('invalid_endpoint');
    }
    if (!bearerAuthenticated &&
        !RemoteGatewayService._isLoopbackWebhookEndpoint(endpoint)) {
      await _writeJson(request.response, HttpStatus.unauthorized, {
        'error': 'unauthorized',
      });
      return;
    }
    if (token == null || token.isEmpty) {
      throw const RemoteGatewayException('token_required');
    }
    if (!RemoteGatewayService._webhookTokenPattern.hasMatch(token)) {
      throw const RemoteGatewayException('invalid_token');
    }
    await _smsRelay.saveConfiguration(
      mode: SmsRelayMode.webhook,
      endpoint: endpoint,
      telegramChatId: null,
      token: token,
      enabled: enabled,
    );
    _configuration = await _smsRelay.loadGatewayConfiguration();
    await _writeJson(request.response, HttpStatus.ok, {
      'status': 'saved',
      'endpoint': endpoint,
      // The apiToken is deliberately not echoed: this endpoint is reachable
      // from loopback without credentials, so returning it would hand the
      // gateway token to any app on the phone. The hub authenticates with
      // the webhook token it already owns.
    });
  }

  Future<void> _handleExternalVoWifiStatusGet(HttpRequest request) async {
    await _writeJson(
      request.response,
      HttpStatus.ok,
      RemoteGatewayService.buildExternalVoWifiSnapshot(),
    );
  }

  Future<void> _handleExternalVoWifiConnectPost(HttpRequest request) async {
    final body = await _readJsonBody(request);
    await _writeJson(
      request.response,
      HttpStatus.ok,
      await _connectExternalVoWifi(body),
    );
  }

  Future<void> _handleExternalVoWifiDisconnectPost(HttpRequest request) async {
    final svc = VoWifiSessionOwner.instance.service;
    if (svc != null && svc.active) {
      await svc.stop();
    }
    await _writeJson(request.response, HttpStatus.ok, {'status': 'stopped'});
  }

  Future<void> _handleExternalVoWifiSmsPost(HttpRequest request) async {
    final body = await _readJsonBody(request);
    final peer = (body['peer'] as String?)?.trim() ?? '';
    final message = (body['message'] as String?)?.trim() ?? '';
    if (peer.isEmpty) throw const RemoteGatewayException('peer_required');
    if (message.isEmpty) throw const RemoteGatewayException('message_required');
    if (message.length > 1000) {
      throw const RemoteGatewayException('message_too_long');
    }
    final svc = VoWifiSessionOwner.instance.activeService;
    if (svc == null || !svc.messagingReady) {
      throw const RemoteGatewayException('vowifi_not_ready');
    }
    await svc.sendSms(peer, message);
    await _writeJson(request.response, HttpStatus.ok, {
      'status': 'sent',
      'peer': peer,
      'lineKey': svc.lineKey,
    });
  }

  Future<void> _handleExternalVoWifiUssdPost(HttpRequest request) async {
    final body = await _readJsonBody(request);
    final sessionId = (body['sessionId'] as String?)?.trim() ?? '';
    final cancel = body['cancel'] == true;
    if (cancel && sessionId.isNotEmpty) {
      await _cancelVoWifiUssd(sessionId);
      await _writeJson(request.response, HttpStatus.ok, {
        'status': 'cancelled',
        'sessionId': sessionId,
      });
      return;
    }
    if (!_isVoWifiUssdRegistered()) {
      throw const RemoteGatewayException('vowifi_not_ready');
    }
    final reply = (body['reply'] as String?)?.trim() ?? '';
    if (sessionId.isNotEmpty && reply.isNotEmpty) {
      final res = await _continueVoWifiUssd(sessionId, reply);
      await _writeJson(request.response, HttpStatus.ok, {
        'status': 'ok',
        'sessionId': sessionId,
        'reply': reply,
        'result': res,
      });
      return;
    }
    final code = (body['code'] as String?)?.trim() ?? '';
    if (code.isEmpty) throw const RemoteGatewayException('ussd_code_required');
    final res = await _sendVoWifiUssd(code);
    await _writeJson(request.response, HttpStatus.ok, {
      'status': 'ok',
      'code': code,
      'result': res,
    });
  }

  Future<void> _handleCardsLedgerGet(HttpRequest request) async {
    await _writeJson(
      request.response,
      HttpStatus.ok,
      await RemoteGatewayService.buildCardLedgerSnapshot(),
    );
  }

  Future<void> _handleCardsLedgerKeepAlivePost(HttpRequest request) async {
    final body = await _readJsonBody(request);
    final iccid = (body['iccid'] as String?)?.trim() ?? '';
    if (iccid.isEmpty) throw const RemoteGatewayException('iccid_required');
    final fromToday = body['fromToday'] is bool
        ? body['fromToday'] as bool
        : true;
    final deductCost = body['deductCost'] is bool
        ? body['deductCost'] as bool
        : false;
    final existing = await CardLedgerService().getLedger(iccid);
    if (existing == null) {
      throw const RemoteGatewayException('ledger_not_found');
    }
    final updated = await CardLedgerService().markKeepAliveDone(
      iccid,
      fromToday: fromToday,
      deductedCost: deductCost ? existing.cycleCost : null,
    );
    await _writeJson(request.response, HttpStatus.ok, {
      'status': 'updated',
      'iccid': updated?.iccid ?? iccid,
      'nextExpiryMs': updated?.nextExpiryMs,
      'balance': updated?.balance,
    });
  }

  Future<void> _handleLogsGet(HttpRequest request) async {
    await _writeJson(request.response, HttpStatus.ok, {
      'failures': _recentFailures,
    });
  }
}
