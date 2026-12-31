import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../models/euicc_profile.dart';
import '../plugins/plugin_manager.dart';
import '../services/card_ledger_service.dart';
import '../services/database_service.dart';
import '../services/operator_icon_service.dart';
import '../services/profile_size_prediction_service.dart';
import '../services/remote_gateway_service.dart';
import '../settings/app_settings.dart';
import '../theme/pilot_theme_tokens.dart';
import '../utils/iccid_formatter.dart';
import '../utils/profile_redaction.dart';
import '../utils/profile_tag_utils.dart';
import '../utils/size_formatter.dart';
import '../vowifi/session_owner.dart';
import 'common/loading_spinner.dart';
import 'common/pilot_visuals.dart';
import 'profile_card_bottom.dart';

class _Base64ImageCache {
  static const int _maxEntries = 128;
  static final Map<String, Uint8List> _cache = {};

  static Uint8List? decode(String encoded) {
    final cached = _cache[encoded];
    if (cached != null) return cached;
    try {
      final bytes = base64Decode(encoded);
      if (_cache.length >= _maxEntries) {
        _cache.remove(_cache.keys.first);
      }
      _cache[encoded] = bytes;
      return bytes;
    } catch (_) {
      return null;
    }
  }
}

/// eSIM Profile Card supporting two Titanium Cockpit tiers:
/// - `isHero == true`: Unified Metallic Brushed-Titanium Hero Card (`ACTIVE`)
///   with `16.5:1` / `15.4:1` contrast, adaptive telemetry, anti-mistap switch
///   safety partition, and optional docked `embeddedVoWifiBay`.
/// - `isHero == false`: Clean 2-Line Disambiguated Standby Card (or `52dp`
///   single-row High-Density strip when `isCompact == true`).
class ProfileCard extends StatelessWidget {
  final EuiccProfile profile;
  final bool isToggling;
  final bool isDeleting;
  final bool isLocked;
  final bool isCompact;
  final bool isHero;
  final Widget? embeddedVoWifiBay;
  final Function(bool) onToggle;
  final VoidCallback? onDelete;
  final VoidCallback? onMenu;
  final void Function(Offset globalPosition)? onSecondaryMenuAt;
  final VoidCallback? onTagTap;
  final String? eid;
  final GlobalKey? cardKey;

