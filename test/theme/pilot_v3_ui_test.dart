import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nlpa2/adapter/euicc_adapter.dart';
import 'package:nlpa2/adapter/omapi/omapi_adapter.dart';
import 'package:nlpa2/l10n/app_localizations.dart';
import 'package:nlpa2/models/euicc_profile.dart';
import 'package:nlpa2/pages/card_ledger_page.dart';
import 'package:nlpa2/pages/card_tools_hub_page.dart';
import 'package:nlpa2/pages/settings/display_settings_page.dart';
import 'package:nlpa2/settings/app_settings.dart';
import 'package:nlpa2/theme/app_theme.dart';
import 'package:nlpa2/utils/profile_tag_utils.dart';
import 'package:nlpa2/widgets/common/adaptive_context_menu.dart';
import 'package:nlpa2/widgets/common/pilot_visuals.dart';
import 'package:nlpa2/widgets/profile_card.dart';
import 'package:nlpa2/widgets/profiles_screen/eid_container.dart';
import 'package:nlpa2/widgets/profiles_screen/home_vowifi_card.dart';
import 'package:nlpa2/widgets/profiles_screen/temporary_session_banner.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  });
}
