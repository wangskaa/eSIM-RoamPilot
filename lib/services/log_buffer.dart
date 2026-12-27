import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart' show kDebugMode, kIsWeb;
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';

class LogBuffer {
  static final LogBuffer _instance = LogBuffer._internal();
  factory LogBuffer() => _instance;
  LogBuffer._internal() {
    Logger.root.onRecord.listen((record) {
      _logs.add(record);
      if (_logs.length > _maxLogs) {
        _logs.removeFirst();
      }
      _appendToFile(record);
    });
  }

  /// Hard 2 MB cap on any on-disk session log so long runs never bloat storage.
  static const int maxFileBytes = 2 * 1024 * 1024;

  final int _maxLogs = 1000;
  final Queue<LogRecord> _logs = Queue<LogRecord>();
  // Process-lifetime singleton broadcast stream; closed only via [dispose].
  // ignore: close_sinks
  final StreamController<void> _clearedController =
      StreamController<void>.broadcast();

  List<LogRecord> get logs => _logs.toList();
  Stream<void> get onCleared => _clearedController.stream;

  // Managed across rotation and [clear]; kept open for the active session run.
  // ignore: close_sinks
  IOSink? _sink;
  String? _filePath;
  int _writtenFileBytes = 0;
  bool _rotating = false;

  /// Where this run's log is being written, once [startFileLogging] has run.
  String? get filePath => _filePath;

  void init() {
    // Just to trigger the singleton initialization
  }

  /// Returns the current size in bytes of any persisted session log file.
  Future<int> getLogFileBytes() async {
    if (kIsWeb) return 0;
    try {
      final path = _filePath;
      final file = path != null ? File(path) : await _resolveLogFile();
      if (await file.exists()) {
        return await file.length();
      }
    } catch (_) {}
    return 0;
  }

  /// Clears the in-memory log ring buffer and deletes/truncates any session log file.
  Future<void> clear() async {
    _logs.clear();
    if (!kIsWeb) {
      final activeSink = _sink;
      _sink = null;
      _writtenFileBytes = 0;
      try {
        await activeSink?.flush();
        await activeSink?.close();
      } catch (_) {}
      try {
        final path = _filePath;
        final file = path != null ? File(path) : await _resolveLogFile();
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {}
      _filePath = null;
    }
    _clearedController.add(null);
  }

  /// Mirrors every record to a file for the current run.
  ///
  /// The in-memory buffer holds only the last [_maxLogs] records, which a retry
  /// storm can flush in seconds -- exactly when the interesting lines are being
  /// produced. A file keeps the whole run instead.
  ///
  /// Debug builds only. Records carry APDUs, EIDs and ICCIDs, so a shipped
  /// build must not leave them on disk for every run; the log console this
  /// exists to support is developer-gated for the same reason.
  Future<void> startFileLogging() async {
    if (!kDebugMode || kIsWeb || _sink != null) return;
    try {
      final file = await _resolveLogFile();
      _sink = file.openWrite(mode: FileMode.write);
      _filePath = file.path;
      final header = '=== session started ${DateTime.now().toIso8601String()}';
      _sink!.writeln(header);
      _writtenFileBytes = header.length + 1;
      Logger('LogBuffer').info('Writing this session log to ${file.path}');
    } catch (_) {
      // Logging must never take the app down.
      _sink = null;
      _filePath = null;
    }
  }

  /// On macOS the log goes to /private/tmp, which the sandbox is granted in
  /// DebugProfile.entitlements. The container is unreadable to any other
  /// process, so a log left there could not be collected afterwards.
  Future<File> _resolveLogFile() async {
    if (!kIsWeb && Platform.isMacOS) {
      final shared = File('/private/tmp/nlpa-session.log');
      try {
        if (await shared.exists()) return shared;
      } catch (_) {
        // Fall through to the sandboxed location.
      }
    }
    final directory = await getApplicationDocumentsDirectory();
    return File('${directory.path}/nlpa-session.log');
  }

  void _appendToFile(LogRecord record) {
    final sink = _sink;
    if (sink == null || _rotating) return;
    try {
      final line =
          '${record.time.toIso8601String()} ${record.level.name.padRight(7)} '
          '${record.loggerName}: ${record.message}';
      _writtenFileBytes += line.length + 1;
      if (_writtenFileBytes > maxFileBytes) {
        _rotateLogFile();
        return;
      }
      sink.writeln(line);
    } catch (_) {
      // Ignore: a broken sink must not break logging.
    }
  }

  void _rotateLogFile() {
    final path = _filePath;
    final oldSink = _sink;
    if (path == null || oldSink == null) return;
    _rotating = true;
    _sink = null;
    unawaited(
      Future<void>(() async {
        try {
          await oldSink.flush();
          await oldSink.close();
          final file = File(path);
          _sink = file.openWrite(mode: FileMode.write);
          const header = '=== session log rotated (2 MB cap reached) ===';
          _sink!.writeln(header);
          _writtenFileBytes = header.length + 1;
        } catch (_) {
          _sink = null;
        } finally {
          _rotating = false;
        }
      }),
    );
  }
}
