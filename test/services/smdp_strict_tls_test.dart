import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nlpa2/services/gsma_root_ci_certs.dart';
import 'package:nlpa2/services/smdp_client.dart';
import 'package:nlpa2/settings/app_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Ephemeral test-only ECDSA P-256 certificate + PKCS#12 bundle for 127.0.0.1 / localhost
// (password: 'testpass', valid 2026..2126). Used purely on loopback sockets in this test.
const String _loopbackTestCertPem = '''
-----BEGIN CERTIFICATE-----
MIIBXDCCAQOgAwIBAgIID1zTO6Zz+x8wCgYIKoZIzj0EAwIwFDESMBAGA1UEAxMJ
bG9jYWxob3N0MCAXDTI2MTIyNzA0MTMxN1oYDzIxMjYxMjAzMDQxMzE3WjAUMRIw
EAYDVQQDEwlsb2NhbGhvc3QwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAAR/0Bw4
oRO+Ajxsw4xupUEFPleHYSXaK5s9W9t7AmoPK9l4VwFyCm0ttCngWdtY4Ew3giLE
+qX9i4BFlfM30EkSoz0wOzAdBgNVHQ4EFgQU6EA2RUHUnrRXLHTw1+QHO2d7Ceww
GgYDVR0RBBMwEYIJbG9jYWxob3N0hwR/AAABMAoGCCqGSM49BAMCA0cAMEQCIAGz
rDfy54+MyJMFkATuNrE/CtVpIDEg2BjUBIEptd2iAiBGBF1vNcooSbVBzq9LuvsL
cGJ2rXkbVsYsKZGTiubjaA==
-----END CERTIFICATE-----
''';

