import 'dart:async';

import 'package:flutter/material.dart';
import 'package:logging/logging.dart';

import '../../l10n/app_localizations.dart';
import '../../models/euicc_profile.dart';
import '../../services/card_ledger_service.dart';
import '../../services/card_vault_service.dart';
import '../../settings/app_settings.dart';
import '../../theme/app_theme.dart';
import '../../utils/iccid_formatter.dart';
import '../../utils/profile_redaction.dart';
import '../../utils/swallowed_error.dart';
import '../common/pilot_visuals.dart';

final Logger _searchWidgetsLog = Logger('ProfileSearchAndIdentityWidgets');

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
class ProfileMenuIdentityPod extends StatefulWidget {
  const ProfileMenuIdentityPod({
    super.key,
    required this.profile,
    required this.onCopyIccid,
  });

  final EuiccProfile profile;
  final VoidCallback onCopyIccid;

  @override
  State<ProfileMenuIdentityPod> createState() =>
      _ProfileMenuIdentityPodState();
}

class _ProfileMenuIdentityPodState extends State<ProfileMenuIdentityPod> {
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
class CrossDomainSearchMatchesCard extends StatefulWidget {
  const CrossDomainSearchMatchesCard({
    super.key,
    required this.query,
    required this.onOpenVault,
    required this.onOpenBindings,
  });

  final String query;
  final VoidCallback onOpenVault;
  final VoidCallback onOpenBindings;

  @override
  State<CrossDomainSearchMatchesCard> createState() =>
      _CrossDomainSearchMatchesCardState();
}

class _CrossDomainSearchMatchesCardState
    extends State<CrossDomainSearchMatchesCard> {
  List<DormantEsimEntry> _vaultHits = const [];
  List<BoundServiceEntry> _bindingHits = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_queryCrossDomains());
  }

  @override
  void didUpdateWidget(covariant CrossDomainSearchMatchesCard oldWidget) {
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
    } catch (e, st) {
      // Non-fatal in mock/unit-test environments without SQLite initialized.
      logSwallowed(_searchWidgetsLog, '_queryCrossDomains', e, st);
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
