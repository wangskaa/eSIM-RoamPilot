import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:nlpa2/adapter/euicc_adapter.dart';
import 'package:nlpa2/services/card_vault_service.dart';
import 'package:nlpa2/services/remote_gateway_service.dart';
import 'package:nlpa2/services/secure_vault_service.dart';
import 'package:nlpa2/services/sim_pin_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  const testChannel = MethodChannel('test/secure_vault_mock');
  late SecureVaultService mockVault;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    var nonce = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(testChannel, (call) async {
          final args = Map<String, dynamic>.from(call.arguments as Map);
          if (call.method == 'encrypt') {
            nonce++;
            final plain = args['plaintext'] as String;
            return 'enc:v1:$nonce:${base64Encode(utf8.encode(plain))}';
          }
          if (call.method == 'decrypt') {
            final cipher = args['ciphertext'] as String;
            final payload = cipher.split(':').last;
            return utf8.decode(base64Decode(payload));
          }
          if (call.method == 'updateKeepAliveWidget') {
            return true;
          }
          return null;
        });
    mockVault = const SecureVaultService(
      channel: testChannel,
      forceNative: true,
    );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(testChannel, null);
  });

  test('SecureVaultService encrypts/decrypts and preserves legacy plaintext', () async {
    final cipher = await mockVault.protect('LPA:1\$rsp.example.com\$ABC');
    expect(SecureVaultService.isEncrypted(cipher), isTrue);
    expect(await mockVault.unprotect(cipher), 'LPA:1\$rsp.example.com\$ABC');
    expect(await mockVault.unprotect('plain-legacy'), 'plain-legacy');
  });

  test('SimPinService stores encrypted PIN and auto-unlocks safely before VoWiFi', () async {
    await SimPinService.saveRememberedPin(
      '8944150000000000001',
      '1234',
      vault: mockVault,
    );
    expect(
      await SimPinService.loadRememberedPin(
        '8944150000000000001',
        vault: mockVault,
      ),
      '1234',
    );

    // Case 1: 3 attempts remaining -> auto-unlock succeeds.
    final okAdapter = _FakePinAdapter(remaining: 3);
    final okReader = Reader(id: 'ccid:1', name: 'USB', source: okAdapter);
    final res = await const SimPinService().tryAutoUnlockBeforeVoWifi(
      okAdapter,
      okReader,
      iccid: '8944150000000000001',
      vault: mockVault,
    );
    expect(res?.state, SimPinState.verified);
    expect(okAdapter.verifyCalls, 1);

    // Case 2: Only 1 attempt left -> MUST NOT send VERIFY to avoid PUK lock.
    final lastAdapter = _FakePinAdapter(remaining: 1);
    final lastReader = Reader(id: 'ccid:2', name: 'USB', source: lastAdapter);
    final guarded = await const SimPinService().tryAutoUnlockBeforeVoWifi(
      lastAdapter,
      lastReader,
      iccid: '8944150000000000001',
      vault: mockVault,
    );
    expect(guarded?.state, SimPinState.pinRequired);
    expect(guarded?.isLastAttempt, isTrue);
    expect(lastAdapter.verifyCalls, 0);
  });

  test('CardVaultService encrypts LPA at rest and deduplicates accurately', () async {
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    addTearDown(db.close);
    final vault = CardVaultService.withDatabase(() async => db, crypto: mockVault);
    final now = DateTime(2026, 12, 23).millisecondsSinceEpoch;
    await vault.addEntry(
      DormantEsimEntry(
        nickname: 'VOXI Encrypted',
        lpaCode: 'LPA:1\$rsp.vodafone.co.uk\$SECRET-1',
        smdpAddress: 'rsp.vodafone.co.uk',
        matchingId: 'SECRET-1',
        confirmationCode: '9988',
        createdAtMs: now,
        updatedAtMs: now,
      ),
    );

    // Raw database row must hold ciphertext for lpa_code, matching_id, and confirmation_code.
    final rawRows = await db.query('dormant_esim_vault');
    expect(rawRows, hasLength(1));
    expect(
      (rawRows.first['lpa_code'] as String).startsWith('enc:v1:'),
      isTrue,
    );
    expect(
      (rawRows.first['matching_id'] as String).startsWith('enc:v1:'),
      isTrue,
    );
    expect(
      (rawRows.first['confirmation_code'] as String).startsWith('enc:v1:'),
      isTrue,
    );

    // Decrypted service reads & dedup match plaintext transparently.
    final found = await vault.findByLpa('LPA:1\$rsp.vodafone.co.uk\$SECRET-1');
    expect(found, isNotNull);
    expect(found!.lpaCode, 'LPA:1\$rsp.vodafone.co.uk\$SECRET-1');
    expect(found.matchingId, 'SECRET-1');
    expect(found.confirmationCode, '9988');

    // Legacy pre-hardening row with plaintext matching_id still reconstructs LPA
    // when lpa_code came from another device's KeyStore, whereas encrypted
    // matching_id suppresses raw enc:v1: ciphertext without leaking secrets.
    await db.insert('dormant_esim_vault', {
      'nickname': 'VOXI Legacy Plain MatchingId',
      'lpa_code': 'enc:v1:old:AAAA',
      'smdp_address': 'rsp.vodafone.co.uk',
      'matching_id': 'LEGACY-1',
      'confirmation_code': 'enc:v1:old:BBBB',
      'currency': 'USD',
      'status': 'dormant',
      'created_at_ms': now - 1000,
      'updated_at_ms': now - 1000,
    });

    const failingChannel = MethodChannel('test/foreign_keystore_fail');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(failingChannel, (call) async {
          throw PlatformException(code: 'DECRYPT_FAILED', message: 'AEADBadTag');
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(failingChannel, null),
    );
    final foreignVault = CardVaultService.withDatabase(
      () async => db,
      crypto: const SecureVaultService(
        channel: failingChannel,
        forceNative: true,
      ),
    );
    final recovered = await foreignVault.listEntries();
    expect(recovered, hasLength(2));
    final encryptedModern = recovered.firstWhere(
      (e) => e.nickname == 'VOXI Encrypted',
    );
    expect(encryptedModern.lpaCode, isEmpty);
    expect(encryptedModern.matchingId, isEmpty);
    expect(encryptedModern.confirmationCode, isNull);

    final legacyPlain = recovered.firstWhere(
      (e) => e.nickname == 'VOXI Legacy Plain MatchingId',
    );
    expect(legacyPlain.lpaCode, 'LPA:1\$rsp.vodafone.co.uk\$LEGACY-1');
    expect(legacyPlain.confirmationCode, isNull);
  });

  test('formatTelegramLedgerReply renders counts, balances, and commands', () {
    final text = RemoteGatewayService.formatTelegramLedgerReply({
      'summary': {
        'totalCards': 2,
        'expiredCount': 1,
        'expiring7DaysCount': 1,
        'dormantVaultCount': 3,
        'balanceByCurrency': {'GBP': 12.5},
      },
      'ledgers': [
        {
          'iccid': '8944150000000000001',
          'label': 'UK VOXI',
          'daysUntilExpiry': -2,
        },
        {
          'iccid': '8944200000000000002',
          'label': 'Three UK',
          'daysUntilExpiry': 4,
        },
      ],
    });
    expect(text, contains('<b>在管卡片：</b><code>2 张</code>'));
    expect(text, contains('<b>备用囤卡：</b><code>3 张</code>'));
    expect(text, contains('GBP 12.50'));
    expect(text, contains('UK VOXI'));
    expect(text, contains('/keepalive done'));
  });
}

class _FakePinAdapter extends BaseAdapter {
  _FakePinAdapter({required this.remaining}) : super(Logger('FakePinAdapter'));

  final int remaining;
  int verifyCalls = 0;

  @override
  Future<List<Reader>> listReaders({bool force = false}) async => [];
  @override
  Future<void> connect(Reader reader) async => updateConnectedReader(reader);
  @override
  Future<void> disconnect() async => updateConnectedReader(null);
  @override
  Future<Channel> openChannel({List<String>? aids}) =>
      throw UnimplementedError();
  @override
  Stream<EuiccPortState> get stateStream => const Stream.empty();
  @override
  bool get requiresRefresh => false;
  @override
  String? get lastAtr => null;

  @override
  Future<Uint8List> sendRawApdu(Uint8List apdu) async {
    if (apdu[1] == 0xA4) return Uint8List.fromList([0x90, 0x00]);
    if (apdu[1] == 0x20 && apdu[4] == 0x00) {
      return Uint8List.fromList([0x63, 0xC0 | remaining]);
    }
    if (apdu[1] == 0x20 && apdu[4] == 0x08) {
      verifyCalls++;
      return Uint8List.fromList([0x90, 0x00]);
    }
    return Uint8List.fromList([0x90, 0x00]);
  }
}
