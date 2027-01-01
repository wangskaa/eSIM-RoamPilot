import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';

/// Canonical theme preset identifier for eSIM-RoamPilot's unified flagship
/// `TITANIUM COCKPIT` skin (retaining legacy enum values so persisted user
/// preferences and existing callers resolve seamlessly without migration errors).
enum RoamThemePreset {
  /// Unified Flagship Skin: Titanium Cockpit (Ceramic Light & Obsidian Dark)
  titanium,

  /// Legacy aliases — all resolve to the unified Titanium Cockpit design language.
  tactical,
  bento,
  aurora,
  nomad;

  static RoamThemePreset fromName(String? raw) => RoamThemePreset.titanium;

  String get codeLabel => 'TITANIUM COCKPIT';

  String get titleZh => '钛金座舱 · 精工旗舰';

  String get subtitleZh => '90-8-2 航空克制色系 · 一体式读卡座舱 · 主卡通信融合舱';
}

/// Semantic industrial design tokens shared across all eSIM-RoamPilot screens.
///
/// Guarantees WCAG 2.2 AA >= 4.5:1 contrast across `textPrimary`,
/// `textSecondary`, and `textTertiary` in both Ceramic Light and Obsidian Dark.
@immutable
class PilotThemeTokens extends ThemeExtension<PilotThemeTokens> {
  const PilotThemeTokens({
    required this.preset,
    required this.isDark,
    required this.background,
    required this.cockpitSurface,
    required this.surface,
    required this.surfaceSubtle,
    required this.surfaceElevated,
    required this.surfaceActive,
    required this.heroGradientStart,
    required this.heroGradientMid,
    required this.heroGradientEnd,
    required this.heroBaySurface,
    required this.floatingDockBg,
    required this.border,
    required this.borderSubtle,
    required this.borderActive,
    required this.primary,
    required this.primarySolid,
    required this.onPrimary,
    required this.secondary,
    required this.success,
    Color? successSolid,
    required this.warning,
    required this.danger,
    required this.info,
    Color? violet,
    Color? cyan,
    Color? gold,
    Color? rose,
    Color? slate,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
    required this.textDisabled,
    required this.keycapBg,
    required this.keycapBorder,
    Color? switchTrackOff,
    Color? switchBorderOff,
    Color? switchThumbOn,
    Color? switchThumbOff,
    Color? switchThumbShadow,
    Color? cardShadow,
    Color? scrim,
    required this.cardRadius,
    required this.mediumRadius,
    required this.smallRadius,
    this.gapXs = 4.0,
    this.gapS = 8.0,
    this.gapM = 12.0,
    this.gapL = 16.0,
    this.gapXl = 24.0,
    this.isGlass = false,
    this.blurSigma = 0,
    this.hasDotGrid = false,
    this.hasCornerReticles = false,
    this.hasSimBevel = false,
    this.hasPassportNotch = false,
  }) : successSolid = successSolid ?? const Color(0xFF047857),
       violet = violet ?? (isDark ? const Color(0xFFA78BFA) : const Color(0xFF7C3AED)),
       cyan = cyan ?? (isDark ? const Color(0xFF22D3EE) : const Color(0xFF0369A1)),
       gold = gold ?? (isDark ? const Color(0xFFFBBF24) : const Color(0xFFB45309)),
       rose = rose ?? (isDark ? const Color(0xFFFB7185) : const Color(0xFFBE123C)),
       slate = slate ?? (isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569)),
       switchTrackOff =
           switchTrackOff ??
           (isDark ? const Color(0xFF1E2738) : const Color(0xFFCBD5E1)),
       switchBorderOff =
           switchBorderOff ??
           (isDark ? const Color(0xFF64748B) : const Color(0xFF6E7E94)),
       switchThumbOn = switchThumbOn ?? const Color(0xFFFFFFFF),
       switchThumbOff =
           switchThumbOff ??
           (isDark ? const Color(0xFFD8E0EC) : const Color(0xFFFFFFFF)),
       switchThumbShadow = switchThumbShadow ?? const Color(0x38000000),
       cardShadow =
           cardShadow ??
           (isDark ? const Color(0x42000000) : const Color(0x12000000)),
       scrim = scrim ?? const Color(0x9E000000);

  final RoamThemePreset preset;
  final bool isDark;
  final Color background;
  final Color cockpitSurface;
  final Color surface;
  final Color surfaceSubtle;
  final Color surfaceElevated;
  final Color surfaceActive;
  final Color heroGradientStart;
  final Color heroGradientMid;
  final Color heroGradientEnd;
  final Color heroBaySurface;
  final Color floatingDockBg;
  final Color border;
  final Color borderSubtle;
  final Color borderActive;
  final Color primary;
  final Color primarySolid;
  final Color onPrimary;
  final Color secondary;
  final Color success;
  final Color successSolid;
  final Color warning;
  Color get warningSolid => const Color(0xFFB45309);
  final Color danger;
  Color get dangerSolid => const Color(0xFFDC2626);
  final Color info;
  final Color violet;
  final Color cyan;
  final Color gold;
  final Color rose;
  final Color slate;
  final Color textPrimary;
  final Color textSecondary;
  final Color textTertiary;
  final Color textDisabled;
  final Color keycapBg;
  final Color keycapBorder;
  final Color switchTrackOff;
  final Color switchBorderOff;
  final Color switchThumbOn;
  final Color switchThumbOff;
  final Color switchThumbShadow;
  final Color cardShadow;
  final Color scrim;
  final double cardRadius;
  final double mediumRadius;
  final double smallRadius;
  final double gapXs;
  final double gapS;
  final double gapM;
  final double gapL;
  final double gapXl;
  final bool isGlass;
  final double blurSigma;
  final bool hasDotGrid;
  final bool hasCornerReticles;
  final bool hasSimBevel;
  final bool hasPassportNotch;

  /// Resolves [PilotThemeTokens] from [context], falling back safely to
  /// [RoamThemePreset.titanium] when a widget test pumps a bare [MaterialApp].
  static PilotThemeTokens of(BuildContext context) {
    final theme = Theme.of(context);
    final ext = theme.extension<PilotThemeTokens>();
    if (ext != null) return ext;
    return resolve(
      preset: RoamThemePreset.titanium,
      isDark: theme.brightness == Brightness.dark,
    );
  }

  /// Accessibility-aware motion duration that collapses to [Duration.zero]
  /// whenever OS "Reduce Motion" / `disableAnimations` is active.
  static Duration motionDuration(
    BuildContext context, [
    int milliseconds = 180,
  ]) {
    final reduce = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    return reduce ? Duration.zero : Duration(milliseconds: milliseconds);
  }

  static PilotThemeTokens resolve({
    RoamThemePreset preset = RoamThemePreset.titanium,
    required bool isDark,
    bool forceGlass = false,
  }) {
    if (isDark) {
      return PilotThemeTokens(
        preset: preset,
        isDark: true,
        background: const Color(0xFF07090E),
        cockpitSurface: const Color(0xFF0D111A),
        surface: const Color(0xFF131824),
        surfaceSubtle: const Color(0xFF0F141F),
        surfaceElevated: const Color(0xFF1B2233),
        surfaceActive: const Color(0xFF1A2544),
        heroGradientStart: const Color(0xFF192238),
        heroGradientMid: const Color(0xFF111625),
        heroGradientEnd: const Color(0xFF151E33),
        heroBaySurface: const Color(0xFF0D121D),
        floatingDockBg: const Color(0xFF131824),
        border: const Color(0xFF232C3F),
        borderSubtle: const Color(0xFF19202F),
        borderActive: const Color(0xFF6366F1),
        primary: const Color(0xFF818CF8),
        primarySolid: const Color(0xFF5B55F0),
        onPrimary: const Color(0xFFFFFFFF),
        secondary: const Color(0xFF2DD4BF),
        success: const Color(0xFF34D399),
        warning: const Color(0xFFFBBF24),
        danger: const Color(0xFFF87171),
        info: const Color(0xFF38BDF8),
        violet: const Color(0xFFA78BFA),
        cyan: const Color(0xFF22D3EE),
        gold: const Color(0xFFFBBF24),
        rose: const Color(0xFFFB7185),
        slate: const Color(0xFF94A3B8),
        textPrimary: const Color(0xFFF1F5F9),
        textSecondary: const Color(0xFF94A3B8),
        textTertiary: const Color(0xFF7E8CA3),
        textDisabled: const Color(0xFF475569),
        keycapBg: const Color(0xFF0C1019),
        keycapBorder: const Color(0xFF2A354B),
        cardRadius: 18,
        mediumRadius: 14,
        smallRadius: 10,
      );
    }

    return PilotThemeTokens(
      preset: preset,
      isDark: false,
      background: const Color(0xFFF3F4F8),
      cockpitSurface: const Color(0xFFE7EAF2),
      surface: const Color(0xFFFFFFFF),
      surfaceSubtle: const Color(0xFFF7F8FC),
      surfaceElevated: const Color(0xFFEFF2F8),
      surfaceActive: const Color(0xFFE6ECFF),
      heroGradientStart: const Color(0xFFF3F6FF),
      heroGradientMid: const Color(0xFFFFFFFF),
      heroGradientEnd: const Color(0xFFEAF0FC),
      heroBaySurface: const Color(0xFFEDF1FA),
      floatingDockBg: const Color(0xFFFFFFFF),
      border: const Color(0xFFDFE3EC),
      borderSubtle: const Color(0xFFECEFF5),
      borderActive: const Color(0xFF4F46E5),
      primary: const Color(0xFF4F46E5),
      primarySolid: const Color(0xFF4F46E5),
      onPrimary: const Color(0xFFFFFFFF),
      secondary: const Color(0xFF0F766E),
      success: const Color(0xFF047857),
      warning: const Color(0xFFB45309),
      danger: const Color(0xFFDC2626),
      info: const Color(0xFF0369A1),
      violet: const Color(0xFF7C3AED),
      cyan: const Color(0xFF0369A1),
      gold: const Color(0xFFB45309),
      rose: const Color(0xFFBE123C),
      slate: const Color(0xFF475569),
      textPrimary: const Color(0xFF0F172A),
      textSecondary: const Color(0xFF475569),
      textTertiary: const Color(0xFF5B6B82),
      textDisabled: const Color(0xFF94A3B8),
      keycapBg: const Color(0xFFFFFFFF),
      keycapBorder: const Color(0xFFCBD5E1),
      cardRadius: 18,
      mediumRadius: 14,
      smallRadius: 10,
    );
  }

  LinearGradient get heroCardGradient => LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [heroGradientStart, heroGradientMid, heroGradientEnd],
    stops: const [0.0, 0.54, 1.0],
  );

  /// Anodized brushed-titanium Hero cockpit container decoration (V3 Gold-Balance).
  BoxDecoration heroCockpitDecoration({double? radius, bool active = true}) {
    final r = radius ?? cardRadius;
    return BoxDecoration(
      gradient: heroCardGradient,
      borderRadius: BorderRadius.circular(r),
      border: Border.all(
        color: active ? borderActive : border,
        width: active ? 1.5 : 1.0,
      ),
      boxShadow: [
        BoxShadow(
          color: isDark
              ? const Color(0x66060A14)
              : borderActive.withValues(alpha: 0.10),
          blurRadius: isDark ? 20 : 16,
          offset: Offset(0, isDark ? 8 : 5),
        ),
      ],
    );
  }

  /// Standard elevated Titanium surface card with soft tinted depth shadow.
  BoxDecoration elevatedCardDecoration({
    double? radius,
    Color? borderColor,
    double borderWidth = 1.0,
    Color? fillColor,
  }) {
    final r = radius ?? cardRadius;
    return BoxDecoration(
      color: fillColor ?? surface,
      borderRadius: BorderRadius.circular(r),
      border: Border.all(
        color: borderColor ?? border,
        width: borderWidth,
      ),
      boxShadow: [
        BoxShadow(
          color: cardShadow,
          blurRadius: isDark ? 14 : 10,
          offset: Offset(0, isDark ? 4 : 2.5),
        ),
      ],
    );
  }

  /// Recessed instrument bay / inner telemetry slot decoration.
  BoxDecoration recessedBayDecoration({
    double? radius,
    bool inHero = false,
    Color? borderColor,
  }) {
    final r = radius ?? (mediumRadius - 1);
    return BoxDecoration(
      color: inHero ? heroBaySurface : cockpitSurface,
      borderRadius: BorderRadius.circular(r),
      border: Border.all(color: borderColor ?? borderSubtle),
    );
  }

  /// Mechanical 2.5px bottom-ledge keycap decoration for OTP, PIN, ISO & hex badges.
  BoxDecoration keycapDecoration({
    double radius = 8,
    bool active = false,
    Color? accent,
  }) {
    final activeTone = accent ?? borderActive;
    return BoxDecoration(
      color: active ? surfaceActive : keycapBg,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(
        color: active ? activeTone : keycapBorder,
        width: active ? 1.35 : 1.0,
      ),
      boxShadow: [
        BoxShadow(
          color: active
              ? activeTone.withValues(alpha: isDark ? 0.32 : 0.22)
              : (isDark
                    ? const Color(0xFF1A2336)
                    : const Color(0xFFCBD5E1)),
          offset: const Offset(0, 2.5),
          blurRadius: 0,
        ),
      ],
    );
  }

  /// Calm semantic pill decoration following the 90-8-2 Dark-Cockpit rule.
  BoxDecoration semanticPillDecoration(Color tone, {double radius = 6}) {
    return BoxDecoration(
      color: tone.withValues(alpha: isDark ? 0.15 : 0.09),
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(
        color: tone.withValues(alpha: isDark ? 0.36 : 0.26),
        width: 1,
      ),
    );
  }

  /// Neutral monochrome titanium micro-pill for healthy / normal telemetry.
  BoxDecoration neutralPillDecoration({double radius = 6}) {
    return BoxDecoration(
      color: surfaceElevated,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: borderSubtle, width: 1),
    );
  }

  /// Crisp high-visibility selected container / option card decoration.
  BoxDecoration selectedContainerDecoration({
    Color? accent,
    double radius = 12,
  }) {
    final tone = accent ?? primary;
    return BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color.alphaBlend(
            tone.withValues(alpha: isDark ? 0.24 : 0.13),
            surface,
          ),
          Color.alphaBlend(
            tone.withValues(alpha: isDark ? 0.14 : 0.07),
            surface,
          ),
        ],
      ),
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(
        color: tone.withValues(alpha: isDark ? 0.72 : 0.55),
        width: 1.45,
      ),
      boxShadow: [
        BoxShadow(
          color: tone.withValues(alpha: isDark ? 0.16 : 0.08),
          blurRadius: 8,
          offset: const Offset(0, 2),
        ),
      ],
    );
  }

  /// Balanced jewel semantic accent palette for categorizing icons, tags & hubs.
  List<Color> get domainPalette => <Color>[
    primary,
    secondary,
    cyan,
    violet,
    gold,
    rose,
    success,
  ];

  Color accentForIndex(int index) =>
      domainPalette[index.abs() % domainPalette.length];

  Color accentForKey(String key) {
    var hash = 0;
    for (final unit in key.codeUnits) {
      hash = (hash * 31 + unit) & 0x7fffffff;
    }
    return accentForIndex(hash);
  }

  static double _relLum(Color c) {
    double ch(double v) =>
        v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
    return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
  }

  static double _contrast(Color a, Color b) {
    final l1 = _relLum(a);
    final l2 = _relLum(b);
    return (math.max(l1, l2) + 0.05) / (math.min(l1, l2) + 0.05);
  }

  /// Ensures any dynamic carrier/plugin accent color meets >= 4.8:1 contrast
  /// against [onSurface] (defaults to [surface]) across all hues.
  Color clampReadableAccent(Color raw, {Color? onSurface}) {
    final bg = onSurface ?? surface;
    final hsl = HSLColor.fromColor(raw);
    final sat = hsl.saturation.clamp(isDark ? 0.35 : 0.45, 0.88);
    var light = hsl.lightness.clamp(
      isDark ? 0.70 : 0.18,
      isDark ? 0.90 : 0.36,
    );
    var candidate = hsl.withSaturation(sat).withLightness(light).toColor();
    for (var step = 0; step < 16 && _contrast(candidate, bg) < 4.8; step++) {
      light = isDark
          ? (light + 0.025).clamp(0.0, 0.96)
          : (light - 0.025).clamp(0.10, 1.0);
      candidate = hsl.withSaturation(sat).withLightness(light).toColor();
    }
    return candidate;
  }

  static const List<String> _cjkFontFallback = <String>[
    'GoogleSans',
    'Roboto',
    'MiSans',
    'Noto Sans CJK SC',
    'PingFang SC',
    'Microsoft YaHei',
    'sans-serif',
  ];

  TextStyle tabularStyle({
    double? fontSize,
    FontWeight? fontWeight,
    FontWeight? weight,
    Color? color,
    double? letterSpacing,
    double? height,
  }) => TextStyle(
    fontFamily: 'IBMPlexMono',
    fontFamilyFallback: _cjkFontFallback,
    fontFeatures: const [FontFeature.tabularFigures()],
    fontSize: fontSize,
    fontWeight: fontWeight ?? weight,
    color: color ?? textPrimary,
    letterSpacing: letterSpacing,
    height: height,
  );

  TextStyle monoStyle({
    double? fontSize,
    FontWeight? fontWeight,
    FontWeight? weight,
    Color? color,
    double? letterSpacing,
    double? height,
  }) => TextStyle(
    fontFamily: 'IBMPlexMono',
    fontFamilyFallback: _cjkFontFallback,
    fontFeatures: const [FontFeature.tabularFigures()],
    fontSize: fontSize,
    fontWeight: fontWeight ?? weight,
    color: color ?? textPrimary,
    letterSpacing: letterSpacing,
    height: height ?? 1.4,
  );

  @override
  PilotThemeTokens copyWith({
    RoamThemePreset? preset,
    bool? isDark,
    Color? background,
    Color? cockpitSurface,
    Color? surface,
    Color? surfaceSubtle,
    Color? surfaceElevated,
    Color? surfaceActive,
    Color? heroGradientStart,
    Color? heroGradientMid,
    Color? heroGradientEnd,
    Color? heroBaySurface,
    Color? floatingDockBg,
    Color? border,
    Color? borderSubtle,
    Color? borderActive,
    Color? primary,
    Color? primarySolid,
    Color? onPrimary,
    Color? secondary,
    Color? success,
    Color? successSolid,
    Color? warning,
    Color? danger,
    Color? info,
    Color? violet,
    Color? cyan,
    Color? gold,
    Color? rose,
    Color? slate,
    Color? textPrimary,
    Color? textSecondary,
    Color? textTertiary,
    Color? textDisabled,
    Color? keycapBg,
    Color? keycapBorder,
    Color? switchTrackOff,
    Color? switchBorderOff,
    Color? switchThumbOn,
    Color? switchThumbOff,
    Color? switchThumbShadow,
    Color? cardShadow,
    Color? scrim,
    double? cardRadius,
    double? mediumRadius,
    double? smallRadius,
    double? gapXs,
    double? gapS,
    double? gapM,
    double? gapL,
    double? gapXl,
    bool? isGlass,
    double? blurSigma,
    bool? hasDotGrid,
    bool? hasCornerReticles,
    bool? hasSimBevel,
    bool? hasPassportNotch,
  }) {
    return PilotThemeTokens(
      preset: preset ?? this.preset,
      isDark: isDark ?? this.isDark,
      background: background ?? this.background,
      cockpitSurface: cockpitSurface ?? this.cockpitSurface,
      surface: surface ?? this.surface,
      surfaceSubtle: surfaceSubtle ?? this.surfaceSubtle,
      surfaceElevated: surfaceElevated ?? this.surfaceElevated,
      surfaceActive: surfaceActive ?? this.surfaceActive,
      heroGradientStart: heroGradientStart ?? this.heroGradientStart,
      heroGradientMid: heroGradientMid ?? this.heroGradientMid,
      heroGradientEnd: heroGradientEnd ?? this.heroGradientEnd,
      heroBaySurface: heroBaySurface ?? this.heroBaySurface,
      floatingDockBg: floatingDockBg ?? this.floatingDockBg,
      border: border ?? this.border,
      borderSubtle: borderSubtle ?? this.borderSubtle,
      borderActive: borderActive ?? this.borderActive,
      primary: primary ?? this.primary,
      primarySolid: primarySolid ?? this.primarySolid,
      onPrimary: onPrimary ?? this.onPrimary,
      secondary: secondary ?? this.secondary,
      success: success ?? this.success,
      successSolid: successSolid ?? this.successSolid,
      warning: warning ?? this.warning,
      danger: danger ?? this.danger,
      info: info ?? this.info,
      violet: violet ?? this.violet,
      cyan: cyan ?? this.cyan,
      gold: gold ?? this.gold,
      rose: rose ?? this.rose,
      slate: slate ?? this.slate,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textTertiary: textTertiary ?? this.textTertiary,
      textDisabled: textDisabled ?? this.textDisabled,
      keycapBg: keycapBg ?? this.keycapBg,
      keycapBorder: keycapBorder ?? this.keycapBorder,
      switchTrackOff: switchTrackOff ?? this.switchTrackOff,
      switchBorderOff: switchBorderOff ?? this.switchBorderOff,
      switchThumbOn: switchThumbOn ?? this.switchThumbOn,
      switchThumbOff: switchThumbOff ?? this.switchThumbOff,
      switchThumbShadow: switchThumbShadow ?? this.switchThumbShadow,
      cardShadow: cardShadow ?? this.cardShadow,
      scrim: scrim ?? this.scrim,
      cardRadius: cardRadius ?? this.cardRadius,
      mediumRadius: mediumRadius ?? this.mediumRadius,
      smallRadius: smallRadius ?? this.smallRadius,
      gapXs: gapXs ?? this.gapXs,
      gapS: gapS ?? this.gapS,
      gapM: gapM ?? this.gapM,
      gapL: gapL ?? this.gapL,
      gapXl: gapXl ?? this.gapXl,
      isGlass: isGlass ?? this.isGlass,
      blurSigma: blurSigma ?? this.blurSigma,
      hasDotGrid: hasDotGrid ?? this.hasDotGrid,
      hasCornerReticles: hasCornerReticles ?? this.hasCornerReticles,
      hasSimBevel: hasSimBevel ?? this.hasSimBevel,
      hasPassportNotch: hasPassportNotch ?? this.hasPassportNotch,
    );
  }

  @override
  PilotThemeTokens lerp(ThemeExtension<PilotThemeTokens>? other, double t) {
    if (other is! PilotThemeTokens) return this;
    return PilotThemeTokens(
      preset: t < 0.5 ? preset : other.preset,
      isDark: t < 0.5 ? isDark : other.isDark,
      background: Color.lerp(background, other.background, t)!,
      cockpitSurface: Color.lerp(cockpitSurface, other.cockpitSurface, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceSubtle: Color.lerp(surfaceSubtle, other.surfaceSubtle, t)!,
      surfaceElevated: Color.lerp(surfaceElevated, other.surfaceElevated, t)!,
      surfaceActive: Color.lerp(surfaceActive, other.surfaceActive, t)!,
      heroGradientStart:
          Color.lerp(heroGradientStart, other.heroGradientStart, t)!,
      heroGradientMid: Color.lerp(heroGradientMid, other.heroGradientMid, t)!,
      heroGradientEnd: Color.lerp(heroGradientEnd, other.heroGradientEnd, t)!,
      heroBaySurface: Color.lerp(heroBaySurface, other.heroBaySurface, t)!,
      floatingDockBg: Color.lerp(floatingDockBg, other.floatingDockBg, t)!,
      border: Color.lerp(border, other.border, t)!,
      borderSubtle: Color.lerp(borderSubtle, other.borderSubtle, t)!,
      borderActive: Color.lerp(borderActive, other.borderActive, t)!,
      primary: Color.lerp(primary, other.primary, t)!,
      primarySolid: Color.lerp(primarySolid, other.primarySolid, t)!,
      onPrimary: Color.lerp(onPrimary, other.onPrimary, t)!,
      secondary: Color.lerp(secondary, other.secondary, t)!,
      success: Color.lerp(success, other.success, t)!,
      successSolid: Color.lerp(successSolid, other.successSolid, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      info: Color.lerp(info, other.info, t)!,
      violet: Color.lerp(violet, other.violet, t)!,
      cyan: Color.lerp(cyan, other.cyan, t)!,
      gold: Color.lerp(gold, other.gold, t)!,
      rose: Color.lerp(rose, other.rose, t)!,
      slate: Color.lerp(slate, other.slate, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textTertiary: Color.lerp(textTertiary, other.textTertiary, t)!,
      textDisabled: Color.lerp(textDisabled, other.textDisabled, t)!,
      keycapBg: Color.lerp(keycapBg, other.keycapBg, t)!,
      keycapBorder: Color.lerp(keycapBorder, other.keycapBorder, t)!,
      switchTrackOff: Color.lerp(switchTrackOff, other.switchTrackOff, t)!,
      switchBorderOff: Color.lerp(switchBorderOff, other.switchBorderOff, t)!,
      switchThumbOn: Color.lerp(switchThumbOn, other.switchThumbOn, t)!,
      switchThumbOff: Color.lerp(switchThumbOff, other.switchThumbOff, t)!,
      switchThumbShadow:
          Color.lerp(switchThumbShadow, other.switchThumbShadow, t)!,
      cardShadow: Color.lerp(cardShadow, other.cardShadow, t)!,
      scrim: Color.lerp(scrim, other.scrim, t)!,
      cardRadius: lerpDouble(cardRadius, other.cardRadius, t) ?? cardRadius,
      mediumRadius:
          lerpDouble(mediumRadius, other.mediumRadius, t) ?? mediumRadius,
      smallRadius: lerpDouble(smallRadius, other.smallRadius, t) ?? smallRadius,
      gapXs: lerpDouble(gapXs, other.gapXs, t) ?? gapXs,
      gapS: lerpDouble(gapS, other.gapS, t) ?? gapS,
      gapM: lerpDouble(gapM, other.gapM, t) ?? gapM,
      gapL: lerpDouble(gapL, other.gapL, t) ?? gapL,
      gapXl: lerpDouble(gapXl, other.gapXl, t) ?? gapXl,
      isGlass: t < 0.5 ? isGlass : other.isGlass,
      blurSigma: lerpDouble(blurSigma, other.blurSigma, t) ?? blurSigma,
      hasDotGrid: t < 0.5 ? hasDotGrid : other.hasDotGrid,
      hasCornerReticles: t < 0.5 ? hasCornerReticles : other.hasCornerReticles,
      hasSimBevel: t < 0.5 ? hasSimBevel : other.hasSimBevel,
      hasPassportNotch: t < 0.5 ? hasPassportNotch : other.hasPassportNotch,
    );
  }
}
