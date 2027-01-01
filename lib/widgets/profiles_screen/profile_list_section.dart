import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';

import '../../l10n/app_localizations.dart';
import '../../models/euicc_profile.dart';
import '../../plugins/plugin_manager.dart';
import '../../services/card_ledger_service.dart';
import '../../settings/app_settings.dart';
import '../../theme/pilot_theme_tokens.dart';
import '../../utils/profile_tag_utils.dart';
import '../../vowifi/session_owner.dart';
import '../profile_card.dart';

/// Titanium Cockpit Profile List Section:
/// - In Standard Mode (`!compactMode`), promotes enabled profile(s) into the
///   pinned `ACTIVE HERO` bay at top (fusing `heroVoWifiBayBuilder` into the
///   primary matching active card), and groups disabled profiles into the
///   `待机卡库` below with an auto-collapsible `🔍 筛选` pill when `<= 4` cards.
/// - In Compact Mode (`compactMode`), renders a high-density unified list/grid.
class ProfileListSection extends StatefulWidget {
  final List<EuiccProfile> profiles;
  final String? eid;
  final String? togglingIccid;
  final String? deletingIccid;
  final bool isWide;
  final bool isLocked;
  final double padding;
  final double paddingV;
  final Function(String iccid) getCardKey;
  final Function(EuiccProfile profile, bool value) onToggle;
  final Function(EuiccProfile profile, GlobalKey cardKey) onMenu;
  final void Function(
    EuiccProfile profile,
    GlobalKey cardKey,
    Offset? globalPosition,
  )?
  onMenuAt;
  final Function(EuiccProfile profile) onTagTap;
  final Future<void> Function()? onRefresh;
  final Widget? topCard;
  final Widget? Function(EuiccProfile heroProfile)? heroVoWifiBayBuilder;
  final Widget? searchBar;
  final int? totalProfileCount;
  final bool hasActiveSearch;

  const ProfileListSection({
    super.key,
    required this.profiles,
    this.eid,
    this.togglingIccid,
    this.deletingIccid,
    required this.isWide,
    required this.padding,
    required this.paddingV,
    required this.getCardKey,
    required this.onToggle,
    required this.onMenu,
    this.onMenuAt,
    required this.onTagTap,
    this.isLocked = false,
    this.onRefresh,
    this.topCard,
    this.heroVoWifiBayBuilder,
    this.searchBar,
    this.totalProfileCount,
    this.hasActiveSearch = false,
  });

  @override
  State<ProfileListSection> createState() => _ProfileListSectionState();
}

class _ProfileListSectionState extends State<ProfileListSection> {
  final ValueNotifier<double> _overscrollNotifier = ValueNotifier<double>(0);
  bool _filterExpanded = false;

