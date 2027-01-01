import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nlpa2/adapter/euicc_adapter.dart';
import 'package:nlpa2/adapter/omapi/omapi_adapter.dart';
import 'package:nlpa2/l10n/app_localizations.dart';
import 'package:nlpa2/models/euicc_profile.dart';
import 'package:nlpa2/pages/card_ledger_page.dart';
import 'package:nlpa2/pages/card_tools_hub_page.dart';
import 'package:nlpa2/pages/qr_scanner_page.dart';
import 'package:nlpa2/pages/settings/display_settings_page.dart';
import 'package:nlpa2/settings/app_settings.dart';
import 'package:nlpa2/theme/app_theme.dart';
import 'package:nlpa2/utils/profile_tag_utils.dart';
import 'package:nlpa2/widgets/common/adaptive_context_menu.dart';
import 'package:nlpa2/widgets/common/pilot_visuals.dart';
import 'package:nlpa2/widgets/log_console.dart';
import 'package:nlpa2/widgets/profile_card.dart';
import 'package:nlpa2/widgets/profiles_screen/action_button.dart';
import 'package:nlpa2/widgets/profiles_screen/eid_container.dart';
import 'package:nlpa2/widgets/profiles_screen/home_vowifi_card.dart';
import 'package:nlpa2/widgets/profiles_screen/profile_list_section.dart';
import 'package:nlpa2/widgets/profiles_screen/profile_loading_overlay.dart';
import 'package:nlpa2/widgets/profiles_screen/reader_tabs.dart';
import 'package:nlpa2/widgets/profiles_screen/switch_mode_button.dart';
import 'package:nlpa2/widgets/profiles_screen/temporary_session_banner.dart';
import 'package:nlpa2/widgets/sim_pin_dialog.dart';
import 'package:nlpa2/widgets/styled_header_scaffold.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakePinStatusAdapter extends OmapiAdapter {
  _FakePinStatusAdapter();

  @override
  Future<List<Reader>> listReaders({bool force = false}) async => const [];

  @override
  Future<void> connect(Reader reader) async => updateConnectedReader(reader);

  @override
  Future<void> disconnect() async => updateConnectedReader(null);

  @override
  Future<Uint8List> sendRawApdu(Uint8List apdu) async {
    if (apdu.length >= 2 && apdu[1] == 0x20) {
      return Uint8List.fromList(const [0x63, 0xC3]);
    }
    return Uint8List.fromList(const [0x90, 0x00]);
  }
}

class _FakeOmapiAdapter extends OmapiAdapter {
  _FakeOmapiAdapter();

  @override
  Future<List<Reader>> listReaders({bool force = false}) async => const [];
}

