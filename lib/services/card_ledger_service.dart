import '../utils/swallowed_error.dart';
import 'package:logging/logging.dart';
import 'dart:async';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:sqflite/sqflite.dart';

import 'database_service.dart';
import 'profile_metadata_service.dart';
import 'remote_gateway_service.dart';
import 'secure_vault_service.dart';
import 'card_vault_service.dart';
import '../utils/profile_tag_utils.dart';

/// Keep-alive & financial ledger metadata attached to a SIM/eSIM ICCID.
class ProfileLedgerEntry {
  const ProfileLedgerEntry({
    required this.iccid,
    this.displayLabel,
    this.phoneNumber,
    this.secondaryPhoneNumber,
    this.balance,
    this.currency = 'GBP',
    this.cycleCost,
    this.cycleDays,
    this.lastKeepaliveMs,
    this.nextExpiryMs,
    this.keepaliveMethod,
    this.keepaliveSmsPeer,
    this.keepaliveSmsBody,
    this.notes,
    required this.updatedAtMs,
  });

  final String iccid;
  final String? displayLabel;
  final String? phoneNumber;
  final String? secondaryPhoneNumber;
  final double? balance;
  final String currency;
  final double? cycleCost;
  final int? cycleDays;
  final int? lastKeepaliveMs;
  final int? nextExpiryMs;
  final String? keepaliveMethod;
  final String? keepaliveSmsPeer;
  final String? keepaliveSmsBody;
  final String? notes;
  final int updatedAtMs;

  DateTime? get nextExpiry => nextExpiryMs == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(nextExpiryMs!);

  DateTime? get lastKeepalive => lastKeepaliveMs == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(lastKeepaliveMs!);

  int? daysUntilExpiry({DateTime? now}) {
    final expiry = nextExpiry;
    if (expiry == null) return null;
    final ref = now ?? DateTime.now();
    final refDate = DateTime(ref.year, ref.month, ref.day);
    final expDate = DateTime(expiry.year, expiry.month, expiry.day);
    return expDate.difference(refDate).inDays;
  }

  ProfileLedgerEntry copyWith({
    String? iccid,
    String? displayLabel,
    String? phoneNumber,
    String? secondaryPhoneNumber,
    double? balance,
    bool clearBalance = false,
    String? currency,
    double? cycleCost,
    bool clearCycleCost = false,
    int? cycleDays,
    bool clearCycleDays = false,
    int? lastKeepaliveMs,
    int? nextExpiryMs,
    bool clearNextExpiry = false,
    String? keepaliveMethod,
    String? keepaliveSmsPeer,
    String? keepaliveSmsBody,
    String? notes,
    int? updatedAtMs,
  }) => ProfileLedgerEntry(
    iccid: iccid ?? this.iccid,
    displayLabel: displayLabel ?? this.displayLabel,
    phoneNumber: phoneNumber ?? this.phoneNumber,
    secondaryPhoneNumber: secondaryPhoneNumber ?? this.secondaryPhoneNumber,
    balance: clearBalance ? null : (balance ?? this.balance),
    currency: currency ?? this.currency,
    cycleCost: clearCycleCost ? null : (cycleCost ?? this.cycleCost),
    cycleDays: clearCycleDays ? null : (cycleDays ?? this.cycleDays),
    lastKeepaliveMs: lastKeepaliveMs ?? this.lastKeepaliveMs,
    nextExpiryMs: clearNextExpiry ? null : (nextExpiryMs ?? this.nextExpiryMs),
    keepaliveMethod: keepaliveMethod ?? this.keepaliveMethod,
    keepaliveSmsPeer: keepaliveSmsPeer ?? this.keepaliveSmsPeer,
    keepaliveSmsBody: keepaliveSmsBody ?? this.keepaliveSmsBody,
    notes: notes ?? this.notes,
    updatedAtMs: updatedAtMs ?? this.updatedAtMs,
  );

  Map<String, Object?> toRow() => {
    'iccid': iccid,
    'display_label': displayLabel,
    'phone_number': phoneNumber,
    'secondary_phone_number': secondaryPhoneNumber,
    'balance': balance,
    'currency': currency,
    'cycle_cost': cycleCost,
    'cycle_days': cycleDays,
    'last_keepalive_ms': lastKeepaliveMs,
    'next_expiry_ms': nextExpiryMs,
    'keepalive_method': keepaliveMethod,
    'keepalive_sms_peer': keepaliveSmsPeer,
    'keepalive_sms_body': keepaliveSmsBody,
    'notes': notes,
    'updated_at_ms': updatedAtMs,
  };

  factory ProfileLedgerEntry.fromRow(Map<String, Object?> row) =>
      ProfileLedgerEntry(
        iccid: (row['iccid'] as String?) ?? '',
        displayLabel: row['display_label'] as String?,
        phoneNumber: row['phone_number'] as String?,
        secondaryPhoneNumber: row['secondary_phone_number'] as String?,
        balance: (row['balance'] as num?)?.toDouble(),
        currency: (row['currency'] as String?) ?? 'GBP',
        cycleCost: (row['cycle_cost'] as num?)?.toDouble(),
        cycleDays: row['cycle_days'] as int?,
        lastKeepaliveMs: row['last_keepalive_ms'] as int?,
        nextExpiryMs: row['next_expiry_ms'] as int?,
        keepaliveMethod: row['keepalive_method'] as String?,
        keepaliveSmsPeer: row['keepalive_sms_peer'] as String?,
        keepaliveSmsBody: row['keepalive_sms_body'] as String?,
        notes: row['notes'] as String?,
        updatedAtMs: (row['updated_at_ms'] as int?) ?? 0,
      );
}

