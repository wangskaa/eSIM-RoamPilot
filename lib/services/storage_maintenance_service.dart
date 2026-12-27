import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../utils/swallowed_error.dart';
import '../vowifi/vowifi_log_store.dart';
import 'card_status_cache.dart';
import 'database_service.dart';
import 'log_buffer.dart';
import 'operator_icon_service.dart';
import 'sms_relay_service.dart';

class StorageUsageReport {
  const StorageUsageReport({
    required this.databaseBytes,
    required this.tempCacheBytes,
    required this.logFileBytes,
    required this.inMemoryLogCount,
    required this.cachedIconCount,
    required this.cachedStatusCount,
    required this.softDeletedRecordCount,
  });

  final int databaseBytes;
  final int tempCacheBytes;
  final int logFileBytes;
  final int inMemoryLogCount;
  final int cachedIconCount;
  final int cachedStatusCount;
  final int softDeletedRecordCount;

  int get totalFootprintBytes => databaseBytes + tempCacheBytes + logFileBytes;

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    final kb = bytes / 1024.0;
    if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
    final mb = kb / 1024.0;
    return '${mb.toStringAsFixed(2)} MB';
  }
}

class StorageCleanupResult {
  const StorageCleanupResult({
    required this.beforeBytes,
    required this.afterBytes,
    required this.purgedRows,
    required this.deletedTempFiles,
  });

  final int beforeBytes;
  final int afterBytes;
  final int purgedRows;
  final int deletedTempFiles;

  int get reclaimedBytes =>
      beforeBytes > afterBytes ? beforeBytes - afterBytes : 0;
}

/// Manages local disk hygiene: inspects storage footprint, prunes expired
/// caches / soft-deleted SQLite tombstones / stale temp files automatically on
/// startup, and performs user-triggered cache cleanup + SQLite `VACUUM` without
/// ever touching eSIM profiles, nicknames, dormant LPA vault, keep-alive
/// ledgers, service bindings, or active VoWiFi messages/calls.
class StorageMaintenanceService {
  StorageMaintenanceService({
    Future<Database> Function()? openDatabase,
    Future<Directory> Function()? getTempDir,
    LogBuffer? logBuffer,
    VoWifiLogStore? voWifiLogStore,
  }) : _openDatabase = openDatabase ?? (() => DatabaseService().database),
       _getTempDir = getTempDir ?? getTemporaryDirectory,
       _logBuffer = logBuffer ?? LogBuffer(),
       _voWifiLogs = voWifiLogStore ?? VoWifiLogStore.instance;

  final Future<Database> Function() _openDatabase;
  static final Logger _log = Logger('StorageMaintenanceService');
  final Future<Directory> Function() _getTempDir;
  final LogBuffer _logBuffer;
  final VoWifiLogStore _voWifiLogs;

  /// Measures current database, temp cache, log file, and cache-table counts.
  Future<StorageUsageReport> inspect() async {
    if (kIsWeb) {
      return StorageUsageReport(
        databaseBytes: 0,
        tempCacheBytes: 0,
        logFileBytes: 0,
        inMemoryLogCount:
            _logBuffer.logs.length + _voWifiLogs.entries.length,
        cachedIconCount: 0,
        cachedStatusCount: 0,
        softDeletedRecordCount: 0,
      );
    }

    final db = await _openDatabase();
    final dbBytes = await _measureDatabaseFiles(db.path);
    final tempBytes = await _measureDirectorySafe(await _tryGetTempDir());
    final logBytes = await _logBuffer.getLogFileBytes();

    final tables = await _existingTables(db);
    final iconCount = tables.contains('operator_icons')
        ? await _countRows(db, 'SELECT COUNT(*) FROM operator_icons')
        : 0;
    final statusCount = tables.contains('card_status_cache')
        ? await _countRows(db, 'SELECT COUNT(*) FROM card_status_cache')
        : 0;

    var softDeleted = 0;
    if (tables.contains('vowifi_messages')) {
      softDeleted += await _countRows(
        db,
        'SELECT COUNT(*) FROM vowifi_messages WHERE deleted = 1',
      );
    }
    if (tables.contains('vowifi_calls')) {
      softDeleted += await _countRows(
        db,
        'SELECT COUNT(*) FROM vowifi_calls WHERE deleted = 1',
      );
    }

    return StorageUsageReport(
      databaseBytes: dbBytes,
      tempCacheBytes: tempBytes,
      logFileBytes: logBytes,
      inMemoryLogCount: _logBuffer.logs.length + _voWifiLogs.entries.length,
      cachedIconCount: iconCount,
      cachedStatusCount: statusCount,
      softDeletedRecordCount: softDeleted,
    );
  }

