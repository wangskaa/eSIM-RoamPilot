import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:nlpa2/services/card_vault_service.dart';
import 'package:nlpa2/services/database_transfer_service.dart';
import 'package:nlpa2/services/secure_vault_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('ee.nekoko.secure_vault');
  var keystoreBroken = false;
  var keyTag = 'devA';

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() {
    keystoreBroken = false;
    keyTag = 'devA';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'encrypt':
          if (keystoreBroken) {
            throw PlatformException(code: 'KEYSTORE_ERR', message: 'broken');
          }
          final plain = (call.arguments as Map)['plaintext'] as String;
          final b64 = base64Encode(utf8.encode(plain));
          return 'enc:v1:$keyTag:$b64';
        case 'decrypt':
          if (keystoreBroken) {
            throw PlatformException(code: 'KEYSTORE_ERR', message: 'broken');
          }
          final cipher = (call.arguments as Map)['ciphertext'] as String;
          final prefix = 'enc:v1:$keyTag:';
          if (!cipher.startsWith(prefix)) {
            throw PlatformException(
              code: 'WRONG_KEY',
              message: 'wrong device keystore',
            );
          }
          final b64 = cipher.substring(prefix.length);
          return utf8.decode(base64Decode(b64));
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test(
    'encrypts matching_id at rest in SQLite while reading both encrypted and legacy plaintext rows',
    () async {
      final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      addTearDown(db.close);

      final vault = CardVaultService.withDatabase(
        () async => db,
        crypto: const SecureVaultService(forceNative: true),
      );

      final now = DateTime(2027, 1, 1).millisecondsSinceEpoch;
      final added = await vault.addEntry(
        DormantEsimEntry(
          nickname: 'Truphone Spare',
          lpaCode: 'LPA:1\$rsp.truphone.com\$SECRET-MATCH-001',
          smdpAddress: 'rsp.truphone.com',
          matchingId: 'SECRET-MATCH-001',
          confirmationCode: '9988',
          createdAtMs: now,
          updatedAtMs: now,
        ),
      );

      final rawRows = await db.query(
        'dormant_esim_vault',
        where: 'id = ?',
        whereArgs: [added.id],
      );
      expect(rawRows, hasLength(1));
      final raw = rawRows.single;
      expect(raw['lpa_code'] as String, startsWith('enc:v1:devA:'));
      expect(raw['matching_id'] as String, startsWith('enc:v1:devA:'));
      expect(raw['confirmation_code'] as String, startsWith('enc:v1:devA:'));
      expect(raw['matching_id'] as String, isNot(contains('SECRET-MATCH-001')));

      // Legacy row from pre-hardening schema where matching_id was plaintext
      // and lpa_code came from another device's unreadable keystore.
      await db.insert('dormant_esim_vault', {
        'nickname': 'Legacy Plain MatchingId',
        'lpa_code': 'enc:v1:otherDevice:AAAA',
        'smdp_address': 'smdp.io',
        'matching_id': 'LEGACY-PLAIN-777',
        'smdp_oid': null,
        'confirmation_code': null,
        'currency': 'USD',
        'status': 'dormant',
        'created_at_ms': now - 1000,
        'updated_at_ms': now - 1000,
      });

      final entries = await vault.listEntries();
      expect(entries, hasLength(2));
      final modern = entries.firstWhere((e) => e.nickname == 'Truphone Spare');
      expect(modern.matchingId, 'SECRET-MATCH-001');
      expect(modern.lpaCode, 'LPA:1\$rsp.truphone.com\$SECRET-MATCH-001');
      expect(modern.confirmationCode, '9988');

      final legacy = entries.firstWhere(
        (e) => e.nickname == 'Legacy Plain MatchingId',
      );
      expect(legacy.matchingId, 'LEGACY-PLAIN-777');
      expect(legacy.lpaCode, 'LPA:1\$smdp.io\$LEGACY-PLAIN-777');
    },
  );

  test(
    'never leaks raw enc:v1: ciphertext in lpaCode, matchingId, or logs when Keystore decryption fails',
    () async {
      final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      addTearDown(db.close);

      final vault = CardVaultService.withDatabase(
        () async => db,
        crypto: const SecureVaultService(forceNative: true),
      );
      final now = DateTime(2027, 1, 1).millisecondsSinceEpoch;
      await vault.addEntry(
        DormantEsimEntry(
          nickname: 'Encrypted Full Card',
          lpaCode: 'LPA:1\$rsp.truphone.com\$SECRET-MATCH-002',
          smdpAddress: 'rsp.truphone.com',
          matchingId: 'SECRET-MATCH-002',
          confirmationCode: '4321',
          createdAtMs: now,
          updatedAtMs: now,
        ),
      );
      await db.insert('dormant_esim_vault', {
        'nickname': 'Encrypted Blank Components',
        'lpa_code': 'enc:v1:devA:U0VDUkVUX0xQQV9PTEQ=',
        'smdp_address': '',
        'matching_id': '',
        'currency': 'USD',
        'status': 'dormant',
        'created_at_ms': now - 500,
        'updated_at_ms': now - 500,
      });

      final logs = <LogRecord>[];
      final oldLevel = Logger.root.level;
      Logger.root.level = Level.ALL;
      final sub = Logger.root.onRecord.listen(logs.add);
      addTearDown(() async {
        await sub.cancel();
        Logger.root.level = oldLevel;
      });

      keystoreBroken = true;
      final entries = await vault.listEntries();
      expect(entries, hasLength(2));

      for (final entry in entries) {
        expect(entry.lpaCode, isEmpty);
        expect(entry.lpaCode, isNot(startsWith('enc:v1:')));
        expect(entry.matchingId, isEmpty);
        expect(entry.matchingId, isNot(startsWith('enc:v1:')));
        expect(entry.confirmationCode, isNull);
      }

      expect(
        logs.any((r) => r.level >= Level.WARNING),
        isTrue,
        reason: 'Must emit a redacted warning when Keystore decryption fails',
      );
      for (final record in logs) {
        expect(record.message, isNot(contains('enc:v1:devA:')));
      }
    },
  );

  test(
    'DatabaseTransferService decrypts matching_id on portable snapshot export',
    () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'roampilot_vault_portability_',
      );
      addTearDown(() => tempDir.delete(recursive: true));

      final sourceDb = await databaseFactoryFfi.openDatabase(
        '${tempDir.path}/source.db',
      );
      addTearDown(sourceDb.close);

      final vault = CardVaultService.withDatabase(
        () async => sourceDb,
        crypto: const SecureVaultService(forceNative: true),
      );
      final now = DateTime(2027, 1, 1).millisecondsSinceEpoch;
      await vault.addEntry(
        DormantEsimEntry(
          nickname: 'Portable Card',
          lpaCode: 'LPA:1\$rsp.example.com\$PORT-MATCH-888',
          smdpAddress: 'rsp.example.com',
          matchingId: 'PORT-MATCH-888',
          confirmationCode: '7766',
          createdAtMs: now,
          updatedAtMs: now,
        ),
      );

      final snapshotBytes = await DatabaseTransferService.createSnapshot(
        sourceDb,
      );
      final snapPath = '${tempDir.path}/exported_snap.db';
      await File(snapPath).writeAsBytes(snapshotBytes, flush: true);

      final exportedDb = await databaseFactoryFfi.openDatabase(
        snapPath,
        options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
      );
      addTearDown(exportedDb.close);

      final exportedRows = await exportedDb.query('dormant_esim_vault');
      expect(exportedRows, hasLength(1));
      expect(
        exportedRows.single['lpa_code'],
        'LPA:1\$rsp.example.com\$PORT-MATCH-888',
      );
      expect(exportedRows.single['matching_id'], 'PORT-MATCH-888');
      expect(exportedRows.single['confirmation_code'], '7766');

      // Merging onto destination device B re-encrypts lpa_code, matching_id,
      // and confirmation_code with device B's Keystore key.
      keyTag = 'devB';
      final targetDb = await databaseFactoryFfi.openDatabase(
        '${tempDir.path}/target_devB.db',
      );
      addTearDown(targetDb.close);

      final merged = await DatabaseTransferService.merge(
        source: exportedDb,
        target: targetDb,
        vault: const SecureVaultService(forceNative: true),
      );
      expect(merged, 1);

      final targetRows = await targetDb.query('dormant_esim_vault');
      expect(targetRows, hasLength(1));
      expect(targetRows.single['lpa_code'] as String, startsWith('enc:v1:devB:'));
      expect(
        targetRows.single['matching_id'] as String,
        startsWith('enc:v1:devB:'),
      );
      expect(
        targetRows.single['confirmation_code'] as String,
        startsWith('enc:v1:devB:'),
      );

      // Fallback WAL-checkpoint export path (SQLite < 3.27 / restricted fs)
      // must ALSO decrypt vault fields for portability.
      keyTag = 'devA';
      final walSnapBytes = await DatabaseTransferService.createSnapshot(
        sourceDb,
        vault: const SecureVaultService(forceNative: true),
        forceWalFallback: true,
      );
      final walSnapPath = '${tempDir.path}/exported_wal_snap.db';
      await File(walSnapPath).writeAsBytes(walSnapBytes, flush: true);
      final walExportedDb = await databaseFactoryFfi.openDatabase(
        walSnapPath,
        options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
      );
      addTearDown(walExportedDb.close);
      final walRows = await walExportedDb.query('dormant_esim_vault');
      expect(walRows, hasLength(1));
      expect(
        walRows.single['lpa_code'],
        'LPA:1\$rsp.example.com\$PORT-MATCH-888',
      );
      expect(walRows.single['matching_id'], 'PORT-MATCH-888');
      expect(walRows.single['confirmation_code'], '7766');
    },
  );
}
