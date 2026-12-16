import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:logger/logger.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:webitel_desk_track/config/model/app.dart';
import '../../config/model/telemetry.dart';

/// Global access point for logging
final logger = LoggerService.instance;

const defaultLogFileName = 'app.log';
const defaultLogPath = 'logs/$defaultLogFileName';
final _logFileName = RegExp(r'^[A-Za-z0-9_-][A-Za-z0-9._-]{0,59}\.log$');
final _reservedWindowsName = RegExp(
  r'^(con|prn|aux|nul|com[0-9]|lpt[0-9])(\.|$)',
  caseSensitive: false,
);

// The config only names the file and the folder is fixed, so no configured
// path lands elsewhere (old configs carry "logs/app.log": last segment).
String safeLogFileName(String configured) {
  if (configured.contains('..')) return defaultLogFileName;
  final name = _lastSegment(configured);
  if (!_logFileName.hasMatch(name) || _reservedWindowsName.hasMatch(name)) {
    return defaultLogFileName;
  }
  return name;
}

String _lastSegment(String path) => path.split(RegExp(r'[\\/]')).last;

String logFilePath(String documentsDir, String configured) =>
    p.join(documentsDir, 'logs', safeLogFileName(configured));

List<String> fileLogLines(
  DateTime time,
  Level level,
  String message, [
  Object? error,
]) {
  final hms = time.toIso8601String().substring(11, 19);
  return [
    '[$hms][${level.name.toUpperCase()}] ${sanitizeLogText(message)}',
    if (error != null) '  ↳ Error: ${sanitizeLogText('$error')}',
  ];
}

final _secret = RegExp(
  r'''((?:access[_-]?token|refresh[_-]?token|x-webitel-access|\\?"token\\?")'''
  r'''\\?["']?\s*(?:[=:]|%3D)\s*\\?["']?|authorization:\s*bearer\s+)'''
  r'''[^&"'\\\s,;}]+''',
  caseSensitive: false,
);
final _control = RegExp(r'[\x00-\x08\x0A-\x1F\x7F\u0085\u2028\u2029]');

// Log lines carry server text (WS frames, WebView console): one line per entry
// and no tokens, whatever that text contains.
String sanitizeLogText(String text) {
  return text.replaceAllMapped(_secret, (m) => '${m[1]}***').replaceAllMapped(
    _control,
    (m) {
      final c = m[0]!;
      if (c == '\n') return r'\n';
      if (c == '\r') return r'\r';
      return '\\u${c.codeUnitAt(0).toRadixString(16).padLeft(4, '0')}';
    },
  );
}

class LoggerService {
  static final LoggerService instance = LoggerService._internal();
  LoggerService._internal();

  // Initialize with a dummy logger to prevent LateInitializationError
  Logger _logger = Logger(printer: PrettyPrinter(), level: Level.off);

  @visibleForTesting
  Future<Directory> Function() documentsDirectory =
      getApplicationDocumentsDirectory;

  IOSink? _fileSink;
  TelemetryConfig? _telemetry;
  // Lines logged before init() opens the file (config load, re-init): kept
  // for the file instead of being dropped.
  bool _initialized = false;
  final List<String> _early = [];
  // Placeholder for OtelClient if needed
  // OtelLogClient? _otelClient;

  /// Initializes the logger with app configuration
  Future<void> init(AppConfigModel? config) async {
    if (config == null) {
      // No usable config: still record why in the default log file.
      if (_fileSink == null) await _initFileLogging(defaultLogPath);
      _initialized = true;
      _early.clear();
      return;
    }
    _initialized = false;
    _telemetry = config.telemetry;

    final logLevel = _mapLevel(_telemetry?.level ?? TelemetryLevel.info);

    // Re-initialize the main logger with proper settings
    _logger = Logger(
      level: logLevel,
      printer: CustomPrettyPrinter(),
      // We disable default console output because we handle it manually in _log
      output: ConsoleOutput(),
    );

    // Re-init after a config upload must not leave the old file open.
    final previous = _fileSink;
    _fileSink = null;
    await previous?.close();
    if (_telemetry?.file.enabled == true) {
      await _initFileLogging(_telemetry!.file.path);
    }
    _initialized = true;
    _early.clear();

    info("[Logger] Initialized with level: ${logLevel.name.toUpperCase()}");
  }