  const ProfileCard({
    super.key,
    required this.profile,
    required this.onToggle,
    this.onDelete,
    this.onMenu,
    this.onSecondaryMenuAt,
    this.onTagTap,
    this.eid,
    this.cardKey,
    this.isToggling = false,
    this.isDeleting = false,
    this.isLocked = false,
    this.isCompact = false,
    this.isHero = false,
    this.embeddedVoWifiBay,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = PilotThemeTokens.of(context);
    final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final displayName = ProfileRedaction.displayName(profile);
    final displayIccid = ProfileRedaction.redactIccid(profile.iccid);
    final displayTags = ProfileRedaction.tags(profile.tags);
    final operatorSummary = ProfileRedaction.operatorSummary(profile);
    final bottomData = PluginManager().getMergedProfileCardBottomData(profile);
    final hasBottomData = bottomData != null && !bottomData.isEmpty;
    final heroMode = isHero && !isCompact;
    final isActiveCard = heroMode || profile.enabled;
    final radius = isCompact ? tokens.mediumRadius : tokens.cardRadius;

    final highlightBorder = isActiveCard || isToggling;
    final decoration = heroMode
        ? tokens.heroCockpitDecoration(
            radius: radius,
            active: highlightBorder,
          )
        : tokens.elevatedCardDecoration(
            radius: radius,
            fillColor: isActiveCard ? tokens.surfaceActive : tokens.surface,
            borderColor: highlightBorder ? tokens.borderActive : tokens.border,
            borderWidth: highlightBorder ? 1.5 : 1.0,
          );

    return AnimatedScale(
      scale: isDeleting ? 0.96 : (isToggling ? 0.992 : 1.0),
      duration: Duration(milliseconds: reduceMotion ? 0 : 200),
      child: AnimatedOpacity(
        opacity: isDeleting ? 0.58 : 1.0,
        duration: Duration(milliseconds: reduceMotion ? 0 : 200),
        child: AnimatedContainer(
          key: cardKey,
          duration: Duration(milliseconds: reduceMotion ? 0 : 220),
          curve: Curves.easeOutCubic,
          margin: EdgeInsets.only(bottom: isCompact ? 7 : (heroMode ? 14 : 9)),
          decoration: decoration,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(radius),
            child: Stack(
              children: [
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (heroMode)
                      _buildHeroFace(
                        context,
                        theme: theme,
                        tokens: tokens,
                        displayName: displayName,
                        displayIccid: displayIccid,
                        operatorSummary: operatorSummary,
                        displayTags: displayTags,
                      )
                    else
                      _buildStandbyOrCompactFace(
                        context,
                        theme: theme,
                        tokens: tokens,
                        displayName: displayName,
                        displayIccid: displayIccid,
                        operatorSummary: operatorSummary,
                        displayTags: displayTags,
                      ),
                    if (hasBottomData && !isCompact)
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: onMenu,
                        onLongPress: onMenu,
                        onSecondaryTapDown: (details) {
                          if (onSecondaryMenuAt != null) {
                            onSecondaryMenuAt!(details.globalPosition);
                          } else {
                            onMenu?.call();
                          }
                        },
                        child: ProfileCardBottom(
                          themeColor: bottomData.themeColor,
                          phoneNumber: bottomData.phoneNumber,
                          lineExpiry: bottomData.lineExpiry,
                          balance: bottomData.balance,
                          packages: bottomData.packages,
                          inHeroCard: heroMode,
                        ),
                      ),
                    if (heroMode && embeddedVoWifiBay != null)
                      embeddedVoWifiBay!,
                    if (heroMode)
                      _HeroLinkageTelemetryStrip(
                        profile: profile,
                        onTap: onMenu,
                        onSecondaryTapDown: onSecondaryMenuAt,
                      ),
                    if (isToggling)
                      SizedBox(
                        height: 2.5,
                        child: LinearProgressIndicator(
                          value: reduceMotion ? 0.65 : null,
                          backgroundColor: tokens.cockpitSurface,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            tokens.primary,
                          ),
                        ),
                      ),
                  ],
                ),
                if (isDeleting)
                  Positioned.fill(
                    child: Container(
                      color: tokens.surface.withValues(alpha: 0.72),
                      child: Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            LoadingSpinner(
                              size: 24,
                              strokeWidth: 2.8,
                              color: tokens.danger,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              AppLocalizations.of(context)!.deleting,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: tokens.danger,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeroFace(
    BuildContext context, {
    required ThemeData theme,
    required PilotThemeTokens tokens,
    required String displayName,
    required String displayIccid,
    required String? operatorSummary,
    required List<String> displayTags,
  }) {
    final pluginExtras = PluginManager().buildProfileCardExtras(
      context,
      profile,
    );

    return Material(
      color: Colors.transparent,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // Left ~82% Interactive Menu Zone (Anti-Mistap Partition)
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(tokens.smallRadius),
                onTap: onMenu,
                onLongPress: onMenu,
                onSecondaryTapDown: (details) {
                  if (onSecondaryMenuAt != null) {
                    onSecondaryMenuAt!(details.globalPosition);
                  } else {
                    onMenu?.call();
                  }
                },
                child: Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Hero Top Micro-Header
                      Row(
                        children: [
                          ListenableBuilder(
                            listenable: Listenable.merge([
                              RemoteGatewayService
                                  .instance
                                  .hasActiveTemporarySession,
                              RemoteGatewayService
                                  .instance
                                  .temporarySessionRevision,
                            ]),
                            builder: (context, _) {
                              final l10n = AppLocalizations.of(context);
                              final tempSnap = RemoteGatewayService
                                  .instance
                                  .activeTemporarySession;
                              final isTempActive = tempSnap != null;
                              final tempWaiting =
                                  tempSnap?['state'] == 'waiting_for_service';
                              final dotTone = isTempActive && tempWaiting
                                  ? tokens.warning
                                  : tokens.success;
                              final badgeText = isTempActive
                                  ? (l10n?.profileTempActiveBadge ??
                                        'Temp Active')
                                  : (l10n?.profileActiveBadge ?? 'Active');
                              return Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7.5,
                                  vertical: 2.5,
                                ),
                                decoration: BoxDecoration(
                                  color: tokens.surface,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: tokens.border,
                                    width: 1,
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 6,
                                      height: 6,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: dotTone,
                                      ),
                                    ),
                                    const SizedBox(width: 5),
                                    Text(
                                      badgeText,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: tokens.textPrimary,
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                          const SizedBox(width: 6),
                          _buildFlagWidget(theme, tokens),
                          if (profile.profileClass == 0) ...[
                            const SizedBox(width: 6),
                            _buildClassBadge('TEST', tokens.info, tokens),
                          ],
                          if (profile.profileClass == 1) ...[
                            const SizedBox(width: 6),
                            _buildClassBadge('PROV', tokens.warning, tokens),
                          ],
                          const Spacer(),
                          if (eid != null)
                            ProfileSizeBadge(
                              eid: eid!,
                              profile: profile,
                              theme: theme,
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          ProfileIcon(
                            profile: profile,
                            isCompact: false,
                            isHero: true,
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        displayName,
                                        style: TextStyle(
                                          fontSize: 17,
                                          fontWeight: FontWeight.w800,
                                          color: tokens.textPrimary,
                                          letterSpacing: -0.25,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 2.5),
                                _buildOperatorAndIccidTail(
                                  tokens,
                                  operatorLabel: _dedupedOperatorLabel(
                                    operatorSummary,
                                    displayName,
                                  ),
                                  displayIccid: displayIccid,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (displayTags.isNotEmpty ||
                          pluginExtras.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        if (displayTags.isNotEmpty)
                          _buildTagsSection(context, tokens, displayTags),
                        ...pluginExtras,
                      ],
                      _ProfileLedgerBadges(
                        iccid: profile.iccid,
                        hideVoWifiPill: embeddedVoWifiBay != null,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            // Physical 1px Anti-Mistap Switch Safety Divider
            const SizedBox(width: 6),
            Container(width: 1, height: 34, color: tokens.border),
            const SizedBox(width: 6),
            _buildToggle(context, displayName),
          ],
        ),
      ),
    );
  }

  static String _dedupedOperatorLabel(
    String? rawSummary,
    String displayName,
  ) {
    if (rawSummary == null || rawSummary.trim().isEmpty) return '';
    final titleNorm = displayName.trim().toLowerCase();
    final kept = <String>[];
    for (final part in rawSummary.split(' / ')) {
      final trimmed = part.trim();
      if (trimmed.isEmpty) continue;
      if (trimmed.toLowerCase() == titleNorm) continue;
      if (!kept.any((k) => k.toLowerCase() == trimmed.toLowerCase())) {
        kept.add(trimmed);
      }
    }
    return kept.join(' / ');
  }

  Widget _buildOperatorAndIccidTail(
    PilotThemeTokens tokens, {
    required String operatorLabel,
    required String displayIccid,
  }) {
    final cleaned = IccidFormatter.forDisplay(displayIccid).trim();
    final tail = cleaned.length > 4
        ? '…${cleaned.substring(cleaned.length - 4)}'
        : cleaned;
    return Row(
      children: [
        if (operatorLabel.isNotEmpty) ...[
          Flexible(
            child: Text(
              operatorLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w400,
                color: tokens.textSecondary,
              ),
            ),
          ),
          if (tail.isNotEmpty)
            Text(
              ' · ',
              style: TextStyle(fontSize: 12, color: tokens.textTertiary),
            ),
        ],
        if (tail.isNotEmpty)
          Text(
            tail,
            style: tokens.tabularStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: tokens.textTertiary,
            ),
          ),
      ],
    );
  }

  Widget _buildStandbyOrCompactFace(
    BuildContext context, {
    required ThemeData theme,
    required PilotThemeTokens tokens,
    required String displayName,
    required String displayIccid,
    required String? operatorSummary,
    required List<String> displayTags,
  }) {
    final l10n = AppLocalizations.of(context);
    final pluginExtras = isCompact
        ? const <Widget>[]
        : PluginManager().buildProfileCardExtras(context, profile);
    final operatorLabel = _dedupedOperatorLabel(operatorSummary, displayName);

    return Material(
      color: Colors.transparent,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          12,
          isCompact ? 6 : 10,
          8,
          isCompact ? 6 : 10,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // Left ~82% Interactive Menu Zone
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(tokens.smallRadius),
                onTap: onMenu,
                onLongPress: onMenu,
                onSecondaryTapDown: (details) {
                  if (onSecondaryMenuAt != null) {
                    onSecondaryMenuAt!(details.globalPosition);
                  } else {
                    onMenu?.call();
                  }
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      ProfileIcon(profile: profile, isCompact: isCompact),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            // Line 1: Monochrome ISO Badge + Card Name + Chevron + Right-aligned Storage KB
                            Row(
                              children: [
                                _buildFlagWidget(theme, tokens),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          displayName,
                                          style: TextStyle(
                                            fontWeight: FontWeight.w700,
                                            fontSize: isCompact ? 13.5 : 15,
                                            color: tokens.textPrimary,
                                            letterSpacing: -0.15,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      if (isCompact && profile.enabled) ...[
                                        const SizedBox(width: 5),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 1.5,
                                          ),
                                          decoration: BoxDecoration(
                                            color: tokens.surface,
                                            borderRadius: BorderRadius.circular(
                                              5,
                                            ),
                                            border: Border.all(
                                              color: tokens.border,
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Container(
                                                width: 5,
                                                height: 5,
                                                decoration: BoxDecoration(
                                                  shape: BoxShape.circle,
                                                  color: tokens.success,
                                                ),
                                              ),
                                              const SizedBox(width: 4),
                                              Text(
                                                l10n?.profileActiveBadge ??
                                                    'Active',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                  color: tokens.textPrimary,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                      if (profile.profileClass == 0) ...[
                                        const SizedBox(width: 5),
                                        _buildClassBadge(
                                          'TEST',
                                          tokens.info,
                                          tokens,
                                        ),
                                      ],
                                      if (profile.profileClass == 1) ...[
                                        const SizedBox(width: 5),
                                        _buildClassBadge(
                                          'PROV',
                                          tokens.warning,
                                          tokens,
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                if (isCompact && !profile.enabled)
                                  _CompactUrgentKeepAlivePill(
                                    iccid: profile.iccid,
                                    tags: displayTags,
                                  ),
                                if (eid != null) ...[
                                  const SizedBox(width: 6),
                                  ProfileSizeBadge(
                                    eid: eid!,
                                    profile: profile,
                                    theme: theme,
                                  ),
                                ],
                              ],
                            ),
                            // Line 2: Proportional Carrier Summary + Tabular Tail-4 ICCID
                            if (!isCompact) ...[
                              const SizedBox(height: 3),
                              _buildOperatorAndIccidTail(
                                tokens,
                                operatorLabel: operatorLabel,
                                displayIccid: displayIccid,
                              ),
                            ],
                            if (!isCompact && displayTags.isNotEmpty) ...[
                              const SizedBox(height: 5),
                              _buildTagsSection(context, tokens, displayTags),
                            ],
                            if (!isCompact)
                              _ProfileLedgerBadges(iccid: profile.iccid),
                            ...pluginExtras,
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            // Physical 1px Anti-Mistap Switch Safety Divider
            const SizedBox(width: 5),
            Container(
              width: 1,
              height: isCompact ? 22 : 28,
              color: tokens.border,
            ),
            const SizedBox(width: 4),
            _buildToggle(context, displayName),
          ],
        ),
      ),
    );
  }

  Widget _buildClassBadge(
    String label,
    Color color,
    PilotThemeTokens tokens,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1.5),
      decoration: tokens.semanticPillDecoration(color, radius: 5),
      child: Text(
        label,
        style: tokens.tabularStyle(
          fontSize: 10,
          fontWeight: FontWeight.w800,
          color: color,
        ),
      ),
    );
  }

  Widget _buildTagsSection(
    BuildContext context,
    PilotThemeTokens tokens,
    List<String> tags,
  ) {
    return GestureDetector(
      onTap: onTagTap,
      behavior: HitTestBehavior.opaque,
      child: Wrap(
        spacing: 5,
        runSpacing: 4,
        children: tags.map((tagStr) {
          final tag = ProfileTag.parse(tagStr);
          return _buildTagChip(tag, tokens, context);
        }).toList(),
      ),
    );
  }

  Widget _buildFlagWidget(ThemeData theme, PilotThemeTokens tokens) {
    if (ProfileRedaction.hideFlag) {
      return Container(
        width: isCompact ? 22.0 : 26.0,
        height: isCompact ? 16.0 : 18.0,
        alignment: Alignment.center,
        decoration: tokens.neutralPillDecoration(radius: 5),
        child: Icon(
          Icons.flag_outlined,
          size: isCompact ? 11 : 12,
          color: tokens.textTertiary,
        ),
      );
    }

    return IsoCountryBadge(
      isoCode: ProfileRedaction.countryCode(profile),
      mcc: profile.mcc,
      mnc: profile.mnc,
      iccid: profile.iccid,
      carrierHint: profile.serviceProviderName ?? profile.displayName,
      compact: true,
    );
  }

  Widget _buildTagChip(
    ProfileTag tag,
    PilotThemeTokens tokens,
    BuildContext context,
  ) {
    if (tag is DateTag) {
      final countdown = tag.countdown;
      final isExpired = countdown.isNegative;
      final isWarning = !isExpired && countdown.inDays <= 7;
      final Color fg = isExpired
          ? tokens.danger
          : (isWarning ? tokens.warning : tokens.textSecondary);
      final BoxDecoration deco = (isExpired || isWarning)
          ? tokens.semanticPillDecoration(fg, radius: 6)
          : tokens.neutralPillDecoration(radius: 6);

      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: deco,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.calendar_today_outlined, size: 11, color: fg),
            const SizedBox(width: 4),
            Text(
              tag.displayDate,
              style: tokens.tabularStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
            const SizedBox(width: 4),
            Text(
              _formatCountdown(context, countdown),
              style: tokens.tabularStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: fg,
              ),
            ),
            if (tag.note != null) ...[
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  tag.note!,
                  style: TextStyle(
                    fontSize: 11,
                    color: tokens.textSecondary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ],
        ),
      );
    } else if (tag is TextTag) {
      final accent = tokens.accentForKey(tag.text);
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 2),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: tokens.isDark ? 0.14 : 0.08),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: accent.withValues(alpha: tokens.isDark ? 0.34 : 0.24),
          ),
        ),
        child: Text(
          tag.text,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: accent,
          ),
          overflow: TextOverflow.ellipsis,
          maxLines: 1,
        ),
      );
    }
    return const SizedBox.shrink();
  }

  String _formatCountdown(BuildContext context, Duration d) {
    if (d.isNegative) return AppLocalizations.of(context)!.expired;
    if (d.inDays > 0) return '${d.inDays}d';
    if (d.inHours > 0) return '${d.inHours}h';
    if (d.inMinutes > 0) return '${d.inMinutes}m';
    return AppLocalizations.of(context)!.soon;
  }

  Widget _buildToggle(BuildContext context, String label) {
    // Keep taps responsive when `isLocked` by VoWiFi so ProfilesScreen can
    // offer the 1-tap "断开并继续" confirmation dialog instead of silently
    // ignoring touches, while displaying the internal `🔒` glyph on the thumb.
    return PilotSwitch(
      value: profile.enabled,
      isLoading: isToggling,
      isLocked: isLocked,
      semanticLabel: label,
      onChanged: isToggling ? null : (next) => onToggle(next),
    );
  }
}

class _CompactUrgentKeepAlivePill extends StatelessWidget {
  const _CompactUrgentKeepAlivePill({
    required this.iccid,
    required this.tags,
  });

  final String iccid;
  final List<String> tags;

  int? _urgentDays() {
    final badge = CardLedgerService.badgeForIccid(iccid);
    int? best = badge.daysUntilExpiry;
    for (final raw in tags) {
      final parsed = ProfileTag.parse(raw);
      if (parsed is DateTag) {
        final d = parsed.countdown.isNegative
            ? (parsed.countdown.inDays - 1)
            : parsed.countdown.inDays;
        if (best == null || d < best) best = d;
      }
    }
    return (best != null && best <= 7) ? best : null;
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: CardLedgerService.revision,
      builder: (context, _, _) {
        final days = _urgentDays();
        if (days == null) return const SizedBox.shrink();
        final tokens = PilotThemeTokens.of(context);
        final tone = days < 0 ? tokens.danger : tokens.warning;
        final label = days < 0
            ? '过期${-days}天'
            : (days == 0 ? '今日保号' : '剩$days天');
        return Padding(
          padding: const EdgeInsets.only(left: 5),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: tokens.semanticPillDecoration(tone, radius: 5),
            child: Text(
              label,
              style: tokens.tabularStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: tone,
              ),
            ),
          ),
        );
      },
    );
  }
}

