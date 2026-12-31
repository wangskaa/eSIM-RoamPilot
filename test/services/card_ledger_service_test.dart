import 'package:nlpa2/services/card_ledger_service.dart';
import 'package:nlpa2/services/card_vault_service.dart';
import 'package:nlpa2/services/profile_metadata_service.dart';
import 'package:nlpa2/services/remote_gateway_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
  });

  group('CardLedgerService pure calculations', () {
    test('computeNextExpiry extends from today or preserves original expiry', () {
      final now = DateTime(2026, 12, 22);
      final currentExpiry = DateTime(2027, 1, 10);

      final fromToday = CardLedgerService.computeNextExpiry(
        currentExpiry: currentExpiry,
        cycleDays: 180,
        fromToday: true,
        now: now,
      );
      expect(fromToday, DateTime(2027, 6, 20));

      final fromExpiry = CardLedgerService.computeNextExpiry(
        currentExpiry: currentExpiry,
        cycleDays: 30,
        fromToday: false,
        now: now,
      );
      expect(fromExpiry, DateTime(2027, 2, 9));
    });

    test('summarize aggregates urgency counts, balances, and monthly cost', () {
      final now = DateTime(2026, 12, 22);
      final ledgers = [
        ProfileLedgerEntry(
          iccid: '8944150000000000001',
          balance: 10.0,
          currency: 'GBP',
          cycleCost: 0.30,
          cycleDays: 180,
          nextExpiryMs: DateTime(2026, 12, 20).millisecondsSinceEpoch, // expired
          updatedAtMs: now.millisecondsSinceEpoch,
        ),
        ProfileLedgerEntry(
          iccid: '8944200000000000002',
          balance: 5.0,
          currency: 'GBP',
          cycleCost: 3.0,
          cycleDays: 30,
          nextExpiryMs: DateTime(2026, 12, 27).millisecondsSinceEpoch, // <=7d
          updatedAtMs: now.millisecondsSinceEpoch,
        ),
        ProfileLedgerEntry(
          iccid: '8901260000000000003',
          balance: 12.0,
          currency: 'USD',
          cycleCost: 3.0,
          cycleDays: 30,
          nextExpiryMs: DateTime(2027, 1, 10).millisecondsSinceEpoch, // <=30d
          updatedAtMs: now.millisecondsSinceEpoch,
        ),
      ];
      final summary = CardLedgerService.summarize(ledgers, const [], now: now);
      expect(summary.totalCards, 3);
      expect(summary.expiredCount, 1);
      expect(summary.expiring7DaysCount, 1);
      expect(summary.expiring30DaysCount, 1);
      expect(summary.balanceByCurrency['GBP'], closeTo(15.0, 0.001));
      expect(summary.balanceByCurrency['USD'], closeTo(12.0, 0.001));
      expect(
        summary.estimatedMonthlyCostByCurrency['GBP'],
        closeTo(3.05, 0.001),
      );
      expect(
        summary.estimatedMonthlyCostByCurrency['USD'],
        closeTo(3.0, 0.001),
      );
    });
  });

  group('CardLedgerService SQLite persistence', () {
    late Database db;
    late CardLedgerService ledger;

    setUp(() async {
      db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      ledger = CardLedgerService.withDatabase(() async => db);
    });

    tearDown(() async {
      await db.close();
    });

    test('markKeepAliveDone updates expiry and deducts balance', () async {
      final now = DateTime(2026, 12, 22);
      await ledger.upsertLedger(
        ProfileLedgerEntry(
          iccid: '8944 1500 0000 0000 001',
          displayLabel: 'UK VOXI',
          phoneNumber: '+447700900123',
          balance: 10.0,
          currency: 'GBP',
          cycleCost: 0.50,
          cycleDays: 180,
          nextExpiryMs: DateTime(2026, 12, 25).millisecondsSinceEpoch,
          updatedAtMs: now.millisecondsSinceEpoch,
        ),
      );

      final updated = await ledger.markKeepAliveDone(
        '8944150000000000001',
        fromToday: true,
        deductedCost: 0.50,
        now: now,
      );
      expect(updated, isNotNull);
      expect(updated!.balance, closeTo(9.5, 0.001));
      expect(updated.nextExpiry, DateTime(2027, 6, 20));
    });

    test('service bindings support ICCID lookup (including F pad) and migration history', () async {
      final now = DateTime(2026, 12, 22).millisecondsSinceEpoch;
      final added = await ledger.addBinding(
        BoundServiceEntry(
          iccid: '8944150000000000001',
          phoneNumber: '+447700900123',
          serviceName: 'Telegram',
          accountHint: '@demo',
          category: 'social',
          createdAtMs: now,
          updatedAtMs: now,
        ),
      );

      // Should match even when profile ICCID has trailing 'F' padding.
      final foundWithF = await ledger.listBindingsForIccid(
        '8944150000000000001F',
      );
      expect(foundWithF, hasLength(1));
      expect(foundWithF.first.serviceName, 'Telegram');

      await ledger.migrateBinding(
        bindingId: added.id!,
        toIccid: '8944200000000000002',
        toPhoneNumber: '+447700900999',
        note: 'Moved before VOXI swap',
      );

      expect(await ledger.listBindingsForIccid('8944150000000000001'), isEmpty);
      final moved = await ledger.listBindingsForIccid('8944200000000000002');
      expect(moved, hasLength(1));
      expect(moved.first.phoneNumber, '+447700900999');

      final history = await ledger.listBindingHistory();
      expect(history, hasLength(1));
      expect(history.first.fromIccid, '8944150000000000001');
      expect(history.first.toIccid, '8944200000000000002');
      expect(history.first.note, 'Moved before VOXI swap');
    });

    test('syncs keep-alive deadlines to scheduled_notifications and remote gateway snapshot', () async {
      await db.execute('''
        CREATE TABLE scheduled_notifications (
          text TEXT,
          scheduledDate INTEGER,
          iccid TEXT,
          lastUpdated INTEGER,
          eid TEXT,
          PRIMARY KEY (text, scheduledDate)
        )
      ''');
      final now = DateTime(2026, 12, 23);
      await ledger.upsertLedger(
        ProfileLedgerEntry(
          iccid: '8944150000000000099',
          displayLabel: 'UK VOXI',
          phoneNumber: '+447700900111',
          balance: 10.0,
          currency: 'GBP',
          cycleDays: 180,
          nextExpiryMs: DateTime(2026, 12, 28).millisecondsSinceEpoch,
          keepaliveSmsPeer: '+447700900000',
          keepaliveSmsBody: 'Hi',
          updatedAtMs: now.millisecondsSinceEpoch,
        ),
        eid: '89049032000000000000000000000001',
      );

      final loaded = await ledger.getLedger('8944150000000000099');
      expect(loaded?.keepaliveSmsPeer, '+447700900000');
      expect(loaded?.keepaliveSmsBody, 'Hi');

      final sched = await db.query('scheduled_notifications');
      expect(sched, hasLength(1));
      expect(sched.first['text'], '保号提醒 · UK VOXI');

      final vault = CardVaultService.withDatabase(() async => db);
      await vault.addEntry(
        DormantEsimEntry(
          nickname: 'Spare 3HK',
          lpaCode: 'LPA:1\$rsp.three.com.hk\$M1',
          smdpAddress: 'rsp.three.com.hk',
          matchingId: 'M1',
          createdAtMs: now.millisecondsSinceEpoch,
          updatedAtMs: now.millisecondsSinceEpoch,
        ),
      );

      final snap = await RemoteGatewayService.buildCardLedgerSnapshot(
        ledgerService: ledger,
        vaultService: vault,
        now: now,
      );
      final summary = snap['summary'] as Map<String, Object?>;
      expect(summary['totalCards'], 1);
      expect(summary['expiring7DaysCount'], 1);
      expect(summary['dormantVaultCount'], 1);

      final vowifiSnap = RemoteGatewayService.buildExternalVoWifiSnapshot(
        null,
        false,
      );
      expect(vowifiSnap['active'], isFalse);
      expect(vowifiSnap['phase'], 'idle');

      await ledger.deleteLedger('8944150000000000099');
      expect(await db.query('scheduled_notifications'), isEmpty);

      // Trailing BCD 'F' mismatch between stored and deleted ICCID must still delete cleanly.
      await ledger.upsertLedger(
        ProfileLedgerEntry(
          iccid: '8944150000000000123F',
          displayLabel: 'TrailingF Card',
          nextExpiryMs: now.add(const Duration(days: 30)).millisecondsSinceEpoch,
          updatedAtMs: now.millisecondsSinceEpoch,
        ),
      );
      expect(await ledger.getLedger('8944150000000000123'), isNotNull);
      await ledger.deleteLedger('8944150000000000123');
      expect(await ledger.getLedger('8944150000000000123F'), isNull);
      expect(await db.query('scheduled_notifications'), isEmpty);
    });

    test('bidirectionally syncs TG Cron Keep-Alive rules and App Ledger without losing balances', () async {
      SharedPreferences.setMockInitialValues({});
      final baseMs = DateTime(2026, 12, 1).millisecondsSinceEpoch;
      final rule = KeepAliveCronRule(
        iccid: '89441000400316802273F',
        alias: 'VO9244',
        intervalDays: 90,
        dwellSeconds: 180,
        lastRunEpochMillis: baseMs,
        readerId: 'omapi:SIM1',
        chipSelector: 'estk:SE0',
      );

      // Direction 1: TG Cron -> App Ledger (creates ledger row automatically)
      final imported = await ledger.syncFromCronRules([rule]);
      expect(imported, 1);
      final synced = await ledger.getLedger('89441000400316802273F');
      expect(synced, isNotNull);
      expect(synced!.displayLabel, 'VO9244');
      expect(synced.cycleDays, 90);
      expect(synced.nextExpiryMs, rule.nextRunEpochMillis);

      // User adds balance & phone in App Ledger; newer TG Cron run must preserve them.
      await ledger.upsertLedger(
        synced.copyWith(balance: 15.5, phoneNumber: '+447700900123'),
      );
      final newerRunMs = DateTime(2026, 12, 23).millisecondsSinceEpoch;
      final updatedCount = await ledger.syncFromCronRules([
        KeepAliveCronRule(
          iccid: '89441000400316802273',
          alias: 'VO9244',
          intervalDays: 180,
          dwellSeconds: 180,
          lastRunEpochMillis: newerRunMs,
        ),
      ]);
      expect(updatedCount, 1);
      final afterCron = await ledger.getLedger('89441000400316802273F');
      expect(afterCron!.balance, 15.5);
      expect(afterCron.phoneNumber, '+447700900123');
      expect(afterCron.cycleDays, 180);
      expect(afterCron.lastKeepaliveMs, newerRunMs);

      // Direction 2: App Ledger -> TG Cron (upsert, stamp, remove)
      await RemoteGatewayService.instance.upsertCronKeepAliveRuleFromLedger(
        iccid: '89441000400316802273',
        alias: 'VO9244',
        intervalDays: 120,
        lastRunEpochMillis: baseMs,
      );
      var cronRules = await RemoteGatewayService.instance.loadCronKeepAliveRules();
      expect(cronRules, hasLength(1));
      expect(cronRules.first.intervalDays, 120);

      await RemoteGatewayService.instance.stampCronKeepAliveRunByIccid(
        '89441000400316802273F',
        runAtMs: newerRunMs,
        intervalDays: 180,
      );
      cronRules = await RemoteGatewayService.instance.loadCronKeepAliveRules();
      expect(cronRules.first.lastRunEpochMillis, newerRunMs);
      expect(cronRules.first.intervalDays, 180);

      await RemoteGatewayService.instance.removeCronKeepAliveRuleByIccid(
        '89441000400316802273',
      );
      expect(
        await RemoteGatewayService.instance.loadCronKeepAliveRules(),
        isEmpty,
      );
    });

    test('early completion slides both App Ledger and TG Cron forward from completion date', () async {
      SharedPreferences.setMockInitialValues({});
      const iccid = '89441000400316809999';
      final startDay = DateTime(2026, 12, 1);
      final initialExpiry = CardLedgerService.computeNextExpiry(
        cycleDays: 180,
        fromToday: true,
        now: startDay,
      );
      // 2026-12-01 + 180 calendar days = 2027-05-30
      expect(initialExpiry, DateTime(2027, 5, 30));

      await ledger.upsertLedger(
        ProfileLedgerEntry(
          iccid: iccid,
          displayLabel: 'VOXI 180d',
          cycleDays: 180,
          lastKeepaliveMs: startDay.millisecondsSinceEpoch,
          nextExpiryMs: initialExpiry.millisecondsSinceEpoch,
          updatedAtMs: startDay.millisecondsSinceEpoch,
        ),
      );
      await RemoteGatewayService.instance.upsertCronKeepAliveRuleFromLedger(
        iccid: iccid,
        alias: 'VOXI 180d',
        intervalDays: 180,
        lastRunEpochMillis: CardLedgerService.cronAnchorMsForExpiry(
          initialExpiry,
          180,
        ),
      );

      // Early completion on 2026-12-20 (19 days after Dec 1) -> slides +19 days to 2027-06-18
      final earlyDone = DateTime(2026, 12, 20);
      final updated = await ledger.markKeepAliveDone(
        iccid,
        fromToday: true,
        now: earlyDone,
      );
      expect(updated, isNotNull);
      expect(updated!.nextExpiry, DateTime(2027, 6, 18));
      expect(
        updated.nextExpiry!.difference(initialExpiry).inDays,
        earlyDone.difference(startDay).inDays,
      );

      await RemoteGatewayService.instance.stampCronKeepAliveRunByIccid(
        iccid,
        runAtMs: CardLedgerService.cronAnchorMsForExpiry(
          updated.nextExpiry!,
          180,
        ),
        intervalDays: 180,
      );
      final rules = await RemoteGatewayService.instance.loadCronKeepAliveRules();
      expect(rules, hasLength(1));
      final tgNextDate = DateTime.fromMillisecondsSinceEpoch(
        rules.first.nextRunEpochMillis,
      );
      expect(tgNextDate.year, 2027);
      expect(tgNextDate.month, 6);
      expect(tgNextDate.day, 18);
    });

    test('syncFromLegacyMetadata seeds DateTag & MSISDN without overwriting user ledger edits', () async {
      final profiles = [
        ProfileMetadata(
          iccid: '8944150000000001111F',
          nickname: '英国 VOXI 主力',
          providerName: 'Vodafone UK',
          mcc: '234',
          mnc: '15',
          tags: const ['d:270619:半年发短信保号'],
          lastSeen: DateTime(2026, 12, 23),
        ),
        ProfileMetadata(
          iccid: '8944150000000002222',
          nickname: '无日期普通流量卡',
          providerName: 'Jetpac',
          tags: const ['t:travel'],
          lastSeen: DateTime(2026, 12, 23),
        ),
      ];
      final msisdnMap = <String, String>{
        '8944150000000001111F': '+447700900555',
      };

      // First sync seeds only the profile that carries a legacy DateTag
      final seededCount = await ledger.syncFromLegacyMetadata(
        profiles: profiles,
        lookupMsisdn: (iccid) async => msisdnMap[iccid],
      );
      expect(seededCount, 1);

      final seeded = await ledger.getLedger('8944150000000001111');
      expect(seeded, isNotNull);
      expect(seeded!.displayLabel, '英国 VOXI 主力');
      expect(seeded.phoneNumber, '+447700900555');
      expect(seeded.notes, '半年发短信保号');
      expect(seeded.nextExpiry?.year, 2027);
      expect(seeded.nextExpiry?.month, 6);
      expect(seeded.nextExpiry?.day, 19);
      expect(await ledger.getLedger('8944150000000002222'), isNull);

      // User customizes balance, phone & label; subsequent sync must NOT overwrite them
      await ledger.upsertLedger(
        seeded.copyWith(
          displayLabel: '自定义名称 VOXI',
          phoneNumber: '+447700900888',
          balance: 20.0,
        ),
      );
      final resynced = await ledger.syncFromLegacyMetadata(
        profiles: profiles,
        lookupMsisdn: (iccid) async => msisdnMap[iccid],
      );
      expect(resynced, 0);
      final preserved = await ledger.getLedger('8944150000000001111F');
      expect(preserved!.displayLabel, '自定义名称 VOXI');
      expect(preserved.phoneNumber, '+447700900888');
      expect(preserved.balance, 20.0);
    });
  });
}
