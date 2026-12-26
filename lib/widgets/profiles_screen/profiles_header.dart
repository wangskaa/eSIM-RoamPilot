import 'package:flutter/material.dart';

import '../../adapter/euicc_adapter.dart';
import '../../l10n/app_localizations.dart';
import '../../models/asn1/rsp_definitions.g.dart';
import '../../services/notification_service.dart';
import '../../theme/app_theme.dart';
import 'action_button.dart';
import 'eid_container.dart';
import 'reader_dropdown.dart';
import 'reader_helper.dart';
import 'reader_tabs.dart';
import 'switch_mode_button.dart';

/// Integrated One-Piece Titanium Hardware Cockpit Pod (`ProfilesHeader`).
///
/// Combines reader slot switching, chip EID & 10-segment NVRAM telemetry,
/// dual-core SE0/SE1 toggle, notification badge, and primary `+` CTA inside
/// one cohesive recessed cockpit surface (auto-compressing to a single slim
/// row when only 1 non-removable reader is present on mobile).
class ProfilesHeader extends StatefulWidget {
  final bool isWide;
  final bool useTabs;
  final bool isExtremelySmall;
  final double padding;
  final double paddingV;
  final List<Reader> readers;
  final Reader? selectedReader;
  final TabController? tabController;
  final String? eid;
  final String? status;
  final EUICCInfo2? info2;
  final bool showFullEid;
  final GlobalKey downloadButtonKey1;
  final GlobalKey downloadButtonKey2;
  final Function(Reader) onReaderChanged;
  final Function(Reader) onReaderRemove;
  final VoidCallback onReaderOpen;
  final VoidCallback onDisconnect;
  final VoidCallback onToggleEidVisibility;
  final Function(GlobalKey) onEidContextMenu;
  final VoidCallback? onDownload;
  final Function(GlobalKey)? onBatchDownload;
  final VoidCallback? onNotifications;
  final List<Widget> extraActions;
  final VoidCallback onRefreshNotifications;
  final String? currentMode;
  final String? alternativeMode;
  final VoidCallback? onSwitchMode;
  final bool isLocked;

  const ProfilesHeader({
    super.key,
    required this.isWide,
    required this.useTabs,
    required this.isExtremelySmall,
    required this.padding,
    required this.paddingV,
    required this.readers,
    required this.selectedReader,
    required this.tabController,
    required this.eid,
    this.status,
    required this.info2,
    required this.showFullEid,
    required this.downloadButtonKey1,
    required this.downloadButtonKey2,
    required this.onReaderChanged,
    required this.onReaderRemove,
    required this.onReaderOpen,
    required this.onDisconnect,
    required this.onToggleEidVisibility,
    required this.onEidContextMenu,
    required this.onSwitchMode,
    required this.onDownload,
    required this.onBatchDownload,
    required this.onNotifications,
    this.extraActions = const <Widget>[],
    required this.onRefreshNotifications,
    this.currentMode,
    this.alternativeMode,
    this.isLocked = false,
  });

  @override
  State<ProfilesHeader> createState() => _ProfilesHeaderState();
}

class _ProfilesHeaderState extends State<ProfilesHeader> {
  final GlobalKey _eidGlobalKey = GlobalKey();

  bool get _canShowDisconnect {
    final sel = widget.selectedReader;
    if (sel == null) return false;
    return ReaderHelper.isPersistent(sel.id) || !widget.useTabs;
  }

  /// Pass-3 Single-Reader Slim Ergonomics: when only 1 built-in/non-persistent
  /// reader exists and we already have EID/status telemetry, skip the redundant
  /// upper selector row on narrow mobile screens to save 48dp of first-screen height!
  bool get _collapseSingleReaderRow {
    if (widget.isWide) return false;
    if (widget.readers.length != 1) return false;
    final only = widget.readers.first;
    if (ReaderHelper.isPersistent(only.id)) return false;
    return widget.eid != null || widget.status != null;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.readers.isEmpty) return const SizedBox.shrink();