class ProfileIcon extends StatelessWidget {
  final EuiccProfile profile;
  final bool isCompact;
  final bool isHero;

  const ProfileIcon({
    super.key,
    required this.profile,
    required this.isCompact,
    this.isHero = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = PilotThemeTokens.of(context);
    final settings = AppSettings();
    final size = isHero ? 44.0 : (isCompact ? 34.0 : 38.0);
    final margin = EdgeInsets.only(right: isHero ? 12 : 10);
    final radius = isHero ? 12.0 : (isCompact ? 9.0 : 10.0);

    if (ProfileRedaction.hideIcon) {
      return Container(width: size, height: size, margin: margin);
    }
    if (ProfileRedaction.randomIcon) {
      return _buildRandomizedIcon(tokens, size, margin, radius);
    }

    final hasProfileIcon = profile.icon != null;
    final loadProfileIcons = settings.loadProfileIcons;
    final useNekokoIcons = settings.useNekokoIcons;

    // Priority 1: Custom Icon (User-selected from gallery)
    if (profile.customIcon != null && profile.customIcon!.isNotEmpty) {
      final imageBytes = _Base64ImageCache.decode(profile.customIcon!);
      if (imageBytes != null) {
        return _wrapIconBox(
          tokens: tokens,
          size: size,
          margin: margin,
          radius: radius,
          child: Image.memory(
            imageBytes,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            cacheWidth: (size * 2).toInt(),
            errorBuilder: (context, error, stackTrace) =>
                _buildFallbackProfileIcon(
                  theme,
                  tokens,
                  loadProfileIcons,
                  hasProfileIcon,
                  size,
                  margin,
                  radius,
                  useNekokoIcons,
                ),
          ),
        );
      }
    }

    // Priority 2: Large profile icon from card
    final bool preferProfileIcon =
        loadProfileIcons &&
        hasProfileIcon &&
        profile.icon!.lengthInBytes >= 2048;

    if (preferProfileIcon) {
      return _wrapIconBox(
        tokens: tokens,
        size: size,
        margin: margin,
        radius: radius,
        child: Image.memory(
          profile.icon!,
          fit: BoxFit.contain,
          gaplessPlayback: true,
          cacheWidth: (size * 2).toInt(),
          errorBuilder: (context, error, stackTrace) {
            if (useNekokoIcons &&
                profile.mcc != null &&
                profile.mnc != null) {
              return _buildNekokoIcon(
                theme,
                tokens,
                size,
                margin,
                radius,
                loadProfileIcons,
                hasProfileIcon,
                useNekokoIcons,
              );
            }
            return _buildPlaceholderIcon(tokens, size, margin, radius);
          },
        ),
      );
    }

    if (useNekokoIcons && profile.mcc != null && profile.mnc != null) {
      return _buildNekokoIcon(
        theme,
        tokens,
        size,
        margin,
        radius,
        loadProfileIcons,
        hasProfileIcon,
        useNekokoIcons,
      );
    }

    return _buildFallbackProfileIcon(
      theme,
      tokens,
      loadProfileIcons,
      hasProfileIcon,
      size,
      margin,
      radius,
      useNekokoIcons,
    );
  }

  Widget _wrapIconBox({
    required PilotThemeTokens tokens,
    required double size,
    required EdgeInsets margin,
    required double radius,
    required Widget child,
  }) {
    return Container(
      width: size,
      height: size,
      margin: margin,
      decoration: BoxDecoration(
        color: tokens.surfaceElevated,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: profile.enabled
              ? tokens.borderActive.withValues(alpha: 0.55)
              : tokens.borderSubtle,
          width: profile.enabled ? 1.2 : 1.0,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius - 1),
        child: child,
      ),
    );
  }

