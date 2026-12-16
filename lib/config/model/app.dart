import 'telemetry.dart';

String displayServer(String baseUrl) => baseUrl.replaceAll(RegExp(r'/+$'), '');

// ASCII host only: Uri reads "\" as "/" and keeps look-alike or invisible
// characters, so what the agent confirms could differ from where it connects.
final _plainHttpsUrl = RegExp(
  r'^https://([A-Za-z0-9_-]+(\.[A-Za-z0-9_-]+)*\.?|\[[0-9A-Fa-f:.]+\])'
  r'(:[0-9]{1,5})?(/[A-Za-z0-9._~%/-]*)?$',
);

class AppConfigModel {
  final String baseUrl;
  final String loginUrl;
  final String webitelWsUrl;

  final TelemetryConfig telemetry;

  final String webrtcSdpUrl;
  final List<Map<String, dynamic>> webrtcIceServers;
  final String webrtcIceTransportPolicy;

  const AppConfigModel({
    required this.baseUrl,
    required this.loginUrl,
    required this.webitelWsUrl,
    required this.telemetry,
    required this.webrtcSdpUrl,
    required this.webrtcIceServers,
    required this.webrtcIceTransportPolicy,
  });

  factory AppConfigModel.empty() {
    return AppConfigModel(
      baseUrl: '',
      loginUrl: '',
      webitelWsUrl: '',
      telemetry: TelemetryConfig.fromJson({}),
      webrtcSdpUrl: '',
      webrtcIceServers: const [],
      webrtcIceTransportPolicy: 'all',
    );
  }

  factory AppConfigModel.fromJson(Map<String, dynamic> json) {
    final server = json['server'] as Map<String, dynamic>? ?? {};
    final webrtc = json['webrtc'] as Map<String, dynamic>? ?? {};

    final baseUrl = server['baseUrl']?.toString() ?? '';

    String buildUrl(String path, {bool isWs = false}) {
      if (baseUrl.isEmpty) return '';
      if (path.startsWith('http') || path.startsWith('ws')) return path;

      var finalBase = baseUrl;
      if (isWs) {
        finalBase = finalBase
            .replaceFirst('https://', 'wss://')
            .replaceFirst('http://', 'ws://');
      }

      final normalizedPath = path.startsWith('/') ? path : '/$path';
      return '$finalBase$normalizedPath';
    }

    return AppConfigModel(
      baseUrl: baseUrl,
      loginUrl: buildUrl('/'),
      webitelWsUrl: buildUrl(
        '/ws/websocket?application_name=desc_track',
        isWs: true,
      ),
      telemetry: TelemetryConfig.fromJson(json['telemetry'] ?? {}),
      webrtcSdpUrl: buildUrl('/api/webrtc/video'),
      webrtcIceServers:
          (webrtc['iceServers'] as List?)
              ?.map((e) => Map<String, dynamic>.from(e))
              .toList() ??
          const [],
      webrtcIceTransportPolicy: webrtc['iceTransportPolicy'] ?? 'all',
    );
  }

  // Returns what makes the config unusable; empty when it can be applied.
  static List<String> validate(Object? json) {
    final errors = [...validateServer(json)];
    if (json is! Map<String, dynamic>) return errors;

    final telemetry = json['telemetry'];
    if (telemetry != null) {
      if (telemetry is! Map<String, dynamic>) {
        errors.add('"telemetry" must be an object');
      } else {
        _expect<String>(telemetry, 'level', 'telemetry', errors);
        _expect<bool>(telemetry, 'console', 'telemetry', errors);
        final file = telemetry['file'];
        if (file != null && file is! Map<String, dynamic>) {
          errors.add('"telemetry.file" must be an object');
        } else if (file is Map<String, dynamic>) {
          _expect<bool>(file, 'enabled', 'telemetry.file', errors);
          _expect<String>(file, 'path', 'telemetry.file', errors);
        }
        final otel = telemetry['opentelemetry'];
        if (otel != null && otel is! Map<String, dynamic>) {
          errors.add('"telemetry.opentelemetry" must be an object');
        } else if (otel is Map<String, dynamic>) {
          for (final key in ['endpoint', 'serviceName', 'environment']) {
            _expect<String>(otel, key, 'telemetry.opentelemetry', errors);
          }
          for (final key in ['enabled', 'exportLogs']) {
            _expect<bool>(otel, key, 'telemetry.opentelemetry', errors);
          }
        }
      }
    }

    final webrtc = json['webrtc'];
    if (webrtc != null) {
      if (webrtc is! Map<String, dynamic>) {
        errors.add('"webrtc" must be an object');
      } else {
        _checkIceServers(webrtc['iceServers'], errors);
        final policy = webrtc['iceTransportPolicy'];
        if (policy != null && policy != 'all' && policy != 'relay') {
          errors.add('"webrtc.iceTransportPolicy" must be "all" or "relay"');
        }
      }
    }
    return errors;
  }

  // Only https: the access token travels to this server and over its socket.
  static List<String> validateServer(Object? json) {
    if (json is! Map<String, dynamic>) {
      return ['the file must hold a JSON object'];
    }
    final server = json['server'];
    if (server is! Map<String, dynamic>) {
      return ['"server" must be an object with "baseUrl"'];
    }
    final baseUrl = server['baseUrl'];
    if (baseUrl is! String || baseUrl.isEmpty) {
      return ['"server.baseUrl" is required'];
    }
    if (!baseUrl.startsWith('https://')) {
      return [
        baseUrl.toLowerCase().startsWith('https://')
            ? '"server.baseUrl" must start with lowercase https://'
            : '"server.baseUrl" must be an https:// address',
      ];
    }
    if (!_plainHttpsUrl.hasMatch(baseUrl)) {
      return [
        '"server.baseUrl" must be https://host[:port][/path]: letters, '
            'digits, "-", "_" and "." only, no credentials, query, spaces '
            'or backslashes',
      ];
    }
    return const [];
  }

  static void _expect<T>(
    Map<String, dynamic> map,
    String key,
    String parent,
    List<String> errors,
  ) {
    final value = map[key];
    if (value != null && value is! T) {
      errors.add(
        '"$parent.$key" must be a ${T == bool ? 'boolean' : 'string'}',
      );
    }
  }

  static const _iceSchemes = {'stun', 'stuns', 'turn', 'turns'};

  static void _checkIceServers(Object? servers, List<String> errors) {
    if (servers == null) return;
    if (servers is! List) {
      errors.add('"webrtc.iceServers" must be a list');
      return;
    }
    for (var i = 0; i < servers.length; i++) {
      final where = 'webrtc.iceServers[$i]';
      final server = servers[i];
      if (server is! Map<String, dynamic>) {
        errors.add('"$where" must be an object');
        continue;
      }
      final urls = server['urls'];
      final list = urls is String ? [urls] : urls;
      if (list is! List || list.isEmpty) {
        errors.add('"$where.urls" is required');
        continue;
      }
      for (final url in list) {
        final scheme = url is String ? url.split(':').first.toLowerCase() : '';
        if (!_iceSchemes.contains(scheme)) {
          errors.add('"$where.urls" must be stun:, stuns:, turn: or turns:');
          break;
        }
      }
      _expect<String>(server, 'username', where, errors);
      _expect<String>(server, 'credential', where, errors);
    }
  }
}
