import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nlpa2/services/database_transfer_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory temporaryDirectory;
  late Database source;
  late Database target;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    temporaryDirectory = await Directory.systemTemp.createTemp(
      'nekokolpa2_database_transfer_',
    );
    source = await databaseFactoryFfi.openDatabase(
      '${temporaryDirectory.path}/source.db',
    );
    target = await databaseFactoryFfi.openDatabase(
      '${temporaryDirectory.path}/target.db',
    );
  });

  tearDown(() async {
    await source.close();
    await target.close();
    await temporaryDirectory.delete(recursive: true);
  });

  test('creates a standalone SQLite snapshot with committed rows', () async {
    await source.execute('''
      CREATE TABLE remote_servers (
        url TEXT PRIMARY KEY,
        lastConnected INTEGER
      )
    ''');
    await source.insert('remote_servers', {
      'url': 'https://example.test',
      'lastConnected': 42,
    });

    final snapshot = await DatabaseTransferService.createSnapshot(source);

    expect(ascii.decode(snapshot.sublist(0, 16)), 'SQLite format 3\u0000');
    final exportedPath = '${temporaryDirectory.path}/exported.db';
    await File(exportedPath).writeAsBytes(snapshot, flush: true);
    final exported = await databaseFactoryFfi.openDatabase(
      exportedPath,
      options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
    );
    addTearDown(exported.close);
    expect(await exported.query('remote_servers'), [
      {'url': 'https://example.test', 'lastConnected': 42},
    ]);
  });

  test('merges supported rows and replaces matching primary keys', () async {
    await _createRemoteServersTable(source);
    await _createRemoteServersTable(target);
    await source.insert('remote_servers', {
      'url': 'https://replace.test',
      'lastConnected': 2,
    });
    await source.insert('remote_servers', {
      'url': 'https://new.test',
      'lastConnected': 3,
    });
    await target.insert('remote_servers', {
      'url': 'https://replace.test',
      'lastConnected': 1,
    });
    await target.insert('remote_servers', {
      'url': 'https://keep.test',
      'lastConnected': 4,
    });

    final importedRows = await DatabaseTransferService.merge(
      source: source,
      target: target,
    );

    expect(importedRows, 2);
    expect(await target.query('remote_servers', orderBy: 'url'), [
      {'url': 'https://keep.test', 'lastConnected': 4},
      {'url': 'https://new.test', 'lastConnected': 3},
      {'url': 'https://replace.test', 'lastConnected': 2},
    ]);
  });

  test('accepts older schemas and ignores unknown source columns', () async {
    await source.execute('''
      CREATE TABLE profile_metadata (
        iccid TEXT PRIMARY KEY,
        nickname TEXT,
        futureColumn TEXT
      )
    ''');
    await target.execute('''
      CREATE TABLE profile_metadata (
        iccid TEXT PRIMARY KEY,
        nickname TEXT
      )
    ''');
    await source.insert('profile_metadata', {
      'iccid': '8901000000000000001',
      'nickname': 'Imported',
      'futureColumn': 'not-in-target',
    });

    await DatabaseTransferService.merge(source: source, target: target);

    expect(await target.query('profile_metadata'), [
      {'iccid': '8901000000000000001', 'nickname': 'Imported'},
    ]);
  });

  test(
    'backup imports preserve receipts after visible history was deleted',
    () async {
      for (final database in [source, target]) {
        await database.execute('''CREATE TABLE notification_delivery_receipts (
        eid TEXT, seqNumber INTEGER, iccid TEXT, contentHash TEXT,
        PRIMARY KEY(eid, seqNumber, iccid))''');
      }
      const receipt = {
        'eid': 'test-card',
        'seqNumber': 42,
        'iccid': 'test-profile',
        'contentHash': 'payload-sha256',
      };
      await source.insert('notification_delivery_receipts', receipt);
      expect(
        await DatabaseTransferService.merge(source: source, target: target),
        1,
      );
      expect(await target.query('notification_delivery_receipts'), [receipt]);
    },
  );

  test('rejects SQLite files without supported NekokoLPA2 tables', () async {
    await source.execute('CREATE TABLE unrelated (value TEXT)');

    await expectLater(
      DatabaseTransferService.merge(source: source, target: target),
      throwsA(isA<FormatException>()),
    );
  });

  test('rolls back every row when a merge fails', () async {
    await _createRemoteServersTable(source);
    await target.execute('''
      CREATE TABLE remote_servers (
        url TEXT PRIMARY KEY,
        lastConnected INTEGER NOT NULL CHECK(lastConnected >= 0)
      )
    ''');
    await source.insert('remote_servers', {
      'url': 'https://first.test',
      'lastConnected': 1,
    });
    await source.insert('remote_servers', {
      'url': 'https://invalid.test',
      'lastConnected': -1,
    });

    await expectLater(
      DatabaseTransferService.merge(source: source, target: target),
      throwsA(isA<DatabaseException>()),
    );
    expect(await target.query('remote_servers'), isEmpty);
  });

  test('merges dormant vault, keep-alive ledger, bindings, and VoWiFi SMS into fresh DB', () async {
    await source.execute('''
      CREATE TABLE dormant_esim_vault (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        nickname TEXT NOT NULL,
        lpa_code TEXT NOT NULL,
        smdp_address TEXT NOT NULL,
        matching_id TEXT NOT NULL,
        created_at_ms INTEGER NOT NULL,
        updated_at_ms INTEGER NOT NULL
      )
    ''');
    await source.execute('''
      CREATE TABLE profile_ledger (
        iccid TEXT PRIMARY KEY,
        display_label TEXT,
        currency TEXT NOT NULL DEFAULT 'GBP',
        updated_at_ms INTEGER NOT NULL
      )
    ''');
    await source.execute('''
      CREATE TABLE bound_services (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        iccid TEXT NOT NULL,
        service_name TEXT NOT NULL,
        created_at_ms INTEGER NOT NULL,
        updated_at_ms INTEGER NOT NULL
      )
    ''');
    await source.insert('dormant_esim_vault', {
      'nickname': 'UK VOXI Spare',
      'lpa_code': 'LPA:1\$rsp.vodafone.co.uk\$VOXI-1',
      'smdp_address': 'rsp.vodafone.co.uk',
      'matching_id': 'VOXI-1',
      'created_at_ms': 100,
      'updated_at_ms': 100,
    });
    await source.insert('profile_ledger', {
      'iccid': '8944150000000000001',
      'display_label': 'VOXI Main',
      'currency': 'GBP',
      'updated_at_ms': 100,
    });
    await source.insert('bound_services', {
      'iccid': '8944150000000000001',
      'service_name': 'Telegram',
      'created_at_ms': 100,
      'updated_at_ms': 100,
    });

    final imported = await DatabaseTransferService.merge(
      source: source,
      target: target,
    );
    expect(imported, 3);
    expect(await target.query('dormant_esim_vault'), hasLength(1));
    expect(await target.query('profile_ledger'), hasLength(1));
    expect(await target.query('bound_services'), hasLength(1));
  });
}

Future<void> _createRemoteServersTable(Database database) {
  return database.execute('''
    CREATE TABLE remote_servers (
      url TEXT PRIMARY KEY,
      lastConnected INTEGER
    )
  ''');
}
