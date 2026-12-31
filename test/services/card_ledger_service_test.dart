import 'package:flutter/material.dart';
import 'package:nlpa2/l10n/app_localizations.dart';
import 'package:nlpa2/pages/card_ledger_page.dart';
import 'package:nlpa2/services/card_ledger_service.dart';
import 'package:nlpa2/services/card_vault_service.dart';
import 'package:nlpa2/services/profile_metadata_service.dart';
import 'package:nlpa2/services/remote_gateway_service.dart';
import 'package:nlpa2/theme/app_theme.dart';
import 'package:nlpa2/widgets/common/pilot_visuals.dart';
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

    test('migrateBinding and updateBinding clear previous phone_number when set to null', () async {
      final now = DateTime(2026, 12, 31).millisecondsSinceEpoch;
      final added = await ledger.addBinding(
        BoundServiceEntry(
          iccid: '89492026266006531057',
          phoneNumber: '+4915229516006',
          serviceName: 'Telegram',
          category: 'social',
          createdAtMs: now,
          updatedAtMs: now,
        ),
      );

      await ledger.migrateBinding(
        bindingId: added.id!,
        toIccid: '89995010000000000543',
        toPhoneNumber: null,
        note: '切至无号码卡',
      );

      final migrated = await ledger.listBindingsForIccid(
        '89995010000000000543',
      );
      expect(migrated, hasLength(1));
      expect(migrated.first.phoneNumber, isNull);

      final second = await ledger.addBinding(
        BoundServiceEntry(
          iccid: '89995010000000000543',
          phoneNumber: '+4915229516006',
          serviceName: 'Wise',
          category: 'finance',
          createdAtMs: now,
          updatedAtMs: now,
        ),
      );
      await ledger.updateBinding(
        BoundServiceEntry(
          id: second.id,
          iccid: second.iccid,
          phoneNumber: null,
          serviceName: second.serviceName,
          category: second.category,
          createdAtMs: second.createdAtMs,
          updatedAtMs: now + 1,
        ),
      );
      final afterEdit = (await ledger.listAllBindings()).firstWhere(
        (b) => b.id == second.id,
      );
      expect(afterEdit.phoneNumber, isNull);
    });

    test('upgradeSyntheticPhysicalSlotKey seamlessly migrates ledger, bound services, and history to real ICCID', () async {
      final now = DateTime(2026, 12, 31).millisecondsSinceEpoch;
      await ledger.upsertLedger(
        ProfileLedgerEntry(
          iccid: 'phys_slot_1_53005_0',
          displayLabel: 'SIM 2 · Skinny',
          balance: 15.0,
          currency: 'NZD',
          cycleDays: 365,
          nextExpiryMs: DateTime(2027, 7, 28).millisecondsSinceEpoch,
          updatedAtMs: now,
        ),
      );
      final bound = await ledger.addBinding(
        BoundServiceEntry(
          iccid: 'phys_slot_1_53005_0',
          serviceName: 'ANZ Bank NZ',
          category: 'finance',
          createdAtMs: now,
          updatedAtMs: now,
        ),
      );
      expect(bound.iccid, 'PHYS_SLOT_1_53005_0');

      final migrated = await ledger.upgradeSyntheticPhysicalSlotKey(
        slotIndex: 1,
        mcc: '530',
        mnc: '05',
        realIccid: '8964050000001234567F',
      );
      expect(migrated, isTrue);

      expect(await ledger.getLedger('phys_slot_1_53005_0'), isNull);
      final upgradedLedger = await ledger.getLedger('8964050000001234567');
      expect(upgradedLedger, isNotNull);
      expect(upgradedLedger!.displayLabel, 'SIM 2 · Skinny');
      expect(upgradedLedger.balance, closeTo(15.0, 0.001));

      final upgradedBindings = await ledger.listBindingsForIccid(
        '8964050000001234567',
      );
      expect(upgradedBindings, hasLength(1));
      expect(upgradedBindings.first.serviceName, 'ANZ Bank NZ');
      expect(
        await ledger.listBindingsForIccid('phys_slot_1_53005_0'),
        isEmpty,
      );
    });
  });

  group('CardLedgerPage Service Bindings UI', () {
    test('IsoCountryBadge resolves physical SIM slot PLMN keys and carrier hints accurately', () {
      expect(
        IsoCountryBadge.resolveIso(
          iccid: 'phys_slot_1_53005_0',
          carrierHint: 'SIM 2 · Skinny',
        ),
        'NZ',
      );
      expect(
        IsoCountryBadge.resolveIso(
          iccid: 'PHYS_SLOT_0_46001_2',
          carrierHint: '中国联通',
        ),
        'CN',
      );
      expect(
        IsoCountryBadge.resolveIso(
          iccid: '89630000000000008838',
          carrierHint: 'Dito8838',
        ),
        'PH',
      );
      expect(
        IsoCountryBadge.resolveIso(
          iccid: 'custom_gv_1',
          carrierHint: '谷歌 voice',
        ),
        'US',
      );
    });

    testWidgets(
      'CardLedgerPage service bindings dialog clears phone when switching cards, supports 1-tap phone clear on edit, and migrates cleanly',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 2670);
        tester.view.devicePixelRatio = 3.0;
        addTearDown(tester.view.reset);

        SharedPreferences.setMockInitialValues({});
        final now = DateTime(2026, 12, 31).millisecondsSinceEpoch;
        final fakeLedger = _InMemoryBindingLedgerService(
          initialLedgers: [
            ProfileLedgerEntry(
              iccid: '89492026266006531057',
              displayLabel: 'De6006',
              phoneNumber: '+4915229516006',
              cycleDays: 180,
              nextExpiryMs: DateTime(2027, 1, 18).millisecondsSinceEpoch,
              updatedAtMs: now,
            ),
            ProfileLedgerEntry(
              iccid: '89995010000000000543',
              displayLabel: 'GEO543',
              phoneNumber: null,
              cycleDays: 180,
              nextExpiryMs: DateTime(2027, 1, 30).millisecondsSinceEpoch,
              updatedAtMs: now,
            ),
          ],
          initialBindings: [
            BoundServiceEntry(
              id: 1,
              iccid: '89995010000000000543',
              phoneNumber: '+4915229516006',
              serviceName: 'Wise',
              category: 'finance',
              createdAtMs: now,
              updatedAtMs: now,
            ),
          ],
        );

        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            theme: AppTheme.theme(false),
            home: CardLedgerPage(
              service: fakeLedger,
              initialTab: 2,
              connectedCards: const [
                ConnectedCardRef(
                  iccid: 'phys_slot_1_53005_0',
                  label: 'SIM 2 · Skinny',
                ),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Create new binding: default card is De6006 (+4915229516006), switch to GEO543 (no phone)
        await tester.tap(find.text('新绑定'));
        await tester.pumpAndSettle();

        expect(find.text('当前：De6006'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('binding-preset-Telegram')));
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('binding-card-89995010000000000543')),
        );
        await tester.pumpAndSettle();
        expect(find.text('当前：GEO543'), findsOneWidget);

        await tester.tap(find.text('保存'));
        await tester.pumpAndSettle();

        final allAfterCreate = await fakeLedger.listAllBindings();
        final createdTg = allAfterCreate.firstWhere(
          (b) => b.serviceName == 'Telegram',
        );
        expect(createdTg.iccid, '89995010000000000543');
        expect(createdTg.category, 'social');
        // Must NOT inherit De6006's +4915229516006!
        expect(createdTg.phoneNumber, isNull);

        // 2. Tap existing 'Wise' card directly to edit & 1-tap clear its stray phone number
        await tester.tap(find.byKey(const ValueKey('binding-item-1')));
        await tester.pumpAndSettle();
        expect(find.text('编辑服务绑定'), findsOneWidget);
        final clearPhoneFinder = find.byTooltip('清空绑定号码');
        await tester.ensureVisible(clearPhoneFinder);
        await tester.pumpAndSettle();
        await tester.tap(clearPhoneFinder);
        await tester.pumpAndSettle();
        await tester.tap(find.text('保存'));
        await tester.pumpAndSettle();

        final updatedWise = (await fakeLedger.listAllBindings()).firstWhere(
          (b) => b.id == 1,
        );
        expect(updatedWise.phoneNumber, isNull);

        // 3. Migrate 'Telegram' to connected physical card 'SIM 2 · Skinny'
        final tgMenuFinder = find.descendant(
          of: find.byKey(ValueKey('binding-item-${createdTg.id}')),
          matching: find.byTooltip('绑定操作'),
        );
        await tester.tap(tgMenuFinder);
        await tester.pumpAndSettle();
        await tester.tap(find.text('换绑到另一张卡'));
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('migrate-card-PHYS_SLOT_1_53005_0')),
        );
        await tester.pumpAndSettle();
        expect(find.text('迁往：SIM 2 · Skinny'), findsOneWidget);
        await tester.tap(find.text('确认换绑'));
        await tester.pumpAndSettle();

        final skinnyBindings = await fakeLedger.listBindingsForIccid(
          'phys_slot_1_53005_0',
        );
        expect(skinnyBindings, hasLength(1));
        expect(skinnyBindings.first.serviceName, 'Telegram');
        expect(skinnyBindings.first.phoneNumber, isNull);
        expect(tester.takeException(), isNull);
      },
    );
  });
}

