import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import 'secure_vault_service.dart';

/// Creates portable SQLite backups and merges them into the app database.
///
/// File pickers on mobile expose documents through scoped providers rather
/// than ordinary writable paths. Keeping the SQLite work here lets the UI
/// pass complete database bytes to and from those providers.
class DatabaseTransferService {
  static const supportedTables = <String>[
    'notifications',
    'notification_delivery_receipts',
    'profile_storage',
    'profile_metadata',
    'profile_msisdn',
    'operator_icons',
    'card_status_cache',
    'remote_servers',
    'scheduled_notifications',
    'dormant_esim_vault',
    'profile_ledger',
    'bound_services',
    'binding_history',
    'vowifi_messages',
    'vowifi_calls',
  ];

  /// Returns a consistent copy of the live SQLite database.
  static Future<Uint8List> createSnapshot(Database database) async {
    if (kIsWeb) {
      throw UnsupportedError('Database file export is not supported on web.');
    }

    // Prefer atomic VACUUM INTO (SQLite >= 3.27) so concurrent writes cannot
    // race between WAL checkpoint and file read. Fall back to checkpoint +
    // exclusive read on older Android 9 (SQLite 3.22) devices or if temp
    // snapshot creation fails on restricted filesystems.
    Directory? tempDir;
    try {
      final dbParent = File(database.path).parent;
      final baseTempDir =
          await dbParent.exists() ? dbParent : Directory.systemTemp;
      tempDir = await baseTempDir.createTemp('esim_roampilot_snap_');
      final snapshotFile = File('${tempDir.path}/snapshot.db');
      final escapedPath = snapshotFile.path.replaceAll("'", "''");
      await database.execute("VACUUM INTO '$escapedPath'");
      await _decryptSnapshotVaultForPortability(snapshotFile.path);
      return await snapshotFile.readAsBytes();
    } on DatabaseException {
      // Fall through to legacy WAL checkpoint path for SQLite < 3.27.
    } on FileSystemException {
      // Fall through to legacy WAL checkpoint path if temp snapshot fails.
    } finally {
      if (tempDir != null) {
        try {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        } catch (_) {}
      }
    }

    final checkpoint = await database.rawQuery('PRAGMA wal_checkpoint(FULL)');
    if (checkpoint.isNotEmpty) {
      final busy = checkpoint.first['busy'];
      if (busy is int && busy != 0) {
        throw StateError('Could not checkpoint the database for export.');
      }
    }

    // Hold an exclusive transaction while reading so no app write can race
    // the file snapshot after the WAL checkpoint.
    return database.transaction(
      (_) => File(database.path).readAsBytes(),
      exclusive: true,
    );
  }

  /// Validates [source] and atomically merges its supported rows into [target].
  ///
  /// Existing rows with the same primary key are replaced. Tables absent from
  /// an older backup are skipped, and columns unknown to the current app are
  /// ignored so backups from adjacent schema versions remain importable.
  static Future<int> merge({
    required Database source,
    required Database target,
  }) async {
    final quickCheck = await source.rawQuery('PRAGMA quick_check');
    if (quickCheck.isEmpty || quickCheck.first.values.first != 'ok') {
      throw const FormatException('The selected file is not a valid database.');
    }

    final sourceTableRows = await source.rawQuery(
      "SELECT name, sql FROM sqlite_master WHERE type = 'table'",
    );
    final sourceTableSql = <String, String>{};
    for (final row in sourceTableRows) {
      final name = row['name'];
      final sql = row['sql'];
      if (name is String && sql is String) {
        sourceTableSql[name] = sql;
      }
    }
    final sourceTables = sourceTableSql.keys.toSet();
    final tables = supportedTables
        .where((table) => sourceTables.contains(table))
        .toList(growable: false);

    if (tables.isEmpty) {
      throw const FormatException(
        'The selected database does not contain supported NekokoLPA2 data.',
      );
    }

    final targetTableRows = await target.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table'",
    );
    final targetTables = targetTableRows
        .map((row) => row['name'])
        .whereType<String>()
        .toSet();