const String _loopbackTestPkcs12Base64 =
    'MIID/AIBAzCCA6YGCSqGSIb3DQEHAaCCA5cEggOTMIIDjzCCASYGCSqGSIb3DQEHAaCCARcEggET'
    'MIIBDzCCAQsGCyqGSIb3DQEMCgECoIG9MIG6MGYGCSqGSIb3DQEFDTBZMDgGCSqGSIb3DQEFDDAr'
    'BBTkGs3g77GmPjY4A8YZVTqhQE4T2AICJxACASAwDAYIKoZIhvcNAgkFADAdBglghkgBZQMEASoE'
    'ENoUs/7hmC0S5oYb61yZE+0EUFYxBimGvBGsp90hqPEli4n+TMUmLY8vYpOkvGuAv99CEvEpLJub'
    'pyACXy5T3BZ5Obg2nsbge6kou2XSS5jvDiCYjM/oN+VbCeD/3R7cTtBtMTwwFwYJKoZIhvcNAQkU'
    'MQoeCABzAG0AZABwMCEGCSqGSIb3DQEJFTEUBBJUaW1lIDE3OTgzNDQ3OTc2ODQwggJhBgkqhkiG'
    '9w0BBwagggJSMIICTgIBADCCAkcGCSqGSIb3DQEHATBmBgkqhkiG9w0BBQ0wWTA4BgkqhkiG9w0B'
    'BQwwKwQUQosg+EPPQHafYCRCSORI36jWdioCAicQAgEgMAwGCCqGSIb3DQIJBQAwHQYJYIZIAWUD'
    'BAEqBBDlNRnfIHDbS00kX6eWDQD7gIIB0K8NVPuiOZB42r8ASCXTjmR49ztHDwo6kAQsNg+3ti9g'
    'U6zeKmobhKko8Jqg2QHxsIYn8JL6CJ8Vb3FY6QsAZKvdtGH8Bxz2L0VDcFMXwHVpt3S8YD2CMKEU'
    'gzzwDe2GKlJ4MKgnubCaRZqsqUnaPX7kreCGfn+hi0otjn99DZSzLBjG91ttJfS7yml8zZwgiQiP'
    'a+XpmQob5elwnKpOrrNxgXe2ZvS/eIeMfayZjGHdFU+qXWyL207gTZ0Pd7eE3moB6CO+dB8OShmD'
    'I88aOZ6g7kvHcEupjPq7Jy3YCfGUKOFXg69cj4L3O/LkRuskhpy2bw0Yz+22SP6/YbfF9mAqTnKf'
    'lI1ipN9CtzXNam99ULrgXGTF3pjv7dZvq8lZvx2X0ji7IakvHPpkRCMnvCJ0iiYeNbhdIteJV4zL'
    '6OFlydlcnrngQTmI+4CWVfYCsbDUgyOxpVRPk5f13g3QT0WABZL73aBbT4T/5b4s1+6CozlEmp1y'
    'Ezg3bUUGTujs3W5BXiKz6RTeW7Rxlzinovs/JZTJ7QoS0zty93YwapqSx967/uVKZqcYyQKqtdju'
    'UJISeEbxlSFM10+Ln4Atde/1Lr1ULYW0tXj7k5FGAb7dME0wMTANBglghkgBZQMEAgEFAAQgQFJ2'
    'd5PP+U3n+ehoR1++v2wxukkT/lyZDZjuGEs+cigEFFx7izTd778ORyOKBAODXplQAUKDAgInEA==';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => HttpOverrides.global = null);

  group('B5: Bundled GSMA Root CIs and optional strict SM-DP+ TLS verification', () {
    late HttpServer tlsServer;
    var receivedRequestBodies = <String>[];

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await AppSettings().init();
      await AppSettings().setStrictSmdpTlsVerification(false);
      SmdpClient.debugExtraTrustedPems = const <String>[];
      receivedRequestBodies = <String>[];

      final p12Bytes = base64.decode(_loopbackTestPkcs12Base64);
      final serverCtx = SecurityContext()
        ..useCertificateChainBytes(p12Bytes, password: 'testpass')
        ..usePrivateKeyBytes(p12Bytes, password: 'testpass');

      tlsServer = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        serverCtx,
      );
      tlsServer.listen((request) async {
        final body = await utf8.decoder.bind(request).join();
        receivedRequestBodies.add(body);
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'header': {
              'functionExecutionStatus': {'status': 'Executed-Success'},
            },
            'transactionId': 'TX-123',
          }),
        );
        await request.response.close();
      });
    });

    tearDown(() async {
      SmdpClient.debugExtraTrustedPems = const <String>[];
      await AppSettings().setStrictSmdpTlsVerification(false);
      await tlsServer.close(force: true);
    });

    test('every bundled GSMA Live Production Root CI PEM loads into BoringSSL SecurityContext', () {
      expect(GsmaRootCiCerts.liveProductionRootPems.length, 3);
      for (final pem in GsmaRootCiCerts.liveProductionRootPems) {
        final isolated = SecurityContext(withTrustedRoots: false);
        isolated.setTrustedCertificatesBytes(utf8.encode(pem));
      }
    });

    test('default off mode accepts non-WebPKI cert, while strict mode blocks untrusted cert before sending payload and allows trusted root', () async {
      final addr = '127.0.0.1:${tlsServer.port}';

      // 1. Default compatibility mode (strictSmdpTlsVerification == false): succeeds.
      expect(AppSettings().strictSmdpTlsVerification, isFalse);
      final compatRes = await SmdpClient.post(
        smdpAddress: addr,
        endpoint: '/gsma/rsp2/es9plus/initiateAuthentication',
        bodyData: const {'euiccChallenge': 'AAAA'},
      );
      expect(compatRes['transactionId'], 'TX-123');
      expect(receivedRequestBodies.length, 1);

      // 2. Strict mode ON with untrusted certificate: aborts during TLS handshake
      //    BEFORE transmitting any EID or activation code in the HTTP body!
      await AppSettings().setStrictSmdpTlsVerification(true);
      await expectLater(
        () => SmdpClient.post(
          smdpAddress: addr,
          endpoint: '/gsma/rsp2/es9plus/initiateAuthentication',
          bodyData: const {'secretMatchingId': 'MUST-NOT-LEAK'},
        ),
        throwsA(isA<Exception>()),
      );
      expect(
        receivedRequestBodies.length,
        1,
        reason: 'Untrusted MITM server must never receive the ES9+ request body',
      );

      // 3. Strict mode ON when server chains to a trusted CA in SmdpClient's context: succeeds!
      SmdpClient.debugExtraTrustedPems = const [_loopbackTestCertPem];
      final strictRes = await SmdpClient.post(
        smdpAddress: addr,
        endpoint: '/gsma/rsp2/es9plus/initiateAuthentication',
        bodyData: const {'euiccChallenge': 'BBBB'},
      );
      expect(strictRes['transactionId'], 'TX-123');
      expect(receivedRequestBodies.length, 2);
    });
  });
}
