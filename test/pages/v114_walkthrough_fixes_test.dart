import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nlpa2/l10n/app_localizations.dart';
import 'package:nlpa2/models/asn1/rsp_definitions.g.dart';
import 'package:nlpa2/models/euicc_profile.dart';
import 'package:nlpa2/pages/card_ledger_page.dart';
import 'package:nlpa2/pages/card_tools_hub_page.dart';
import 'package:nlpa2/pages/linkage_hub_page.dart';
import 'package:nlpa2/services/card_ledger_service.dart';
import 'package:nlpa2/settings/app_settings.dart';
import 'package:nlpa2/theme/app_theme.dart';
import 'package:nlpa2/vowifi/inbox_page.dart';
import 'package:nlpa2/vowifi/message_store.dart';
import 'package:nlpa2/vowifi/vowifi_log_store.dart';
import 'package:nlpa2/widgets/common/pilot_visuals.dart';
import 'package:nlpa2/widgets/profile_card.dart';
import 'package:nlpa2/widgets/profile_installation_dialog.dart';
import 'package:nlpa2/widgets/profiles_screen/eid_container.dart';
import 'package:nlpa2/widgets/profiles_screen/state_messages.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('VoWifiLogStore.maskTail strips BCD trailing F filler (UI4)', () {
    expect(VoWifiLogStore.maskTail('8944150123456789012F'), '…9012');
    expect(VoWifiLogStore.maskTail('8944150123456789012f'), '…9012');
    expect(VoWifiLogStore.maskTail('8944150123456789012'), '…9012');
    expect(VoWifiLogStore.maskTail('1234'), '1234');
    expect(VoWifiLogStore.maskTail('   '), '—');
  });

  test('ProfileSortType appends keepAlive without shifting persisted indices', () {
    expect(ProfileSortType.none.index, 0);
    expect(ProfileSortType.iccid.index, 1);
    expect(ProfileSortType.country.index, 2);
    expect(ProfileSortType.nickname.index, 3);
    expect(ProfileSortType.keepAlive.index, 4);
  });

  testWidgets(
    'ProfileInstallationDialog stays open and shows error toast on invalid LPA (F9)',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.theme(false),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: ElevatedButton(
                  onPressed: () {
                    showDialog<void>(
                      context: ctx,
                      builder: (_) => const ProfileInstallationDialog(
                        lpaCode: 'NOT-A-VALID-LPA-CODE',
                      ),
                    );
                  },
                  child: const Text('OPEN'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('OPEN'));
      await tester.pumpAndSettle();
      expect(find.byType(ProfileInstallationDialog), findsOneWidget);

      await tester.tap(find.text('存入保险箱'));
      await tester.pumpAndSettle();

      // Dialog must NOT be dismissed when stashing fails/validation rejects.
      expect(find.byType(ProfileInstallationDialog), findsOneWidget);
      expect(find.textContaining('激活码格式无效'), findsOneWidget);
    },
  );

  testWidgets(
    'PilotSecondaryButton, NoProfilesState 3-step guide & ProfileCard switching progress settle cleanly at 360dp @ 1.35x',
    (tester) async {
      tester.view.physicalSize = const Size(360 * 3, 820 * 3);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      var tappedSecondary = 0;
      var tappedDownload = 0;
      final sampleProfile = EuiccProfile(
        iccid: '8944150123456789012',
        enabled: false,
        name: 'VOXI UK 5G',
        serviceProviderName: 'Vodafone UK',
        mcc: '234',
        mnc: '15',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.theme(true),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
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
                PilotSecondaryButton(
                  label: '次级胶囊操作',
                  icon: Icons.refresh_rounded,
                  onPressed: () => tappedSecondary++,
                ),
                const SizedBox(height: 12),
                ProfileCard(
                  profile: sampleProfile,
                  isToggling: true,
                  onToggle: (_) {},
                ),
                SizedBox(
                  height: 620,
                  child: NoProfilesState(
                    onRefresh: () {},
                    onDownloadProfile: () => tappedDownload++,
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);

      final btnSize = tester.getSize(find.byType(PilotSecondaryButton).first);
      expect(btnSize.height, greaterThanOrEqualTo(44));

      await tester.tap(find.text('次级胶囊操作'));
      await tester.pump();
      expect(tappedSecondary, 1);

      await tester.ensureVisible(find.byIcon(Icons.add_rounded));
      await tester.tap(find.byIcon(Icons.add_rounded));
      await tester.pump();
      expect(tappedDownload, 1);
    },
  );

  testWidgets(
    'Level-1 hubs render localized English titles under Locale(en) and EidContainer renders Roaming Data Guard pill',
    (tester) async {
      SharedPreferences.setMockInitialValues({'dataGuardEnabled': true});
      await AppSettings().setDataGuardEnabled(true);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.theme(false),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: Scaffold(
            body: Column(
              children: [
                SizedBox(
                  width: 260,
                  child: EidContainer(
                    eid: '89033023427100000000005670793114',
                    extCardResource: ExtendedCardResource(
                      installedApplication: 3,
                      freeNonVolatileMemory: 291 * 1024,
                      freeVolatileMemory: 14 * 1024,
                    ),
                    showFullEid: false,
                    onToggleEidVisibility: () {},
                    onContextMenu: (_) {},
                  ),
                ),
                const Expanded(child: CardToolsHubPage()),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('eid-roaming-data-guard-pill')),
        findsOneWidget,
      );
      expect(find.text('Data Guard'), findsOneWidget);
      expect(find.text('Vault & Diagnostics'), findsOneWidget);
      expect(find.text('Keep-Alive Ledger & Calendar'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.theme(false),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: const LinkageHubPage(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('3D Environment Orchestration'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'VoWifiInboxPage and CardLedgerPage switch cleanly between <600dp single-pane and >=600dp master-detail dual-pane (E7)',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      AppSettings().setRevealSensitiveProfileData(true);
      final fakeMessages = _InMemoryVoWifiMessages();
      final fakeLedger = _InMemoryCardLedgerService();

      // 1. Wide >= 600dp (900x720): VoWifiInboxPage renders dual-pane master + detail
      tester.view.physicalSize = const Size(900 * 2, 720 * 2);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.theme(false),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: VoWifiInboxPage(messages: fakeMessages),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('vowifi-inbox-dual-pane')),
        findsOneWidget,
      );
      expect(find.text('选择左侧会话查看详情'), findsOneWidget);

      await tester.tap(find.text('+447700900111'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('vowifi-inbox-dual-pane')),
        findsOneWidget,
      );
      expect(find.text('OTP 482910'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 2. Wide >= 600dp (900x720): CardLedgerPage renders dual-pane master + detail inspector
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.theme(false),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: CardLedgerPage(service: fakeLedger),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('card-ledger-dual-pane')),
        findsOneWidget,
      );
      expect(find.text('该卡绑定的重要服务 (1)'), findsOneWidget);
      expect(find.text('Telegram'), findsOneWidget);

      // Tap second card in master pane -> detail pane switches to second card!
      await tester.tap(
        find.byKey(const ValueKey('ledger-master-tile-8965010000000000002')),
      );
      await tester.pumpAndSettle();
      expect(find.text('该卡绑定的重要服务 (0)'), findsOneWidget);
      expect(find.text('新加坡漫游备注'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 3. Narrow < 600dp (390x844): CardLedgerPage keeps single-pane layout
      tester.view.physicalSize = const Size(390 * 2, 844 * 2);
      tester.view.devicePixelRatio = 2.0;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.theme(false),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: CardLedgerPage(service: fakeLedger),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('card-ledger-dual-pane')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );
}

class _InMemoryVoWifiMessages extends VoWifiMessageStore {
  @override
  Future<List<Map<String, Object?>>> list([String? lineKey]) async => [
    {
      'id': 1,
      'line_key': '8944150001',
      'peer': '+447700900111',
      'direction': 'incoming',
      'content': 'OTP 482910',
      'state': 'received',
      'is_read': 1,
      'at': '2026-12-30T10:00:00Z',
    },
  ];
}

class _InMemoryCardLedgerService extends CardLedgerService {
  _InMemoryCardLedgerService()
    : super.withDatabase(() => throw UnimplementedError());

  @override
  Future<int> syncFromCronRules(List<dynamic> rules) async => 0;

  @override
  Future<List<ProfileLedgerEntry>> listLedgers() async {
    final now = DateTime.now();
    return [
      ProfileLedgerEntry(
        iccid: '8937201000000000001',
        displayLabel: 'Elisa Estonia',
        phoneNumber: '+3725000000',
        balance: 12.5,
        currency: 'EUR',
        cycleDays: 180,
        nextExpiryMs: now.add(const Duration(days: 45)).millisecondsSinceEpoch,
        updatedAtMs: now.millisecondsSinceEpoch,
      ),
      ProfileLedgerEntry(
        iccid: '8965010000000000002',
        displayLabel: 'Singtel SG',
        phoneNumber: '+6580000000',
        balance: 20.0,
        currency: 'SGD',
        cycleDays: 90,
        notes: '新加坡漫游备注',
        nextExpiryMs: now.add(const Duration(days: 5)).millisecondsSinceEpoch,
        updatedAtMs: now.millisecondsSinceEpoch,
      ),
    ];
  }

  @override
  Future<List<BoundServiceEntry>> listAllBindings() async => [
    BoundServiceEntry(
      id: 1,
      serviceName: 'Telegram',
      category: 'social',
      iccid: '8937201000000000001',
      accountHint: '@pilot_test',
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    ),
  ];

  @override
  Future<List<BindingHistoryEntry>> listBindingHistory({int limit = 100}) async =>
      const [];
}