  Widget _buildNekokoIcon(
    ThemeData theme,
    PilotThemeTokens tokens,
    double size,
    EdgeInsets margin,
    double radius,
    bool loadProfileIcons,
    bool hasProfileIcon,
    bool useNekokoIcons,
  ) {
    return ValueListenableBuilder<int>(
      valueListenable: OperatorIconService().iconUpdateNotifier,
      builder: (context, _, child) {
        final cachedIcon = OperatorIconService().getIconFromMemory(
          mcc: profile.mcc!,
          mnc: profile.mnc!,
          gid1: profile.gid1,
          gid2: profile.gid2,
        );

        if (cachedIcon != null && cachedIcon.isNotEmpty) {
          final imageBytes = OperatorIconService()
              .getDecodedIconBytesFromMemory(
                mcc: profile.mcc!,
                mnc: profile.mnc!,
                gid1: profile.gid1,
                gid2: profile.gid2,
              );
          if (imageBytes != null) {
            return _wrapIconBox(
              tokens: tokens,
              size: size,
              margin: margin,
              radius: radius,
              child: Image.memory(
                imageBytes,
                fit: BoxFit.contain,
                gaplessPlayback: true,
                cacheWidth: (size * 2).toInt(),
                errorBuilder: (context, error, stackTrace) =>
                    _buildFallbackProfileIcon(
                      theme,
                      tokens,
                      loadProfileIcons,
                      hasProfileIcon,
                      size,
                      margin,
                      radius,
                      useNekokoIcons,
                    ),
              ),
            );
          }
          return _buildFallbackProfileIcon(
            theme,
            tokens,
            loadProfileIcons,
            hasProfileIcon,
            size,
            margin,
            radius,
            useNekokoIcons,
          );
        }

        if (OperatorIconService().hasCachedIcon(
          mcc: profile.mcc!,
          mnc: profile.mnc!,
          gid1: profile.gid1,
          gid2: profile.gid2,
        )) {
          return _buildFallbackProfileIcon(
            theme,
            tokens,
            loadProfileIcons,
            hasProfileIcon,
            size,
            margin,
            radius,
            useNekokoIcons,
          );
        }

        return FutureBuilder<String?>(
          future: OperatorIconService().getIcon(
            mcc: profile.mcc!,
            mnc: profile.mnc!,
            gid1: profile.gid1,
            gid2: profile.gid2,
          ),
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.done &&
                snapshot.hasData &&
                snapshot.data != null &&
                snapshot.data!.isNotEmpty) {
              final imageBytes = _Base64ImageCache.decode(snapshot.data!);
              if (imageBytes != null) {
                return _wrapIconBox(
                  tokens: tokens,
                  size: size,
                  margin: margin,
                  radius: radius,
                  child: Image.memory(
                    imageBytes,
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                    cacheWidth: (size * 2).toInt(),
                    errorBuilder: (context, error, stackTrace) =>
                        _buildFallbackProfileIcon(
                          theme,
                          tokens,
                          loadProfileIcons,
                          hasProfileIcon,
                          size,
                          margin,
                          radius,
                          useNekokoIcons,
                        ),
                  ),
                );
              }
            }
            return _buildFallbackProfileIcon(
              theme,
              tokens,
              loadProfileIcons,
              hasProfileIcon,
              size,
              margin,
              radius,
              useNekokoIcons,
            );
          },
        );
      },
    );
  }

  Widget _buildFallbackProfileIcon(
    ThemeData theme,
    PilotThemeTokens tokens,
    bool loadProfileIcons,
    bool hasProfileIcon,
    double size,
    EdgeInsets margin,
    double radius,
    bool useNekokoIcons,
  ) {
    if (loadProfileIcons && hasProfileIcon) {
      return _wrapIconBox(
        tokens: tokens,
        size: size,
        margin: margin,
        radius: radius,
        child: Image.memory(
          profile.icon!,
          fit: BoxFit.contain,
          gaplessPlayback: true,
          cacheWidth: (size * 2).toInt(),
          errorBuilder: (context, error, stackTrace) => Icon(
            Icons.sim_card_outlined,
            size: size * 0.56,
            color: tokens.primary,
          ),
        ),
      );
    }

    if (loadProfileIcons || useNekokoIcons) {
      return _buildPlaceholderIcon(tokens, size, margin, radius);
    }

    return const SizedBox.shrink();
  }

  Widget _buildPlaceholderIcon(
    PilotThemeTokens tokens,
    double size,
    EdgeInsets margin,
    double radius,
  ) {
    return Container(
      width: size,
      height: size,
      margin: margin,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: profile.enabled
            ? tokens.primary.withValues(alpha: tokens.isDark ? 0.16 : 0.10)
            : tokens.surfaceElevated,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: profile.enabled
              ? tokens.primary.withValues(alpha: 0.28)
              : tokens.borderSubtle,
          width: 1,
        ),
      ),
      child: EuiccGoldChipIcon(
        size: isHero ? 26 : (isCompact ? 20 : 23),
        active: profile.enabled,
      ),
    );
  }

  Widget _buildRandomizedIcon(
    PilotThemeTokens tokens,
    double size,
    EdgeInsets margin,
    double radius,
  ) {
    const icons = <IconData>[
      Icons.sim_card_outlined,
      Icons.bolt_outlined,
      Icons.public_outlined,
      Icons.network_cell_outlined,
      Icons.shield_outlined,
      Icons.language_outlined,
    ];
    final iconIndex = ProfileRedaction.stableIndex(profile.iccid, icons.length);

    return Container(
      width: size,
      height: size,
      margin: margin,
      decoration: BoxDecoration(
        color: tokens.surfaceElevated,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: tokens.borderSubtle),
      ),
      child: Icon(
        icons[iconIndex],
        color: tokens.textSecondary,
        size: isCompact ? 18 : 20,
      ),
    );
  }
}

