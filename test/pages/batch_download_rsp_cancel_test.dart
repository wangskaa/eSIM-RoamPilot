import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:nlpa2/pages/batch_download_page.dart';

void main() {
  group('BatchRspCancelGuard', () {
    test(
      'cancels both eUICC and SM-DP+ session once when failure occurs after authenticateServer and before loadBoundProfilePackage',
      () async {
        final cancelledSet = <String>{};
        final euiccCalls = <List<int>>[];
        final smdpCalls = <Map<String, String>>[];

        final guard = BatchRspCancelGuard(
          cancelledTxnIds: cancelledSet,
          euiccCancel: (txnBytes) async {
            euiccCalls.add(txnBytes.toList());
            return Uint8List.fromList(<int>[0xBF, 0x41, 0x02, 0x80, 0x00]);
          },
          smdpCancel: ({
            required smdpAddress,
            required transactionId,
            required cancelSessionResponseBase64,
          }) async {
            smdpCalls.add(<String, String>{
              'smdpAddress': smdpAddress,
              'transactionId': transactionId,
              'cancelSessionResponse': cancelSessionResponseBase64,
            });
          },
        );

        guard.markSessionAuthenticated(
          transactionIdHex: 'deadbeef01',
          smdpAddress: 'smdp.example.com',
        );

        // Simulate failure during authenticateClient / CC dialog cancel / getBoundProfilePackage
        await guard.cancelIfPending();
        // Second call (e.g. outer catch re-entering) must be deduplicated
        await guard.cancelIfPending();

        expect(euiccCalls, hasLength(1));
        expect(euiccCalls.single, equals(<int>[0xDE, 0xAD, 0xBE, 0xEF, 0x01]));
        expect(smdpCalls, hasLength(1));
        expect(smdpCalls.single['smdpAddress'], equals('smdp.example.com'));
        expect(smdpCalls.single['transactionId'], equals('deadbeef01'));
        expect(
          base64Decode(smdpCalls.single['cancelSessionResponse']!),
          equals(<int>[0xBF, 0x41, 0x02, 0x80, 0x00]),
        );
      },
    );

    test(
      'does not send cancelSession once loadBoundProfilePackage has been entered',
      () async {
        var euiccCalled = false;
        var smdpCalled = false;
        final guard = BatchRspCancelGuard(
          cancelledTxnIds: <String>{},
          euiccCancel: (_) async {
            euiccCalled = true;
            return Uint8List.fromList(<int>[0x00]);
          },
          smdpCancel: ({
            required smdpAddress,
            required transactionId,
            required cancelSessionResponseBase64,
          }) async {
            smdpCalled = true;
          },
        );

        guard.markSessionAuthenticated(
          transactionIdHex: 'cafebabe02',
          smdpAddress: 'smdp.example.com',
        );
        guard.markBppLoadEntered();

        await guard.cancelIfPending();

        expect(euiccCalled, isFalse);
        expect(smdpCalled, isFalse);
      },
    );

    test(
      'swallows and redacts cancelSession failures without rethrowing',
      () async {
        final records = <LogRecord>[];
        final prevLevel = Logger.root.level;
        Logger.root.level = Level.INFO;
        final sub = Logger.root.onRecord.listen(records.add);
        addTearDown(() async {
          await sub.cancel();
          Logger.root.level = prevLevel;
        });

        final guard = BatchRspCancelGuard(
          cancelledTxnIds: <String>{},
          logger: Logger('BatchRspCancelGuardTest'),
          euiccCancel: (_) async => Uint8List.fromList(<int>[0xBF, 0x41, 0x00]),
          smdpCancel: ({
            required smdpAddress,
            required transactionId,
            required cancelSessionResponseBase64,
          }) async {
            throw Exception(
              'SM-DP+ error for LPA:1\$smdp.example.com\$SECRET-MATCH-CODE-9999',
            );
          },
        );

        guard.markSessionAuthenticated(
          transactionIdHex: '01020304',
          smdpAddress: 'smdp.example.com',
        );

        await guard.cancelIfPending();

        final combined = records.map((r) => r.message).join('\n');
        expect(combined, contains('Batch ES9+.cancelSession'));
        expect(combined, isNot(contains('SECRET-MATCH-CODE-9999')));
      },
    );
  });
}