double _relativeLuminance(Color c) {
  double channel(double v) {
    return v <= 0.03928
        ? v / 12.92
        : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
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

  group('PilotThemeTokens Titanium Cockpit WCAG AA/AAA contrast', () {
    for (final preset in RoamThemePreset.values) {
      for (final isDark in [false, true]) {
        test(
          '${preset.name} (${isDark ? "dark" : "light"}) meets >= 4.5:1 text & Hero gradient contrast',
          () {
            final tokens = PilotThemeTokens.resolve(
              preset: preset,
              isDark: isDark,
            );
            final composedSurface = _alphaComposite(
              tokens.surface,
              tokens.background,
            );
            final primaryRatio = _contrastRatio(
              tokens.textPrimary,
              composedSurface,
            );
            final secondaryRatio = _contrastRatio(
              tokens.textSecondary,
              composedSurface,
            );
            final tertiaryRatio = _contrastRatio(
              tokens.textTertiary,
              composedSurface,
            );

            expect(
              primaryRatio,
              greaterThanOrEqualTo(12.0),
              reason:
                  '${preset.name} isDark=$isDark textPrimary contrast=$primaryRatio',
            );
            expect(
              secondaryRatio,
              greaterThanOrEqualTo(4.5),
              reason:
                  '${preset.name} isDark=$isDark textSecondary contrast=$secondaryRatio',
            );
            expect(
              tertiaryRatio,
              greaterThanOrEqualTo(4.5),
              reason:
                  '${preset.name} isDark=$isDark textTertiary contrast=$tertiaryRatio',
            );

            // Verify Hero Card metallic gradient stops preserve high contrast
            for (final heroStop in [
              tokens.heroGradientStart,
              tokens.heroGradientMid,
              tokens.heroGradientEnd,
            ]) {
              expect(
                _contrastRatio(tokens.textPrimary, heroStop),
                greaterThanOrEqualTo(11.0),
              );
              expect(
                _contrastRatio(tokens.textSecondary, heroStop),
                greaterThanOrEqualTo(4.5),
              );
            }

            // Verify clampReadableAccent rescues unreadable neon/dark carrier colors
            final rescuedNeon = tokens.clampReadableAccent(
              const Color(0xFFFFFF00),
            );
            final rescuedNavy = tokens.clampReadableAccent(
              const Color(0xFF0A0A12),
            );
            expect(
              _contrastRatio(rescuedNeon, composedSurface),
              greaterThanOrEqualTo(4.5),
            );
            expect(
              _contrastRatio(rescuedNavy, composedSurface),
              greaterThanOrEqualTo(4.5),
            );

            // Verify PilotSwitch off-state border meets WCAG 2.2 SC 1.4.11 >= 3:1
            // non-text control contrast against both standard card surface and cockpit recess.
            expect(
              _contrastRatio(tokens.switchBorderOff, composedSurface),
              greaterThanOrEqualTo(3.0),
              reason:
                  '${preset.name} isDark=$isDark switchBorderOff vs surface contrast',
            );
            expect(
              _contrastRatio(tokens.switchBorderOff, tokens.cockpitSurface),
              greaterThanOrEqualTo(3.0),
              reason:
                  '${preset.name} isDark=$isDark switchBorderOff vs cockpitSurface contrast',
            );

            // Verify solid green CTA surface (successSolid) meets WCAG AA >= 4.5:1
            // against pure white foreground (switchThumbOn) in both light and dark modes (UI10).
            expect(
              _contrastRatio(tokens.switchThumbOn, tokens.successSolid),
              greaterThanOrEqualTo(4.5),
              reason:
                  '${preset.name} isDark=$isDark switchThumbOn vs successSolid contrast',
            );
            expect(
              _contrastRatio(const Color(0xFFFFFFFF), tokens.primarySolid),
              greaterThanOrEqualTo(4.5),
              reason:
                  '${preset.name} isDark=$isDark white vs primarySolid contrast',
            );
            expect(
              _contrastRatio(tokens.onPrimary, tokens.primarySolid),
              greaterThanOrEqualTo(4.5),
              reason:
                  '${preset.name} isDark=$isDark onPrimary vs primarySolid contrast',
            );
            expect(
              _contrastRatio(const Color(0xFFFFFFFF), tokens.dangerSolid),
              greaterThanOrEqualTo(4.5),
              reason:
                  '${preset.name} isDark=$isDark white vs dangerSolid contrast',
            );
            expect(
              _contrastRatio(const Color(0xFFFFFFFF), tokens.warningSolid),
              greaterThanOrEqualTo(4.5),
              reason:
                  '${preset.name} isDark=$isDark white vs warningSolid contrast',
            );
            expect(
              _contrastRatio(tokens.success, composedSurface),
              greaterThanOrEqualTo(4.5),
              reason:
                  '${preset.name} isDark=$isDark success vs surface contrast',
            );
            expect(
              _contrastRatio(tokens.success, tokens.cockpitSurface),
              greaterThanOrEqualTo(4.5),
              reason:
                  '${preset.name} isDark=$isDark success vs cockpitSurface contrast',
            );
            expect(
              _contrastRatio(tokens.cyan, composedSurface),
              greaterThanOrEqualTo(4.5),
              reason:
                  '${preset.name} isDark=$isDark cyan vs surface contrast',
            );
            expect(
              _contrastRatio(tokens.cyan, tokens.cockpitSurface),
              greaterThanOrEqualTo(4.5),
              reason:
                  '${preset.name} isDark=$isDark cyan vs cockpitSurface contrast',
            );

            final builtTheme = AppTheme.theme(
              isDark,
              AppThemeType.custom,
              preset,
            );
            expect(
              _contrastRatio(
                builtTheme.badgeTheme.textColor ?? Colors.white,
                builtTheme.badgeTheme.backgroundColor!,
              ),
              greaterThanOrEqualTo(4.5),
              reason:
                  '${preset.name} isDark=$isDark badgeTheme foreground vs background contrast',
            );
          },
        );
      }
    }
  });

  group('Titanium Cockpit primitives & 375px + Dynamic Type + Reduced Motion', () {
    testWidgets(
      'renders PilotSwitch, PilotSegmentedBar, OTP cabin, chip emblem, ISO badge, NVRAM bar & ring dial cleanly at 375px and 1.35x text scale',
      (tester) async {
        tester.view.physicalSize = const Size(375 * 3, 812 * 3);
        tester.view.devicePixelRatio = 3.0;
        addTearDown(tester.view.reset);

        SharedPreferences.setMockInitialValues({});
        var switchVal = false;
        var segmentIdx = 0;

        await tester.pumpWidget(
          StatefulBuilder(
            builder: (context, setState) => MaterialApp(
              theme: AppTheme.theme(
                false,
                AppThemeType.custom,
                RoamThemePreset.titanium,
              ),
              darkTheme: AppTheme.theme(
                true,
                AppThemeType.custom,
                RoamThemePreset.titanium,
              ),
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
                    Row(
                      children: [
                        const EuiccGoldChipIcon(active: true),
                        const SizedBox(width: 8),
                        const IsoCountryBadge(mcc: '234', mnc: '15'),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: NvramSegmentedBar(freeBytes: 320 * 1024),
                        ),
                        PilotSwitch(
                          key: const ValueKey('test-pilot-switch'),
                          value: switchVal,
                          onChanged: (v) => setState(() => switchVal = v),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    PilotSegmentedBar(
                      selectedIndex: segmentIdx,
                      onChanged: (idx) => setState(() => segmentIdx = idx),
                      items: const [
                        PilotSegmentItem(label: '基带监控'),
                        PilotSegmentItem(label: '代理联动', showLiveDot: true),
                        PilotSegmentItem(label: '虚拟定位', badgeText: '3'),
                      ],
                    ),
                    const SizedBox(height: 12),
                    SplitKeycapOtpCabin(
                      otp: '482910',
                      receivedAtMillis:
                          DateTime.now().millisecondsSinceEpoch - 45000,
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
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('GB'), findsOneWidget);
        expect(find.text('复制验证码 482910'), findsOneWidget);
        expect(find.text('135d'), findsOneWidget);

        // Verify >= 48x48dp accessible touch target on PilotSwitch
        final switchSize = tester.getSize(
          find.byKey(const ValueKey('test-pilot-switch')),
        );
        expect(switchSize.width, greaterThanOrEqualTo(48));
        expect(switchSize.height, greaterThanOrEqualTo(48));

        await tester.tap(find.byKey(const ValueKey('test-pilot-switch')));
        await tester.pump();
        expect(switchVal, isTrue);

        await tester.tap(find.text('代理联动'));
        await tester.pump();
        expect(segmentIdx, 1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'DisplaySettingsPage showcases unified TITANIUM COCKPIT dual-mode switcher and density toggle',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 2.5;
        addTearDown(tester.view.reset);

        SharedPreferences.setMockInitialValues({});
        await AppSettings().setThemeMode(ThemeMode.system);
        await AppSettings().setCompactProfileCards(false);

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

        expect(find.text('TITANIUM COCKPIT'), findsOneWidget);
        expect(find.text('钛金座舱 · 精工明暗双模'), findsOneWidget);
        expect(find.text('跟随系统'), findsOneWidget);
        expect(find.text('陶瓷白钛'), findsOneWidget);
        expect(find.text('黑曜暗钛'), findsOneWidget);
        expect(find.text('高密度单行卡片模式'), findsOneWidget);

        await tester.tap(find.text('黑曜暗钛'));
        await tester.pumpAndSettle();
        expect(AppSettings().themeMode, ThemeMode.dark);

        await tester.tap(find.text('陶瓷白钛'));
        await tester.pumpAndSettle();
        expect(AppSettings().themeMode, ThemeMode.light);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Fused Hero ProfileCard docks HomeVoWifiCard and isolates menu tap from PilotSwitch toggle',
      (tester) async {
        tester.view.physicalSize = const Size(390 * 3, 844 * 3);
        tester.view.devicePixelRatio = 3.0;
        addTearDown(tester.view.reset);

        SharedPreferences.setMockInitialValues({});
        final fakeAdapter = _FakeOmapiAdapter();
        final fakeReader = Reader(
          id: 'sim1',
          name: 'SIM1',
          source: fakeAdapter,
        );
        final heroProfile = EuiccProfile(
          iccid: '8944100000000009244',
          name: 'VOXI UK 5G',
          serviceProviderName: 'Vodafone UK',
          mcc: '234',
          mnc: '15',
          enabled: true,
        );

        var menuOpened = 0;
        var switchToggled = 0;

        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            theme: AppTheme.theme(false),
            darkTheme: AppTheme.theme(true),
            themeMode: ThemeMode.light,
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: ProfileCard(
                  profile: heroProfile,
                  isHero: true,
                  onMenu: () => menuOpened++,
                  onToggle: (_) => switchToggled++,
                  embeddedVoWifiBay: HomeVoWifiCard(
                    key: const ValueKey('home-inline-vowifi-card'),
                    adapter: fakeAdapter,
                    reader: fakeReader,
                    profiles: [heroProfile],
                    isSwitchingProfile: false,
                    embeddedInHeroCard: true,
                    onOpenConsole: ({int initialTab = 0, String? overrideIccid}) {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));

        expect(
          find.byKey(const ValueKey('home-inline-vowifi-card')),
          findsOneWidget,
        );
        expect(find.textContaining('VOXI UK 5G'), findsWidgets);

        // Tapping card title opens context menu WITHOUT toggling the SIM switch
        await tester.tap(find.textContaining('VOXI UK 5G').first);
        await tester.pump();
        expect(menuOpened, 1);
        expect(switchToggled, 0);

        // Tapping the profile's right-partition PilotSwitch toggles SIM WITHOUT opening menu
        final profileSwitch = find.byType(PilotSwitch).first;
        await tester.tap(profileSwitch);
        await tester.pump();
        expect(switchToggled, 1);
        expect(menuOpened, 1);
        expect(tester.takeException(), isNull);
      },
    );

    test(
      'ProfileTagUtils sanitizes legacy corrupted ASN.1 bytes while preserving CJK and tags',
      () {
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

        final validCjk = ProfileTagUtils.parse(
          '【ESTK引导卡】\x0At:备用',
          regionCode: 'PL',
        );
        expect(validCjk.displayName, '【ESTK引导卡】');
        expect(validCjk.tags.single.id, 't:备用');
      },
    );

    testWidgets(
      'Primary Tab 4 CardToolsHubPage inherits live reader NVRAM & actions from CardToolsHubPage.liveContext',
      (tester) async {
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
            home: CardToolsHubPage(
              loadSummaryCountsOverride: () async => (
                dormantCount: 0,
                urgentKeepAliveCount: 0,
                bindingCount: 0,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('当前芯片可用 NVRAM'), findsOneWidget);
        expect(find.text('SIM PIN / PUK 管理'), findsOneWidget);

        await tester.tap(find.text('SIM PIN / PUK 管理'));
        await tester.pump();
        expect(pinTapped, isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'TemporaryOtpSessionBanner, KeepAliveRingDial, and compact EidContainer stay 100% unobstructed at 360dp & 1.35x font scale',
      (tester) async {
        // Simulate narrow 360dp mobile viewport at 1.35x system font scale
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 3.0;
        addTearDown(tester.view.reset);

        SharedPreferences.setMockInitialValues({});

        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            theme: AppTheme.theme(false),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.35)),
              child: child!,
            ),
            home: Scaffold(
              body: ListView(
                padding: const EdgeInsets.all(14),
                children: [
                  const TemporaryOtpSessionBanner(
                    debugSessionSnapshot: <String, Object?>{
                      'state': 'ready',
                      'target': 'GEO543',
                      'returnTo': '乌龟',
                      'remainingSeconds': 163, // 02:43
                      'totalSeconds': 300,
                    },
                  ),
                  Row(
                    children: [
                      const KeepAliveRingDial(
                        key: ValueKey('ring-5char'),
                        progress: 0.65,
                        centerText: '-120d',
                        subText: '过期',
                        size: 50,
                      ),
                      const SizedBox(width: 12),
                      SizedBox(
                        width: 145,
                        child: EidContainer(
                          eid: '89033023427100000000005670794841',
                          showFullEid: false,
                          onToggleEidVisibility: () {},
                          onContextMenu: (_) {},
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 115,
                        child: EidContainer(
                          eid: '89033023427100000000005670794841',
                          showFullEid: true,
                          onToggleEidVisibility: () {},
                          onContextMenu: (_) {},
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. TemporaryOtpSessionBanner shows unobstructed 02:43 + BOTH card names in full
        expect(find.text('临时接码就绪'), findsOneWidget);
        expect(find.text('02:43'), findsOneWidget);
        expect(find.text('GEO543'), findsOneWidget);
        expect(find.text('乌龟'), findsOneWidget);
        expect(find.text('切回主卡'), findsOneWidget);
        expect(find.byType(LinearProgressIndicator), findsOneWidget);

        // 2. KeepAliveRingDial inner text stays strictly within safe inner-chord bounds (no arc overlap!)
        final ringRect = tester.getRect(
          find.byKey(const ValueKey('ring-5char')),
        );
        final centerTextRect = tester.getRect(find.text('-120d'));
        final safeInnerBounds = ringRect.deflate(6.0);
        expect(centerTextRect.left, greaterThanOrEqualTo(safeInnerBounds.left));
        expect(centerTextRect.right, lessThanOrEqualTo(safeInnerBounds.right));
        expect(centerTextRect.top, greaterThanOrEqualTo(safeInnerBounds.top));
        expect(
          centerTextRect.bottom,
          lessThanOrEqualTo(safeInnerBounds.bottom),
        );

        // 3. Compact EidContainer preserves distinguishing tail 4 digits ('4841')
        // in masked mode, and splits full 32 digits across 2 lines when revealed!
        expect(find.text('890330..4841'), findsOneWidget);
        expect(
          find.text('8903302342710000\n0000005670794841'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'V3 Gold-Balance DualColorNvramBar, IsoCountryBadge EE->GB, dangerSolid contrast & AdaptiveContextMenu quickActions render without overflow',
      (tester) async {
        for (final isDark in [false, true]) {
          final t = PilotThemeTokens.resolve(
            preset: RoamThemePreset.titanium,
            isDark: isDark,
          );
          expect(
            _contrastRatio(const Color(0xFFFFFFFF), t.dangerSolid),
            greaterThanOrEqualTo(4.5),
          );
        }

        expect(
          IsoCountryBadge.resolveIso(
            iccid: '8999900000000000001',
            carrierHint: 'EE UK',
          ),
          'GB',
        );
        expect(
          IsoCountryBadge.resolveIso(
            iccid: '8988247000000000001',
            carrierHint: 'Jetpac',
          ),
          'GLB',
        );

        tester.view.physicalSize = const Size(310, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        String? chosen;
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            theme: AppTheme.theme(true),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.35)),
              child: child!,
            ),
            home: Scaffold(
              body: Builder(
                builder: (ctx) => Column(
                  children: [
                    const Padding(
                      padding: EdgeInsets.all(12),
                      child: DualColorNvramBar(
                        freeBytes: 320 * 1024,
                        projectedBytes: 36 * 1024,
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.all(12),
                      child: DualColorNvramBar(
                        freeBytes: 24 * 1024,
                        projectedBytes: 48 * 1024,
                      ),
                    ),
                    ElevatedButton(
                      onPressed: () async {
                        chosen = await AdaptiveContextMenu.show<String>(
                          context: ctx,
                          headerPod: const Text('VOXI UK · …2273'),
                          quickActions: [
                            AdaptiveContextMenuItem(
                              label: '5分接码',
                              icon: Icons.timer_rounded,
                              value: 'temp_otp',
                            ),
                            AdaptiveContextMenuItem(
                              label: '代理',
                              icon: Icons.public_rounded,
                              value: 'proxy',
                            ),
                            AdaptiveContextMenuItem(
                              label: '定位',
                              icon: Icons.gps_fixed_rounded,
                              value: 'location',
                            ),
                          ],
                          items: [
                            AdaptiveContextMenuItem(
                              label: '保号账本与绑定服务',
                              icon: Icons.account_balance_wallet_rounded,
                              value: 'ledger',
                              trailingBadge: '已绑 2 项',
                            ),
                            AdaptiveContextMenuItem(
                              label: '删除卡片',
                              icon: Icons.delete_forever_rounded,
                              value: 'delete',
                              isDestructive: true,
                            ),
                          ],
                        );
                      },
                      child: const Text('Open Menu'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('Open Menu'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('VOXI UK · …2273'), findsOneWidget);
        expect(find.text('5分接码'), findsOneWidget);
        expect(find.text('已绑 2 项'), findsOneWidget);

        await tester.tap(find.text('5分接码'));
        await tester.pumpAndSettle();
        expect(chosen, 'temp_otp');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'PilotSwitch keyboard focus, ProfileLoadingOverlay focus/semantics block, SimPinDialog field label, and WCAG guidelines',
      (tester) async {
        final semanticsHandle = tester.ensureSemantics();
        try {

        SharedPreferences.setMockInitialValues({});
        var switchVal = false;
        var overlayVisible = false;
        final headerFocusNode = FocusNode(debugLabel: 'ExternalHeaderBtn');
        addTearDown(headerFocusNode.dispose);
        late StateSetter hostSetState;

        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            theme: AppTheme.theme(true),
            home: StatefulBuilder(
              builder: (context, setState) {
                hostSetState = setState;
                return Scaffold(
                  appBar: AppBar(
                    actions: [
                      IconButton(
                        focusNode: headerFocusNode,
                        onPressed: () {},
                        icon: const Icon(Icons.refresh_rounded),
                        tooltip: '刷新读卡器',
                      ),
                    ],
                  ),
                  body: Stack(
                    children: [
                      ExcludeFocus(
                        excluding: overlayVisible,
                        child: IgnorePointer(
                          ignoring: overlayVisible,
                          child: Center(
                            child: PilotSwitch(
                              value: switchVal,
                              semanticLabel: '主卡激活开关',
                              onChanged: (v) => setState(() => switchVal = v),
                            ),
                          ),
                        ),
                      ),
                      ProfileLoadingOverlay(
                        isVisible: overlayVisible,
                        message: '正在切换卡片…',
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Official Flutter WCAG accessibility guidelines on PilotSwitch.
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));

        // 2. Keyboard Tab + Space activates PilotSwitch via FocusableActionDetector.
        headerFocusNode.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump();
        expect(
          switchVal,
          isTrue,
          reason: 'PilotSwitch must toggle on keyboard Tab + Space activation',
        );

        // 3. Showing ProfileLoadingOverlay announces status once (no duplicate merged label)
        // and blocks underlying semantics & Tab traversal even if external header chrome is focused.
        hostSetState(() => overlayVisible = true);
        await tester.pump();
        expect(
          find.semantics.byLabel('正在切换卡片…'),
          findsOneWidget,
          reason: 'ProfileLoadingOverlay liveRegion must announce statusText once without duplicating child Text',
        );
        expect(
          find.semantics.byLabel('主卡激活开关'),
          findsNothing,
          reason:
              'BlockSemantics on ProfileLoadingOverlay must strip background controls from the active SemanticsNode tree',
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump();
        headerFocusNode.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump();
        expect(
          switchVal,
          isTrue,
          reason: 'Background PilotSwitch must not be reachable via Tab + Space while overlay is visible',
        );

        // 4. Dismissing ProfileLoadingOverlay restores background semantics and keyboard reachability.
        hostSetState(() => overlayVisible = false);
        await tester.pump();
        expect(find.semantics.byLabel('主卡激活开关'), findsOneWidget);
        headerFocusNode.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump();
        expect(
          switchVal,
          isFalse,
          reason: 'PilotSwitch must become keyboard-activatable again once overlay is dismissed',
        );

        // 4. SimPinDialog preserves accessible field label after typing digits.
        final pinAdapter = _FakePinStatusAdapter();
        final pinReader = Reader(
          id: 'ccid:usb0',
          name: 'USB Reader',
          source: pinAdapter,
        );
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            theme: AppTheme.theme(true),
            home: Scaffold(
              body: SimPinDialog(
                adapter: pinAdapter,
                reader: pinReader,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).first, '12');
        await tester.pump();
        expect(
          find.semantics.byLabel(RegExp(r'PIN')),
          findsWidgets,
          reason: 'PIN TextField must keep its accessible label in the SemanticsNode tree after digits are entered',
        );
        } finally {
          semanticsHandle.dispose();
        }
      },
    );

    testWidgets(
      'LogConsole renders at 320dp @ 1.35x without overflow and ProfileListSection keeps >=96dp dock clearance with 2-column grid at 820dp',
      (tester) async {
        SharedPreferences.setMockInitialValues({});

        // 1. 320dp @ 1.35x LogConsole header stress test
        tester.view.physicalSize = const Size(320, 480);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.theme(true),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.35)),
              child: child!,
            ),
            home: Scaffold(
              body: SizedBox(
                height: 240,
                child: LogConsole(
                  onClose: () {},
                  onResize: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // 2. 820dp foldable viewport (< 840dp Floating Island Dock active, >= 600dp dual-column grid active)
        tester.view.physicalSize = const Size(820, 900);
        final cardKeys = <String, GlobalKey>{};
        final p1 = EuiccProfile(
          iccid: '8985200000000000011',
          name: 'Standby HK 1',
          serviceProviderName: 'CSL',
          mcc: '454',
          mnc: '00',
          enabled: false,
        );
        final p2 = EuiccProfile(
          iccid: '8944100000000000022',
          name: 'Standby UK 2',
          serviceProviderName: 'VOXI',
          mcc: '234',
          mnc: '15',
          enabled: false,
        );

        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            theme: AppTheme.theme(true),
            home: Scaffold(
              body: ProfileListSection(
                profiles: [p1, p2],
                isWide: false,
                padding: 16,
                paddingV: 6,
                getCardKey: (id) => cardKeys.putIfAbsent(id, GlobalKey.new),
                onToggle: (_, _) {},
                onMenu: (_, _) {},
                onTagTap: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Both standby cards must sit side-by-side in a 2-column matrix at 820dp
        final rect1 = tester.getRect(find.text('Standby HK 1'));
        final rect2 = tester.getRect(find.text('Standby UK 2'));
        expect(
          rect2.left,
          greaterThan(rect1.left + 200),
          reason: '600..839dp foldable viewport must use 2-column standby matrix',
        );

        // SliverPadding bottom clearance must remain >= 96dp while screenWidth < 840dp
        final sliverPad = tester.widget<SliverPadding>(
          find.byType(SliverPadding).last,
        );
        expect(
          sliverPad.padding.collapsedSize.height,
          greaterThanOrEqualTo(98.0),
          reason: '< 840dp viewport has Floating Island Dock and needs >= 96dp bottom clearance',
        );
      },
    );

    testWidgets(
      'ReaderTabs delegates to PilotSegmentedBar without raw TabBar at 320dp @ 1.35x and QrScannerPage uses strict PilotThemeTokens',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeAdapter = _FakeOmapiAdapter();
        final readers = [
          Reader(
            id: 'omapi:SIM1',
            name: 'ESTKme SE0 | Slot 1',
            source: fakeAdapter,
          ),
          Reader(
            id: 'omapi:SIM2',
            name: '9eSIM v3 | Slot 2',
            source: fakeAdapter,
          ),
        ];
        final tabController = TabController(length: readers.length, vsync: tester);
        addTearDown(tabController.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.theme(true),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.35)),
              child: child!,
            ),
            home: Scaffold(
              appBar: AppBar(
                bottom: ReaderTabs(
                  tabController: tabController,
                  readers: readers,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(PilotSegmentedBar), findsOneWidget);
        expect(find.byType(TabBar), findsNothing);
        expect(tabController.index, 0);

        await tester.tap(find.text('9eSIM v3'));
        await tester.pumpAndSettle();
        expect(tabController.index, 1);
        expect(tester.takeException(), isNull);

        // Verify QrScannerPage renders with darkTokens.background and zero hardcoded raw Color/Colors.* literals
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.theme(false),
            home: const QrScannerPage(),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);

        final darkTokens = PilotThemeTokens.resolve(isDark: true);
        final qrScaffold = tester.widget<Scaffold>(find.byType(Scaffold));
        expect(qrScaffold.backgroundColor, darkTokens.background);

        final qrSource = File('lib/pages/qr_scanner_page.dart').readAsStringSync();
        final readerTabsSource = File(
          'lib/widgets/profiles_screen/reader_tabs.dart',
        ).readAsStringSync();
        expect(
          RegExp(r'\bColors\.|\bColor\(\s*0x').hasMatch(qrSource),
          isFalse,
          reason: 'QrScannerPage must use PilotThemeTokens instead of raw Colors.* or Color(0x...)',
        );
        expect(
          RegExp(r'\bColors\.|\bColor\(\s*0x').hasMatch(readerTabsSource),
          isFalse,
          reason: 'ReaderTabs must use PilotSegmentedBar/PilotThemeTokens without raw Colors.*',
        );
      },
    );

    testWidgets(
      '44dp outer hit targets respond on 1.5dp top edge and SplitKeycapOtpCabin merges OTP keycaps into single accessible node with >=44dp copy button',
      (tester) async {
        final semanticsHandle = tester.ensureSemantics();
        try {
          var actionTaps = 0;
          var switchTaps = 0;
          var secondaryTaps = 0;

          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.theme(true),
              home: Scaffold(
                body: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        ActionButton(
                          key: const ValueKey('test-action-btn'),
                          icon: Icons.notifications_rounded,
                          label: '通知队列',
                          badgeCount: 5,
                          onPressed: () => actionTaps++,
                        ),
                        const SizedBox(width: 12),
                        SwitchModeButton(
                          key: const ValueKey('test-switch-btn'),
                          topLabel: 'SE0',
                          bottomLabel: 'SE1',
                          onPressed: () => switchTaps++,
                        ),
                        const SizedBox(width: 12),
                        PilotSecondaryButton(
                          key: const ValueKey('test-secondary-btn'),
                          label: '紧凑刷新',
                          compact: true,
                          onPressed: () => secondaryTaps++,
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    const SplitKeycapOtpCabin(otp: 'G-482910'),
                  ],
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // 1. Tapping 1.5dp inside the top edge of each 44dp hit target (outside the 38dp inner visual pill) MUST fire onPressed.
          final actionRect = tester.getRect(
            find.byKey(const ValueKey('test-action-btn')),
          );
          expect(actionRect.width, greaterThanOrEqualTo(44.0));
          expect(actionRect.height, greaterThanOrEqualTo(44.0));
          await tester.tapAt(actionRect.topCenter + const Offset(0, 1.5));
          await tester.pump();
          expect(
            actionTaps,
            equals(1),
            reason: 'ActionButton outer 44dp margin must not be a dead touch zone',
          );

          final switchRect = tester.getRect(
            find.byKey(const ValueKey('test-switch-btn')),
          );
          expect(switchRect.height, greaterThanOrEqualTo(44.0));
          await tester.tapAt(switchRect.topCenter + const Offset(0, 1.5));
          await tester.pump();
          expect(
            switchTaps,
            equals(1),
            reason: 'SwitchModeButton outer 44dp margin must not be a dead touch zone',
          );

          final secondaryRect = tester.getRect(
            find.byKey(const ValueKey('test-secondary-btn')),
          );
          expect(secondaryRect.height, greaterThanOrEqualTo(44.0));
          await tester.tapAt(secondaryRect.topCenter + const Offset(0, 1.5));
          await tester.pump();
          expect(
            secondaryTaps,
            equals(1),
            reason: 'PilotSecondaryButton(compact: true) outer 44dp margin must not be a dead touch zone',
          );

          // 2. ActionButton badge uses high-contrast tokens.dangerSolid and fontSize >= 10sp.
          final darkTokens = PilotThemeTokens.resolve(isDark: true);
          final badgeTextWidget = tester.widget<Text>(find.text('5'));
          expect(badgeTextWidget.style?.fontSize, greaterThanOrEqualTo(10.0));
          final badgeContainer = tester
              .widgetList<Container>(
                find.descendant(
                  of: find.byKey(const ValueKey('test-action-btn')),
                  matching: find.byType(Container),
                ),
              )
              .firstWhere((c) {
                final d = c.decoration;
                return d is BoxDecoration && d.color != null && d.borderRadius == BorderRadius.circular(99);
              });
          expect(
            (badgeContainer.decoration! as BoxDecoration).color,
            equals(darkTokens.dangerSolid),
          );

          // 3. SplitKeycapOtpCabin merges individual digit keycaps into one screen-reader node and enforces >=44dp copy button height.
          expect(find.semantics.byLabel('验证码 482910'), findsOneWidget);
          expect(find.semantics.byLabel('4'), findsNothing);
          expect(find.semantics.byLabel('8'), findsNothing);
          final copyBtnFinder = find.descendant(
            of: find.byType(SplitKeycapOtpCabin),
            matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
          );
          expect(
            tester.getSize(copyBtnFinder).height,
            greaterThanOrEqualTo(44.0),
          );
        } finally {
          semanticsHandle.dispose();
        }
      },
    );

    testWidgets(
      'AdaptiveContextMenu clamps low-contrast dynamic item colors >= 4.5:1 in both modes and pages obey 90-8-2 & zero raw HEX/8sp rules',
      (tester) async {
        double contrastRatio(Color a, Color b) {
          final l1 = a.computeLuminance();
          final l2 = b.computeLuminance();
          final hi = math.max(l1, l2);
          final lo = math.min(l1, l2);
          return (hi + 0.05) / (lo + 0.05);
        }

        // 1. Mobile bottom-sheet (< 600dp) in Light mode with unreadable neon yellow item.color
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.theme(false),
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () {
                    AdaptiveContextMenu.show<String>(
                      context: ctx,
                      items: [
                        AdaptiveContextMenuItem(
                          label: '动态浅黄插件项',
                          icon: Icons.extension_rounded,
                          value: 'plug',
                          color: const Color(0xFFFFFF00),
                        ),
                      ],
                    );
                  },
                  child: const Text('Open Light Menu'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open Light Menu'));
        await tester.pumpAndSettle();

        final lightTokens = PilotThemeTokens.resolve(isDark: false);
        final lightIcon = tester.widget<Icon>(
          find.byIcon(Icons.extension_rounded),
        );
        expect(
          contrastRatio(lightIcon.color!, lightTokens.surface),
          greaterThanOrEqualTo(4.5),
          reason: 'Mobile AdaptiveContextMenu must clamp unreadable yellow item.color on light surface',
        );
        Navigator.of(tester.element(find.text('动态浅黄插件项'))).pop();
        await tester.pumpAndSettle();

        // 2. Desktop popup menu (>= 600dp) in Dark mode with unreadable dark navy item.color
        tester.view.physicalSize = const Size(960, 720);
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.theme(true),
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () {
                    AdaptiveContextMenu.show<String>(
                      context: ctx,
                      position: const Offset(200, 200),
                      items: [
                        AdaptiveContextMenuItem(
                          label: '动态深蓝插件项',
                          icon: Icons.memory_rounded,
                          value: 'mem',
                          color: const Color(0xFF0A0A12),
                        ),
                      ],
                    );
                  },
                  child: const Text('Open Dark Popup'),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Open Dark Popup'));
        await tester.pumpAndSettle();

        final darkTokens = PilotThemeTokens.resolve(isDark: true);
        final darkIcon = tester.widget<Icon>(find.byIcon(Icons.memory_rounded));
        expect(
          contrastRatio(darkIcon.color!, darkTokens.surfaceElevated),
          greaterThanOrEqualTo(4.5),
          reason: 'Desktop AdaptiveContextMenu popup must clamp unreadable dark navy item.color on dark surfaceElevated',
        );
        Navigator.of(tester.element(find.text('动态深蓝插件项'))).pop();
        await tester.pumpAndSettle();

        // 3. Static source guard across NotificationsScreen, WebBrowserPage, VowifiSmsPage & reduced-motion modals
        final notifSrc = File(
          'lib/pages/notifications_screen.dart',
        ).readAsStringSync();
        final browserSrc = File(
          'lib/pages/web_browser_page.dart',
        ).readAsStringSync();
        final vowifiSmsSrc = File(
          'lib/pages/vowifi_sms_page.dart',
        ).readAsStringSync();
        final dormantSrc = File(
          'lib/pages/dormant_vault_page.dart',
        ).readAsStringSync();
        final smsRelaySrc = File(
          'lib/pages/sms_relay_page.dart',
        ).readAsStringSync();

        expect(
          notifSrc.contains('Color(0xFF0F172A)'),
          isFalse,
          reason: 'NotificationsScreen pause button must not hardcode raw 0xFF0F172A',
        );
        expect(
          RegExp(r'backgroundColor:\s*PilotThemeTokens\.of\(context\)\.danger\b')
              .hasMatch(notifSrc),
          isFalse,
          reason: 'NotificationsScreen SnackBars must use dangerSolid instead of low-contrast danger',
        );
        expect(
          RegExp(r'backgroundColor:\s*PilotThemeTokens\.of\(context\)\.danger\b')
              .hasMatch(browserSrc),
          isFalse,
          reason: 'WebBrowserPage SnackBar must use dangerSolid instead of low-contrast danger',
        );
        expect(
          RegExp(r'fontSize:.*\?\s*8\s*:').hasMatch(vowifiSmsSrc),
          isFalse,
          reason: 'VowifiSmsPage avatar badge must never drop to 8sp fontSize',
        );
        expect(
          dormantSrc.contains('transitionDuration: const Duration('),
          isFalse,
          reason: 'DormantVaultPage dialogs must honor PilotThemeTokens.motionDuration(context)',
        );
        expect(
          smsRelaySrc.contains('transitionDuration: const Duration('),
          isFalse,
          reason: 'SmsRelayPage dialogs must honor PilotThemeTokens.motionDuration(context)',
        );
      },
    );

    testWidgets(
      'StyledHeaderScaffold respects horizontal display-cutout SafeArea padding in landscape while keeping 14dp portrait margins',
      (tester) async {
        tester.view.physicalSize = const Size(844, 390);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.theme(true),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                padding: const EdgeInsets.only(left: 44, right: 28, top: 24),
              ),
              child: child!,
            ),
            home: StyledHeaderScaffold(
              title: '横屏挖孔避让测试',
              actions: [
                IconButton(
                  key: const ValueKey('landscape-hdr-action'),
                  onPressed: () {},
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
              body: const SizedBox.expand(
                key: ValueKey('landscape-body-probe'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Back button touch target (48dp wide) must start at >= 44 + 14 = 58dp (clear of 44dp left camera cutout)
        final backIconRect = tester.getRect(
          find.byIcon(Icons.arrow_back_rounded),
        );
        expect(
          backIconRect.left,
          greaterThanOrEqualTo(58.0),
          reason:
              'Landscape left camera cutout (44dp) must not overlap StyledHeaderScaffold back button',
        );

        // Trailing action button must end at <= 844 - 28 - 14 = 802dp (clear of 28dp right cutout)
        final actionRect = tester.getRect(
          find.byKey(const ValueKey('landscape-hdr-action')),
        );
        expect(
          actionRect.right,
          lessThanOrEqualTo(844.0 - 28.0 - 14.0),
          reason:
              'Landscape right display cutout (28dp) must not overlap StyledHeaderScaffold trailing actions',
        );

        // Body content must also be inset clear of horizontal landscape cutouts (44dp left, 28dp right)
        final bodyRect = tester.getRect(
          find.byKey(const ValueKey('landscape-body-probe')),
        );
        expect(
          bodyRect.left,
          greaterThanOrEqualTo(44.0),
          reason:
              'StyledHeaderScaffold body must clear left landscape display cutout (44dp)',
        );
        expect(
          bodyRect.right,
          lessThanOrEqualTo(844.0 - 28.0),
          reason:
              'StyledHeaderScaffold body must clear right landscape display cutout (28dp)',
        );
      },
    );
  });
}
