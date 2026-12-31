import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nlpa2/services/location_mapping_resolver.dart';
import 'package:nlpa2/services/physical_sim_slot_service.dart';
import 'package:nlpa2/services/proxy_mapping_resolver.dart';
import 'package:nlpa2/theme/app_theme.dart';
import 'package:nlpa2/widgets/common/simple_dialog_container.dart';
import 'package:nlpa2/widgets/profiles_screen/built_in_physical_sim_panel.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('PhysicalSimSlotService generic multi-carrier detection & control', () {
    test('detects powered-off Skinny NZ in SIM 2 and updates dynamically on SIM swap', () async {
      var currentSlot1 = <String, dynamic>{
        'slotIndex': 1,
        'cardPresent': true,
        'enabled': false,
        'simState': 'NOT_READY',
        'subscriptionId': 1,
        'displayName': 'Skinny',
        'simOperatorName': 'Skinny',
        'mcc': '530',
        'mnc': '05',
        'countryIso': 'NZ',
        'iccid': '8964052040001234567F',
        'phoneNumber': '+642040001234',
        'privilegeSource': 'shizuku',
      };

      final service = PhysicalSimSlotService(
        isAndroidOverride: true,
        invoker: (method, [args]) async {
          if (method == 'inspectSlots') {
            return <String, dynamic>{
              'ok': true,
              'capabilities': <String, dynamic>{
                'shizukuInstalled': true,
                'shizukuRunning': true,
                'shizukuPermissionGranted': true,
                'canDirectToggle': true,
                'hasReadPhoneState': true,
                'hasReadPhoneNumbers': true,
                'hasReadSms': true,
              },
              'slots': <dynamic>[currentSlot1],
            };
          }
          return null;
        },
      );
      addTearDown(service.dispose);

      await service.refresh();
      final skinny = service.slotForReaderId('omapi:SIM2');
      expect(skinny, isNotNull);
      expect(skinny!.effectiveCarrierTitle, 'Skinny');
      expect(skinny.resolvedCountryIso, 'NZ');
      expect(skinny.plmnLabel, '530-05');
      expect(skinny.normalizedIccid, '8964052040001234567');
      expect(skinny.defaultCurrency, 'NZD');
      expect(skinny.suggestedKeepAliveDays, 365);
      expect(skinny.matchedCarrier?.apn, 'wapaccess.co.nz');

      // Verify NZ 3D linkage resolvers match Auckland & NZ proxy node
      final loc = const LocationMappingResolver().resolveLocation(
        iccid: skinny.ledgerKey,
        alias: skinny.effectiveCarrierTitle,
        mcc: skinny.mcc,
      );
      expect(loc.coordinate?.cityName, contains('Auckland'));

      final proxy = const ProxyMappingResolver().resolveNode(
        candidates: const ['香港 01', '新西兰 IEPL 01', '美国 02'],
        iccid: skinny.ledgerKey,
        alias: skinny.effectiveCarrierTitle,
        mcc: skinny.mcc,
      );
      expect(proxy.matched, isTrue);
      expect(proxy.nodeName, '新西兰 IEPL 01');

      // Simulate user swapping SIM 2 to UK giffgaff (234-10)
      currentSlot1 = <String, dynamic>{
        'slotIndex': 1,
        'cardPresent': true,
        'enabled': true,
        'simState': 'LOADED',
        'subscriptionId': 9,
        'displayName': 'giffgaff',
        'simOperatorName': 'giffgaff',
        'networkOperatorName': '中国联通',
        'mcc': '234',
        'mnc': '10',
        'countryIso': 'GB',
        'serviceState': 0,
        'roaming': true,
        'signalDbm': -88,
        'privilegeSource': 'unprivileged',
      };

      await service.refresh();
      final giffgaff = service.slotForReaderId('omapi:SIM2');
      expect(giffgaff, isNotNull);
      expect(giffgaff!.effectiveCarrierTitle, 'giffgaff');
      expect(giffgaff.resolvedCountryIso, 'GB');
      expect(giffgaff.plmnLabel, '234-10');
      expect(giffgaff.defaultCurrency, 'GBP');
      expect(giffgaff.isInService, isTrue);
    });

    test('5-minute temporary enable locks roaming data and auto-disables on expiry', () async {
      final calls = <Map<String, dynamic>>[];
      var slotEnabled = false;
      var now = DateTime(2026, 12, 31, 16, 30);

      final service = PhysicalSimSlotService(
        isAndroidOverride: true,
        clock: () => now,
        invoker: (method, [args]) async {
          if (method == 'inspectSlots') {
            return <String, dynamic>{
              'ok': true,
              'capabilities': <String, dynamic>{
                'shizukuInstalled': true,
                'shizukuRunning': true,
                'shizukuPermissionGranted': true,
                'canDirectToggle': true,
              },
              'slots': <dynamic>[
                <String, dynamic>{
                  'slotIndex': 1,
                  'cardPresent': true,
                  'enabled': slotEnabled,
                  'simState': slotEnabled ? 'LOADED' : 'NOT_READY',
                  'subscriptionId': 1,
                  'displayName': 'Skinny',
                  'mcc': '530',
                  'mnc': '05',
                  'countryIso': 'NZ',
                },
              ],
            };
          }
          if (method == 'setSlotEnabled') {
            calls.add(Map<String, dynamic>.from(args ?? const {}));
            slotEnabled = args?['enabled'] == true;
            return <String, dynamic>{
              'ok': true,
              'slotIndex': 1,
              'subscriptionId': 1,
              'enabled': slotEnabled,
              'roamingDataLocked': args?['lockRoamingData'] == true,
            };
          }
          return null;
        },
      );
      addTearDown(service.dispose);

      await service.refresh();
      final res = await service.startTemporaryEnable(
        1,
        duration: const Duration(milliseconds: 60),
      );
      expect(res.ok, isTrue);
      expect(res.roamingDataLocked, isTrue);
      expect(service.tempSession, isNotNull);
      expect(calls.single['enabled'], isTrue);
      expect(calls.single['lockRoamingData'], isTrue);

      // Advance clock and wait for auto-shutdown timer
      now = now.add(const Duration(seconds: 1));
      await Future<void>.delayed(const Duration(milliseconds: 120));

      expect(service.tempSession, isNull);
      expect(calls.length, 2);
      expect(calls.last['enabled'], isFalse);
      expect(service.slotAt(1)?.enabled, isFalse);
    });
  });

  testWidgets('BuiltInPhysicalSimPanel renders without overflow at 360dp @ 1.35x text scale', (tester) async {
    var slotEnabled = false;
    final service = PhysicalSimSlotService(
      isAndroidOverride: true,
      invoker: (method, [args]) async {
        if (method == 'inspectSlots') {
          return <String, dynamic>{
            'ok': true,
            'capabilities': <String, dynamic>{
              'shizukuInstalled': true,
              'shizukuRunning': true,
              'shizukuPermissionGranted': true,
              'canDirectToggle': true,
              'hasReadPhoneState': true,
              'hasReadPhoneNumbers': true,
              'hasReadSms': true,
            },
            'slots': <dynamic>[
              <String, dynamic>{
                'slotIndex': 1,
                'cardPresent': true,
                'enabled': slotEnabled,
                'simState': slotEnabled ? 'LOADED' : 'NOT_READY',
                'subscriptionId': 1,
                'displayName': 'Skinny',
                'simOperatorName': 'Skinny',
                'mcc': '530',
                'mnc': '05',
                'countryIso': 'NZ',
                'iccid': '8964052040001234567',
                'phoneNumber': '+642040001234',
                'privilegeSource': 'shizuku',
              },
            ],
          };
        }
        if (method == 'setSlotEnabled') {
          slotEnabled = args?['enabled'] == true;
          return <String, dynamic>{
            'ok': true,
            'slotIndex': 1,
            'subscriptionId': 1,
            'enabled': slotEnabled,
            'roamingDataLocked': true,
          };
        }
        return null;
      },
    );
    addTearDown(service.dispose);
    await service.refresh();

    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.theme(true),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(1.35),
          ),
          child: child!,
        ),
        home: Scaffold(
          body: BuiltInPhysicalSimPanel(
            slotIndex: 1,
            service: service,
            onRetryEuicc: () {},
            onAboutAram: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Skinny'), findsOneWidget);
    expect(find.textContaining('530-05'), findsOneWidget);
    expect(find.textContaining('+642••••234'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'SimpleDialogContainer preserves TextField focus and EditableText state when IME keyboard animates open',
      (tester) async {
    final focusNode = FocusNode();
    final controller = TextEditingController();
    addTearDown(focusNode.dispose);
    addTearDown(controller.dispose);

    double imeBottom = 0.0;
    late StateSetter setOuterState;

    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.theme(false),
        home: StatefulBuilder(
          builder: (context, setState) {
            setOuterState = setState;
            return MediaQuery(
              data: MediaQuery.of(context).copyWith(
                padding: const EdgeInsets.only(top: 36, bottom: 16),
                viewPadding: const EdgeInsets.only(top: 36, bottom: 16),
                viewInsets: EdgeInsets.only(bottom: imeBottom),
              ),
              child: Scaffold(
                body: SimpleDialogContainer(
                  title: '登记服务绑定',
                  secondaryActionLabel: '取消',
                  primaryActionLabel: '保存',
                  onPrimaryAction: () {},
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(height: 180),
                        TextField(
                          key: const ValueKey('binding_service_input'),
                          focusNode: focusNode,
                          controller: controller,
                        ),
                        const SizedBox(height: 180),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );

    final editableBefore = tester.state<EditableTextState>(find.byType(EditableText));
    await tester.tap(find.byKey(const ValueKey('binding_service_input')));
    await tester.pump();
    expect(focusNode.hasFocus, isTrue);

    // Simulate Android 120Hz WindowInsetsAnimation opening the soft keyboard (0 -> 40 -> 200 -> 330).
    for (final inset in const <double>[12, 64, 196, 330]) {
      setOuterState(() => imeBottom = inset);
      await tester.pump();
      expect(focusNode.hasFocus, isTrue, reason: 'Focus must not drop at IME inset $inset');
      expect(
        identical(tester.state<EditableTextState>(find.byType(EditableText)), editableBefore),
        isTrue,
        reason: 'EditableTextState must NEVER unmount when keyboardInset transitions > 0',
      );
      expect(tester.takeException(), isNull);
    }

    await tester.enterText(find.byKey(const ValueKey('binding_service_input')), 'Telegram');
    await tester.pump();
    expect(controller.text, 'Telegram');
    expect(focusNode.hasFocus, isTrue);
  });
}