class _InMemoryBindingLedgerService extends CardLedgerService {
  _InMemoryBindingLedgerService({
    required List<ProfileLedgerEntry> initialLedgers,
    required List<BoundServiceEntry> initialBindings,
  }) : _ledgers = List<ProfileLedgerEntry>.of(initialLedgers),
       _bindings = List<BoundServiceEntry>.of(initialBindings),
       super.withDatabase(() => throw UnimplementedError());

  final List<ProfileLedgerEntry> _ledgers;
  final List<BoundServiceEntry> _bindings;
  final List<BindingHistoryEntry> _history = [];
  int _nextId = 100;

  @override
  Future<int> syncFromCronRules(List<KeepAliveCronRule> rules) async => 0;

  @override
  Future<List<ProfileLedgerEntry>> listLedgers() async =>
      List<ProfileLedgerEntry>.unmodifiable(_ledgers);

  @override
  Future<List<BoundServiceEntry>> listAllBindings() async =>
      List<BoundServiceEntry>.unmodifiable(_bindings);

  @override
  Future<List<BoundServiceEntry>> listBindingsForIccid(String iccid) async {
    final canon = CardLedgerService.canonicalIccidKey(iccid);
    return _bindings
        .where((b) => CardLedgerService.canonicalIccidKey(b.iccid) == canon)
        .toList();
  }

