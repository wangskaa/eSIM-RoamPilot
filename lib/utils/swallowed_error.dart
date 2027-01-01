import 'package:logging/logging.dart';

import '../services/diagnostics_service.dart';

/// Records a deliberately non-fatal exception at [Level.INFO] with automatic
/// PII/token redaction so release diagnostics retain root-cause breadcrumbs
/// without exposing raw credentials or endpoint URLs.
void logSwallowed(
  Logger logger,
  String operation,
  Object error, [
  StackTrace? stackTrace,
]) {
  if (logger.isLoggable(Level.INFO)) {
    final redacted = DiagnosticsService.redact('$error');
    final summary =
        redacted.length <= 180 ? redacted : '${redacted.substring(0, 180)}…';
    logger.info('$operation failed (${error.runtimeType}): $summary');
  }
}

/// Alias matching AGENTS.md Rule 4 (`logSwallowedError`).
void logSwallowedError(
  Logger logger,
  String operation,
  Object error, [
  StackTrace? stackTrace,
]) => logSwallowed(logger, operation, error, stackTrace);