/// Inline right-aligned tabular storage readout (`11sp` `IBMPlexMono`),
/// replacing the legacy `Positioned(bottom: 2, right: 16)` badge that overlapped
/// long tags and card bottom content.
class ProfileSizeBadge extends StatelessWidget {
  final String eid;
  final EuiccProfile profile;
  final ThemeData theme;

  const ProfileSizeBadge({
    super.key,
    required this.eid,
    required this.profile,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    final database = DatabaseService();
    if (database.hasCachedProfileSize(eid, profile.iccid)) {
      return _buildSizeOrPrediction(
        context,
        database.getProfileSizeSync(eid, profile.iccid),
      );
    }
    return FutureBuilder<int?>(
      future: database.getProfileSize(eid, profile.iccid),
      builder: (context, snapshot) =>
          _buildSizeOrPrediction(context, snapshot.data),
    );
  }

  Widget _buildSizeOrPrediction(BuildContext context, int? size) {
    final tokens = PilotThemeTokens.of(context);
    if (size != null && size > 0) return _buildSizeBadge(size, tokens);
    if (!AppSettings().estimateProfileSize) return const SizedBox.shrink();
    final predictions = ProfileSizePredictionService();
    predictions.ensureLoaded();
    return ListenableBuilder(
      listenable: predictions,
      builder: (context, _) {
        final predicted = predictions.predictSize(
          eid: eid,
          smdpAddress: profile.smdpAddress,
          plmn: profile.mcc != null && profile.mnc != null
              ? '${profile.mcc}${profile.mnc}'
              : null,
          serviceProviderName: profile.serviceProviderName,
        );
        return predicted != null && predicted > 0
            ? _buildEstimatedSizeBadge(predicted, tokens)
            : const SizedBox.shrink();
      },
    );
  }

  Widget _buildSizeBadge(int size, PilotThemeTokens tokens) {
    final sizeStr = SizeFormatter.format(size);
    return Text(
      sizeStr,
      style: tokens.tabularStyle(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        color: tokens.textTertiary,
      ),
    );
  }

  Widget _buildEstimatedSizeBadge(int size, PilotThemeTokens tokens) {
    final sizeStr = '~${SizeFormatter.format(size, precision: 0)}';
    return Text(
      sizeStr,
      style: tokens.tabularStyle(
        fontSize: 11,
        fontWeight: FontWeight.w500,
        color: tokens.textTertiary,
      ),
    );
  }
}

/// Calm 90-8-2 Ledger & VoWiFi micro-pills:
/// - Healthy keep-alive (`> 7d`) and bound service count use monochrome Titanium pills.
/// - Warning (`0..7d`) lights surgical Amber (`tokens.warning`).
/// - Expired (`< 0d`) lights Coral-Red (`tokens.danger`).
/// - Live VoWiFi lights Emerald (`tokens.success`).
class _ProfileLedgerBadges extends StatelessWidget {
  const _ProfileLedgerBadges({
    required this.iccid,
    this.hideVoWifiPill = false,
  });