    // Ensure lazily-initialized feature tables (vault, ledger, VoWiFi messages)
    // exist in the destination DB before merging rows from a backup.
    for (final table in tables) {
      if (!targetTables.contains(table)) {
        final createSql = sourceTableSql[table];
        if (createSql != null &&
            RegExp(r'^\s*CREATE\s+TABLE\s+', caseSensitive: false)
                .hasMatch(createSql)) {
          final safeSql = createSql.replaceFirst(
            RegExp(r'^\s*CREATE\s+TABLE\s+(?:IF\s+NOT\s+EXISTS\s+)?', caseSensitive: false),
            'CREATE TABLE IF NOT EXISTS ',
          );
          await target.execute(safeSql);
        }
      }
    }

    final rowsByTable = <String, List<Map<String, Object?>>>{};
    final targetColumnsByTable = <String, Set<String>>{};
    for (final table in tables) {
      rowsByTable[table] = await source.query(table);
      final columnRows = await target.rawQuery('PRAGMA table_info("$table")');
      targetColumnsByTable[table] = columnRows
          .map((row) => row['name'])
          .whereType<String>()
          .toSet();
    }

    var importedRows = 0;
    await target.transaction((transaction) async {
      for (final table in tables) {
        final targetColumns = targetColumnsByTable[table]!;
        for (final row in rowsByTable[table]!) {
          final compatibleRow = Map<String, Object?>.fromEntries(
            row.entries.where((entry) => targetColumns.contains(entry.key)),
          );
          if (compatibleRow.isEmpty) continue;
          if (table == 'dormant_esim_vault') {
            await _reprotectImportedVaultRow(compatibleRow);
          }
          await transaction.insert(
            table,
            compatibleRow,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
          importedRows++;
        }
      }
    });

    return importedRows;
  }

  /// Decrypts device-bound Android KeyStore `enc:v1:` fields inside the
  /// temporary export snapshot (never mutating the live database) so backups
  /// can be restored onto another device or after a clean reinstall.
  static Future<void> _decryptSnapshotVaultForPortability(
    String snapshotPath,
  ) async {
    const vault = SecureVaultService();
    Database? snapDb;
    try {
      snapDb = await openDatabase(snapshotPath, readOnly: false);
      final tables = await snapDb.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'dormant_esim_vault'",
      );
      if (tables.isEmpty) return;
      final rows = await snapDb.query(
        'dormant_esim_vault',
        columns: ['id', 'lpa_code', 'confirmation_code'],
      );
      for (final row in rows) {
        final id = row['id'];
        final rawLpa = row['lpa_code'] as String?;
        final rawCc = row['confirmation_code'] as String?;
        final updates = <String, Object?>{};
        if (rawLpa != null && SecureVaultService.isEncrypted(rawLpa)) {
          final plain = await vault.unprotect(rawLpa);
          if (!SecureVaultService.isEncrypted(plain)) {
            updates['lpa_code'] = plain;
          }
        }
        if (rawCc != null && SecureVaultService.isEncrypted(rawCc)) {
          final plain = await vault.unprotect(rawCc);
          if (!SecureVaultService.isEncrypted(plain)) {
            updates['confirmation_code'] = plain;
          }
        }
        if (id != null && updates.isNotEmpty) {
          await snapDb.update(
            'dormant_esim_vault',
            updates,
            where: 'id = ?',
            whereArgs: [id],
          );
        }
      }
    } catch (_) {
      // Best-effort portability pass; never block snapshot export.
    } finally {
      try {
        await snapDb?.close();
      } catch (_) {}
    }
  }

  /// Re-encrypts imported plaintext `dormant_esim_vault` secrets with the
  /// destination device's own Android KeyStore key on restore.
  static Future<void> _reprotectImportedVaultRow(
    Map<String, Object?> row,
  ) async {
    const vault = SecureVaultService();
    final lpa = row['lpa_code'];
    if (lpa is String && lpa.isNotEmpty && !SecureVaultService.isEncrypted(lpa)) {
      row['lpa_code'] = await vault.protect(lpa);
    }
    final cc = row['confirmation_code'];
    if (cc is String && cc.isNotEmpty && !SecureVaultService.isEncrypted(cc)) {
      row['confirmation_code'] = await vault.protect(cc);
    }
  }
}
