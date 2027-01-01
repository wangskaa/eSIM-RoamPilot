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

  test(
    'scrubEvent scrubs bare queryString, sensitive header/map keys, throwable, response/feedback contexts, IMSI, phone, and webhooks',
    () {
      final rawErr = StateError(
        'Webhook https://discord.com/api/webhooks/999/SecretDiscordTok '
        'failed for IMSI 460009876543210 (+8613800138000) enc:v1:abc:XYZ123==',
      );
      final contexts = Contexts(
        response: SentryResponse(
          statusCode: 401,
          headers: {
            'Set-Cookie': 'session_id=super_secret_cookie',
            'X-Channel-Token': 'opaque_hex_channel_secret_abcdef123456',
          },
          cookies: 'session_id=super_secret_cookie',
          data: {'webhookToken': 'opaque_webhook_tok_987654'},
        ),
        feedback: SentryFeedback(
          message: 'My card +85298765432 failed with $lpa',
          contactEmail: 'user@example.com',
          url: 'https://tunnel.example.com/?token=query_tok_555',
        ),
      );
      final event = SentryEvent(
        throwable: rawErr,
        tags: {
          'x_api_key': 'raw_tag_api_key_value',
          'imsi': '460009876543210',
        },
        // ignore: deprecated_member_use
        extra: {
          'remoCardPassword': 'plain_remocard_password',
          'proxySecret': 'plain_clash_secret',
        },
        contexts: contexts,
        request: SentryRequest(
          url: 'https://worker.example.com/api/stream',
          queryString: 'token=leading_query_secret&channel=ch1',
          cookies: 'cf_auth=secret_cookie_val',
          headers: {
            'X-Channel-Token': 'raw_channel_header_secret_999',
            'Cookie': 'cf_auth=secret_cookie_val',
            'Accept': 'text/event-stream',
          },
        ),
      );

      final scrubbed = SentryScrubber.scrubEvent(event);

      // Throwable must not retain raw secrets/PII.
      final throwableStr = scrubbed.throwable.toString();
      expect(throwableStr, isNot(contains('SecretDiscordTok')));
      expect(throwableStr, isNot(contains('460009876543210')));
      expect(throwableStr, isNot(contains('+8613800138000')));
      expect(throwableStr, isNot(contains('XYZ123==')));

      // Sensitive keys in tags, extra, and headers must scrub opaque values.
      expect(scrubbed.tags!['x_api_key'], '[REDACTED]');
      expect(scrubbed.tags!['imsi'], isNot(contains('460009876543210')));
      // ignore: deprecated_member_use
      expect(scrubbed.extra!['remoCardPassword'], '[REDACTED]');
      // ignore: deprecated_member_use
      expect(scrubbed.extra!['proxySecret'], '[REDACTED]');
      expect(
        scrubbed.request!.queryString,
        isNot(contains('leading_query_secret')),
      );
      expect(scrubbed.request!.cookies, '[REDACTED]');
      expect(scrubbed.request!.headers['X-Channel-Token'], '[REDACTED]');
      expect(scrubbed.request!.headers['Cookie'], '[REDACTED]');
      expect(scrubbed.request!.headers['Accept'], 'text/event-stream');

      // Built-in response & feedback contexts must also be scrubbed while preserving types.
      final resp = scrubbed.contexts.response!;
      expect(resp.cookies, '[REDACTED]');
      expect(resp.headers['Set-Cookie'], '[REDACTED]');
      expect(resp.headers['X-Channel-Token'], '[REDACTED]');
      expect((resp.data! as Map)['webhookToken'], '[REDACTED]');

      final fb = scrubbed.contexts.feedback!;
      expect(fb.message, isNot(contains('+85298765432')));
      expect(fb.message, isNot(contains('MATCHING-ID-SECRET')));
      expect(fb.url, isNot(contains('query_tok_555')));
    },
  );

  test(
    'scrubEvent fully redacts sensitive keys even when value has partial PII match or leading bracket',
    () {
      final scrubbed = SentryScrubber.scrubEvent(
        SentryEvent(
          // ignore: deprecated_member_use
          extra: {
            'remoCardPassword': '[BracketedSecretPass!]',
            'apiToken': 'tok_with_imsi_460001234567890_suffix',
          },
          request: SentryRequest(
            headers: {
              'Cookie': 'sid=super_secret_cookie_val; phone=+85291234567',
              'X-Api-Key': '[LeadingBracketApiKey]',
              'Authorization': 'Bearer valid_bearer_tok_12345678',
            },
          ),
        ),
      );

      // ignore: deprecated_member_use
      expect(scrubbed.extra!['remoCardPassword'], '[REDACTED]');
      // ignore: deprecated_member_use
      expect(scrubbed.extra!['apiToken'], '[REDACTED]');
      expect(scrubbed.request!.headers['Cookie'], '[REDACTED]');
      expect(scrubbed.request!.headers['X-Api-Key'], '[REDACTED]');
      expect(
        scrubbed.request!.headers['Authorization'],
        'Bearer [TOKEN_REDACTED]',
      );
    },
  );
}