  @override
  void dispose() {
    _overscrollNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppSettings(),
      builder: (context, _) => _buildListWithSettings(context),
    );
  }

  String? _resolvePrimaryVoWifiHeroIccid(List<EuiccProfile> activeProfiles) {
    if (activeProfiles.isEmpty || widget.heroVoWifiBayBuilder == null) {
      return null;
    }
    final activeSvc = VoWifiSessionOwner.instance.activeService;
    if (activeSvc != null &&
        VoWifiSessionOwner.isLikelyIccid(activeSvc.lineKey)) {
      final target = VoWifiSessionOwner.canonicalIccid(activeSvc.lineKey);
      for (final p in activeProfiles) {
        if (VoWifiSessionOwner.canonicalIccid(p.iccid) == target) {
          return p.iccid;
        }
      }
    }
    return activeProfiles.first.iccid;
  }

  ProfileCard _buildCard(
    EuiccProfile p, {
    required bool compactMode,
    bool isHero = false,
    Widget? embeddedVoWifiBay,
  }) {
    final cardKey = widget.getCardKey(p.iccid) as GlobalKey;
    return ProfileCard(
      key: ValueKey(p.iccid),
      cardKey: cardKey,
      profile: p,
      eid: widget.eid,
      isToggling: widget.togglingIccid == p.iccid,
      isDeleting: widget.deletingIccid == p.iccid,
      isLocked: widget.isLocked,
      isCompact: compactMode,
      isHero: isHero,
      embeddedVoWifiBay: embeddedVoWifiBay,
      onToggle: (v) => widget.onToggle(p, v),
      onMenu: () {
        if (widget.onMenuAt != null) {
          widget.onMenuAt!(p, cardKey, null);
        } else {
          widget.onMenu(p, cardKey);
        }
      },
      onSecondaryMenuAt: (pos) {
        if (widget.onMenuAt != null) {
          widget.onMenuAt!(p, cardKey, pos);
        } else {
          widget.onMenu(p, cardKey);
        }
      },
      onTagTap: () => widget.onTagTap(p),
    );
  }

  (int urgentCount, bool hasExpired) _computeStandbyUrgency() {
    var urgent = 0;
    var expired = false;
    for (final p in widget.profiles) {
      if (p.enabled) continue;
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
      if (best != null && best <= 7) {
        urgent++;
        if (best < 0) expired = true;
      }
    }
    return (urgent, expired);
  }

  Widget _buildVaultHeader({
    required PilotThemeTokens tokens,
    required String title,
    required bool canCollapseSearch,
    required bool showSearchInline,
  }) {
    return Padding(
      padding: EdgeInsets.fromLTRB(widget.padding, 2, widget.padding, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: tokens.textSecondary,
                  letterSpacing: 0.15,
                ),
              ),
              ValueListenableBuilder<int>(
                valueListenable: CardLedgerService.revision,
                builder: (context, _, _) {
                  final (urgentCount, hasExpired) = _computeStandbyUrgency();
                  if (urgentCount <= 0) return const SizedBox.shrink();
                  final tone = hasExpired ? tokens.danger : tokens.warning;
                  final isZh = Localizations.localeOf(
                    context,
                  ).languageCode.startsWith('zh');
                  return Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: () {
                        AppSettings()
                          ..setProfileSortType(ProfileSortType.keepAlive)
                          ..setSortAscending(true);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2.5,
                        ),
                        decoration: tokens.semanticPillDecoration(
                          tone,
                          radius: 6,
                        ),
                        child: Text(
                          isZh
                              ? '$urgentCount 张临期'
                              : '$urgentCount due soon',
                          style: tokens.tabularStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: tone,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
              const Spacer(),
              if (canCollapseSearch)
                Material(
                  color: _filterExpanded
                      ? tokens.surfaceActive
                      : tokens.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999),
                    side: BorderSide(
                      color: _filterExpanded
                          ? tokens.primary.withValues(alpha: 0.4)
                          : tokens.border,
                    ),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: () =>
                        setState(() => _filterExpanded = !_filterExpanded),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4.5,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _filterExpanded
                                ? Icons.keyboard_arrow_up_rounded
                                : Icons.search_rounded,
                            size: 14,
                            color: _filterExpanded
                                ? tokens.primary
                                : tokens.textSecondary,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            _filterExpanded ? '收起筛选' : '筛选',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: _filterExpanded
                                  ? tokens.primary
                                  : tokens.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
          if (showSearchInline && widget.searchBar != null) ...[
            const SizedBox(height: 6),
            widget.searchBar!,
          ],
        ],
      ),
    );
  }

  Widget _buildIdleSlotBanner(PilotThemeTokens tokens) {
    return Container(
      margin: EdgeInsets.fromLTRB(widget.padding, 2, widget.padding, 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: tokens.cockpitSurface,
        borderRadius: BorderRadius.circular(tokens.mediumRadius),
        border: Border.all(color: tokens.border),
      ),
      child: Row(
        children: [
          Icon(
            Icons.sim_card_outlined,
            size: 16,
            color: tokens.textTertiary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '当前卡槽无启用中的主卡 · 开启下方任意待机卡片即可激活',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: tokens.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildListWithSettings(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final l10n = AppLocalizations.of(context)!;
    final compactMode = AppSettings().compactProfileCards;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final hasFloatingDock = screenWidth < 840;
    final useDualColumn = widget.isWide || screenWidth >= 600;
    final bottomSafeClearance =
        MediaQuery.paddingOf(context).bottom + (hasFloatingDock ? 96.0 : 36.0);

    final totalCount = widget.totalProfileCount ?? widget.profiles.length;
    final canCollapseSearch =
        widget.searchBar != null && totalCount <= 4 && !widget.hasActiveSearch;
    final showSearchInline =
        widget.searchBar != null &&
        (!canCollapseSearch || _filterExpanded || widget.hasActiveSearch);

    final activeProfiles = compactMode
        ? const <EuiccProfile>[]
        : widget.profiles.where((p) => p.enabled).toList(growable: false);
    final vaultProfiles = compactMode
        ? widget.profiles
        : widget.profiles.where((p) => !p.enabled).toList(growable: false);
    final primaryHeroIccid = _resolvePrimaryVoWifiHeroIccid(activeProfiles);

    final vaultTitle = compactMode
        ? '卡内 Profile · ${widget.profiles.length}'
        : (widget.hasActiveSearch
              ? '筛选待机卡 · ${vaultProfiles.length}'
              : '待机卡库 · ${vaultProfiles.length}');

    Widget buildHeaderSliver() {
      return SliverToBoxAdapter(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.topCard != null)
              Padding(
                padding: EdgeInsets.fromLTRB(
                  widget.padding,
                  widget.paddingV,
                  widget.padding,
                  0,
                ),
                child: widget.topCard!,
              ),
            ListenableBuilder(
              listenable: PluginManager(),
              builder: (context, _) {
                return Column(
                  children: PluginManager().buildHeaders(context, widget.eid),
                );
              },
            ),
            if (!compactMode) ...[
              if (activeProfiles.isNotEmpty)
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    widget.padding,
                    widget.paddingV,
                    widget.padding,
                    0,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final hero in activeProfiles)
                        RepaintBoundary(
                          child: _buildCard(
                            hero,
                            compactMode: false,
                            isHero: true,
                            embeddedVoWifiBay: hero.iccid == primaryHeroIccid
                                ? widget.heroVoWifiBayBuilder?.call(hero)
                                : null,
                          ),
                        ),
                    ],
                  ),
                )
              else if (!widget.hasActiveSearch && widget.profiles.isNotEmpty)
                _buildIdleSlotBanner(tokens),
            ],
            if (vaultProfiles.isNotEmpty || widget.searchBar != null)
              _buildVaultHeader(
                tokens: tokens,
                title: vaultTitle,
                canCollapseSearch: canCollapseSearch,
                showSearchInline: showSearchInline,
              ),
          ],
        ),
      );
    }

    Widget listContent;

    if (useDualColumn) {
      listContent = LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth - widget.padding * 2;
          if (width <= 0) return const SizedBox.shrink();

          const double maxCrossAxisExtent = 420;
          final double crossAxisSpacing = hasFloatingDock ? 12 : 14;
          int crossAxisCount = (width / maxCrossAxisExtent).ceil();
          if (crossAxisCount < 1) crossAxisCount = 1;

          return CustomScrollView(
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            slivers: [
              buildHeaderSliver(),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  widget.padding,
                  2,
                  widget.padding,
                  bottomSafeClearance,
                ),
                sliver: AppSettings().useWaterfallLayout
                    ? SliverMasonryGrid.count(
                        crossAxisCount: crossAxisCount,
                        mainAxisSpacing: 4,
                        crossAxisSpacing: crossAxisSpacing,
                        itemBuilder: (context, index) {
                          final p = vaultProfiles[index];
                          return _buildCard(p, compactMode: compactMode);
                        },
                        childCount: vaultProfiles.length,
                      )
                    : SliverList(
                        delegate: SliverChildBuilderDelegate(
                          (context, rowIndex) {
                            final startIndex = rowIndex * crossAxisCount;
                            return Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                for (int i = 0; i < crossAxisCount; i++) ...[
                                  if (i > 0)
                                    SizedBox(width: crossAxisSpacing),
                                  Expanded(
                                    child:
                                        (startIndex + i < vaultProfiles.length)
                                        ? RepaintBoundary(
                                            child: _buildCard(
                                              vaultProfiles[startIndex + i],
                                              compactMode: compactMode,
                                            ),
                                          )
                                        : const SizedBox.shrink(),
                                  ),
                                ],
                              ],
                            );
                          },
                          childCount: (vaultProfiles.length / crossAxisCount)
                              .ceil(),
                        ),
                      ),
              ),
            ],
          );
        },
      );
    } else {
      listContent = CustomScrollView(
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        slivers: [
          buildHeaderSliver(),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              widget.padding,
              2,
              widget.padding,
              bottomSafeClearance,
            ),
            sliver: SliverList(
              delegate: SliverChildBuilderDelegate((context, index) {
                final p = vaultProfiles[index];
                return _buildCard(p, compactMode: compactMode);
              }, childCount: vaultProfiles.length),
            ),
          ),
        ],
      );
    }

    Widget content = NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification is ScrollUpdateNotification) {
          final pixels = notification.metrics.pixels;
          if (pixels < 0) {
            _overscrollNotifier.value = pixels.abs();
          } else if (_overscrollNotifier.value != 0) {
            _overscrollNotifier.value = 0;
          }
        }
        return false;
      },
      child: listContent,
    );

    if (widget.onRefresh != null) {
      content = RefreshIndicator(
        onRefresh: widget.onRefresh!,
        color: tokens.primary,
        displacement: 56,
        child: content,
      );
    }

    final installedText = l10n.profilesInstalled(widget.profiles.length);

    return Stack(
      children: [
        ValueListenableBuilder<double>(
          valueListenable: _overscrollNotifier,
          builder: (context, overscroll, _) {
            if (overscroll <= 5) return const SizedBox.shrink();
            return Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Container(
                height: overscroll.clamp(0, 56),
                alignment: Alignment.bottomCenter,
                padding: const EdgeInsets.only(bottom: 12),
                child: Opacity(
                  opacity: (overscroll / 40).clamp(0, 1),
                  child: Text(
                    installedText,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: tokens.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            );
          },
        ),
        content,
      ],
    );
  }
}
