import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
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

  @visibleForTesting
  static String? Function() configPolicy = policy.readConfigPolicy;

  @visibleForTesting
  static String? Function(String path) fileProblem = policy.configFileProblem;

  // Server pinned by an administrator; the file's server.baseUrl is ignored.
  static String? get pinnedServer => _pinnedServer;
  static String? _pinnedServer;

  // Config file set by an administrator; the agent's own file is ignored.
  static String? get managedFile => _managedFile;
  static String? _managedFile;

  // From the last load(); managedNow reads the policies again.
  static bool get managed => _pinnedServer != null || _managedFile != null;
  static bool get managedNow =>
      serverPolicy() != null || configPolicy() != null;

  // Why the last load() found no usable config; empty when the file is missing.
  static List<String> get loadErrors => _loadErrors;
  static List<String> _loadErrors = const [];

  @visibleForTesting
  static void resetForTest() {
    serverPolicy = () => null;
    configPolicy = () => null;
    fileProblem = policy.configFileProblem;
    _cache = null;
    _pinnedServer = null;
    _managedFile = null;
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
      _managedFile = configPolicy();
      final managedPath = _managedFile;
      if (managedPath != null) {
        final error = await _managedFileError(managedPath);
        if (error != null) {
          logger.error('[AppConfig] Configuration rejected: $error');
          _loadErrors = [error];
          _cache = null;
          return null;
        }
      }
      final file =
          managedPath != null
              ? File(managedPath)
              : await _getConfigFile(customPath);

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
      // The agent's file blocks only on the server and unreadable fields, so
      // updates keep working installs; the administrator's file gets all checks.
      var errors =
          managedPath != null
              ? AppConfigModel.validate(json)
              : AppConfigModel.validateServer(json);
      final serverErrors = AppConfigModel.validateServer(json);
      if (serverErrors.isNotEmpty && _pinnedServer != null && json is Map) {
        errors = [
          'the server set by the administrator '
              '(HKLM\\${policy.policyKey}\\${policy.serverPolicyValue}) '
              'must be an https:// address',
          ...errors.where((error) => !serverErrors.contains(error)),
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
    if (managedNow) {
      throw StateError('the configuration is managed by the administrator');
    }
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

  static String get _configPolicyName =>
      'HKLM\\${policy.policyKey}\\${policy.configPolicyValue}';

  // Why the administrator's config file can't be used, or null.
  static Future<String?> _managedFileError(String path) async {
    if (path.isEmpty || !p.isAbsolute(path)) {
      return 'the configuration file set by the administrator '
          '($_configPolicyName) must be a full path';
    }
    final file = File(path);
    if (!await file.exists()) {
      return 'the configuration file set by the administrator was not found: '
          '$path';
    }
    final problem = fileProblem(path);
    if (problem != null) {
      return 'the configuration file set by the administrator $problem; '
          'only administrators may be able to change it: $path';
    }
    return null;
  }

  /// Helper to resolve the correct config file path.
  static Future<File> _getConfigFile(String? customPath) async {
    if (customPath != null) return File(customPath);

    final directory = await getApplicationSupportDirectory();
    return File('${directory.path}/config.json');
  }
}