  final String iccid;
  final bool hideVoWifiPill;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        CardLedgerService.revision,
        VoWifiSessionOwner.instance,
      ]),
      builder: (context, _) {
        final tokens = PilotThemeTokens.of(context);
        final snap = CardLedgerService.badgeForIccid(iccid);
        final activeVoWifi = VoWifiSessionOwner.instance.activeService;
        final isVoWifiCard =
            !hideVoWifiPill &&
            activeVoWifi != null &&
            VoWifiSessionOwner.isLikelyIccid(activeVoWifi.lineKey) &&
            VoWifiSessionOwner.canonicalIccid(activeVoWifi.lineKey) ==
                VoWifiSessionOwner.canonicalIccid(iccid);
        if (snap.isEmpty && !isVoWifiCard) return const SizedBox.shrink();

        final days = snap.daysUntilExpiry;
        final bool daysAnomaly = days != null && days <= 7;
        final Color daysFg = days == null
            ? tokens.textSecondary
            : (days < 0
                  ? tokens.danger
                  : (days <= 7 ? tokens.warning : tokens.textSecondary));

        return Padding(
          padding: const EdgeInsets.only(top: 5),
          child: Wrap(
            spacing: 5,
            runSpacing: 4,
            children: [
              if (isVoWifiCard)
                _buildPill(
                  tokens: tokens,
                  icon: Icons.wifi_calling_3_rounded,
                  label: activeVoWifi.registered
                      ? 'Wi-Fi通话已就绪'
                      : 'Wi-Fi通话连接中',
                  tone: activeVoWifi.registered
                      ? tokens.success
                      : tokens.primary,
                  semanticHighlight: true,
                ),
              if (days != null)
                _buildPill(
                  tokens: tokens,
                  icon: Icons.event_repeat_rounded,
                  label: days < 0
                      ? '保号过期 ${-days}天'
                      : (days == 0 ? '今日需保号' : '保号剩 $days天'),
                  tone: daysFg,
                  semanticHighlight: daysAnomaly,
                ),
              if (snap.boundServiceCount > 0)
                _buildPill(
                  tokens: tokens,
                  icon: Icons.link_rounded,
                  label: '已绑 ${snap.boundServiceCount} 服务',
                  tone: tokens.textSecondary,
                  semanticHighlight: false,
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildPill({
    required PilotThemeTokens tokens,
    required IconData icon,
    required String label,
    required Color tone,
    required bool semanticHighlight,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 2),
      decoration: semanticHighlight
          ? tokens.semanticPillDecoration(tone, radius: 6)
          : tokens.neutralPillDecoration(radius: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11, color: tone),
          const SizedBox(width: 3.5),
          Text(
            label,
            style: tokens.tabularStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: tone,
            ),
          ),
        ],
      ),
    );
  }
}