  /// Lightweight, non-destructive startup sweep that prevents silent disk bloat
  /// over months of daily use.
  Future<void> runStartupAutoPrune({DateTime? now}) async {
    if (kIsWeb) return;
    final refNow = now ?? DateTime.now();
    try {
      final db = await _openDatabase();
      final tables = await _existingTables(db);
      final nowMs = refNow.millisecondsSinceEpoch;

      if (tables.contains('card_status_cache')) {
        await db.delete(
          'card_status_cache',
          where: 'expiry IS NOT NULL AND expiry < ?',
          whereArgs: [nowMs],
        );
      }

      // Keep delivery-receipt dedup entries for 30 days when timestamped.
      if (tables.contains('notification_delivery_receipts')) {
        final cols = await _tableColumns(db, 'notification_delivery_receipts');
        if (cols.contains('delivered_at')) {
          final thirtyDaysAgoSec =
              refNow.subtract(const Duration(days: 30)).millisecondsSinceEpoch ~/
              1000;
          try {
            await db.delete(
              'notification_delivery_receipts',
              where: 'delivered_at < ?',
              whereArgs: [thirtyDaysAgoSec],
            );
          } catch (e, st) {
            logSwallowed(_log, 'prune delivery receipts', e, st);
          }
        }
      }

      await _purgeSoftDeletedVoWifiRecords(db, tables);
      try {
        await db.rawQuery('PRAGMA wal_checkpoint(PASSIVE)');
      } catch (e, st) {
        logSwallowed(_log, 'startup wal_checkpoint', e, st);
      }
    } catch (e, st) {
      logSwallowed(_log, 'runStartupAutoPrune db sweep', e, st);
    }

    // Prune stale temporary import/snapshot/picker files older than 24 hours.
    try {
      final tempDir = await _tryGetTempDir();
      if (tempDir != null && await tempDir.exists()) {
        final cutoff = refNow.subtract(const Duration(hours: 24));
        await for (final entity in tempDir.list(followLinks: false)) {
          try {
            final stat = await entity.stat();
            if (stat.modified.isBefore(cutoff)) {
              await entity.delete(recursive: true);
            }
          } catch (e, st) {
            logSwallowed(_log, 'prune temp entity', e, st);
          }
        }
      }
    } catch (e, st) {
      logSwallowed(_log, 'runStartupAutoPrune temp sweep', e, st);
    }
  }

  /// Executes user-selected log, temp cache, DB cache, and SQLite `VACUUM` cleanup.
  Future<StorageCleanupResult> clean({
    bool clearLogs = true,
    bool clearTempFiles = true,
    bool clearIconAndStatusCache = true,
    bool compactDatabase = true,
    bool clearSmsRelayHistory = false,
  }) async {
    final before = await inspect();
    var purgedRows = 0;
    var deletedTemp = 0;

    if (clearLogs) {
      await _logBuffer.clear();
      _voWifiLogs.clear();
    }

    if (clearTempFiles && !kIsWeb) {
      deletedTemp += await _clearTempDirectory(await _tryGetTempDir());
      try {
        PaintingBinding.instance.imageCache.clear();
        PaintingBinding.instance.imageCache.clearLiveImages();
      } catch (_) {}
    }

    if (!kIsWeb && (clearIconAndStatusCache || compactDatabase)) {
      final db = await _openDatabase();
      final tables = await _existingTables(db);

      if (clearIconAndStatusCache) {
        if (tables.contains('operator_icons')) {
          purgedRows += await db.delete('operator_icons');
        }
        if (tables.contains('card_status_cache')) {
          purgedRows += await db.delete('card_status_cache');
        }
        try {
          OperatorIconService().clearMemoryCache();
        } catch (_) {}
        try {
          CardStatusCache().clear();
        } catch (_) {}
      }

      if (compactDatabase) {
        purgedRows += await _purgeSoftDeletedVoWifiRecords(db, tables);
        if (tables.contains('notification_delivery_receipts')) {
          final cutoffSec =
              DateTime.now()
                  .subtract(const Duration(days: 30))
                  .millisecondsSinceEpoch ~/
              1000;
          try {
            purgedRows += await db.delete(
              'notification_delivery_receipts',
              where: 'delivered_at < ?',
              whereArgs: [cutoffSec],
            );
          } catch (_) {}
        }
        try {
          await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
        } catch (e, st) {
          logSwallowed(_log, 'clean wal_checkpoint', e, st);
        }
        try {
          await db.execute('VACUUM');
        } catch (e, st) {
          logSwallowed(_log, 'clean VACUUM', e, st);
        }
      }
    }

    if (clearSmsRelayHistory) {
      try {
        await const SmsRelayService().clearHistory();
      } catch (e, st) {
        logSwallowed(_log, 'clearSmsRelayHistory', e, st);
      }
    }

    final after = await inspect();
    return StorageCleanupResult(
      beforeBytes: before.totalFootprintBytes,
      afterBytes: after.totalFootprintBytes,
      purgedRows: purgedRows,
      deletedTempFiles: deletedTemp,
    );
  }

