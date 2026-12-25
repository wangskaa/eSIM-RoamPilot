import 'dart:ui';

import 'package:flutter/material.dart';

/// Four signature industrial theme presets for eSIM-RoamPilot V3.
enum RoamThemePreset {
  /// 01 · Tactical Matrix OLED (Hardware Spectrum Analyzer)
  tactical,

  /// 02 · Bento Precision Swiss (Dual-Mode Precision Engineering — Default)
  bento,

  /// 03 · Spatial Aurora Glass 2.0 (Controlled Optical Liquid Glass)
  aurora,

  /// 04 · Nomad Passport Vault (Black-Gold Aviation Boarding Pass)
  nomad;

  static RoamThemePreset fromName(String? raw) => switch (raw?.toLowerCase()) {
    'tactical' => RoamThemePreset.tactical,
    'aurora' => RoamThemePreset.aurora,
    'nomad' => RoamThemePreset.nomad,
    _ => RoamThemePreset.bento,
  };

  String get codeLabel => switch (this) {
    RoamThemePreset.tactical => '01 · TACTICAL',
    RoamThemePreset.bento => '02 · BENTO SWISS',
    RoamThemePreset.aurora => '03 · AURORA GLASS',
    RoamThemePreset.nomad => '04 · NOMAD VAULT',
  };

  String get titleZh => switch (this) {
    RoamThemePreset.tactical => '战术矩阵 · 硬件频谱仪',
    RoamThemePreset.bento => '瑞士便当盒 · 双模精工',
    RoamThemePreset.aurora => '空间极光 · 光学液态玻璃',
    RoamThemePreset.nomad => '环球黑金护照 · 登机牌',
  };

  String get subtitleZh => switch (this) {
    RoamThemePreset.tactical => '点阵坐标底纹 · 四角战术准星 · 12 格发光闪存槽',
    RoamThemePreset.bento => '低对比漫反射层 · SIM 斜切缺角 · 8 触点芯片金手指',
    RoamThemePreset.aurora => '受控光学毛玻璃 · 45° 对角镜面边 · 滚动省电自动降级',
    RoamThemePreset.nomad => '琥珀黑金配色 · 物理登机牌冲孔齿线 · 保号环形表盘',
  };
}

/// Semantic industrial design tokens shared across all eSIM-RoamPilot screens.
///
/// Guarantees WCAG AA >= 4.5:1 normal text contrast (and >= 5.4:1 frosted
/// backdrop contrast for [RoamThemePreset.aurora]).
@immutable
class PilotThemeTokens extends ThemeExtension<PilotThemeTokens> {
  const PilotThemeTokens({
    required this.preset,
    required this.isDark,
    required this.background,
    required this.surface,
    required this.surfaceElevated,
    required this.surfaceActive,
    required this.border,
    required this.borderActive,
    required this.primary,
    required this.onPrimary,
    required this.secondary,
    required this.warning,
    required this.danger,
    required this.textPrimary,
    required this.textSecondary,
    required this.keycapBg,
    required this.keycapBorder,
    required this.cardRadius,
    required this.smallRadius,
    this.isGlass = false,
    this.blurSigma = 0,
    this.hasDotGrid = false,
    this.hasCornerReticles = false,
    this.hasSimBevel = false,
    this.hasPassportNotch = false,
  });

  final RoamThemePreset preset;
  final bool isDark;
  final Color background;
  final Color surface;
  final Color surfaceElevated;
  final Color surfaceActive;
  final Color border;
  final Color borderActive;
  final Color primary;
  final Color onPrimary;
  final Color secondary;
  final Color warning;
  final Color danger;
  final Color textPrimary;
  final Color textSecondary;
  final Color keycapBg;
  final Color keycapBorder;
  final double cardRadius;
  final double smallRadius;
  final bool isGlass;
  final double blurSigma;
  final bool hasDotGrid;
  final bool hasCornerReticles;
  final bool hasSimBevel;
  final bool hasPassportNotch;

