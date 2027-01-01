import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:nlpa2/utils/swallowed_error.dart';

void main() {
  group('Batch 4 architecture, dead-code & observability guards', () {
    test(
      'confirmed zero-reference orphan files are removed from lib/',
      () {
        for (final deadPath in const <String>[
          'lib/main_bletest.dart',
          'lib/services/connectivity_service.dart',
        ]) {
          expect(
            File(deadPath).existsSync(),
            isFalse,
            reason: '$deadPath is unreferenced dead code and must be removed',
          );
        }
      },
    );

    test(
      'core telecom, hardware, and vault modules contain zero silent bare catch (_) {} blocks and logSwallowed redacts secrets',
      () {
        const coreModules = <String>[
          'lib/vowifi/omapi_apdu_bridge.dart',
          'lib/adapter/qrtr/qrtr_reader_adapter.dart',
          'lib/logic/profile_manager.dart',
          'lib/vowifi/vowifi_service.dart',
          'lib/services/vowifi_sim_service.dart',
          'lib/services/remote_profile_controller.dart',
          'lib/services/card_ledger_service.dart',
          'lib/services/database_transfer_service.dart',
          'lib/settings/app_settings.dart',
          'lib/services/proxy_linkage_service.dart',
        ];
        final bareCatchRe = RegExp(
          r'^[^/\n]*\bcatch\s*\([^)]*\)\s*\{\s*(?://[^\n]*\s*)*\}',
          multiLine: true,
        );
        final silentReturnRawRe = RegExp(
          r'catch\s*\([^)]*\)\s*\{\s*return\s+rawBytes;\s*\}',
          multiLine: true,
        );
        final badOpLabelRe = RegExp(
          r"logSwallowed(?:Error)?\([^,]+,\s*'(?:Function|close)'",
        );
        for (final path in coreModules) {
          final src = File(path).readAsStringSync();
          expect(
            bareCatchRe.hasMatch(src),
            isFalse,
            reason:
                '$path still contains a silent bare or comment-only `catch (...) {}` block; use redacted `logSwallowed` instead',
          );
          expect(
            silentReturnRawRe.hasMatch(src),
            isFalse,
            reason:
                '$path swallows snapshot export error before returning rawBytes without `logSwallowed`',
          );
          expect(
            badOpLabelRe.hasMatch(src),
            isFalse,
            reason:
                '$path contains misattributed `Function` or `close` operation label in `logSwallowed`',
          );
        }

        // Verify logSwallowed / logSwallowedError redacts Telegram Bot tokens & LPA activation codes
        final records = <LogRecord>[];
        final prevLevel = Logger.root.level;
        Logger.root.level = Level.INFO;
        final sub = Logger.root.onRecord.listen(records.add);
        addTearDown(() async {
          await sub.cancel();
          Logger.root.level = prevLevel;
        });

        final testLogger = Logger('SwallowedErrorGuardTest');
        logSwallowed(
          testLogger,
          'sendTelegramProbe',
          Exception(
            'POST https://api.telegram.org/bot123456789:AAHsecretBotTokenValue1234567890/sendMessage failed for LPA:1\$rsp.example.com\$SECRET-MATCH-999',
          ),
        );

        final matching = records
            .where((r) => r.loggerName == 'SwallowedErrorGuardTest')
            .toList();
        expect(matching, hasLength(1));
        final msg = matching.single.message;
        expect(msg, contains('sendTelegramProbe failed'));
        expect(msg, isNot(contains('AAHsecretBotTokenValue1234567890')));
        expect(msg, isNot(contains('SECRET-MATCH-999')));
      },
    );

    test(
      'RemoteGatewayService is decomposed into 7 focused modules each <= 3200 lines',
      () {
        const expectedModules = <String>[
          'lib/services/remote_gateway_service.dart',
          'lib/services/remote_gateway_http_routes.dart',
          'lib/services/remote_gateway_models.dart',
          'lib/services/remote_gateway_dashboard.dart',
          'lib/services/remote_gateway_linkage_and_guard.dart',
          'lib/services/remote_gateway_telegram_panels.dart',
          'lib/services/remote_gateway_telegram_transport.dart',
        ];
        for (final relPath in expectedModules) {
          final file = File(relPath);
          expect(
            file.existsSync(),
            isTrue,
            reason: 'Expected gateway domain module $relPath to exist',
          );
          final lineCount = file.readAsLinesSync().length;
          expect(
            lineCount,
            lessThanOrEqualTo(3200),
            reason: '$relPath has $lineCount lines (> 3200-line cohesion cap)',
          );
        }
      },
    );

    test(
      'ProfilesScreen is decomposed into 5 focused modules each <= 3200 lines with zero silent bare catches',
      () {
        const expectedModules = <String>[
          'lib/pages/profiles_screen.dart',
          'lib/pages/profiles_screen_reader_and_sync.dart',
          'lib/pages/profiles_screen_card_ops.dart',
          'lib/pages/profiles_screen_menus_and_dialogs.dart',
          'lib/widgets/profiles_screen/profile_search_and_identity_widgets.dart',
        ];
        final bareCatchRe = RegExp(
          r'^[^/\n]*\bcatch\s*\([^)]*\)\s*\{\s*(?://[^\n]*\s*)*\}',
          multiLine: true,
        );
        final genericNumberedOpRe = RegExp(r"ProfilesScreen\.\w+#\d+");
        for (final relPath in expectedModules) {
          final file = File(relPath);
          expect(
            file.existsSync(),
            isTrue,
            reason: 'Expected ProfilesScreen domain module $relPath to exist',
          );
          final src = file.readAsStringSync();
          final lineCount = const LineSplitter().convert(src).length;
          expect(
            lineCount,
            lessThanOrEqualTo(3200),
            reason: '$relPath has $lineCount lines (> 3200-line cohesion cap)',
          );
          expect(
            bareCatchRe.hasMatch(src),
            isFalse,
            reason:
                '$relPath contains a silent bare or comment-only `catch (...) {}` block; use redacted `logSwallowed` instead',
          );
          expect(
            genericNumberedOpRe.hasMatch(src),
            isFalse,
            reason:
                '$relPath uses generic `#N` placeholder label instead of actual method name in `logSwallowed`',
          );
        }
      },
    );

    test(
      'all 10 L10n ARB files have 100% key and {placeholder} parity with app_en.arb (0 missing, 0 extra, 0 duplicates)',
      () {
        List<String> topLevelKeys(File file) {
          final keys = <String>[];
          var depth = 0;
          final keyRe = RegExp(r'^"([^"]+)"\s*:');
          for (final rawLine in file.readAsLinesSync()) {
            final line = rawLine.trim();
            final m = keyRe.firstMatch(line);
            if (m != null && depth == 1) {
              keys.add(m.group(1)!);
            }
            for (final ch in line.codeUnits) {
              if (ch == 0x7B) depth++;
              if (ch == 0x7D) depth--;
            }
          }
          return keys;
        }

        Set<String> extractPlaceholders(String value) => RegExp(
          r'\{([A-Za-z0-9_]+)\}',
        ).allMatches(value).map((m) => m.group(1)!).toSet();

        final templateFile = File('l10n/app_en.arb');
        final templateMap =
            jsonDecode(templateFile.readAsStringSync()) as Map<String, Object?>;
        final templateTopKeys = topLevelKeys(templateFile);
        expect(
          templateTopKeys.length,
          equals(templateTopKeys.toSet().length),
          reason: 'app_en.arb must not contain duplicate top-level keys',
        );
        final templateMessageKeys = templateMap.keys
            .where((k) => !k.startsWith('@'))
            .toSet();
        expect(templateMessageKeys.length, greaterThanOrEqualTo(1079));

        const localeFiles = <String>[
          'l10n/app_de.arb',
          'l10n/app_es.arb',
          'l10n/app_fr.arb',
          'l10n/app_it.arb',
          'l10n/app_ja.arb',
          'l10n/app_ko.arb',
          'l10n/app_ru.arb',
          'l10n/app_zh.arb',
          'l10n/app_zh-TW.arb',
        ];

        for (final relPath in localeFiles) {
          final file = File(relPath);
          expect(file.existsSync(), isTrue, reason: '$relPath must exist');
          final rawKeys = topLevelKeys(file);
          final seen = <String>{};
          final duplicates = <String>[];
          for (final k in rawKeys) {
            if (!seen.add(k)) duplicates.add(k);
          }
          expect(
            duplicates,
            isEmpty,
            reason: '$relPath has duplicate top-level keys: $duplicates',
          );

          final map =
              jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
          final msgKeys = map.keys.where((k) => !k.startsWith('@')).toSet();
          final missing = templateMessageKeys.difference(msgKeys);
          final extra = msgKeys.difference(templateMessageKeys);
          expect(
            missing,
            isEmpty,
            reason:
                '$relPath is missing ${missing.length} keys from app_en.arb (first 5: ${missing.take(5).toList()})',
          );
          expect(
            extra,
            isEmpty,
            reason:
                '$relPath has ${extra.length} extra orphan keys not in app_en.arb: $extra',
          );

          for (final key in templateMessageKeys) {
            final enText = '${templateMap[key]}';
            final locText = '${map[key] ?? ''}';
            expect(
              locText.trim(),
              isNotEmpty,
              reason: '$relPath key "$key" must not be empty',
            );
            expect(
              extractPlaceholders(locText),
              equals(extractPlaceholders(enText)),
              reason:
                  '$relPath key "$key" placeholders must match app_en.arb ($enText vs $locText)',
            );
          }
        }
      },
    );

    test(
      'bilingual README.md and README.zh-CN.md preserve **** redaction placeholders, language switcher, and document full 8-channel verification commands alongside CONTEXT.md seams',
      () {
        final readmeEn = File('README.md').readAsStringSync();
        final readmeZh = File('README.zh-CN.md').readAsStringSync();
        final contextMd = File('CONTEXT.md').readAsStringSync();

        expect(readmeEn, contains('<a href="README.zh-CN.md">简体中文</a>'));
        expect(readmeZh, contains('<a href="README.md">English</a>'));

        for (final entry in <String, String>{
          'README.md': readmeEn,
          'README.zh-CN.md': readmeZh,
        }.entries) {
          final name = entry.key;
          final body = entry.value;
          // Mandatory redaction guards
          expect(
            body,
            contains('io.github.****.esimroampilot.multi'),
            reason: '$name must keep redacted package ID placeholder',
          );
          expect(
            body,
            contains('https://****'),
            reason: '$name must keep redacted Worker URL placeholder',
          );
          expect(
            body,
            isNot(contains('io.github.wangskaa.esimroampilot')),
            reason: '$name must never leak unredacted package ID',
          );

          // Full 8-channel verification commands & CONTEXT.md reference
          for (final requiredToken in const <String>[
            'dart analyze',
            'flutter test --concurrency=1',
            'python scripts/check_l10n.py',
            ':app:testMReleaseUnitTest',
            'mobilecore',
            'tools/esim-hub',
            'node --test',
            'test_release',
            'CONTEXT.md',
          ]) {
            expect(
              body,
              contains(requiredToken),
              reason:
                  '$name must document verification gate / reference "$requiredToken"',
            );
          }
        }

        // CONTEXT.md must document the deepened RemoteGatewayService & ProfilesScreen module seams
        for (final seamToken in const <String>[
          'remote_gateway_models.dart',
          'remote_gateway_http_routes.dart',
          'remote_gateway_dashboard.dart',
          'remote_gateway_linkage_and_guard.dart',
          'remote_gateway_telegram_panels.dart',
          'remote_gateway_telegram_transport.dart',
          'profiles_screen_reader_and_sync.dart',
          'profiles_screen_card_ops.dart',
          'profiles_screen_menus_and_dialogs.dart',
          'profile_search_and_identity_widgets.dart',
          '5-Surface OTP Parity',
        ]) {
          expect(
            contextMd,
            contains(seamToken),
            reason: 'CONTEXT.md must document architectural seam "$seamToken"',
          );
        }
      },
    );
  });
}
