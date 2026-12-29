import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nlpa2/main.dart';
import 'package:nlpa2/services/nbridge_service.dart';
import 'package:nlpa2/services/secure_vault_service.dart';
import 'package:nlpa2/settings/app_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeVault extends SecureVaultService {
  const _FakeVault();

  @override
  Future<String> protect(String plaintext) async => 'enc:v1:$plaintext';

  @override
  Future<String> unprotect(String stored) async =>
      stored.startsWith('enc:v1:') ? stored.substring(7) : stored;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Headless & fault-isolated startup (N1 & N2)', () {
    test(
      'runPostStartupServices runs without frame pumping and always invokes resumeGateway even when earlier stages throw',
      () async {
        final order = <String>[];
        var resumed = false;

        // Schedule via Timer.run (headless: zero tester.pumpWidget / frames!)
        final done = Completer<void>();
        Timer.run(() {
          runPostStartupServices(
            initDatabase: () async {
              order.add('db');
              throw StateError('simulated db failure');
            },
            deferredSettingsInit: () async {
              order.add('deferred');
              throw PlatformException(code: 'ERR', message: 'probe failed');
            },
            notificationInit: () async {
              order.add('notif');
              throw Exception('notification plugin unavailable');
            },
            runMigration: () async {
              order.add('migration');
              throw Exception('migration failed');
            },
            resumeGateway: () async {
              order.add('gateway');
              resumed = true;
            },
          ).whenComplete(done.complete);
        });

        await done.future.timeout(const Duration(seconds: 2));
        expect(resumed, isTrue);
        expect(order.first, 'db');
        expect(order.last, 'gateway');
        expect(
          order,
          containsAll(<String>['deferred', 'notif', 'migration', 'gateway']),
        );
      },
    );

    test(
      'AppSettings.ensureDeferredInit retains Keystore secrets when NBridge channel throws PlatformException',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() {
          debugDefaultTargetPlatformOverride = null;
          TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(
                const MethodChannel('ee.nekoko.nbridge_plugin'),
                null,
              );
        });

        NBridgeService.resetCachesForTesting();
        TestDefaultBinaryMessengerBinding
            .instance
            .defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('ee.nekoko.nbridge_plugin'),
              (call) async {
                throw PlatformException(
                  code: 'ERROR',
                  message: 'Simulated NBridge probe failure on ${call.method}',
                );
              },
            );

        SharedPreferences.setMockInitialValues({
          'remoCardPassword': 'enc:v1:my-secret-pass',
          'proxySecret': 'enc:v1:my-clash-secret',
        });

        final settings = AppSettings();
        settings.debugSetSecureVault(const _FakeVault());

        await settings.initEssential();
        await settings.ensureDeferredInit();

        // Even though NBridge threw PlatformException, Keystore secrets still
        // loaded and deferred init completed cleanly without sticking in retry.
        expect(settings.remoCardPassword, 'my-secret-pass');
        expect(settings.proxySecret, 'my-clash-secret');
        expect(settings.nbridgeProviderAvailable, isFalse);
        expect(settings.rootDetected, isFalse);
      },
    );
  });
}