  @override
  Future<BoundServiceEntry> addBinding(BoundServiceEntry entry) async {
    final saved = BoundServiceEntry(
      id: _nextId++,
      iccid: CardLedgerService.normalizeIccid(entry.iccid),
      phoneNumber: entry.phoneNumber,
      serviceName: entry.serviceName,
      accountHint: entry.accountHint,
      category: entry.category,
      notes: entry.notes,
      createdAtMs: entry.createdAtMs,
      updatedAtMs: entry.updatedAtMs,
    );
    _bindings.add(saved);
    return saved;
  }

  @override
  Future<void> updateBinding(BoundServiceEntry entry) async {
    final idx = _bindings.indexWhere((b) => b.id == entry.id);
    if (idx >= 0) {
      _bindings[idx] = entry;
    }
  }

  @override
  Future<void> migrateBinding({
    required int bindingId,
    required String toIccid,
    String? toPhoneNumber,
    String? note,
  }) async {
    final idx = _bindings.indexWhere((b) => b.id == bindingId);
    if (idx < 0) return;
    final old = _bindings[idx];
    final normTo = CardLedgerService.normalizeIccid(toIccid);
    final cleanPhone =
        (toPhoneNumber != null && toPhoneNumber.trim().isNotEmpty)
            ? toPhoneNumber.trim()
            : null;
    _bindings[idx] = BoundServiceEntry(
      id: old.id,
      iccid: normTo,
      phoneNumber: cleanPhone,
      serviceName: old.serviceName,
      accountHint: old.accountHint,
      category: old.category,
      notes: old.notes,
      createdAtMs: old.createdAtMs,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    _history.insert(
      0,
      BindingHistoryEntry(
        id: _nextId++,
        boundServiceId: bindingId,
        serviceName: old.serviceName,
        fromIccid: old.iccid,
        toIccid: normTo,
        note: note,
        changedAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  @override
  Future<List<BindingHistoryEntry>> listBindingHistory({int limit = 50}) async =>
      List<BindingHistoryEntry>.unmodifiable(_history);
}