/// Recessed dual-bay 3D Environment Linkage telemetry strip docked at the
/// bottom of the active Hero Card (`[🌐 代理联动状态 | 📍 虚拟定位状态]`).
class _HeroLinkageTelemetryStrip extends StatelessWidget {
  const _HeroLinkageTelemetryStrip({
    required this.profile,
    this.onTap,
    this.onSecondaryTapDown,
  });

  final EuiccProfile profile;
  final VoidCallback? onTap;
  final void Function(Offset globalPosition)? onSecondaryTapDown;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        AppSettings(),
        RemoteGatewayService.instance.mockLocationActive,
      ]),
      builder: (context, _) {
        final tokens = PilotThemeTokens.of(context);
        final settings = AppSettings();
        final isZh = Localizations.localeOf(
          context,
        ).languageCode.startsWith('zh');

        final boundProxy = settings.proxyNodeForIccid(profile.iccid);
        final proxyLive = settings.proxyLinkageEnabled;
        final proxyTone = proxyLive
            ? tokens.cyan
            : (boundProxy != null ? tokens.textSecondary : tokens.textTertiary);
        final proxyText = boundProxy != null && boundProxy.trim().isNotEmpty
            ? boundProxy.trim()
            : (proxyLive
                  ? (isZh ? '代理 · 自动联动' : 'Proxy · Auto')
                  : (isZh ? '代理 · 未绑定' : 'Proxy · Off'));

        final rawLoc = settings.mockLocationForIccid(profile.iccid);
        String? locName;
        if (rawLoc != null && rawLoc.trim().isNotEmpty) {
          final parts = rawLoc.split(',');
          locName = parts.length > 2
              ? parts.sublist(2).join(',').trim()
              : rawLoc.trim();
        }
        final gnssLive =
            settings.mockLocationLinkageEnabled ||
            RemoteGatewayService.instance.mockLocationActive.value;
        final gnssTone = gnssLive
            ? tokens.secondary
            : (locName != null ? tokens.textSecondary : tokens.textTertiary);
        final gnssText = locName != null && locName.isNotEmpty
            ? (gnssLive
                  ? (isZh ? '$locName · 已注入' : '$locName · Live')
                  : locName)
            : (gnssLive
                  ? (isZh ? '定位 · 已注入' : 'GNSS · Live')
                  : (isZh ? '定位 · 未注入' : 'GNSS · Off'));

        Widget buildBay({
          required IconData icon,
          required Color tone,
          required String label,
          required bool active,
        }) {
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6.5),
            decoration: tokens.recessedBayDecoration(
              inHero: true,
              radius: 10,
              borderColor: active
                  ? tone.withValues(alpha: tokens.isDark ? 0.36 : 0.25)
                  : tokens.borderSubtle,
            ),
            child: Row(
              children: [
                Icon(icon, size: 13.5, color: tone),
                const SizedBox(width: 5.5),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tokens.tabularStyle(
                      fontSize: 11.5,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                      color: active ? tokens.textPrimary : tokens.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          );
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          onLongPress: onTap,
          onSecondaryTapDown: (details) {
            if (onSecondaryTapDown != null) {
              onSecondaryTapDown!(details.globalPosition);
            } else {
              onTap?.call();
            }
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            child: LayoutBuilder(
              builder: (context, box) {
                final proxyBay = buildBay(
                  icon: Icons.language_rounded,
                  tone: proxyTone,
                  label: proxyText,
                  active: proxyLive || boundProxy != null,
                );
                final gnssBay = buildBay(
                  icon: Icons.location_on_rounded,
                  tone: gnssTone,
                  label: gnssText,
                  active: gnssLive || locName != null,
                );
                if (box.maxWidth < 250) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      proxyBay,
                      const SizedBox(height: 5),
                      gnssBay,
                    ],
                  );
                }
                return Row(
                  children: [
                    Expanded(child: proxyBay),
                    const SizedBox(width: 7),
                    Expanded(child: gnssBay),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }
}
