import 'package:flutter_test/flutter_test.dart';
import 'package:nlpa2/services/sentry_scrubber.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

void main() {
  const iccid = '8986012345678901234F';
  const lpa = r'LPA:1$rsp.example.com$MATCHING-ID-SECRET';

  test('scrubEvent masks ICCIDs, LPA codes and bearer tokens in message and exceptions', () {
    final event = SentryEvent(
      message: SentryMessage('switch failed for $iccid via $lpa'),
      exceptions: [
        SentryException(
          type: 'RemoteGatewayException',
          value: 'POST failed: Authorization: Bearer abcdefghijklmnop1234',
        ),
      ],
      breadcrumbs: [Breadcrumb(message: 'reading $iccid', data: {'code': lpa})],
    );

    final scrubbed = SentryScrubber.scrubEvent(event);

    final message = scrubbed.message!.formatted;
    expect(message, isNot(contains(iccid)));
    expect(message, isNot(contains('MATCHING-ID-SECRET')));
    expect(message, contains('[LPA_REDACTED]'));
    expect(scrubbed.exceptions!.single.value, isNot(contains('abcdefghijklmnop1234')));
    expect(scrubbed.exceptions!.single.value, contains('[TOKEN_REDACTED]'));
    expect(scrubbed.breadcrumbs!.single.message, isNot(contains(iccid)));
    expect(scrubbed.breadcrumbs!.single.data!['code'], '[LPA_REDACTED]');
  });

  test('scrubBreadcrumb passes null through, scrubs nested maps/lists, and scrubEvent cleans request fields', () {
    expect(SentryScrubber.scrubBreadcrumb(null), isNull);
    final crumb = SentryScrubber.scrubBreadcrumb(
      Breadcrumb(
        message: 'tab changed',
        data: {
          'nested': {
            'auth': 'Authorization: Bearer secret_nested_token_999',
            'items': [lpa, 'safe'],
          },
        },
      ),
    );
    expect(crumb!.message, 'tab changed');
    final nested = crumb.data!['nested'] as Map;
    expect(nested['auth'], contains('[TOKEN_REDACTED]'));
    expect((nested['items'] as List).first, '[LPA_REDACTED]');

    final reqEvent = SentryScrubber.scrubEvent(
      SentryEvent(
        tags: {'lpa': lpa, 'iccid': iccid},
        // ignore: deprecated_member_use
        extra: {'bearer': 'Authorization: Bearer extra_secret_tok_987'},
        user: SentryUser(
          id: iccid,
          username: 'Authorization: Bearer user_secret_tok_456',
          ipAddress: '203.0.113.9',
          data: {'code': lpa},
        ),
        contexts: Contexts()..['custom_gateway'] = {'token': 'Bearer ctx_secret_tok_321'},
        request: SentryRequest(
          url: 'https://api.telegram.org/bot123456789:ABCDefghIJKLmnopQRSTuvwxYZ123456789/getMe',
          headers: {'Authorization': 'Bearer top_secret_header_tok_123'},
          data: {'activationCode': lpa},
        ),
      ),
    );
    expect(reqEvent.tags!['lpa'], '[LPA_REDACTED]');
    expect(reqEvent.tags!['iccid'], isNot(contains(iccid)));
    // ignore: deprecated_member_use
    expect(reqEvent.extra!['bearer'], contains('[TOKEN_REDACTED]'));
    expect(reqEvent.user!.id, isNot(contains(iccid)));
    expect(reqEvent.user!.ipAddress, isNull);
    expect(reqEvent.user!.data!['code'], '[LPA_REDACTED]');
    expect((reqEvent.contexts['custom_gateway'] as Map)['token'], contains('[TOKEN_REDACTED]'));
    expect(reqEvent.request!.url, isNot(contains('ABCDefghIJKLmnopQRSTuvwxYZ123456789')));
    expect(reqEvent.request!.headers['Authorization'], contains('[TOKEN_REDACTED]'));
    expect((reqEvent.request!.data as Map)['activationCode'], '[LPA_REDACTED]');
  });
}
