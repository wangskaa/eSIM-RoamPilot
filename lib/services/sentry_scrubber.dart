import 'package:sentry_flutter/sentry_flutter.dart';

import 'diagnostics_service.dart';

/// Scrubs crash reports before they leave the device.
///
/// Exception text and log breadcrumbs routinely carry ICCIDs/EIDs, LPA
/// activation codes, bearer/bot tokens and URL credentials. The same
/// [DiagnosticsService.redact] pass that protects shared diagnostic reports is
/// applied here, so a candidate build with a Sentry DSN cannot upload them.
class SentryScrubber {
  SentryScrubber._();

  static void configure(SentryFlutterOptions options) {
    options.sendDefaultPii = false;
    options.beforeSend = (event, hint) => scrubEvent(event);
    options.beforeSendTransaction =
        (transaction, hint) => scrubTransaction(transaction);
    options.beforeBreadcrumb = (breadcrumb, hint) => scrubBreadcrumb(breadcrumb);
  }

  static Object? _scrubValue(Object? value) {
    if (value is String) return DiagnosticsService.redact(value);
    if (value is List) {
      return value.map(_scrubValue).toList();
    }
    if (value is Map) {
      return value.map(
        (k, v) => MapEntry(
          k is String ? DiagnosticsService.redact(k) : k,
          _scrubValue(v),
        ),
      );
    }
    return value;
  }

  static Map<String, dynamic> _scrubStringMap(Map<String, dynamic> map) {
    return map.map(
      (key, value) => MapEntry(
        DiagnosticsService.redact(key),
        _scrubValue(value),
      ),
    );
  }

  static SentryRequest? _scrubRequest(SentryRequest? request) {
    if (request == null) return null;
    final url = request.url;
    final query = request.queryString;
    final cookies = request.cookies;
    final fragment = request.fragment;
    final headers = request.headers.map(
      (key, value) => MapEntry(
        DiagnosticsService.redact(key),
        DiagnosticsService.redact(value),
      ),
    );
    final env = request.env.map(
      (key, value) => MapEntry(
        DiagnosticsService.redact(key),
        DiagnosticsService.redact(value),
      ),
    );
    return SentryRequest(
      url: url != null ? DiagnosticsService.redact(url) : null,
      method: request.method,
      queryString: query != null ? DiagnosticsService.redact(query) : null,
      cookies: cookies != null ? DiagnosticsService.redact(cookies) : null,
      fragment: fragment != null ? DiagnosticsService.redact(fragment) : null,
      apiTarget: request.apiTarget,
      data: _scrubValue(request.data),
      headers: headers.isEmpty ? null : headers,
      env: env.isEmpty ? null : env,
    );
  }

  static SentryUser? _scrubUser(SentryUser? user) {
    if (user == null) return null;
    final id = user.id != null ? DiagnosticsService.redact(user.id!) : null;
    final username =
        user.username != null ? DiagnosticsService.redact(user.username!) : null;
    final email =
        user.email != null ? DiagnosticsService.redact(user.email!) : null;
    final name = user.name != null ? DiagnosticsService.redact(user.name!) : null;
    final data = user.data != null ? _scrubStringMap(user.data!) : null;
    if (id == null && username == null && email == null) {
      return null;
    }
    return SentryUser(
      id: id,
      username: username,
      email: email,
      name: name,
      data: data,
    );
  }

  static void _scrubContexts(Contexts contexts) {
    const builtInKeys = <String>{
      'device',
      'os',
      'runtimes',
      'app',
      'browser',
      'gpu',
      'culture',
      'trace',
      'response',
      'feedback',
      'flags',
    };
    for (final key in contexts.keys.toList()) {
      if (builtInKeys.contains(key)) continue;
      contexts[key] = _scrubValue(contexts[key]);
    }
  }

  static SentryEvent scrubEvent(SentryEvent event) {
    final message = event.message;
    if (message != null) {
      message.formatted = DiagnosticsService.redact(message.formatted);
      final template = message.template;
      if (template != null) {
        message.template = DiagnosticsService.redact(template);
      }
      message.params = message.params?.map(_scrubValue).toList();
    }
    for (final exception in event.exceptions ?? const <SentryException>[]) {
      final value = exception.value;
      if (value != null) exception.value = DiagnosticsService.redact(value);
    }
    final transaction = event.transaction;
    if (transaction != null) {
      event.transaction = DiagnosticsService.redact(transaction);
    }
    final culprit = event.culprit;
    if (culprit != null) {
      event.culprit = DiagnosticsService.redact(culprit);
    }
    final tags = event.tags;
    if (tags != null) {
      event.tags = tags.map(
        (key, value) => MapEntry(
          DiagnosticsService.redact(key),
          DiagnosticsService.redact(value),
        ),
      );
    }
    // ignore: deprecated_member_use
    final extra = event.extra;
    if (extra != null) {
      // ignore: deprecated_member_use
      event.extra = _scrubStringMap(extra);
    }
    event.user = _scrubUser(event.user);
    _scrubContexts(event.contexts);
    event.request = _scrubRequest(event.request);
    for (final breadcrumb in event.breadcrumbs ?? const <Breadcrumb>[]) {
      scrubBreadcrumb(breadcrumb);
    }
    return event;
  }

  static SentryTransaction scrubTransaction(SentryTransaction transaction) {
    scrubEvent(transaction);
    for (final span in transaction.spans) {
      final desc = span.context.description;
      if (desc != null) {
        span.context.description = DiagnosticsService.redact(desc);
      }
      final scrubbedData = _scrubStringMap(span.data);
      span.data
        ..clear()
        ..addAll(scrubbedData);
      final scrubbedTags = span.tags.map(
        (key, value) => MapEntry(
          DiagnosticsService.redact(key),
          DiagnosticsService.redact(value),
        ),
      );
      span.tags
        ..clear()
        ..addAll(scrubbedTags);
    }
    return transaction;
  }

  static Breadcrumb? scrubBreadcrumb(Breadcrumb? breadcrumb) {
    if (breadcrumb == null) return null;
    final message = breadcrumb.message;
    if (message != null) {
      breadcrumb.message = DiagnosticsService.redact(message);
    }
    final data = breadcrumb.data;
    if (data != null) {
      breadcrumb.data = _scrubStringMap(data);
    }
    return breadcrumb;
  }
}
