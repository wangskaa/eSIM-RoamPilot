import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nlpa2/l10n/app_localizations.dart';
import 'package:nlpa2/pages/card_ledger_page.dart';
import 'package:nlpa2/pages/card_tools_hub_page.dart';
import 'package:nlpa2/pages/settings/display_settings_page.dart';
import 'package:nlpa2/settings/app_settings.dart';
import 'package:nlpa2/theme/app_theme.dart';
import 'package:nlpa2/utils/profile_tag_utils.dart';
import 'package:nlpa2/widgets/common/pilot_visuals.dart';
import 'package:shared_preferences/shared_preferences.dart';

double _relativeLuminance(Color c) {
  double channel(double v) {
    return v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  }

  return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b);
}

Color _alphaComposite(Color fg, Color bg) {
  final a = fg.a;
  return Color.from(
    alpha: 1.0,
    red: fg.r * a + bg.r * (1 - a),
    green: fg.g * a + bg.g * (1 - a),
    blue: fg.b * a + bg.b * (1 - a),
  );
}

double _contrastRatio(Color fg, Color bg) {
  final l1 = _relativeLuminance(fg);
  final l2 = _relativeLuminance(bg);
  final lighter = math.max(l1, l2);
  final darker = math.min(l1, l2);
  return (lighter + 0.05) / (darker + 0.05);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PilotThemeTokens V3 WCAG AA contrast', () {
    for (final preset in RoamThemePreset.values) {
      for (final isDark in [false, true]) {
        test('${preset.name} (${isDark ? "dark" : "light"}) meets >= 4.5:1 text contrast', () {
          final tokens = PilotThemeTokens.resolve(preset: preset, isDark: isDark);
          final composedSurface = _alphaComposite(tokens.surface, tokens.background);
          final primaryRatio = _contrastRatio(tokens.textPrimary, composedSurface);
          final secondaryRatio = _contrastRatio(tokens.textSecondary, composedSurface);

          expect(
            primaryRatio,
            greaterThanOrEqualTo(4.5),
            reason: '${preset.name} isDark=$isDark textPrimary contrast=$primaryRatio',
          );
          expect(
            secondaryRatio,
            greaterThanOrEqualTo(4.5),
            reason: '${preset.name} isDark=$isDark textSecondary contrast=$secondaryRatio',
          );
          if (preset == RoamThemePreset.aurora) {
            expect(
              primaryRatio,
              greaterThanOrEqualTo(5.4),
              reason: 'Aurora frosted glass surface must meet >= 5.4:1 contrast',
            );
          }
        });
      }
    }
  });

  group('V3 visual primitives & 375px + Dynamic Type + Reduced Motion', () {
    testWidgets('renders OTP cabin, chip emblem, ISO badge, NVRAM bar & ring dial cleanly at 375px and 1.35x text scale', (tester) async {
      tester.view.physicalSize = const Size(375 * 3, 812 * 3);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.theme(false, AppThemeType.custom, RoamThemePreset.tactical),
          darkTheme: AppTheme.theme(true, AppThemeType.custom, RoamThemePreset.tactical),
          themeMode: ThemeMode.dark,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.35),
              disableAnimations: true,
            ),
            child: child!,
          ),
          home: Scaffold(
            body: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const Row(
                  children: [
                    EuiccGoldChipIcon(active: true),
                    SizedBox(width: 8),
                    IsoCountryBadge(mcc: '234', mnc: '15'),
                    SizedBox(width: 8),
                    NvramSegmentedBar(freeBytes: 320 * 1024),
                  ],
                ),
                const SizedBox(height: 12),
                SplitKeycapOtpCabin(
                  otp: '482910',
                  receivedAtMillis: DateTime.now().millisecondsSinceEpoch - 45000,
                ),
                const SizedBox(height: 12),
                const KeepAliveRingDial(
                  progress: 0.75,
                  centerText: '135d',
                  subText: '余量',
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('GB'), findsOneWidget);
      expect(find.text('复制验证码 482910'), findsOneWidget);
      expect(find.text('135d'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('DisplaySettingsPage showcases all 4 V3 presets and switches preset on tap', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.5;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      await AppSettings().setThemePreset(RoamThemePreset.bento);

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          theme: AppTheme.theme(false),
          home: const DisplaySettingsPage(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('01 · TACTICAL'), findsOneWidget);
      expect(find.text('02 · BENTO SWISS'), findsOneWidget);
      expect(find.text('03 · AURORA GLASS'), findsOneWidget);
      expect(find.text('04 · NOMAD VAULT'), findsOneWidget);

      await tester.tap(find.text('04 · NOMAD VAULT'));
      await tester.pumpAndSettle();
      expect(AppSettings().themePreset, RoamThemePreset.nomad);
      expect(tester.takeException(), isNull);
    });

    test('ProfileTagUtils sanitizes legacy corrupted ASN.1 bytes while preserving CJK and tags', () {
      final corrupted = String.fromCharCodes([
        0x10,
        0x45, 0x53, 0x54, 0x4B, // ESTK
        0x15,
        0xFFFD,
        0xD83D, // unpaired high surrogate
        0x85, // C1 control
      ]);
      final withTags = '$corrupted\x0Ad:261231:保号 t:主力\x11卡';
      final parsed = ProfileTagUtils.parse(withTags, regionCode: 'PL');
      expect(parsed.displayName, 'ESTK');
      expect(parsed.tags.length, 2);

      final validCjk = ProfileTagUtils.parse('【ESTK引导卡】\x0At:备用', regionCode: 'PL');
      expect(validCjk.displayName, '【ESTK引导卡】');
      expect(validCjk.tags.single.id, 't:备用');
    });

    testWidgets('Primary Tab 4 CardToolsHubPage inherits live reader NVRAM & actions from CardToolsHubPage.liveContext', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.5;
      addTearDown(() {
        CardToolsHubPage.liveContext.value = null;
        tester.view.reset();
      });

      SharedPreferences.setMockInitialValues({});
      var pinTapped = false;
      CardToolsHubPage.liveContext.value = CardToolsLiveContext(
        connectedCards: const [
          ConnectedCardRef(iccid: '8944100000000009244', label: 'VO9244'),
        ],
        currentEid: '89049032000001234567890123456789',
        freeNvramBytes: 340 * 1024,
        onManageSimPin: () => pinTapped = true,
      );

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          theme: AppTheme.theme(false),
          home: const CardToolsHubPage(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('当前芯片可用 NVRAM'), findsOneWidget);
      expect(find.text('SIM PIN / PUK 管理'), findsOneWidget);

      await tester.tap(find.text('SIM PIN / PUK 管理'));
      await tester.pump();
      expect(pinTapped, isTrue);
      expect(tester.takeException(), isNull);
    });
  });
}
