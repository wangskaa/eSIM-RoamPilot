import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:nlpa2/services/log_buffer.dart';
import 'package:nlpa2/services/storage_maintenance_service.dart';
import 'package:nlpa2/vowifi/vowifi_log_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  test(
    'StorageMaintenanceService prunes tombstones/caches and VACUUMs DB without touching user data',
    () async {
      final workDir = await Directory.systemTemp.createTemp('esim_maint_test_');
      addTearDown(() async {
        if (await workDir.exists()) {
          await workDir.delete(recursive: true);
        }
      });

      final dbFile = File('${workDir.path}/test.db');
      final tempCacheDir = Directory('${workDir.path}/cache')..createSync();
      final oldTemp = File('${tempCacheDir.path}/old_picker.png')
        ..writeAsBytesSync(List<int>.filled(8192, 0x42));
      oldTemp.setLastModifiedSync(
        DateTime.now().subtract(const Duration(hours: 30)),
      );
      final freshTemp = File('${tempCacheDir.path}/fresh_img.png')
        ..writeAsBytesSync(List<int>.filled(4096, 0x24));

      final db = await databaseFactoryFfi.openDatabase(dbFile.path);
      addTearDown(db.close);

      // Seed both user-critical tables and cache/tombstone tables.
      await db.execute(
        'CREATE TABLE profile_metadata (iccid TEXT PRIMARY KEY, nickname TEXT)',
      );
      await db.execute(
        'CREATE TABLE dormant_esim_vault (id INTEGER PRIMARY KEY, nickname TEXT, lpa_code TEXT)',
      );
      await db.execute(
        'CREATE TABLE profile_ledger (iccid TEXT PRIMARY KEY, display_label TEXT)',
      );
      await db.execute(
        'CREATE TABLE operator_icons (mcc TEXT, mnc TEXT, image TEXT)',
      );
      await db.execute(
        'CREATE TABLE card_status_cache (iccid TEXT PRIMARY KEY, data TEXT, expiry INTEGER)',
      );
      await db.execute('''
        CREATE TABLE vowifi_messages (
          id INTEGER PRIMARY KEY,
          line_key TEXT,
          peer TEXT,
          content TEXT,
          deleted INTEGER DEFAULT 0
        )
      ''');
      await db.execute('''
        CREATE TABLE vowifi_sms_groups (
          id INTEGER PRIMARY KEY,
          message_row_id INTEGER
        )
      ''');
      await db.execute('''
        CREATE TABLE vowifi_sms_parts (
          group_id INTEGER,
          sequence INTEGER,
          content TEXT
        )
      ''');
      await db.execute('''
        CREATE TABLE vowifi_calls (
          id INTEGER PRIMARY KEY,
          line_key TEXT,
          peer TEXT,
          deleted INTEGER DEFAULT 0
        )
      ''');

      await db.insert('profile_metadata', {
        'iccid': '8944150001',
        'nickname': 'My VOXI',
      });
      await db.insert('dormant_esim_vault', {
        'id': 1,
        'nickname': 'Backup LPA',
        'lpa_code': 'LPA:1\$rsp\$abc',
      });
      await db.insert('profile_ledger', {
        'iccid': '8944150001',
        'display_label': 'My VOXI',
      });

      // Big icon cache blob (~120 KB) so VACUUM physically shrinks the DB file.
      await db.insert('operator_icons', {
        'mcc': '234',
        'mnc': '15',
        'image': 'A' * (120 * 1024),
      });
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      await db.insert('card_status_cache', {
        'iccid': 'expired-card',
        'data': '{}',
        'expiry': nowMs - 10000,
      });
      await db.insert('card_status_cache', {
        'iccid': 'fresh-card',
        'data': '{}',
        'expiry': nowMs + 600000,
      });

      // 1 active SMS, 1 soft-deleted SMS with multipart group/part, 1 soft-deleted call.
      await db.insert('vowifi_messages', {
        'id': 1,
        'line_key': '8944150001',
        'peer': 'VOXI',
        'content': 'Keep me!',
        'deleted': 0,
      });
      await db.insert('vowifi_messages', {
        'id': 2,
        'line_key': '8944150001',
        'peer': 'Spam',
        'content': 'Deleted tombstone',
        'deleted': 1,
      });
      await db.insert('vowifi_sms_groups', {'id': 10, 'message_row_id': 2});
      await db.insert('vowifi_sms_parts', {
        'group_id': 10,
        'sequence': 1,
        'content': 'part1',
      });
      await db.insert('vowifi_calls', {
        'id': 1,
        'line_key': '8944150001',
        'peer': '+44123',
        'deleted': 1,
      });

      final voLogs = VoWifiLogStore.isolated();
      voLogs.add('TEST', 'vo log line');
      LogBuffer().init();
      Logger('MaintTest').info('app log line');

      final service = StorageMaintenanceService(
        openDatabase: () async => db,
        getTempDir: () async => tempCacheDir,
        voWifiLogStore: voLogs,
      );

      final before = await service.inspect();
      expect(before.cachedIconCount, 1);
      expect(before.cachedStatusCount, 2);
      expect(before.softDeletedRecordCount, 2);
      expect(before.tempCacheBytes, 8192 + 4096);

      // 1. Startup auto-prune cleans expired status, >24h temp file, and deleted=1 tombstones.
      await service.runStartupAutoPrune();
      expect(await oldTemp.exists(), isFalse);
      expect(await freshTemp.exists(), isTrue);
      expect(await db.query('vowifi_sms_groups'), isEmpty);
      expect(await db.query('vowifi_sms_parts'), isEmpty);
      expect((await db.query('card_status_cache')).length, 1);

      // 2. Full manual cleanup clears remaining caches, logs, and VACUUMs DB smaller.
      final dbSizeBeforeVacuum = await dbFile.length();
      final result = await service.clean();
      final dbSizeAfterVacuum = await dbFile.length();

      expect(result.reclaimedBytes, greaterThan(0));
      expect(dbSizeAfterVacuum, lessThan(dbSizeBeforeVacuum));
      expect(voLogs.entries, isEmpty);
      expect(await freshTemp.exists(), isFalse);
      expect(await db.query('operator_icons'), isEmpty);
      expect(await db.query('card_status_cache'), isEmpty);

      // User data MUST remain 100% untouched!
      expect((await db.query('profile_metadata')).single['nickname'], 'My VOXI');
      expect((await db.query('dormant_esim_vault')).single['nickname'], 'Backup LPA');
      expect((await db.query('profile_ledger')).single['display_label'], 'My VOXI');
      expect((await db.query('vowifi_messages')).single['content'], 'Keep me!');
    },
  );
}