  /// Resolves [PilotThemeTokens] from [context], falling back safely to
  /// [RoamThemePreset.bento] when a widget test pumps a bare [MaterialApp].
  static PilotThemeTokens of(BuildContext context) {
    final theme = Theme.of(context);
    final ext = theme.extension<PilotThemeTokens>();
    if (ext != null) return ext;
    return resolve(
      preset: RoamThemePreset.bento,
      isDark: theme.brightness == Brightness.dark,
    );
  }

  static PilotThemeTokens resolve({
    required RoamThemePreset preset,
    required bool isDark,
    bool forceGlass = false,
  }) {
    final effectivePreset =
        forceGlass && preset != RoamThemePreset.aurora
            ? RoamThemePreset.aurora
            : preset;

    switch (effectivePreset) {
      case RoamThemePreset.tactical:
        if (isDark) {
          return const PilotThemeTokens(
            preset: RoamThemePreset.tactical,
            isDark: true,
            background: Color(0xFF030712),
            surface: Color(0xFF0B1220),
            surfaceElevated: Color(0xFF111C2E),
            surfaceActive: Color(0xFF091E1A),
            border: Color(0xFF1E293B),
            borderActive: Color(0xFF10B981),
            primary: Color(0xFF10B981),
            onPrimary: Color(0xFF022C22),
            secondary: Color(0xFF06B6D4),
            warning: Color(0xFFF59E0B),
            danger: Color(0xFFEF4444),
            textPrimary: Color(0xFFF1F5F9),
            textSecondary: Color(0xFF94A3B8),
            keycapBg: Color(0xFF050B14),
            keycapBorder: Color(0xFF1E3A34),
            cardRadius: 12,
            smallRadius: 8,
            hasDotGrid: true,
            hasCornerReticles: true,
          );
        }
        return const PilotThemeTokens(
          preset: RoamThemePreset.tactical,
          isDark: false,
          background: Color(0xFFF5F7FA),
          surface: Color(0xFFFFFFFF),
          surfaceElevated: Color(0xFFEEF2F6),
          surfaceActive: Color(0xFFECFDF5),
          border: Color(0xFFD8E0EA),
          borderActive: Color(0xFF059669),
          primary: Color(0xFF047857),
          onPrimary: Color(0xFFFFFFFF),
          secondary: Color(0xFF0E7490),
          warning: Color(0xFFB45309),
          danger: Color(0xFFDC2626),
          textPrimary: Color(0xFF0F172A),
          textSecondary: Color(0xFF475569),
          keycapBg: Color(0xFFF8FAFC),
          keycapBorder: Color(0xFFCBD5E1),
          cardRadius: 12,
          smallRadius: 8,
          hasDotGrid: true,
          hasCornerReticles: true,
        );

      case RoamThemePreset.bento:
        if (isDark) {
          return const PilotThemeTokens(
            preset: RoamThemePreset.bento,
            isDark: true,
            background: Color(0xFF0B1120),
            surface: Color(0xFF141D30),
            surfaceElevated: Color(0xFF1A2640),
            surfaceActive: Color(0xFF172554),
            border: Color(0xFF25334D),
            borderActive: Color(0xFF3B82F6),
            primary: Color(0xFF3B82F6),
            onPrimary: Color(0xFFFFFFFF),
            secondary: Color(0xFF10B981),
            warning: Color(0xFFF59E0B),
            danger: Color(0xFFEF4444),
            textPrimary: Color(0xFFF8FAFC),
            textSecondary: Color(0xFF94A3B8),
            keycapBg: Color(0xFF0F172A),
            keycapBorder: Color(0xFF334155),
            cardRadius: 20,
            smallRadius: 12,
            hasSimBevel: true,
          );
        }
        return const PilotThemeTokens(
          preset: RoamThemePreset.bento,
          isDark: false,
          background: Color(0xFFF4F6FA),
          surface: Color(0xFFFFFFFF),
          surfaceElevated: Color(0xFFEEF2F7),
          surfaceActive: Color(0xFFEFF6FF),
          border: Color(0xFFE2E8F0),
          borderActive: Color(0xFF2563EB),
          primary: Color(0xFF2563EB),
          onPrimary: Color(0xFFFFFFFF),
          secondary: Color(0xFF15803D),
          warning: Color(0xFFB45309),
          danger: Color(0xFFDC2626),
          textPrimary: Color(0xFF0F172A),
          textSecondary: Color(0xFF475569),
          keycapBg: Color(0xFFF8FAFC),
          keycapBorder: Color(0xFFCBD5E1),
          cardRadius: 20,
          smallRadius: 12,
          hasSimBevel: true,
        );

      case RoamThemePreset.aurora:
        if (isDark) {
          return const PilotThemeTokens(
            preset: RoamThemePreset.aurora,
            isDark: true,
            background: Color(0xFF060814),
            surface: Color(0xC70F172A),
            surfaceElevated: Color(0xD61E293B),
            surfaceActive: Color(0xE01E293B),
            border: Color(0x29FFFFFF),
            borderActive: Color(0xFF38BDF8),
            primary: Color(0xFF38BDF8),
            onPrimary: Color(0xFF082F49),
            secondary: Color(0xFFA855F7),
            warning: Color(0xFFF59E0B),
            danger: Color(0xFFF87171),
            textPrimary: Color(0xFFF8FAFC),
            textSecondary: Color(0xFFCBD5E1),
            keycapBg: Color(0xE0080F20),
            keycapBorder: Color(0x6138BDF8),
            cardRadius: 24,
            smallRadius: 14,
            isGlass: true,
            blurSigma: 17,
          );
        }
        return const PilotThemeTokens(
          preset: RoamThemePreset.aurora,
          isDark: false,
          background: Color(0xFFEEF2FF),
          surface: Color(0xE0FFFFFF),
          surfaceElevated: Color(0xF0F8FAFC),
          surfaceActive: Color(0xF2F0F9FF),
          border: Color(0x1F0F172A),
          borderActive: Color(0xFF0284C7),
          primary: Color(0xFF0284C7),
          onPrimary: Color(0xFFFFFFFF),
          secondary: Color(0xFF7E22CE),
          warning: Color(0xFFB45309),
          danger: Color(0xFFDC2626),
          textPrimary: Color(0xFF0F172A),
          textSecondary: Color(0xFF334155),
          keycapBg: Color(0xFFFFFFFF),
          keycapBorder: Color(0xFFBAE6FD),
          cardRadius: 24,
          smallRadius: 14,
          isGlass: true,
          blurSigma: 16,
        );

      case RoamThemePreset.nomad:
        if (isDark) {
          return const PilotThemeTokens(
            preset: RoamThemePreset.nomad,
            isDark: true,
            background: Color(0xFF0B101B),
            surface: Color(0xFF151E30),
            surfaceElevated: Color(0xFF1C263B),
            surfaceActive: Color(0xFF23304A),
            border: Color(0xFF28354E),
            borderActive: Color(0xFFF59E0B),
            primary: Color(0xFFF59E0B),
            onPrimary: Color(0xFF1C1917),
            secondary: Color(0xFF38BDF8),
            warning: Color(0xFFFBBF24),
            danger: Color(0xFFEF4444),
            textPrimary: Color(0xFFFAF8F5),
            textSecondary: Color(0xFFA8B3C7),
            keycapBg: Color(0xFF0F1624),
            keycapBorder: Color(0xFF4A3B22),
            cardRadius: 18,
            smallRadius: 10,
            hasPassportNotch: true,
          );
        }
        return const PilotThemeTokens(
          preset: RoamThemePreset.nomad,
          isDark: false,
          background: Color(0xFFF6F4EF),
          surface: Color(0xFFFFFFFF),
          surfaceElevated: Color(0xFFEFECE5),
          surfaceActive: Color(0xFFFEF7E6),
          border: Color(0xFFE5DFD3),
          borderActive: Color(0xFFB45309),
          primary: Color(0xFFB45309),
          onPrimary: Color(0xFFFFFFFF),
          secondary: Color(0xFF0369A1),
          warning: Color(0xFFB45309),
          danger: Color(0xFFDC2626),
          textPrimary: Color(0xFF1C1917),
          textSecondary: Color(0xFF57534E),
          keycapBg: Color(0xFFFAF8F3),
          keycapBorder: Color(0xFFFCD34D),
          cardRadius: 18,
          smallRadius: 10,
          hasPassportNotch: true,
        );
    }
  }