  Future<void> _initFileLogging(String configuredPath) async {
    try {
      final dir = await documentsDirectory();
      final file = File(logFilePath(dir.path, configuredPath));

      // [FS_LOGIC] Create directory if it doesn't exist
      await file.create(recursive: true);
      _fileSink = file.openWrite(mode: FileMode.append);

      _fileSink?.writeln(
        "\n--- NEW SESSION: ${DateTime.now().toIso8601String()} ---",
      );
      _early.forEach(_fileSink!.writeln);
      if (configuredPath.replaceAll('\\', '/') !=
          'logs/${p.basename(file.path)}') {
        warn(
          '[Logger] Log file "$configuredPath" is written to ${file.path} '
          '(only a file name is used)',
        );
      }
    } catch (e) {
      if (kDebugMode) {
        print("Failed to initialize file logger: $e");
      }
    }
  }

  Level _mapLevel(TelemetryLevel level) {
    switch (level) {
      case TelemetryLevel.debug:
        return Level.debug;
      case TelemetryLevel.info:
        return Level.info;
      case TelemetryLevel.error:
        return Level.error;
      case TelemetryLevel.off:
        return Level.off;
    }
  }

  // --- Public API ---

  void debug(String msg) => _log(Level.debug, msg);
  void info(String msg) => _log(Level.info, msg);
  void warn(String msg) => _log(Level.warning, msg);

  void error(String msg, [dynamic err, StackTrace? stack]) {
    _log(Level.error, msg, error: err, stackTrace: stack);
  }

  // --- Internal Processing ---

  void _log(
    Level level,
    String message, {
    dynamic error,
    StackTrace? stackTrace,
  }) {
    // 1. Console Output (controlled by telemetry config)
    if (_telemetry?.console == true || _telemetry == null) {
      _logger.log(
        level,
        sanitizeLogText(message),
        error: error,
        stackTrace: stackTrace,
      );
    }

    // 2. File Output
    final lines = fileLogLines(DateTime.now(), level, message, error);
    if (_fileSink != null) {
      lines.forEach(_fileSink!.writeln);
    } else if (!_initialized && _early.length < 200) {
      _early.addAll(lines);
    }

    // 3. OpenTelemetry Export
    if (_telemetry?.otel.exportLogs == true) {
      // _otelClient?.export(message, level.name);
    }
  }

  Future<void> dispose() async {
    await _fileSink?.flush();
    await _fileSink?.close();
    _logger.close();
  }
}

/// Custom printer for professional console output
class CustomPrettyPrinter extends LogPrinter {
  // ANSI colors (simplified)
  static final _debugColor = AnsiColor.fg(244);
  static final _infoColor = AnsiColor.fg(39);
  static final _warnColor = AnsiColor.fg(226);
  static final _errColor = AnsiColor.fg(196);
  static final _metricsColor = AnsiColor.fg(164);

  @override
  List<String> log(LogEvent event) {
    final time = _formatTime(event.time);
    final level = event.level.name.toUpperCase().padRight(5);
    final msg = event.message.toString();

    AnsiColor color;

    // Logic for WebRTC Metrics coloring
    if (msg.contains('[Metrics')) {
      color = _metricsColor;
    } else {
      switch (event.level) {
        case Level.debug:
          color = _debugColor;
          break;
        case Level.info:
          color = _infoColor;
          break;
        case Level.warning:
          color = _warnColor;
          break;
        case Level.error:
          color = _errColor;
          break;
        default:
          color = AnsiColor.none();
      }
    }

    final output = color("[$time] [$level] $msg");

    final result = [output];
    if (event.error != null) result.add(color("  ↳ Error: ${event.error}"));
    if (event.stackTrace != null) {
      result.add(color("  ↳ Stack: ${event.stackTrace}"));
    }

    return result;
  }

  String _formatTime(DateTime time) {
    return "${time.hour.toString().padLeft(2, '0')}:"
        "${time.minute.toString().padLeft(2, '0')}:"
        "${time.second.toString().padLeft(2, '0')}";
  }
}
