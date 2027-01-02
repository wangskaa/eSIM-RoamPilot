part of 'profiles_screen.dart';

extension _ProfilesScreenReaderAndSync on _ProfilesScreenState {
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
    final simResetting =
        _adapter.refreshingUntil != null &&
        DateTime.now().isBefore(_adapter.refreshingUntil!);
    final syncDelay = simResetting
        ? const Duration(milliseconds: 4500)
        : const Duration(milliseconds: 900);
    _remoteSyncDebounce = Timer(syncDelay, () {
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
        _setScreenState(() {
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

    _syncLiveSnapshotToRemoteControl(
      reader.id,
      state,
      reader: reader,
      aidOverride: aid,
      clearAll: isNoCard == true || isUnsupported == true,
      clearPersistedEid: isUnsupported == true,
    );

    if (reader.id == _selectedReader?.id && mounted) {
      _setScreenState(() {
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
      _setScreenState(() {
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
                      _setScreenState(() {});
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
        _setScreenState(() {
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
      if (mounted) _setScreenState(() => _error = e);
    } finally {
      if (mounted && !skipLoading) {
        _setScreenState(() {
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

    final switchingMsg = AppLocalizations.of(context)!.switchedEstkSlot;
    _configuredData = null;
    _updateReaderSession(reader.id, (s) {
      s.loading = true;
      s.operationLoadingMessage = switchingMsg;
      s.configuredData = null;
      s.profiles = null;
      s.eid = null;
      s.info2 = null;
    });

    ForegroundCardSession.begin();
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
        _setScreenState(
          () => _error = "${AppLocalizations.of(context)!.switchFailed}: $e",
        );
      }
    } finally {
      ForegroundCardSession.end();
      if (mounted) {
        _setScreenState(() {
          _loading = false;
          _operationLoadingMessage = null;
        });
      }
    }
  }

  String? _knownEstkChipSelectorForReader(Reader reader) {
    final working = (_manager.getWorkingAid(reader.id) ?? reader.aid ?? '')
        .toUpperCase();
    if (working == 'A06573746B6D65FFFF4953442D522031') return 'estk:SE1';
    if (working == 'A06573746B6D65FFFF4953442D522030') return 'estk:SE0';
    return null;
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

    _setScreenState(() {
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
                _setScreenState(() {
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

    _setScreenState(() {
      _loading = true;
      _operationLoadingMessage = AppLocalizations.of(context)!.disconnecting;
    });

    try {
      await _adapter.disconnect();
      _adapter.removeReader(reader.id);

      // Clear local states
      if (mounted) {
        _setScreenState(() {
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
        _setScreenState(() {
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

    _setScreenState(() {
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
        _setScreenState(
          () => _error =
              "${AppLocalizations.of(context)!.deviceRefreshFailed}: $e",
        );
      }
    } finally {
      if (mounted) {
        _setScreenState(() {
          _loading = false;
          _operationLoadingMessage = null;
        });
      }
    }
  }

  void _syncLiveSnapshotToRemoteControl(
    String readerId,
    ReaderState state, {
    Reader? reader,
    String? aidOverride,
    bool clearAll = false,
    bool clearPersistedEid = false,
  }) {
    if (clearPersistedEid) {
      unawaited(AppSettings().clearPersistedEid(readerId));
    }
    if (clearAll) {
      LpaRemoteProfileControl.clearLiveReaderSnapshot(readerId);
      VoWifiSessionOwner.instance.syncReaderProfiles(readerId, const []);
      return;
    }
    final effectiveAid =
        aidOverride ?? _manager.getWorkingAid(readerId) ?? reader?.aid;
    if (state.profiles != null) {
      VoWifiSessionOwner.instance.syncReaderProfiles(
        readerId,
        state.profiles!.map(
          (p) => (iccid: p.iccid, alias: p.displayName, enabled: p.enabled),
        ),
        workingAid: effectiveAid,
      );
    }
    if (state.profiles != null ||
        state.eid != null ||
        state.info2 != null ||
        reader?.isEstkMax == true) {
      LpaRemoteProfileControl.primeLiveReaderSnapshot(
        readerId: readerId,
        workingAid: effectiveAid,
        profiles: state.profiles,
        eid: state.eid,
        freeNonVolatileMemoryBytes:
            state.info2?.extCardResource?.freeNonVolatileMemory,
        freeVolatileMemoryBytes:
            state.info2?.extCardResource?.freeVolatileMemory,
        isEstkMax: reader?.isEstkMax == true ? true : null,
      );
    }
  }

  void _updateReaderSession(
    String readerId,
    void Function(ReaderState) action,
  ) {
    if (!mounted) return;
    final state = _readerStates.putIfAbsent(readerId, () => ReaderState());
    action(state);
    final matchedReader = _readers.where((r) => r.id == readerId).firstOrNull;
    _syncLiveSnapshotToRemoteControl(
      readerId,
      state,
      reader: matchedReader,
      clearAll:
          state.status == ReaderStatus.noCard ||
          state.status == ReaderStatus.unsupported,
      clearPersistedEid: state.status == ReaderStatus.unsupported,
    );

    if (_selectedReader?.id == readerId) {
      _setScreenState(() {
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
          (isRefreshWindowActive &&
              (isTransientProfileSwitchError(e) ||
                  (e is AppException &&
                      e.code == AppErrorCode.ERROR_CARD_NOT_PRESENT) ||
                  (e is PlatformException && e.code == 'NO_CARD'))) ||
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
            _setScreenState(() {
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
        _setScreenState(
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
        _updateReaderSession(
          reader.id,
          (session) => session.configuredData = null,
        );
        if (mounted && _selectedReader?.id == reader.id) {
          _configuredData = null;
        }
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
      if (LpaRemoteProfileControl.chipSlotForAid(aid) == 'SE0') {
        unawaited(AppSettings().savePersistedEid(reader.id, eid));
      }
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
        } catch (e, st) {
          logSwallowed(_log, '_triggerBleReaderScan.web', e, st);
        }
      }
    } else {
      final newReaderId = await ble.showBluetoothReaderPicker(context);
      if (newReaderId != null && mounted) {
        await _loadReaders(skipLoading: true);
        try {
          final reader = _readers.firstWhere((r) => r.id == newReaderId);
          await _selectReader(reader, userInitiated: true);
        } catch (e, st) {
          logSwallowed(_log, '_triggerBleReaderScan.native', e, st);
        }
      }
    }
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
          _setScreenState(() {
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
          _setScreenState(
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


  Future<bool> _handleInvalidPassword(Object e) async {
    final errorStr = e.toString();

    if (e is RemoCardInvalidPasswordException ||
        errorStr.contains('RemoCardInvalidPasswordException') ||
        errorStr.contains('401')) {
      if (mounted && !_isPrompting) {
        _isPrompting = true;

        // Hide loading so it doesn't overlap with dialog
        if (mounted) {
          _setScreenState(() {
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
          } catch (e, st) {
            logSwallowed(_log, '_handleInvalidPassword.parseUrl', e, st);
          }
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

}