/// An external account/service bound to a specific SIM/eSIM ICCID or number.
class BoundServiceEntry {
  const BoundServiceEntry({
    this.id,
    required this.iccid,
    this.phoneNumber,
    required this.serviceName,
    this.accountHint,
    this.category = 'other',
    this.notes,
    required this.createdAtMs,
    required this.updatedAtMs,
  });

  final int? id;
  final String iccid;
  final String? phoneNumber;
  final String serviceName;
  final String? accountHint;
  final String category;
  final String? notes;
  final int createdAtMs;
  final int updatedAtMs;

  BoundServiceEntry copyWith({
    int? id,
    String? iccid,
    String? phoneNumber,
    String? serviceName,
    String? accountHint,
    String? category,
    String? notes,
    int? createdAtMs,
    int? updatedAtMs,
  }) => BoundServiceEntry(
    id: id ?? this.id,
    iccid: iccid ?? this.iccid,
    phoneNumber: phoneNumber ?? this.phoneNumber,
    serviceName: serviceName ?? this.serviceName,
    accountHint: accountHint ?? this.accountHint,
    category: category ?? this.category,
    notes: notes ?? this.notes,
    createdAtMs: createdAtMs ?? this.createdAtMs,
    updatedAtMs: updatedAtMs ?? this.updatedAtMs,
  );

  Map<String, Object?> toRow() => {
    if (id != null) 'id': id,
    'iccid': iccid,
    'phone_number': phoneNumber,
    'service_name': serviceName,
    'account_hint': accountHint,
    'category': category,
    'notes': notes,
    'created_at_ms': createdAtMs,
    'updated_at_ms': updatedAtMs,
  };

  factory BoundServiceEntry.fromRow(Map<String, Object?> row) =>
      BoundServiceEntry(
        id: row['id'] as int?,
        iccid: (row['iccid'] as String?) ?? '',
        phoneNumber: row['phone_number'] as String?,
        serviceName: (row['service_name'] as String?) ?? '',
        accountHint: row['account_hint'] as String?,
        category: (row['category'] as String?) ?? 'other',
        notes: row['notes'] as String?,
        createdAtMs: (row['created_at_ms'] as int?) ?? 0,
        updatedAtMs: (row['updated_at_ms'] as int?) ?? 0,
      );
}

/// Audit log record whenever a bound service is migrated between SIM cards.
class BindingHistoryEntry {
  const BindingHistoryEntry({
    this.id,
    required this.boundServiceId,
    required this.serviceName,
    required this.fromIccid,
    required this.toIccid,
    this.note,
    required this.changedAtMs,
  });

  final int? id;
  final int boundServiceId;
  final String serviceName;
  final String fromIccid;
  final String toIccid;
  final String? note;
  final int changedAtMs;

  factory BindingHistoryEntry.fromRow(Map<String, Object?> row) =>
      BindingHistoryEntry(
        id: row['id'] as int?,
        boundServiceId: (row['bound_service_id'] as int?) ?? 0,
        serviceName: (row['service_name'] as String?) ?? '',
        fromIccid: (row['from_iccid'] as String?) ?? '',
        toIccid: (row['to_iccid'] as String?) ?? '',
        note: row['note'] as String?,
        changedAtMs: (row['changed_at_ms'] as int?) ?? 0,
      );
}

class LedgerSummary {
  const LedgerSummary({
    required this.totalCards,
    required this.expiredCount,
    required this.expiring7DaysCount,
    required this.expiring30DaysCount,
    required this.totalBindings,
    required this.balanceByCurrency,
    required this.estimatedMonthlyCostByCurrency,
  });

  final int totalCards;
  final int expiredCount;
  final int expiring7DaysCount;
  final int expiring30DaysCount;
  final int totalBindings;
  final Map<String, double> balanceByCurrency;
  final Map<String, double> estimatedMonthlyCostByCurrency;
}

class CardLedgerBadgeSnapshot {
  const CardLedgerBadgeSnapshot({
    this.daysUntilExpiry,
    this.boundServiceCount = 0,
  });

  final int? daysUntilExpiry;
  final int boundServiceCount;

  bool get isEmpty => daysUntilExpiry == null && boundServiceCount == 0;
}

/// Local SQLite service managing per-ICCID keep-alive schedules, balances,
/// and service-to-number bindings with migration history.
class CardLedgerService {
  static final Logger _log = Logger('CardLedgerService');
  static final CardLedgerService _instance = CardLedgerService._internal();
  factory CardLedgerService() => _instance;

  CardLedgerService._internal()
    : _openDatabase = (() => DatabaseService().database),
      _useGlobalCache = true;

  CardLedgerService.withDatabase(Future<Database> Function() openDatabase)
    : _openDatabase = openDatabase,
      _useGlobalCache = false;

