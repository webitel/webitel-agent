import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:webitel_desk_track/config/model/app.dart';
import 'package:webitel_desk_track/config/policy.dart' as policy;
import 'package:webitel_desk_track/core/logger/logger.dart';

/// Singleton service to manage application configuration.
/// Maintains the "AppConfig" name to preserve compatibility across the project.
class AppConfig {
  static final AppConfig _instance = AppConfig._();
  AppConfig._();

  static AppConfigModel? _cache;

  /// Returns the current configuration instance.
  /// Accessing this before load() will return an empty model with warnings.
  static AppConfigModel get instance {
    if (_cache == null) {
      logger.warn(
        '[AppConfig] Accessing instance before load(). Returning empty defaults.',
      );
      return AppConfigModel.empty();
    }
    return _cache!;
  }

  /// Checks if the config has been successfully initialized in memory.
  static bool get isLoaded => _cache != null;

  @visibleForTesting
  static String? Function() serverPolicy = policy.readServerPolicy;

  // Server pinned by an administrator; the file's server.baseUrl is ignored.
  static String? get pinnedServer => _pinnedServer;
  static bool get serverPinnedNow => serverPolicy() != null;
  static String? _pinnedServer;

  // Why the last load() found no usable config; empty when the file is missing.
  static List<String> get loadErrors => _loadErrors;
  static List<String> _loadErrors = const [];

  @visibleForTesting
  static void resetForTest() {
    serverPolicy = () => null;
    _cache = null;
    _pinnedServer = null;
    _loadErrors = const [];
  }

  static Map<String, dynamic> _withPolicy(Map<String, dynamic> json) {
    final server = _pinnedServer;
    if (server == null) return json;
    final fileServer = json['server'];
    return {
      ...json,
      'server': {
        if (fileServer is Map<String, dynamic>) ...fileServer,
        'baseUrl': server,
      },
    };
  }

  /// Loads configuration from the filesystem.
  static Future<AppConfigModel?> load({String? customPath}) async {
    _loadErrors = const [];
    try {
      _pinnedServer = serverPolicy();
      final file = await _getConfigFile(customPath);

      Object? decoded = <String, dynamic>{};
      if (await file.exists()) {
        decoded = jsonDecode(await file.readAsString());
      } else if (_pinnedServer == null) {
        logger.warn('[AppConfig] Config file not found at: ${file.path}');
        _cache = null;
        return null;
      }

      final json =
          decoded is Map<String, dynamic> ? _withPolicy(decoded) : decoded;
      // On disk only the server and unreadable fields block: stricter checks
      // here would stop working installs after an update.
      var errors = AppConfigModel.validateServer(json);
      if (errors.isNotEmpty && _pinnedServer != null && json is Map) {
        errors = [
          'the server set by the administrator '
              '(HKLM\\${policy.serverPolicyKey}\\${policy.serverPolicyValue}) '
              'must be an https:// address',
        ];
      }
      if (errors.isNotEmpty) {
        logger.error(
          '[AppConfig] Configuration rejected: ${errors.join('; ')}',
        );
        _loadErrors = errors;
        _cache = null;
        return null;
      }
      final warnings = AppConfigModel.validate(json);
      if (warnings.isNotEmpty) {
        logger.warn('[AppConfig] Configuration issues: ${warnings.join('; ')}');
      }

      try {
        _cache = AppConfigModel.fromJson(json as Map<String, dynamic>);
      } on TypeError {
        logger.error(
          '[AppConfig] Configuration rejected: ${warnings.join('; ')}',
        );
        _loadErrors = warnings;
        _cache = null;
        return null;
      }
      logger.info('[AppConfig] Configuration successfully loaded.');

      return _cache;
    } catch (e, st) {
      logger.error('[AppConfig] Failed to load or parse configuration', e, st);
      _loadErrors = [
        e is FormatException
            ? 'the file is not valid JSON'
            : 'the file could not be read',
      ];
      _cache = null;
      return null;
    }
  }

  // Whether two configured server URLs point at the same environment.
  static bool sameServer(String a, String b) {
    String normalize(String url) {
      final uri = Uri.tryParse(url.trim());
      if (uri == null || uri.host.isEmpty) {
        return url.trim().toLowerCase().replaceAll(RegExp(r'/+$'), '');
      }
      final path = uri.path.replaceAll(RegExp(r'/+$'), '');
      return '${uri.scheme.toLowerCase()}://${uri.host.toLowerCase()}'
          '${uri.hasPort ? ':${uri.port}' : ''}$path';
    }

    return normalize(a) == normalize(b);
  }

  // An uploaded file as written, or why it can't be applied.
  static ({Map<String, dynamic>? json, List<String> errors}) check(
    String content,
  ) {
    final Object? decoded;
    try {
      decoded = jsonDecode(content);
    } on FormatException {
      return (json: null, errors: const ['the file is not valid JSON']);
    }
    final errors = AppConfigModel.validate(decoded);
    return (
      json: errors.isEmpty ? decoded as Map<String, dynamic> : null,
      errors: errors,
    );
  }

  /// Saves the provided JSON map to the local config file and updates cache.
  static Future<void> save(Map<String, dynamic> json) async {
    final errors = AppConfigModel.validate(json);
    if (errors.isNotEmpty) throw FormatException(errors.join('; '));
    try {
      final file = await _getConfigFile(null);

      if (!await file.parent.exists()) {
        await file.parent.create(recursive: true);
      }

      await file.writeAsString(jsonEncode(json), flush: true);
      _cache = AppConfigModel.fromJson(_withPolicy(json));

      logger.info('[AppConfig] Configuration saved and synchronized.');
    } catch (e, st) {
      logger.error('[AppConfig] Failed to save configuration', e, st);
      rethrow;
    }
  }

  /// Helper to resolve the correct config file path.
  static Future<File> _getConfigFile(String? customPath) async {
    if (customPath != null) return File(customPath);

    final directory = await getApplicationSupportDirectory();
    return File('${directory.path}/config.json');
  }
}
