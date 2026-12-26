import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../settings/app_settings.dart';
import 'pilot_theme_tokens.dart';

export 'pilot_theme_tokens.dart';

const Color kPrimaryColor = Color(0xFF4F46E5);
const Color kPrimaryColor2 = Color(0xFF6366F1);
const Color kErrorColor = Color(0xFFEF4444);
const Color kSuccessColor = Color(0xFF10B981);

class AppTheme {
  static ThemeData theme(
    bool isDark, [
    AppThemeType? type,
    RoamThemePreset? presetOverride,
  ]) {
    final settings = AppSettings();
    final themeType = type ?? settings.themeType;
    final preset = presetOverride ?? settings.themePreset;
    final tokens = PilotThemeTokens.resolve(
      preset: preset,
      isDark: isDark,
      forceGlass: settings.enableGlassUi,
    );

    if (themeType == AppThemeType.stock) {
      final stockScheme = ColorScheme.fromSeed(
        seedColor: tokens.primary,
        brightness: isDark ? Brightness.dark : Brightness.light,
      );
      return ThemeData(
        useMaterial3: true,
        colorScheme: stockScheme,
        extensions: <ThemeExtension<dynamic>>[tokens],
        textTheme: defaultFontTextTheme(
          isDark ? ThemeData.dark().textTheme : ThemeData.light().textTheme,
        ),
        inputDecorationTheme: InputDecorationTheme(
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(tokens.smallRadius),
            borderSide: BorderSide.none,
          ),
          filled: true,
        ),
      );
    }

    final baseScheme = ColorScheme.fromSeed(
      seedColor: tokens.primary,
      brightness: isDark ? Brightness.dark : Brightness.light,
    );
    final tonalBg = Color.alphaBlend(
      tokens.primary.withValues(alpha: isDark ? 0.15 : 0.09),
      tokens.surfaceElevated,
    );
    final colorScheme = baseScheme.copyWith(
      primary: tokens.primarySolid,
      onPrimary: Colors.white,
      primaryContainer: tokens.surfaceActive,
      onPrimaryContainer: tokens.primary,
      secondary: tokens.secondary,
      secondaryContainer: tonalBg,
      onSecondaryContainer: tokens.primary,
      tertiary: tokens.info,
      error: tokens.danger,
      onError: Colors.white,
      surface: tokens.surface,
      onSurface: tokens.textPrimary,
      onSurfaceVariant: tokens.textSecondary,
      surfaceContainerLow: tokens.surfaceSubtle,
      surfaceContainer: tokens.surfaceElevated,
      surfaceContainerHigh: tokens.surfaceElevated,
      surfaceContainerHighest: tokens.cockpitSurface,
      outline: tokens.border,
      outlineVariant: tokens.borderSubtle,
    );

    final baseText = isDark
        ? ThemeData.dark().textTheme
        : ThemeData.light().textTheme;
    final textTheme = _buildTypographyScale(baseText, tokens);
    final opaqueSurface = isDark
        ? Color.alphaBlend(tokens.surface, tokens.background)
        : Color.alphaBlend(tokens.surface, Colors.white);
    final opaqueElevated = isDark
        ? Color.alphaBlend(tokens.surfaceElevated, tokens.background)
        : Color.alphaBlend(tokens.surfaceElevated, Colors.white);