  static final ValueNotifier<int> revision = ValueNotifier<int>(0);
  static final Map<String, ProfileLedgerEntry> _ledgerCache = {};
  static final Map<String, int> _bindingCountCache = {};

  final Future<Database> Function() _openDatabase;
  final bool _useGlobalCache;
  Future<Database>? _ready;

  /// Synchronous badge lookup for ProfileCard rendering (no async DB churn).
  static CardLedgerBadgeSnapshot badgeForIccid(String iccid) {
    final norm = normalizeIccid(iccid);
    if (norm.isEmpty) return const CardLedgerBadgeSnapshot();
    final strippedF = canonicalIccidKey(norm);
    final withF = '${strippedF}F';
    final ledger =
        _ledgerCache[norm] ?? _ledgerCache[strippedF] ?? _ledgerCache[withF];
    var bindings = 0;
    for (final k in <String>{norm, strippedF, withF}) {
      bindings += _bindingCountCache[k] ?? 0;
    }
    return CardLedgerBadgeSnapshot(
      daysUntilExpiry: ledger?.daysUntilExpiry(),
      boundServiceCount: bindings,
    );
  }

  /// Loads ledger and binding counts into memory so ProfileCard badges update.
  Future<void> warmCache() async {
    if (!_useGlobalCache) return;
    try {
      final cronRules = await RemoteGatewayService.instance
          .loadCronKeepAliveRules();
      if (cronRules.isNotEmpty) {
        await syncFromCronRules(cronRules);
      }
      try {
        final metaService = await ProfileMetadataService.getInstance();
        final profiles = await metaService.getAllProfiles();
        if (profiles.isNotEmpty) {
          await syncFromLegacyMetadata(
            profiles: profiles,
            lookupMsisdn: (iccid) => DatabaseService().getMsisdn(iccid),
          );
        }
      } catch (e, st) { logSwallowed(_log, 'warmCache', e, st); }
      final ledgers = await listLedgers();
      final bindings = await listAllBindings();
      _ledgerCache
        ..clear()
        ..addEntries(ledgers.map((e) => MapEntry(e.iccid, e)));
      _bindingCountCache.clear();
      for (final b in bindings) {
        _bindingCountCache[b.iccid] = (_bindingCountCache[b.iccid] ?? 0) + 1;
      }
      revision.value++;
      unawaited(syncHomeWidget());
    } catch (e, st) { logSwallowed(_log, 'warmCache', e, st); }
  }