  Future<int> _purgeSoftDeletedVoWifiRecords(
    Database db,
    Set<String> tables,
  ) async {
    var deleted = 0;
    if (tables.contains('vowifi_messages')) {
      deleted += await db.delete(
        'vowifi_messages',
        where: 'deleted = 1',
      );
      if (tables.contains('vowifi_sms_groups')) {
        await db.execute('''
          DELETE FROM vowifi_sms_groups
          WHERE message_row_id IS NOT NULL
            AND message_row_id NOT IN (SELECT id FROM vowifi_messages)
        ''');
        if (tables.contains('vowifi_sms_parts')) {
          await db.execute('''
            DELETE FROM vowifi_sms_parts
            WHERE group_id NOT IN (SELECT id FROM vowifi_sms_groups)
          ''');
        }
        if (tables.contains('vowifi_sms_part_receipts')) {
          await db.execute('''
            DELETE FROM vowifi_sms_part_receipts
            WHERE group_id NOT IN (SELECT id FROM vowifi_sms_groups)
          ''');
        }
      }
    }
    if (tables.contains('vowifi_calls')) {
      deleted += await db.delete(
        'vowifi_calls',
        where: 'deleted = 1',
      );
    }
    return deleted;
  }

  Future<Directory?> _tryGetTempDir() async {
    try {
      return await _getTempDir();
    } catch (_) {
      return null;
    }
  }

  static Future<Set<String>> _existingTables(Database db) async {
    final rows = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table'",
    );
    return rows.map((r) => r['name']).whereType<String>().toSet();
  }

  static Future<Set<String>> _tableColumns(Database db, String table) async {
    try {
      final rows = await db.rawQuery('PRAGMA table_info($table)');
      return rows.map((r) => r['name']).whereType<String>().toSet();
    } catch (_) {
      return const <String>{};
    }
  }

  static Future<int> _countRows(Database db, String sql) async {
    try {
      final rows = await db.rawQuery(sql);
      if (rows.isEmpty) return 0;
      final val = rows.first.values.first;
      return val is int ? val : int.tryParse('$val') ?? 0;
    } catch (_) {
      return 0;
    }
  }

  static Future<int> _measureDatabaseFiles(String dbPath) async {
    if (dbPath.isEmpty || dbPath == inMemoryDatabasePath) return 0;
    var total = 0;
    for (final suffix in const ['', '-wal', '-shm']) {
      try {
        final f = File('$dbPath$suffix');
        if (await f.exists()) {
          total += await f.length();
        }
      } catch (_) {}
    }
    return total;
  }

  static Future<int> _measureDirectorySafe(Directory? dir) async {
    if (dir == null) return 0;
    var total = 0;
    try {
      if (!await dir.exists()) return 0;
      await for (final entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is File) {
          try {
            total += await entity.length();
          } catch (_) {}
        }
      }
    } catch (_) {}
    return total;
  }

  static Future<int> _clearTempDirectory(Directory? dir) async {
    if (dir == null) return 0;
    var count = 0;
    try {
      if (!await dir.exists()) return 0;
      await for (final entity in dir.list(followLinks: false)) {
        try {
          await entity.delete(recursive: true);
          count++;
        } catch (_) {}
      }
    } catch (_) {}
    return count;
  }
}