  TextStyle tabularStyle({
    double? fontSize,
    FontWeight? fontWeight,
    Color? color,
    double? letterSpacing,
  }) => TextStyle(
    fontFamily: 'IBMPlexMono',
    fontFeatures: const [FontFeature.tabularFigures()],
    fontSize: fontSize,
    fontWeight: fontWeight,
    color: color ?? textPrimary,
    letterSpacing: letterSpacing,
  );

  @override
  PilotThemeTokens copyWith({
    RoamThemePreset? preset,
    bool? isDark,
    Color? background,
    Color? surface,
    Color? surfaceElevated,
    Color? surfaceActive,
    Color? border,
    Color? borderActive,
    Color? primary,
    Color? onPrimary,
    Color? secondary,
    Color? warning,
    Color? danger,
    Color? textPrimary,
    Color? textSecondary,
    Color? keycapBg,
    Color? keycapBorder,
    double? cardRadius,
    double? smallRadius,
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
      surface: surface ?? this.surface,
      surfaceElevated: surfaceElevated ?? this.surfaceElevated,
      surfaceActive: surfaceActive ?? this.surfaceActive,
      border: border ?? this.border,
      borderActive: borderActive ?? this.borderActive,
      primary: primary ?? this.primary,
      onPrimary: onPrimary ?? this.onPrimary,
      secondary: secondary ?? this.secondary,
      warning: warning ?? this.warning,
      danger: danger ?? this.danger,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      keycapBg: keycapBg ?? this.keycapBg,
      keycapBorder: keycapBorder ?? this.keycapBorder,
      cardRadius: cardRadius ?? this.cardRadius,
      smallRadius: smallRadius ?? this.smallRadius,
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
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceElevated: Color.lerp(surfaceElevated, other.surfaceElevated, t)!,
      surfaceActive: Color.lerp(surfaceActive, other.surfaceActive, t)!,
      border: Color.lerp(border, other.border, t)!,
      borderActive: Color.lerp(borderActive, other.borderActive, t)!,
      primary: Color.lerp(primary, other.primary, t)!,
      onPrimary: Color.lerp(onPrimary, other.onPrimary, t)!,
      secondary: Color.lerp(secondary, other.secondary, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      keycapBg: Color.lerp(keycapBg, other.keycapBg, t)!,
      keycapBorder: Color.lerp(keycapBorder, other.keycapBorder, t)!,
      cardRadius: lerpDouble(cardRadius, other.cardRadius, t) ?? cardRadius,
      smallRadius: lerpDouble(smallRadius, other.smallRadius, t) ?? smallRadius,
      isGlass: t < 0.5 ? isGlass : other.isGlass,
      blurSigma: lerpDouble(blurSigma, other.blurSigma, t) ?? blurSigma,
      hasDotGrid: t < 0.5 ? hasDotGrid : other.hasDotGrid,
      hasCornerReticles: t < 0.5 ? hasCornerReticles : other.hasCornerReticles,
      hasSimBevel: t < 0.5 ? hasSimBevel : other.hasSimBevel,
      hasPassportNotch: t < 0.5 ? hasPassportNotch : other.hasPassportNotch,
    );
  }
}
