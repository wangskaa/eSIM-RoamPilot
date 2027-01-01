part of 'profiles_screen.dart';

int? _effectiveKeepAliveDays(EuiccProfile p) {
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

extension _ProfilesScreenMenusAndDialogs on _ProfilesScreenState {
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
      _setScreenState(() {});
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
    } catch (e, st) {
      logSwallowed(_log, '_showProfileContextMenu.checkDataUsage', e, st);
    }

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
      headerPod: ProfileMenuIdentityPod(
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
    _setScreenState(() {});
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
    _setScreenState(() {});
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
      _setScreenState(() {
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
      _setScreenState(() {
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
    _setScreenState(() {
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
    } catch (e, st) {
      logSwallowed(_log, '_showDataUsageDialog.getCardStatus', e, st);
    }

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

}