  /// Imports or updates SQLite ledger rows from Telegram / RemoteGateway Cron
  /// Keep-Alive rules without overwriting user-entered balance, phone, or notes.
  Future<int> syncFromCronRules(List<KeepAliveCronRule> rules) async {
    if (rules.isEmpty) return 0;
    final db = await _db();
    final existing = await listLedgers();
    final byKey = <String, ProfileLedgerEntry>{};
    for (final e in existing) {
      byKey[canonicalIccidKey(e.iccid)] = e;
    }

    var changed = 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final rule in rules) {
      final key = canonicalIccidKey(rule.iccid);
      if (key.isEmpty) continue;
      final current = byKey[key];
      final expectedNext = rule.nextRunEpochMillis;
      if (current == null) {
        final created = ProfileLedgerEntry(
          iccid: normalizeIccid(rule.iccid),
          displayLabel: rule.alias.trim().isNotEmpty ? rule.alias.trim() : null,
          currency: 'GBP',
          cycleDays: rule.intervalDays,
          lastKeepaliveMs: rule.lastRunEpochMillis > 0
              ? rule.lastRunEpochMillis
              : null,
          nextExpiryMs: expectedNext > 0 ? expectedNext : null,
          keepaliveMethod: '自动切卡驻网 ${rule.dwellSeconds ~/ 60} 分钟 (TG 定时保号)',
          updatedAtMs: now,
        );
        await db.insert(
          'profile_ledger',
          created.toRow(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        await _syncScheduledReminder(db, created);
        byKey[key] = created;
        if (_useGlobalCache) _ledgerCache[created.iccid] = created;
        changed++;
      } else {
        final cronRunNewer =
            rule.lastRunEpochMillis > (current.lastKeepaliveMs ?? 0);
        final cycleChanged = current.cycleDays != rule.intervalDays;
        final needsNext = current.nextExpiryMs == null && expectedNext > 0;
        if (cronRunNewer || cycleChanged || needsNext) {
          final merged = current.copyWith(
            displayLabel:
                (current.displayLabel == null || current.displayLabel!.isEmpty)
                    ? (rule.alias.trim().isNotEmpty ? rule.alias.trim() : null)
                    : current.displayLabel,
            cycleDays: rule.intervalDays,
            lastKeepaliveMs: cronRunNewer
                ? rule.lastRunEpochMillis
                : current.lastKeepaliveMs,
            nextExpiryMs: (cronRunNewer || cycleChanged || needsNext)
                ? expectedNext
                : current.nextExpiryMs,
            keepaliveMethod:
                (current.keepaliveMethod == null ||
                        current.keepaliveMethod!.isEmpty)
                    ? '自动切卡驻网 ${rule.dwellSeconds ~/ 60} 分钟 (TG 定时保号)'
                    : current.keepaliveMethod,
            updatedAtMs: now,
          );
          await db.insert(
            'profile_ledger',
            merged.toRow(),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
          await _syncScheduledReminder(db, merged);
          byKey[key] = merged;
          if (_useGlobalCache) _ledgerCache[merged.iccid] = merged;
          changed++;
        }
      }
    }

    if (changed > 0 && _useGlobalCache) {
      revision.value++;
      unawaited(syncHomeWidget());
    }
    return changed;
  }

  /// Non-destructively bridges legacy `ProfileMetadata` (`DateTag` expiry tags,
  /// profile nicknames, and `profile_msisdn` phone numbers) into `profile_ledger`.
  ///
  /// - If a profile has a `DateTag` and NO `profile_ledger` row yet, creates an
  ///   initial ledger entry so legacy users' date reminders immediately appear
  ///   in the Keep-Alive Ledger and Desktop Widget.
  /// - If a `profile_ledger` row already exists, only backfills empty
  ///   `displayLabel` or `phoneNumber` fields without overwriting user edits.
  Future<int> syncFromLegacyMetadata({
    required List<ProfileMetadata> profiles,
    Future<String?> Function(String iccid)? lookupMsisdn,
  }) async {
    if (profiles.isEmpty) return 0;
    final db = await _db();
    final existing = await listLedgers();
    final byKey = <String, ProfileLedgerEntry>{};
    for (final e in existing) {
      byKey[canonicalIccidKey(e.iccid)] = e;
    }

    var changed = 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final profile in profiles) {
      final key = canonicalIccidKey(profile.iccid);
      if (key.isEmpty) continue;

      DateTag? dateTag;
      for (final rawTag in profile.tags) {
        final parsed = ProfileTag.parse(rawTag);
        if (parsed is DateTag) {
          dateTag = parsed;
          break;
        }
      }
      if (dateTag == null &&
          profile.nickname != null &&
          profile.nickname!.isNotEmpty) {
        for (final parsed in ProfileTagUtils.parse(profile.nickname).tags) {
          if (parsed is DateTag) {
            dateTag = parsed;
            break;
          }
        }
      }

      String? msisdn;
      if (lookupMsisdn != null) {
        try {
          final rawMsisdn = await lookupMsisdn(profile.iccid);
          if (rawMsisdn != null && rawMsisdn.trim().isNotEmpty) {
            msisdn = rawMsisdn.trim();
          }
        } catch (e, st) {
          logSwallowed(_log, 'syncFromLegacyMetadata.lookupMsisdn', e, st);
        }
      }

      final cleanLabel =
          (profile.displayName.trim().isNotEmpty &&
              profile.displayName.trim() != 'Unknown Profile')
          ? profile.displayName.trim()
          : null;

      final current = byKey[key];
      if (current == null) {
        if (dateTag == null) continue;
        final expiryNoon = DateTime(
          dateTag.date.year,
          dateTag.date.month,
          dateTag.date.day,
          12,
        );
        final created = ProfileLedgerEntry(
          iccid: normalizeIccid(profile.iccid),
          displayLabel: cleanLabel,
          phoneNumber: msisdn,
          currency: 'GBP',
          nextExpiryMs: expiryNoon.millisecondsSinceEpoch,
          notes: (dateTag.note?.trim().isNotEmpty ?? false)
              ? dateTag.note!.trim()
              : null,
          updatedAtMs: now,
        );
        await db.insert(
          'profile_ledger',
          created.toRow(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        await _syncScheduledReminder(db, created, eid: profile.eid);
        byKey[key] = created;
        if (_useGlobalCache) _ledgerCache[created.iccid] = created;
        changed++;
      } else {
        final needsLabel =
            (current.displayLabel == null ||
                current.displayLabel!.trim().isEmpty) &&
            cleanLabel != null;
        final needsPhone =
            (current.phoneNumber == null ||
                current.phoneNumber!.trim().isEmpty) &&
            msisdn != null;
        final needsExpiry = current.nextExpiryMs == null && dateTag != null;
        if (needsLabel || needsPhone || needsExpiry) {
          final expiryNoon = dateTag == null
              ? null
              : DateTime(
                  dateTag.date.year,
                  dateTag.date.month,
                  dateTag.date.day,
                  12,
                );
          final merged = current.copyWith(
            displayLabel: needsLabel ? cleanLabel : current.displayLabel,
            phoneNumber: needsPhone ? msisdn : current.phoneNumber,
            nextExpiryMs: needsExpiry
                ? expiryNoon?.millisecondsSinceEpoch
                : current.nextExpiryMs,
            updatedAtMs: now,
          );
          await db.insert(
            'profile_ledger',
            merged.toRow(),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
          await _syncScheduledReminder(db, merged, eid: profile.eid);
          byKey[key] = merged;
          if (_useGlobalCache) _ledgerCache[merged.iccid] = merged;
          changed++;
        }
      }
    }

    if (changed > 0 && _useGlobalCache) {
      revision.value++;
      unawaited(syncHomeWidget());
    }
    return changed;
  }

  static final RegExp _numericTrailingFPattern = RegExp(r'^\d+F$');

  /// Normalizes an ICCID and strips any trailing GSM 'F' nibble for cross-system matching.
  static String canonicalIccidKey(String iccid) {
    final norm = normalizeIccid(iccid);
    return _numericTrailingFPattern.hasMatch(norm)
        ? norm.substring(0, norm.length - 1)
        : norm;
  }

  /// Pushes the latest Keep-Alive ledger summary to the Android Home Screen Widget.
  Future<void> syncHomeWidget() async {
    if (!_useGlobalCache) return;
    try {
      final now = DateTime.now();
      final ledgers = await listLedgers();
      final bindings = await listAllBindings();
      final dormant = await CardVaultService().listEntries(
        status: DormantEsimEntry.statusDormant,
      );
      final summary = summarize(ledgers, bindings, now: now);
      final items = ledgers.take(3).map((e) {
        final days = e.daysUntilExpiry(now: now);
        final balText = e.balance == null
            ? ''
            : '${e.currency} ${e.balance!.toStringAsFixed(2)}';
        return {
          'iccid': e.iccid,
          'label': e.displayLabel ?? e.iccid,
          'daysLeft': ?days,
          'balanceText': balText,
        };
      }).toList(growable: false);
      await const SecureVaultService().updateKeepAliveWidget({
        'totalCards': summary.totalCards,
        'expiredCount': summary.expiredCount,
        'expiring7DaysCount': summary.expiring7DaysCount,
        'dormantCount': dormant.length,
        'updatedAtMs': now.millisecondsSinceEpoch,
        'items': items,
      });
    } catch (e, st) { logSwallowed(_log, 'syncHomeWidget', e, st); }
  }

  /// Normalizes an ICCID by stripping whitespace/hyphens and trailing 'F' pad.
  static String normalizeIccid(String iccid) =>
      iccid.replaceAll(RegExp(r'[\s-]'), '').toUpperCase();

  /// Computes the next keep-alive expiry date given [cycleDays].
  ///
  /// When [fromToday] is `true` (default sliding rule), the next due date is
  /// anchored at the actual completion date ([now], e.g. early completion on
  /// Dec 20 + 180 days -> Jun 18, shifting the previous May 30 deadline out by
  /// the exact elapsed days). When [fromToday] is `false` and [currentExpiry]
  /// is set, [cycleDays] is added on top of [currentExpiry].
  static DateTime computeNextExpiry({
    DateTime? currentExpiry,
    required int cycleDays,
    required bool fromToday,
    DateTime? now,
  }) {
    final safeDays = cycleDays <= 0 ? 30 : cycleDays;
    final ref = now ?? DateTime.now();
    final anchor = (!fromToday && currentExpiry != null)
        ? DateTime(currentExpiry.year, currentExpiry.month, currentExpiry.day)
        : DateTime(ref.year, ref.month, ref.day);
    return DateTime(anchor.year, anchor.month, anchor.day + safeDays);
  }

  /// Computes a DST-safe noon anchor timestamp so `anchor + cycleDays` in
  /// `RemoteGatewayService` lands on the exact same calendar day as [expiry].
  static int cronAnchorMsForExpiry(DateTime expiry, int cycleDays) {
    final safeDays = cycleDays <= 0 ? 90 : cycleDays.clamp(1, 365);
    final expiryNoon = DateTime(expiry.year, expiry.month, expiry.day, 12);
    return expiryNoon.millisecondsSinceEpoch -
        safeDays * Duration.millisecondsPerDay;
  }

  /// Summarizes asset balances, monthly keep-alive burn, and upcoming deadlines.
  static LedgerSummary summarize(
    List<ProfileLedgerEntry> ledgers,
    List<BoundServiceEntry> bindings, {
    DateTime? now,
  }) {
    var expired = 0;
    var exp7 = 0;
    var exp30 = 0;
    final balanceByCurrency = <String, double>{};
    final monthlyByCurrency = <String, double>{};

    for (final entry in ledgers) {
      final days = entry.daysUntilExpiry(now: now);
      if (days != null) {
        if (days < 0) {
          expired++;
        } else if (days <= 7) {
          exp7++;
        } else if (days <= 30) {
          exp30++;
        }
      }
      final cur = entry.currency.trim().isEmpty
          ? 'USD'
          : entry.currency.trim().toUpperCase();
      if (entry.balance != null) {
        balanceByCurrency[cur] = (balanceByCurrency[cur] ?? 0) + entry.balance!;
      }
      if (entry.cycleCost != null &&
          entry.cycleCost! > 0 &&
          entry.cycleDays != null &&
          entry.cycleDays! > 0) {
        final monthly = entry.cycleCost! * (30.0 / entry.cycleDays!);
        monthlyByCurrency[cur] = (monthlyByCurrency[cur] ?? 0) + monthly;
      }
    }

    return LedgerSummary(
      totalCards: ledgers.length,
      expiredCount: expired,
      expiring7DaysCount: exp7,
      expiring30DaysCount: exp30,
      totalBindings: bindings.length,
      balanceByCurrency: balanceByCurrency,
      estimatedMonthlyCostByCurrency: monthlyByCurrency,
    );
  }

  Future<Database> _db() async {
    try {
      return await (_ready ??= _initialize());
    } catch (_) {
      _ready = null;
      rethrow;
    }
  }

  Future<Database> _initialize() async {
    final db = await _openDatabase();
    await db.execute('''
      CREATE TABLE IF NOT EXISTS profile_ledger (
        iccid TEXT PRIMARY KEY,
        display_label TEXT,
        phone_number TEXT,
        secondary_phone_number TEXT,
        balance REAL,
        currency TEXT NOT NULL DEFAULT 'GBP',
        cycle_cost REAL,
        cycle_days INTEGER,
        last_keepalive_ms INTEGER,
        next_expiry_ms INTEGER,
        keepalive_method TEXT,
        keepalive_sms_peer TEXT,
        keepalive_sms_body TEXT,
        notes TEXT,
        updated_at_ms INTEGER NOT NULL
      )
    ''');
    final ledgerColumns = await db.rawQuery('PRAGMA table_info(profile_ledger)');
    for (final col in const ['keepalive_sms_peer', 'keepalive_sms_body']) {
      if (!ledgerColumns.any((c) => c['name'] == col)) {
        await db.execute('ALTER TABLE profile_ledger ADD COLUMN $col TEXT');
      }
    }
    await db.execute('''
      CREATE TABLE IF NOT EXISTS bound_services (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        iccid TEXT NOT NULL,
        phone_number TEXT,
        service_name TEXT NOT NULL,
        account_hint TEXT,
        category TEXT NOT NULL DEFAULT 'other',
        notes TEXT,
        created_at_ms INTEGER NOT NULL,
        updated_at_ms INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_bound_services_iccid
      ON bound_services(iccid)
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS binding_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        bound_service_id INTEGER NOT NULL,
        service_name TEXT NOT NULL,
        from_iccid TEXT NOT NULL,
        to_iccid TEXT NOT NULL,
        note TEXT,
        changed_at_ms INTEGER NOT NULL
      )
    ''');
    return db;
  }

  Future<List<ProfileLedgerEntry>> listLedgers() async {
    final db = await _db();
    final rows = await db.query(
      'profile_ledger',
      orderBy:
          'CASE WHEN next_expiry_ms IS NULL THEN 1 ELSE 0 END, '
          'next_expiry_ms ASC, updated_at_ms DESC',
    );
    return rows.map(ProfileLedgerEntry.fromRow).toList();
  }

  Future<ProfileLedgerEntry?> getLedger(String iccid) async {
    final norm = normalizeIccid(iccid);
    if (norm.isEmpty) return null;
    final strippedF = canonicalIccidKey(norm);
    final db = await _db();
    final rows = await db.query(
      'profile_ledger',
      where: 'iccid = ? OR iccid = ? OR iccid = ?',
      whereArgs: [norm, strippedF, '${strippedF}F'],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return ProfileLedgerEntry.fromRow(rows.first);
  }

  Future<void> upsertLedger(ProfileLedgerEntry entry, {String? eid}) async {
    final norm = normalizeIccid(entry.iccid);
    if (norm.isEmpty) throw ArgumentError('ICCID cannot be empty');
    final db = await _db();
    final normalized = entry.copyWith(
      iccid: norm,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    await db.insert(
      'profile_ledger',
      normalized.toRow(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await _syncScheduledReminder(db, normalized, eid: eid);
    if (_useGlobalCache) {
      final phone = normalized.phoneNumber?.trim() ?? '';
      if (phone.isNotEmpty) {
        unawaited(
          DatabaseService().saveMsisdn(norm, phone).catchError((Object _) {}),
        );
      }
      _ledgerCache[norm] = normalized;
      revision.value++;
      unawaited(syncHomeWidget());
    }
  }

  Future<void> deleteLedger(String iccid) async {
    final norm = normalizeIccid(iccid);
    if (norm.isEmpty) return;
    final strippedF = canonicalIccidKey(norm);
    final withF = '${strippedF}F';
    final db = await _db();
    await db.delete(
      'profile_ledger',
      where: 'iccid = ? OR iccid = ? OR iccid = ?',
      whereArgs: [norm, strippedF, withF],
    );
    await _clearScheduledReminder(db, norm);
    if (_useGlobalCache) {
      _ledgerCache
        ..remove(norm)
        ..remove(strippedF)
        ..remove(withF);
      revision.value++;
      unawaited(syncHomeWidget());
    }
  }

  static const String keepAliveReminderPrefix = '保号提醒 · ';

  Future<void> _syncScheduledReminder(
    Database db,
    ProfileLedgerEntry entry, {
    String? eid,
  }) async {
    try {
      await _clearScheduledReminder(db, entry.iccid);
      final expiry = entry.nextExpiry;
      if (expiry == null) return;
      final tables = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'scheduled_notifications'",
      );
      if (tables.isEmpty) return;
      final label = (entry.displayLabel?.trim().isNotEmpty ?? false)
          ? entry.displayLabel!.trim()
          : entry.iccid;
      final midnight = DateTime(expiry.year, expiry.month, expiry.day);
      await db.insert(
        'scheduled_notifications',
        {
          'text': '$keepAliveReminderPrefix$label',
          'scheduledDate': midnight.millisecondsSinceEpoch,
          'iccid': entry.iccid,
          'lastUpdated': DateTime.now().millisecondsSinceEpoch,
          'eid': eid,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } catch (e, st) {
      // Never block ledger saves if the optional scheduled_notifications table
      // is absent or uses an older schema.
      logSwallowed(_log, '_syncScheduledReminder', e, st);
    }
  }

  Future<void> _clearScheduledReminder(Database db, String normIccid) async {
    try {
      final strippedF = canonicalIccidKey(normIccid);
      if (strippedF.isEmpty) return;
      final tables = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'scheduled_notifications'",
      );
      if (tables.isEmpty) return;
      await db.delete(
        'scheduled_notifications',
        where: '(iccid = ? OR iccid = ? OR iccid = ?) AND text LIKE ?',
        whereArgs: [
          normIccid,
          strippedF,
          '${strippedF}F',
          '$keepAliveReminderPrefix%',
        ],
      );
    } catch (e, st) { logSwallowed(_log, '_clearScheduledReminder', e, st); }
  }

  /// Marks a keep-alive action completed for [iccid], advancing `next_expiry_ms`
  /// and optionally deducting [deductedCost] from `balance`.
  Future<ProfileLedgerEntry?> markKeepAliveDone(
    String iccid, {
    required bool fromToday,
    double? deductedCost,
    DateTime? now,
  }) async {
    final existing = await getLedger(iccid);
    if (existing == null) return null;
    final ref = now ?? DateTime.now();
    final cycleDays = existing.cycleDays ?? 180;
    final nextDate = computeNextExpiry(
      currentExpiry: existing.nextExpiry,
      cycleDays: cycleDays,
      fromToday: fromToday,
      now: ref,
    );
    double? updatedBalance = existing.balance;
    if (deductedCost != null && deductedCost > 0 && updatedBalance != null) {
      updatedBalance = (updatedBalance - deductedCost).clamp(
        0.0,
        double.infinity,
      );
    }
    final updated = existing.copyWith(
      lastKeepaliveMs: ref.millisecondsSinceEpoch,
      nextExpiryMs: nextDate.millisecondsSinceEpoch,
      balance: updatedBalance,
      updatedAtMs: ref.millisecondsSinceEpoch,
    );
    await upsertLedger(updated);
    return updated;
  }

  Future<List<BoundServiceEntry>> listAllBindings() async {
    final db = await _db();
    final rows = await db.query(
      'bound_services',
      orderBy: 'service_name COLLATE NOCASE ASC, updated_at_ms DESC',
    );
    return rows.map(BoundServiceEntry.fromRow).toList();
  }

  Future<List<BoundServiceEntry>> listBindingsForIccid(String iccid) async {
    final norm = normalizeIccid(iccid);
    if (norm.isEmpty) return const [];
    final strippedF = canonicalIccidKey(norm);
    final db = await _db();
    final rows = await db.query(
      'bound_services',
      where: 'iccid = ? OR iccid = ? OR iccid = ?',
      whereArgs: [norm, strippedF, '${strippedF}F'],
      orderBy: 'service_name COLLATE NOCASE ASC',
    );
    return rows.map(BoundServiceEntry.fromRow).toList();
  }

  /// Seamlessly upgrades synthetic unprivileged physical-SIM ledger & service-binding
  /// keys (`PHYS_SLOT_<slot>_<plmn>_<sub>`) to [realIccid] once Shizuku / ADB Bridge
  /// exposes the real 18-20 digit ICCID, preventing duplicate cards or orphaned bindings.
  Future<bool> upgradeSyntheticPhysicalSlotKey({
    required int slotIndex,
    String? mcc,
    String? mnc,
    required String realIccid,
  }) async {
    final targetNorm = normalizeIccid(realIccid);
    final targetCanon = canonicalIccidKey(targetNorm);
    if (targetCanon.length < 15 || targetNorm.startsWith('PHYS_SLOT_')) {
      return false;
    }
    final plmn = '${mcc ?? '000'}${mnc ?? '00'}';
    final prefix = 'PHYS_SLOT_${slotIndex}_${plmn}_';
    final fallbackAnyPlmnPrefix = 'PHYS_SLOT_${slotIndex}_00000_';
    final db = await _db();
    var migrated = false;

    await db.transaction((tx) async {
      final syntheticLedgerRows = await tx.query(
        'profile_ledger',
        where: 'iccid LIKE ? OR iccid LIKE ?',
        whereArgs: ['$prefix%', '$fallbackAnyPlmnPrefix%'],
      );
      final targetRows = await tx.query(
        'profile_ledger',
        where: 'iccid = ? OR iccid = ? OR iccid = ?',
        whereArgs: [targetNorm, targetCanon, '${targetCanon}F'],
        limit: 1,
      );
      Map<String, Object?>? currentTargetRow =
          targetRows.isNotEmpty ? targetRows.first : null;

      for (final raw in syntheticLedgerRows) {
        final oldEntry = ProfileLedgerEntry.fromRow(raw);
        if (currentTargetRow == null) {
          final upgraded = oldEntry.copyWith(iccid: targetNorm);
          await tx.insert(
            'profile_ledger',
            upgraded.toRow(),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
          currentTargetRow = upgraded.toRow();
        } else {
          final existingTarget = ProfileLedgerEntry.fromRow(currentTargetRow);
          final merged = existingTarget.copyWith(
            displayLabel: existingTarget.displayLabel ?? oldEntry.displayLabel,
            phoneNumber: existingTarget.phoneNumber ?? oldEntry.phoneNumber,
            balance: existingTarget.balance ?? oldEntry.balance,
            cycleCost: existingTarget.cycleCost ?? oldEntry.cycleCost,
            cycleDays: existingTarget.cycleDays ?? oldEntry.cycleDays,
            lastKeepaliveMs:
                existingTarget.lastKeepaliveMs ?? oldEntry.lastKeepaliveMs,
            nextExpiryMs: existingTarget.nextExpiryMs ?? oldEntry.nextExpiryMs,
            keepaliveMethod:
                existingTarget.keepaliveMethod ?? oldEntry.keepaliveMethod,
            notes: existingTarget.notes ?? oldEntry.notes,
          );
          await tx.insert(
            'profile_ledger',
            merged.toRow(),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
          currentTargetRow = merged.toRow();
        }
        await tx.delete(
          'profile_ledger',
          where: 'iccid = ?',
          whereArgs: [oldEntry.iccid],
        );
        migrated = true;
      }

      final updatedBindings = await tx.update(
        'bound_services',
        {'iccid': targetNorm},
        where: 'iccid LIKE ? OR iccid LIKE ?',
        whereArgs: ['$prefix%', '$fallbackAnyPlmnPrefix%'],
      );
      if (updatedBindings > 0) migrated = true;

      await tx.update(
        'binding_history',
        {'from_iccid': targetNorm},
        where: 'from_iccid LIKE ? OR from_iccid LIKE ?',
        whereArgs: ['$prefix%', '$fallbackAnyPlmnPrefix%'],
      );
      await tx.update(
        'binding_history',
        {'to_iccid': targetNorm},
        where: 'to_iccid LIKE ? OR to_iccid LIKE ?',
        whereArgs: ['$prefix%', '$fallbackAnyPlmnPrefix%'],
      );
    });

    if (migrated && _useGlobalCache) {
      await warmCache();
    }
    return migrated;
  }

  Future<BoundServiceEntry> addBinding(BoundServiceEntry entry) async {
    final norm = normalizeIccid(entry.iccid);
    final db = await _db();
    final row = entry.copyWith(iccid: norm).toRow()..remove('id');
    final id = await db.insert('bound_services', row);
    if (_useGlobalCache) {
      await warmCache();
    }
    return entry.copyWith(id: id, iccid: norm);
  }

  Future<void> updateBinding(BoundServiceEntry entry) async {
    if (entry.id == null) {
      throw ArgumentError('Cannot update BoundServiceEntry without id');
    }
    final db = await _db();
    final now = DateTime.now().millisecondsSinceEpoch;
    final row = entry
        .copyWith(iccid: normalizeIccid(entry.iccid), updatedAtMs: now)
        .toRow()
      ..remove('id');
    await db.update(
      'bound_services',
      row,
      where: 'id = ?',
      whereArgs: [entry.id],
    );
    if (_useGlobalCache) {
      await warmCache();
    }
  }

  Future<void> deleteBinding(int id) async {
    final db = await _db();
    await db.delete('bound_services', where: 'id = ?', whereArgs: [id]);
    if (_useGlobalCache) {
      await warmCache();
    }
  }

  /// Migrates a bound service to a new ICCID/phone and appends an audit entry.
  Future<void> migrateBinding({
    required int bindingId,
    required String toIccid,
    String? toPhoneNumber,
    String? note,
  }) async {
    final targetIccid = normalizeIccid(toIccid);
    if (targetIccid.isEmpty) throw ArgumentError('Target ICCID cannot be empty');
    final db = await _db();
    final now = DateTime.now().millisecondsSinceEpoch;

    await db.transaction((tx) async {
      final rows = await tx.query(
        'bound_services',
        where: 'id = ?',
        whereArgs: [bindingId],
        limit: 1,
      );
      if (rows.isEmpty) return;
      final current = BoundServiceEntry.fromRow(rows.first);
      final cleanPhone =
          (toPhoneNumber != null && toPhoneNumber.trim().isNotEmpty)
              ? toPhoneNumber.trim()
              : null;
      await tx.update(
        'bound_services',
        {
          'iccid': targetIccid,
          'phone_number': cleanPhone,
          'updated_at_ms': now,
        },
        where: 'id = ?',
        whereArgs: [bindingId],
      );
      await tx.insert('binding_history', {
        'bound_service_id': bindingId,
        'service_name': current.serviceName,
        'from_iccid': current.iccid,
        'to_iccid': targetIccid,
        'note': note,
        'changed_at_ms': now,
      });
    });
    if (_useGlobalCache) {
      await warmCache();
    }
  }

  Future<List<BindingHistoryEntry>> listBindingHistory({int limit = 50}) async {
    final db = await _db();
    final rows = await db.query(
      'binding_history',
      orderBy: 'changed_at_ms DESC',
      limit: limit,
    );
    return rows.map(BindingHistoryEntry.fromRow).toList();
  }
}
