import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nlpa2/adapter/euicc_adapter.dart';
import 'package:nlpa2/adapter/omapi/omapi_adapter.dart';
import 'package:nlpa2/logic/profile_manager.dart';
import 'package:nlpa2/models/euicc_profile.dart';
import 'package:nlpa2/vowifi/vowifi_service.dart';
import 'package:nlpa2/l10n/app_localizations.dart';
import 'package:nlpa2/pages/adb_bridge_connect_page.dart';
import 'package:nlpa2/pages/app_logs_page.dart';
import 'package:nlpa2/pages/aram_info_page.dart';
import 'package:nlpa2/pages/batch_download_page.dart';
import 'package:nlpa2/pages/card_ledger_page.dart';
import 'package:nlpa2/pages/comms_hub_page.dart';
import 'package:nlpa2/pages/dormant_vault_page.dart';
import 'package:nlpa2/pages/download_profile_page.dart';
import 'package:nlpa2/pages/linkage_hub_page.dart';
import 'package:nlpa2/pages/offline_toolbox_page.dart';
import 'package:nlpa2/pages/plain_sim_inspector_page.dart';
import 'package:nlpa2/pages/profile_tag_manager_page.dart';
import 'package:nlpa2/pages/scheduled_notifications_page.dart';
import 'package:nlpa2/pages/settings/aid_settings_page.dart';
import 'package:nlpa2/pages/settings/ble_devices_settings_page.dart';
import 'package:nlpa2/pages/settings/display_settings_page.dart';
import 'package:nlpa2/pages/settings/notifications_settings_page.dart';
import 'package:nlpa2/pages/settings/reader_types_settings_page.dart';
import 'package:nlpa2/pages/settings/redaction_settings_page.dart';
import 'package:nlpa2/pages/settings/remote_settings_page.dart';
import 'package:nlpa2/pages/settings/stats_settings_page.dart';
import 'package:nlpa2/pages/settings/tags_and_reminders_page.dart';
import 'package:nlpa2/pages/settings_page.dart';
import 'package:nlpa2/pages/sms_relay_page.dart';
import 'package:nlpa2/pages/tag_manager_page.dart';
import 'package:nlpa2/pages/vowifi_sms_page.dart';
import 'package:nlpa2/vowifi/apple_active_call.dart';
import 'package:nlpa2/vowifi/apple_dialer.dart';
import 'package:nlpa2/vowifi/call_history_page.dart';
import 'package:nlpa2/vowifi/inbox_page.dart';
import 'package:nlpa2/vowifi/vowifi_page.dart';
import 'package:nlpa2/services/update_service.dart';
import 'package:nlpa2/settings/app_settings.dart';
import 'package:nlpa2/theme/app_theme.dart';
import 'package:nlpa2/utils/update_utils.dart';
import 'package:nlpa2/widgets/profile_installation_dialog.dart';
import 'package:nlpa2/widgets/profiles_screen/ble_scan_dialog.dart';
import 'package:nlpa2/widgets/profiles_screen/location_picker_dialog.dart';
import 'package:nlpa2/widgets/profiles_screen/proxy_node_picker_dialog.dart';
import 'package:nlpa2/widgets/signing_confirmation_dialog.dart';
import 'package:nlpa2/widgets/sim_pin_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAuditAdapter extends OmapiAdapter {
  _FakeAuditAdapter();

  @override
  Future<List<Reader>> listReaders({bool force = false}) async => const [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> pumpDeepSurface(
    WidgetTester tester,
    Widget page, {
    required bool isDark,
    Locale locale = const Locale('zh'),
    Size logicalSize = const Size(375, 812),
    double textScale = 1.15,
  }) async {
    tester.view.physicalSize = logicalSize * 3.0;
    tester.view.devicePixelRatio = 3.0;

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: locale,
        theme: AppTheme.theme(isDark),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: page,
      ),
    );
    await tester.pump(const Duration(milliseconds: 250));
    expect(
      tester.takeException(),
      isNull,
      reason:
          'Unexpected layout/render exception on ${page.runtimeType} (dark=$isDark, locale=$locale, size=$logicalSize)',
    );
  }

  group('Titanium Cockpit Level 2-4 Deep Pages & Modals Multi-Viewport Audit', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await AppSettings().setThemeMode(ThemeMode.system);
    });

    testWidgets(
      'renders all Level 2-4 pages cleanly at 375dp & 400dp (Xiaomi 14) in Light & Dark without overflow',
      (tester) async {
        addTearDown(tester.view.reset);
        final fakeAdapter = _FakeAuditAdapter();
        final fakeReader = Reader(
          id: 'sim1',
          name: 'SIM1',
          source: fakeAdapter,
        );
        final auditVoWifiService = VoWifiService(
          adapter: fakeAdapter,
          reader: fakeReader,
          channel: const MethodChannel('test/deep_audit/vowifi'),
        );
        addTearDown(auditVoWifiService.dispose);

        final fakeProfileManager = ProfileManager(fakeAdapter);
        final sampleProfile = EuiccProfile(
          iccid: '8944100000000009244',
          name: 'VOXI UK',
          serviceProviderName: 'Vodafone',
          nickname: 'VO9244',
          enabled: true,
          profileClass: 2,
        );

        final pages = <Widget>[
          const LinkageHubPage(),
          const CommsHubPage(),
          const SettingsPage(),
          const AdvancedSettingsPage(),
          const DisplaySettingsPage(),
          const AidSettingsPage(),
          const BleDevicesSettingsPage(),
          const NotificationSettingsPage(),
          const ReaderTypesSettingsPage(),
          const RedactionSettingsPage(),
          const RemoteSettingsPage(),
          const StatsSettingsPage(),
          const TagsAndRemindersPage(),
          const ScheduledNotificationsPage(),
          const AppLogsPage(),
          const AdbBridgeConnectPage(),
          const AramInfoPage(),
          const OfflineToolboxPage(),
          PlainSimInspectorPage(adapter: fakeAdapter, reader: fakeReader),
          DownloadProfilePage(
            profileManager: fakeProfileManager,
            adapter: fakeAdapter,
            reader: fakeReader,
          ),
          BatchDownloadPage(
            profileManager: fakeProfileManager,
            adapter: fakeAdapter,
            reader: fakeReader,
          ),
          ProfileTagManagerPage(
            profile: sampleProfile,
            manager: fakeProfileManager,
            reader: fakeReader,
          ),
          const TagManagerPage(),
          const SmsRelayPage(),
          const VowifiSmsPage(),
          const CardLedgerPage(
            connectedCards: [
              ConnectedCardRef(iccid: '8985200000000009818', label: 'HK 主力'),
            ],
          ),
          const DormantVaultPage(
            currentEid: '89033023427100000000005670799484',
            freeNvramBytes: 513 * 1024,
          ),
          VoWifiPage(
            adapter: fakeAdapter,
            reader: fakeReader,
            service: auditVoWifiService,
          ),
          AppleDialer(
            number: '+447700900123',
            line: 'VOXI UK',
            onDigit: (_) {},
            onDelete: () {},
            onCall: () {},
            onBack: () {},
          ),
          AppleActiveCall(
            peer: '+44 7700 900123',
            status: '01:24',
            command: (_, _) async {},
          ),
          const VoWifiInboxPage(),
          const VoWifiCallHistoryPage(),
        ];

        for (final isDark in [false, true]) {
          for (final size in [
            const Size(360, 800),
            const Size(375, 812),
            const Size(400, 890),
          ]) {
            final scale = size.width == 360 ? 1.25 : 1.15;
            for (final page in pages) {
              await pumpDeepSurface(
                tester,
                page,
                isDark: isDark,
                logicalSize: size,
                textScale: scale,
              );
            }
          }
        }
      },
    );

    testWidgets(
      'renders Level 3-4 deep modal dialogs (Update, Signing, SIM PIN, LocationPicker) cleanly at 375dp',
      (tester) async {
        addTearDown(tester.view.reset);
        final fakeAdapter = _FakeAuditAdapter();
        final fakeReader = Reader(
          id: 'sim1',
          name: 'SIM1',
          source: fakeAdapter,
        );
        final auditVoWifiService = VoWifiService(
          adapter: fakeAdapter,
          reader: fakeReader,
          channel: const MethodChannel('test/deep_audit/vowifi'),
        );
        addTearDown(auditVoWifiService.dispose);

        for (final isDark in [false, true]) {
          // 1. LocationPickerDialog
          await pumpDeepSurface(
            tester,
            Scaffold(
              body: LocationPickerDialog(
                profileName: 'VOXI UK 5G',
                iccid: '8944100000000009244',
                currentLocationRule: '51.5074, -0.1278, 英国伦敦',
                settings: AppSettings(),
              ),
            ),
            isDark: isDark,
          );

          // 2. SigningConfirmationDialog
          await pumpDeepSurface(
            tester,
            Scaffold(
              body: SigningConfirmationDialog(
                smdpAddress: 'rsp.truphone.com',
                matchingId: 'MATCH-1234-ABCD',
                callbackHost: 'esim.example.com',
                readers: [fakeReader],
                onSign: (_, _) async => null,
              ),
            ),
            isDark: isDark,
          );

          // 3. SimPinDialog
          await pumpDeepSurface(
            tester,
            Scaffold(
              body: SimPinDialog(
                adapter: fakeAdapter,
                reader: fakeReader,
                iccid: '8944100000000009244',
              ),
            ),
            isDark: isDark,
          );

          // 3b. ProfileInstallationDialog (LPA deep-link modal)
          await pumpDeepSurface(
            tester,
            const Scaffold(
              body: ProfileInstallationDialog(
                lpaCode: 'LPA:1\$rsp.truphone.com\$QRF-SPEEDTEST',
              ),
            ),
            isDark: isDark,
            logicalSize: const Size(360, 800),
            textScale: 1.25,
          );

          // 3c. ProxyNodePickerDialog (FlClash node selector modal)
          await pumpDeepSurface(
            tester,
            Scaffold(
              body: ProxyNodePickerDialog(
                profileName: 'VOXI UK 5G',
                iccid: '8944100000000009244',
                currentNode: '🇬🇧 英国伦敦 IEPL 01',
                settings: AppSettings(),
                initialNodes: const [
                  '🇬🇧 英国伦敦 IEPL 01',
                  '🇭🇰 香港 BGP 专线 02',
                  '🇸🇬 新加坡原生解锁 03',
                ],
              ),
            ),
            isDark: isDark,
            logicalSize: const Size(360, 800),
            textScale: 1.25,
          );

          // 3d. BleScanDialog
          await pumpDeepSurface(
            tester,
            const Scaffold(body: BleScanDialog()),
            isDark: isDark,
            logicalSize: const Size(360, 800),
            textScale: 1.25,
          );

          // 4. showUpdateDialog via button tap
          tester.view.physicalSize = const Size(375 * 3, 812 * 3);
          tester.view.devicePixelRatio = 3.0;
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('update-app-$isDark'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              locale: const Locale('zh'),
              theme: AppTheme.theme(isDark),
              home: Builder(
                builder: (ctx) => Scaffold(
                  body: Center(
                    child: FilledButton(
                      onPressed: () => showUpdateDialog(
                        ctx,
                        UpdateInfo(
                          version: '1.1.0',
                          build: 110,
                          url: 'https://esim-cdn.758777.xyz/roampilot',
                          downloadUrl:
                              'https://esim-cdn.758777.xyz/roampilot/releases/download/v1.1.0/app.apk',
                          sha256:
                              '2C1FBB76ACE5E5D4E7434906874FDD11B8316C2A5B9FCB7AB64243841C145203',
                          changelog: '• 钛金座舱全死角精修\n• Telegram 远控子面板升级',
                        ),
                      ),
                      child: const Text('OPEN_UPDATE'),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.tap(find.text('OPEN_UPDATE'));
          await tester.pumpAndSettle();
          expect(find.textContaining('1.1.0'), findsWidgets);
          expect(tester.takeException(), isNull);
          Navigator.of(
            tester.element(find.textContaining('1.1.0').first),
          ).pop();
          await tester.pumpAndSettle();
        }
      },
    );

    testWidgets(
      'verifies full zh and zh_TW ARB localization for VoWiFi and BLE reader keys',
      (tester) async {
        late AppLocalizations zhL10n;
        late AppLocalizations twL10n;

        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            home: Builder(
              builder: (ctx) {
                zhL10n = AppLocalizations.of(ctx)!;
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        expect(zhL10n.addBluetoothReader, equals('添加蓝牙读卡器'));
        expect(zhL10n.voWifiCallHistory, equals('通话记录'));
        expect(zhL10n.voWifiWiFiCalling, equals('Wi-Fi 通话'));
        expect(zhL10n.connectingOverBluetoothAttempt(2, 5), contains('2/5'));
        expect(zhL10n.voWifiSelectedRecordCount(3), contains('3'));

        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh', 'TW'),
            home: Builder(
              builder: (ctx) {
                twL10n = AppLocalizations.of(ctx)!;
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        expect(twL10n.addBluetoothReader, equals('新增藍牙讀卡器'));
        expect(twL10n.voWifiCallHistory, equals('通話紀錄'));
        expect(twL10n.smsRelayTitle, equals('簡訊轉發'));
        expect(twL10n.qrtrReaderTitle, equals('高通基頻直通 (QRTR)'));
      },
    );
  });
}