    final tokens = PilotThemeTokens.of(context);
    final hasLowerRow =
        widget.eid != null ||
        widget.status != null ||
        widget.onSwitchMode != null ||
        widget.extraActions.isNotEmpty ||
        widget.onDownload != null;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        widget.padding,
        2,
        widget.padding,
        widget.paddingV + 2,
      ),
      child: Container(
        padding: EdgeInsets.all(widget.isExtremelySmall ? 7 : 9),
        decoration: BoxDecoration(
          color: tokens.cockpitSurface,
          borderRadius: BorderRadius.circular(tokens.cardRadius),
          border: Border.all(color: tokens.border),
        ),
        child: widget.isWide
            ? _buildWideSingleRow(context, tokens)
            : _buildMobileCockpit(context, tokens, hasLowerRow),
      ),
    );
  }

  Widget _buildWideSingleRow(BuildContext context, PilotThemeTokens tokens) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          flex: 28,
          child: Row(
            children: [
              Expanded(child: _buildReaderSelector(context)),
              if (_canShowDisconnect) ...[
                const SizedBox(width: 6),
                _buildDisconnectButton(context),
              ],
            ],
          ),
        ),
        if (widget.eid != null || widget.status != null) ...[
          Container(
            width: 1,
            height: 36,
            margin: const EdgeInsets.symmetric(horizontal: 12),
            color: tokens.border,
          ),
          Expanded(flex: 42, child: _buildEidContainer(context)),
        ] else
          const Spacer(flex: 42),
        const SizedBox(width: 12),
        _buildActionButtons(context),
      ],
    );
  }

  Widget _buildMobileCockpit(
    BuildContext context,
    PilotThemeTokens tokens,
    bool hasLowerRow,
  ) {
    final collapseTop = _collapseSingleReaderRow;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!collapseTop)
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(child: _buildReaderSelector(context)),
              if (_canShowDisconnect && !widget.useTabs) ...[
                const SizedBox(width: 6),
                _buildDisconnectButton(context),
              ],
            ],
          ),
        if (!collapseTop && hasLowerRow)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Divider(height: 1, color: tokens.borderSubtle),
          ),
        if (hasLowerRow)
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(child: _buildEidContainer(context)),
              SizedBox(width: widget.isExtremelySmall ? 4.0 : 8.0),
              _buildActionButtons(context),
            ],
          ),
      ],
    );
  }

  Widget _buildReaderSelector(BuildContext context) {
    if (widget.useTabs && widget.tabController != null) {
      return RepaintBoundary(
        child: ReaderTabs(
          key: const ValueKey('header_tabs'),
          tabController: widget.tabController!,
          readers: widget.readers,
        ),
      );
    }

    return buildReaderDropdown(
      context: context,
      selectedReader: widget.selectedReader,
      readers: widget.readers,
      showFullEid: widget.showFullEid,
      onChanged: (v) async {
        if (v != null) widget.onReaderChanged(v);
      },
      onRemove: widget.onReaderRemove,
      onOpen: widget.onReaderOpen,
    );
  }

  Widget _buildDisconnectButton(BuildContext context) {
    return ActionButton(
      onPressed: widget.onDisconnect,
      icon: Icons.link_off_rounded,
      label: AppLocalizations.of(context)!.disconnect,
      isDestructive: true,
    );
  }

  Widget _buildEidContainer(BuildContext context) {
    return RepaintBoundary(
      child: EidContainer(
        key: _eidGlobalKey,
        eid: widget.eid,
        status: widget.status,
        extCardResource: widget.info2?.extCardResource,
        showFullEid: widget.showFullEid,
        onToggleEidVisibility: widget.onToggleEidVisibility,
        onContextMenu: widget.onEidContextMenu,
      ),
    );
  }

  Widget _buildActionButtons(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final gap = widget.isExtremelySmall ? 4.0 : 6.0;
    final isChinese = Localizations.localeOf(context).languageCode == 'zh';

    return RepaintBoundary(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.onSwitchMode != null &&
              widget.currentMode != null &&
              widget.alternativeMode != null) ...[
            SwitchModeButton(
              topLabel: widget.currentMode!,
              bottomLabel: widget.alternativeMode!,
              onPressed: widget.isLocked ? null : widget.onSwitchMode,
            ),
            SizedBox(width: gap),
          ],
          if (widget.onNotifications != null) ...[
            ValueListenableBuilder<int>(
              valueListenable: NotificationService().pendingCount,
              builder: (context, badgeCount, _) {
                return ValueListenableBuilder<bool>(
                  valueListenable: NotificationService().isProcessing,
                  builder: (context, isProcessing, _) {
                    return ValueListenableBuilder<bool>(
                      valueListenable: NotificationService().isFetching,
                      builder: (context, isFetching, _) {
                        return ActionButton(
                          icon: Icons.notifications_none_rounded,
                          badgeCount: badgeCount,
                          onPressed: widget.onNotifications,
                          label: l10n.notifications,
                          isLoading: isProcessing || isFetching,
                        );
                      },
                    );
                  },
                );
              },
            ),
            SizedBox(width: gap),
          ],
          ..._interleave(widget.extraActions, SizedBox(width: gap)),
          if (widget.extraActions.isNotEmpty) SizedBox(width: gap),
          if (widget.onDownload != null)
            ActionButton(
              key: widget.isWide
                  ? widget.downloadButtonKey1
                  : widget.downloadButtonKey2,
              icon: Icons.add_rounded,
              isPrimary: true,
              inlineText: isChinese ? '写卡' : 'Add',
              onPressed: (widget.selectedReader != null && !widget.isLocked)
                  ? widget.onDownload
                  : null,
              onLongPress:
                  (widget.selectedReader != null &&
                      widget.onBatchDownload != null &&
                      !widget.isLocked)
                  ? () => widget.onBatchDownload!(
                      widget.isWide
                          ? widget.downloadButtonKey1
                          : widget.downloadButtonKey2,
                    )
                  : null,
              label: l10n.downloadProfile,
            ),
        ],
      ),
    );
  }

  List<Widget> _interleave(List<Widget> items, Widget separator) {
    if (items.isEmpty) return const <Widget>[];
    final out = <Widget>[];
    for (var i = 0; i < items.length; i++) {
      if (i > 0) out.add(separator);
      out.add(items[i]);
    }
    return out;
  }
}