    return ThemeData(
      useMaterial3: true,
      brightness: isDark ? Brightness.dark : Brightness.light,
      colorScheme: colorScheme,
      extensions: <ThemeExtension<dynamic>>[tokens],
      dividerColor: tokens.border,
      scaffoldBackgroundColor: tokens.background,
      textTheme: textTheme,
      iconTheme: IconThemeData(color: tokens.textPrimary, size: 20),
      primaryIconTheme: IconThemeData(color: tokens.primary, size: 20),
      chipTheme: ChipThemeData(
        backgroundColor: tokens.surfaceElevated,
        selectedColor: tokens.primary.withValues(alpha: isDark ? 0.22 : 0.12),
        disabledColor: tokens.surfaceElevated.withValues(alpha: 0.45),
        secondarySelectedColor: tokens.primary.withValues(
          alpha: isDark ? 0.22 : 0.12,
        ),
        checkmarkColor: tokens.primary,
        iconTheme: IconThemeData(color: tokens.primary, size: 16),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.smallRadius),
        ),
        side: WidgetStateBorderSide.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return BorderSide(
              color: tokens.primary.withValues(alpha: 0.65),
              width: 1.2,
            );
          }
          return BorderSide(color: tokens.border, width: 1);
        }),
        labelStyle: AppTheme.defaultFont(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: tokens.textPrimary,
        ),
        secondaryLabelStyle: AppTheme.defaultFont(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          color: tokens.primary,
        ),
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: tokens.primary,
        unselectedLabelColor: tokens.textSecondary,
        indicatorColor: tokens.primary,
        dividerColor: tokens.border,
        indicatorSize: TabBarIndicatorSize.label,
        labelStyle: AppTheme.defaultFont(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.1,
        ),
        unselectedLabelStyle: AppTheme.defaultFont(
          fontSize: 12.5,
          fontWeight: FontWeight.w500,
          letterSpacing: -0.1,
        ),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: tokens.primary,
        textColor: tokens.textPrimary,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.smallRadius),
        ),
        titleTextStyle: AppTheme.defaultFont(
          fontSize: 14.5,
          fontWeight: FontWeight.w600,
          color: tokens.textPrimary,
          letterSpacing: -0.15,
        ),
        subtitleTextStyle: AppTheme.defaultFont(
          fontSize: 12,
          fontWeight: FontWeight.w400,
          color: tokens.textSecondary,
          height: 1.38,
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          visualDensity: VisualDensity.compact,
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(tokens.smallRadius),
            ),
          ),
          side: WidgetStatePropertyAll(BorderSide(color: tokens.border)),
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return tokens.primary.withValues(alpha: isDark ? 0.22 : 0.12);
            }
            return tokens.surfaceElevated;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) return tokens.primary;
            return tokens.textSecondary;
          }),
          textStyle: WidgetStatePropertyAll(
            AppTheme.defaultFont(fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: opaqueSurface,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: opaqueSurface,
        dragHandleColor: tokens.textSecondary.withValues(alpha: 0.35),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(tokens.cardRadius + 4),
          ),
          side: BorderSide(color: tokens.border),
        ),
      ),
      checkboxTheme: CheckboxThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
        side: BorderSide(color: tokens.textSecondary.withValues(alpha: 0.6), width: 1.5),
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return tokens.primary;
          return Colors.transparent;
        }),
        checkColor: WidgetStatePropertyAll(tokens.onPrimary),
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return tokens.primary;
          return tokens.textSecondary;
        }),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: tokens.primary,
        linearTrackColor: tokens.border.withValues(alpha: 0.45),
        circularTrackColor: tokens.border.withValues(alpha: 0.35),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: tokens.primary,
        inactiveTrackColor: tokens.border,
        thumbColor: tokens.primary,
        overlayColor: tokens.primary.withValues(alpha: 0.12),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: tokens.primary,
        foregroundColor: tokens.onPrimary,
        elevation: 2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.smallRadius + 4),
        ),
      ),
      badgeTheme: BadgeThemeData(
        backgroundColor: tokens.danger,
        textColor: Colors.white,
        textStyle: tokens.tabularStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return tokens.onPrimary;
          return tokens.textSecondary;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return tokens.primary;
          return tokens.surfaceElevated;
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.transparent;
          return tokens.border;
        }),
        materialTapTargetSize: MaterialTapTargetSize.padded,
      ),
      cardTheme: CardThemeData(
        color: tokens.surface,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.cardRadius),
          side: BorderSide(color: tokens.border, width: 1),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: tokens.border.withValues(alpha: 0.75),
        thickness: 1,
        space: 1,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: tokens.cockpitSurface,
        hintStyle: TextStyle(color: tokens.textTertiary, fontSize: 13),
        labelStyle: TextStyle(
          color: tokens.textSecondary,
          fontSize: 13,
          fontWeight: FontWeight.w500,
        ),
        floatingLabelStyle: TextStyle(
          color: tokens.primary,
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
        ),
        errorStyle: TextStyle(
          color: tokens.danger,
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(tokens.smallRadius + 1),
          borderSide: BorderSide(color: tokens.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(tokens.smallRadius + 1),
          borderSide: BorderSide(color: tokens.border, width: 1),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(tokens.smallRadius + 1),
          borderSide: BorderSide(color: tokens.borderActive, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(tokens.smallRadius + 1),
          borderSide: BorderSide(color: tokens.danger, width: 1.4),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(tokens.smallRadius + 1),
          borderSide: BorderSide(color: tokens.danger, width: 1.6),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 11,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: tokens.primarySolid,
          foregroundColor: Colors.white,
          minimumSize: const Size(48, 46),
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 16),
          elevation: 0,
          shadowColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(tokens.smallRadius + 1),
          ),
          textStyle: AppTheme.defaultFont(
            fontWeight: FontWeight.w700,
            fontSize: 13.5,
            letterSpacing: 0.1,
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 46),
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(tokens.smallRadius + 1),
          ),
          textStyle: AppTheme.defaultFont(
            fontWeight: FontWeight.w700,
            fontSize: 13.5,
            letterSpacing: 0.1,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 16),
          foregroundColor: tokens.textPrimary,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(tokens.smallRadius),
          ),
          side: BorderSide(color: tokens.border, width: 1.2),
          textStyle: AppTheme.defaultFont(
            fontWeight: FontWeight.w600,
            fontSize: 13.5,
            letterSpacing: 0.1,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 44),
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(tokens.smallRadius),
          ),
          textStyle: AppTheme.defaultFont(
            fontWeight: FontWeight.w600,
            fontSize: 13.5,
            letterSpacing: 0.1,
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: const Size(48, 48),
          tapTargetSize: MaterialTapTargetSize.padded,
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: tokens.surface,
        foregroundColor: tokens.textPrimary,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        centerTitle: false,
        iconTheme: IconThemeData(color: tokens.textPrimary, size: 21),
        titleTextStyle: AppTheme.defaultFont(
          fontSize: 17.5,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
          color: tokens.textPrimary,
        ),
        systemOverlayStyle: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
          statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
          systemNavigationBarColor: tokens.background,
          systemNavigationBarIconBrightness: isDark
              ? Brightness.light
              : Brightness.dark,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: opaqueSurface,
        surfaceTintColor: Colors.transparent,
        elevation: tokens.isGlass ? 0 : 6,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.cardRadius),
          side: BorderSide(color: tokens.border),
        ),
        titleTextStyle: AppTheme.defaultFont(
          fontSize: 17.5,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.25,
          color: tokens.textPrimary,
        ),
        contentTextStyle: AppTheme.defaultFont(
          fontWeight: FontWeight.w400,
          fontSize: 13.5,
          color: tokens.textSecondary,
          height: 1.48,
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: opaqueElevated,
        surfaceTintColor: Colors.transparent,
        elevation: 6,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.smallRadius + 4),
          side: BorderSide(color: tokens.border),
        ),
        textStyle: AppTheme.defaultFont(
          fontSize: 13.5,
          color: tokens.textPrimary,
          fontWeight: FontWeight.w500,
        ),
      ),
      dropdownMenuTheme: DropdownMenuThemeData(
        textStyle: AppTheme.defaultFont(
          fontSize: 13.5,
          color: tokens.textPrimary,
          fontWeight: FontWeight.w500,
        ),
        menuStyle: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(opaqueElevated),
          elevation: const WidgetStatePropertyAll(6),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(tokens.smallRadius + 4),
              side: BorderSide(color: tokens.border),
            ),
          ),
        ),
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(opaqueElevated),
          elevation: const WidgetStatePropertyAll(6),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(tokens.smallRadius + 4),
              side: BorderSide(color: tokens.border),
            ),
          ),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: isDark ? opaqueElevated : const Color(0xFF131824),
        contentTextStyle: AppTheme.defaultFont(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: const Color(0xFFF8FAFC),
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.mediumRadius),
          side: BorderSide(
            color: isDark ? tokens.border : const Color(0xFF28334A),
          ),
        ),
        insetPadding: const EdgeInsets.fromLTRB(16, 12, 16, 86),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  // Semantic helpers
  static PilotThemeTokens tokens(BuildContext context) =>
      PilotThemeTokens.of(context);

  static Color surface(BuildContext context) =>
      PilotThemeTokens.of(context).surface;
  static Color onSurface(BuildContext context) =>
      PilotThemeTokens.of(context).textPrimary;
  static Color surfaceVariant(BuildContext context) =>
      PilotThemeTokens.of(context).surfaceElevated;
  static Color primary(BuildContext context) =>
      PilotThemeTokens.of(context).primary;
  static Color error(BuildContext context) =>
      PilotThemeTokens.of(context).danger;
  static Color divider(BuildContext context) =>
      PilotThemeTokens.of(context).border;

  static Color surfaceSubtle(BuildContext context) {
    final t = PilotThemeTokens.of(context);
    return t.isDark
        ? Colors.white.withValues(alpha: 0.06)
        : Colors.black.withValues(alpha: 0.04);
  }

  static Color onSurfaceSubtle(BuildContext context) =>
      PilotThemeTokens.of(context).textSecondary;

  static Color onSurfaceVerySubtle(BuildContext context) =>
      PilotThemeTokens.of(context).textTertiary;

  static Color surfaceVerySubtle(BuildContext context) {
    final t = PilotThemeTokens.of(context);
    return t.isDark
        ? Colors.white.withValues(alpha: 0.03)
        : Colors.black.withValues(alpha: 0.02);
  }

  static Color cardBackground(BuildContext context) {
    final t = PilotThemeTokens.of(context);
    if (AppSettings().themeType == AppThemeType.stock) {
      return Theme.of(context).colorScheme.surfaceContainerLow;
    }
    return t.surface;
  }

  static BoxDecoration highlightedCardDecoration(
    BuildContext context, {
    bool enabled = false,
  }) {
    final theme = Theme.of(context);
    final t = PilotThemeTokens.of(context);

    if (AppSettings().themeType == AppThemeType.stock) {
      return BoxDecoration(
        color: enabled
            ? theme.colorScheme.secondaryContainer
            : theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(12),
      );
    }

    return BoxDecoration(
      color: enabled ? t.surfaceActive : t.surface,
      borderRadius: BorderRadius.circular(t.cardRadius),
      border: Border.all(
        color: enabled ? t.borderActive : t.border,
        width: enabled ? 1.8 : 1.0,
      ),
      boxShadow: [
        if (!t.isGlass)
          BoxShadow(
            color: Colors.black.withValues(alpha: t.isDark ? 0.28 : 0.04),
            blurRadius: t.isDark ? 14 : 16,
            offset: const Offset(0, 5),
          ),
      ],
    );
  }

  static BoxDecoration bannerDecoration(BuildContext context) {
    final t = PilotThemeTokens.of(context);
    return BoxDecoration(
      color: t.primary.withValues(alpha: t.isDark ? 0.14 : 0.09),
      borderRadius: BorderRadius.circular(t.smallRadius + 2),
      border: Border.all(color: t.primary.withValues(alpha: 0.36)),
    );
  }

  static BoxDecoration badgeDecoration(BuildContext context, Color baseColor) {
    final t = PilotThemeTokens.of(context);
    if (AppSettings().themeType == AppThemeType.stock) {
      return BoxDecoration(
        color: baseColor.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      );
    }
    return BoxDecoration(
      color: baseColor.withValues(alpha: t.isDark ? 0.15 : 0.10),
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: baseColor.withValues(alpha: 0.35)),
    );
  }

  static TextStyle badgeTextStyle(BuildContext context, Color baseColor) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w700,
      fontFeatures: const [FontFeature.tabularFigures()],
      color: isDark ? baseColor : Color.lerp(baseColor, Colors.black, 0.38),
    );
  }

  static Color bluetoothIconColor(BuildContext context) =>
      PilotThemeTokens.of(context).primary;

  static Color simCardIconColor(BuildContext context) =>
      PilotThemeTokens.of(context).secondary;

  static Color smdpAddress(BuildContext context) {
    if (AppSettings().themeType == AppThemeType.stock) {
      return Theme.of(context).colorScheme.onSurface;
    }
    return Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF60A5FA)
        : const Color(0xFF2563EB);
  }

  static Color matchingId(BuildContext context) {
    if (AppSettings().themeType == AppThemeType.stock) {
      return Theme.of(context).colorScheme.onSurface;
    }
    return Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF4ADE80)
        : const Color(0xFF15803D);
  }

  static Color smdpOid(BuildContext context) {
    if (AppSettings().themeType == AppThemeType.stock) {
      return Theme.of(context).colorScheme.onSurface;
    }
    return Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF2DD4BF)
        : const Color(0xFF0D9488);
  }

  static Color confirmationCode(BuildContext context) {
    if (AppSettings().themeType == AppThemeType.stock) {
      return Theme.of(context).colorScheme.onSurface;
    }
    return Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFFFB923C)
        : const Color(0xFFC2410C);
  }

  static const String _defaultFontFamily = 'GoogleSans';
  static const String _monoFontFamily = 'IBMPlexMono';
  static const List<String> _defaultFontFallback = <String>[
    'Roboto',
    'MiSans',
    'Noto Sans CJK SC',
    'PingFang SC',
    'Microsoft YaHei',
    'Noto Color Emoji',
    'sans-serif',
  ];

  static TextStyle defaultFont({
    TextStyle? textStyle,
    Color? color,
    double? fontSize,
    FontWeight? fontWeight,
    double? letterSpacing,
    double? height,
  }) {
    final base = textStyle ?? const TextStyle();
    return base.copyWith(
      fontFamily: _defaultFontFamily,
      fontFamilyFallback: _defaultFontFallback,
      color: color ?? base.color,
      fontSize: fontSize ?? base.fontSize,
      fontWeight: fontWeight ?? base.fontWeight,
      letterSpacing: letterSpacing ?? base.letterSpacing,
      height: height ?? base.height,
    );
  }

  static TextTheme defaultFontTextTheme(TextTheme base) {
    return base.apply(
      fontFamily: _defaultFontFamily,
      fontFamilyFallback: _defaultFontFallback,
    );
  }

  static TextTheme _buildTypographyScale(
    TextTheme base,
    PilotThemeTokens tokens,
  ) {
    final themed = defaultFontTextTheme(base).apply(
      bodyColor: tokens.textPrimary,
      displayColor: tokens.textPrimary,
    );
    return themed.copyWith(
      displaySmall: defaultFont(
        textStyle: themed.displaySmall,
        fontSize: 26,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.6,
        color: tokens.textPrimary,
      ),
      headlineMedium: defaultFont(
        textStyle: themed.headlineMedium,
        fontSize: 21,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.45,
        color: tokens.textPrimary,
      ),
      headlineSmall: defaultFont(
        textStyle: themed.headlineSmall,
        fontSize: 18.5,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.35,
        color: tokens.textPrimary,
      ),
      titleLarge: defaultFont(
        textStyle: themed.titleLarge,
        fontSize: 17,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.3,
        color: tokens.textPrimary,
      ),
      titleMedium: defaultFont(
        textStyle: themed.titleMedium,
        fontSize: 15,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.18,
        color: tokens.textPrimary,
      ),
      titleSmall: defaultFont(
        textStyle: themed.titleSmall,
        fontSize: 13.5,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.1,
        color: tokens.textPrimary,
      ),
      bodyLarge: defaultFont(
        textStyle: themed.bodyLarge,
        fontSize: 14.5,
        fontWeight: FontWeight.w400,
        height: 1.45,
        color: tokens.textPrimary,
      ),
      bodyMedium: defaultFont(
        textStyle: themed.bodyMedium,
        fontSize: 13.5,
        fontWeight: FontWeight.w400,
        height: 1.45,
        color: tokens.textPrimary,
      ),
      bodySmall: defaultFont(
        textStyle: themed.bodySmall,
        fontSize: 12,
        fontWeight: FontWeight.w400,
        height: 1.4,
        color: tokens.textSecondary,
      ),
      labelLarge: defaultFont(
        textStyle: themed.labelLarge,
        fontSize: 13,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.05,
        color: tokens.textPrimary,
      ),
      labelMedium: defaultFont(
        textStyle: themed.labelMedium,
        fontSize: 11.5,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.1,
        color: tokens.textSecondary,
      ),
      labelSmall: defaultFont(
        textStyle: themed.labelSmall,
        fontSize: 11,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.1,
        color: tokens.textSecondary,
      ),
    );
  }

  /// Tabular monospace style for ICCID, EID, dBm, ms, KB, coordinates, timers, and OTPs.
  static TextStyle mono([TextStyle? base]) => (base ?? const TextStyle())
      .copyWith(
        fontFamily: _monoFontFamily,
        fontFeatures: const [FontFeature.tabularFigures()],
      );

  static TextStyle tabular([TextStyle? base]) => (base ?? const TextStyle())
      .copyWith(
        fontFeatures: const [FontFeature.tabularFigures()],
      );
}
