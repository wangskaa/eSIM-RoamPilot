part of 'profiles_screen.dart';

/// Defaults mirror what a purge is normally expected to do: take everything
/// the card is willing to give up. lpac's fixed set leaves the provisioning
/// and pre-loaded test profiles behind, which on some cards is every profile
/// they have, so those are on by default here too.
const List<({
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

extension _ProfilesScreenCardOps on _ProfilesScreenState {
  Future<List<EuiccProfile>> _fetchProfiles(
    Channel channel,
    Reader reader,
  ) async {
    if (mounted && _selectedReader?.id == reader.id) {
      _setScreenState(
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
      _setScreenState(() {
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
      _setScreenState(() {
        _loading = true;
        _togglingIccid = p.iccid;
        _error = null;
      });
      ForegroundCardSession.begin();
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
        ForegroundCardSession.end();
        _setSwitching(false);
        if (mounted) {
          _setScreenState(() {
            _loading = false;
            _togglingIccid = null;
          });
        }
      }
      return;
    }

    _setScreenState(() {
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

    var outerSwitchMarkerSet = false;
    ForegroundCardSession.begin();
    try {
      await _adapter.setProfileSwitchInProgress(true);
      outerSwitchMarkerSet = true;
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
                _setScreenState(() {
                  _operationLoadingMessage = enable
                      ? AppLocalizations.of(context)!.enablingProfile
                      : AppLocalizations.of(context)!.disablingProfile;
                });
              }

              var refreshRequested = false;
              await _adapter.runExclusive(() async {
                await _adapter.connect(reader);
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
                            readerId: reader.id,
                            chipSelector: _knownEstkChipSelectorForReader(
                              reader,
                            ),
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
                _setScreenState(() {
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
      if (outerSwitchMarkerSet) {
        try {
          await _adapter.setProfileSwitchInProgress(false);
        } catch (e, st) {
          logSwallowed(_log, '_toggleProfile.clearSwitchInProgress', e, st);
        }
      }
      ForegroundCardSession.end();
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
        _setScreenState(() {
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

    _setScreenState(() {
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
        _setScreenState(() => _operationLoadingMessage = null);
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

    _setScreenState(() {
      _deletingIccid = p.iccid;
      _operationLoadingMessage = AppLocalizations.of(context)!.deletingProfile;
      _error = null;
    });

    ForegroundCardSession.begin();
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
            _setScreenState(() {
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
      ForegroundCardSession.end();
      if (mounted) {
        _setScreenState(() {
          _deletingIccid = null;
          _operationLoadingMessage = null;
        });
      }
    }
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
    _setScreenState(() {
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
      final existingList = _readerStates[reader.id]?.profiles ?? _profiles;
      if (existingList != null && existingList.isNotEmpty) {
        final optimistic = existingList
            .map((p) => p.copyWith(enabled: p.iccid == profile.iccid))
            .toList(growable: false);
        _updateReaderState(
          reader,
          profiles: optimistic,
          eid: _eid,
          info2: _info2,
          clearError: true,
        );
      } else {
        await _listProfiles();
      }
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
        _setScreenState(() {
          _loading = false;
          _togglingIccid = null;
          _operationLoadingMessage = null;
        });
      }
    }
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

    _setScreenState(() {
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
          } catch (e, st) {
            logSwallowed(_log, '_renameProfile.syncLedgerLabel', e, st);
          }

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
        _setScreenState(() {});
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
        _setScreenState(() {});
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
      _setScreenState(() {});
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
      _setScreenState(() {});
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

}
