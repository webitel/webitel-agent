import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:webitel_desk_track/config/model/app.dart';
import 'package:webitel_desk_track/config/policy.dart' as policy;
import 'package:webitel_desk_track/config/service.dart';

Map<String, dynamic> validConfig() => {
  'server': {'baseUrl': 'https://desk.example.com'},
  'telemetry': {
    'level': 'warn',
    'console': true,
    'file': {'enabled': true, 'path': 'logs/app.log'},
    'opentelemetry': {
      'enabled': false,
      'endpoint': 'http://192.0.2.10:4317',
      'serviceName': 'webitel-desk-track',
      'exportLogs': false,
    },
  },
  'webrtc': {
    'iceServers': [
      {'urls': 'stun:stun.example.com:19302'},
      {
        'urls': ['turn:turn.example.com:3478', 'turns:turn.example.com:5349'],
        'username': 'test-user',
        'credential': 'test-credential',
      },
    ],
    'iceTransportPolicy': 'relay',
  },
};

Map<String, dynamic> withServer(String baseUrl) =>
    validConfig()..['server'] = {'baseUrl': baseUrl};

void main() {
  setUp(AppConfig.resetForTest);

  group('validate', () {
    test('accepts the documented config and a minimal one', () {
      expect(AppConfigModel.validate(validConfig()), isEmpty);
      expect(
        AppConfigModel.validate({
          'server': {'baseUrl': 'https://desk.example.com:8443/base'},
        }),
        isEmpty,
      );
    });

    test('accepts only https servers', () {
      for (final url in [
        'http://desk.example.com',
        'HTTPS://desk.example.com',
        'ws://desk.example.com',
        'file:///C:/other',
        'javascript:alert(1)',
        'https://',
        'desk.example.com',
        '',
      ]) {
        expect(
          AppConfigModel.validate(withServer(url)),
          isNotEmpty,
          reason: url,
        );
      }
    });

    test('rejects credentials, query and fragment in the server url', () {
      for (final url in [
        'https://user:pass@desk.example.com',
        'https://desk.example.com/?next=https://other.example.com',
        'https://desk.example.com/#x',
      ]) {
        expect(
          AppConfigModel.validate(withServer(url)),
          isNotEmpty,
          reason: url,
        );
      }
    });

    test('rejects hosts that read differently than they connect', () {
      for (final url in [
        r'https://other.example\.desk.example.com',
        'https://d\u0435sk.example.com',
        'https://desk.example.com\n',
        ' https://desk.example.com',
        'https://desk.example.com/\u202epath',
        'https://desk example.com',
      ]) {
        expect(
          AppConfigModel.validate(withServer(url)),
          isNotEmpty,
          reason: url,
        );
      }
    });

    test('accepts ports, paths, punycode and ip addresses', () {
      for (final url in [
        'https://desk.example.com:8443',
        'https://desk.example.com/base/',
        'https://xn--dsk-8cd.example.com',
        'https://192.0.2.10',
        'https://[2001:db8::1]:8443',
        'https://desk_track.corp.example',
        'https://desk.example.com.',
      ]) {
        expect(AppConfigModel.validate(withServer(url)), isEmpty, reason: url);
      }
    });

    test('names the lowercase scheme when that is the only problem', () {
      expect(
        AppConfigModel.validate(withServer('HTTPS://desk.example.com')).single,
        contains('lowercase'),
      );
    });

    test('rejects a broken structure', () {
      expect(AppConfigModel.validate([]), isNotEmpty);
      expect(AppConfigModel.validate('x'), isNotEmpty);
      expect(AppConfigModel.validate({}), isNotEmpty);
      expect(
        AppConfigModel.validate({'server': 'https://desk.example.com'}),
        isNotEmpty,
      );
    });

    test('rejects wrongly typed fields', () {
      void expectRejected(void Function(Map<String, dynamic>) edit) {
        final config = validConfig();
        edit(config);
        expect(AppConfigModel.validate(config), isNotEmpty, reason: '$config');
      }

      expectRejected((c) => c['telemetry'] = 'debug');
      expectRejected((c) => c['telemetry']['console'] = 'yes');
      expectRejected((c) => c['telemetry']['file'] = true);
      expectRejected((c) => c['telemetry']['file']['path'] = 42);
      expectRejected((c) => c['telemetry']['opentelemetry']['endpoint'] = 1);
      expectRejected((c) => c['webrtc'] = []);
      expectRejected((c) => c['webrtc']['iceServers'] = {});
      expectRejected((c) => c['webrtc']['iceServers'] = ['stun:x']);
      expectRejected((c) => c['webrtc']['iceServers'] = [{}]);
      expectRejected(
        (c) =>
            c['webrtc']['iceServers'] = [
              {'urls': 'https://turn.example.com'},
            ],
      );
      expectRejected(
        (c) =>
            c['webrtc']['iceServers'] = [
              {
                'urls': ['stun:ok.example.com', 5],
              },
            ],
      );
      expectRejected((c) => c['webrtc']['iceTransportPolicy'] = 'none');
    });

    test('ignores keys it does not know', () {
      final config = validConfig()..['future'] = {'flag': 1};
      expect(AppConfigModel.validate(config), isEmpty);
    });
  });

  group('check', () {
    test('returns the config only when it can be applied', () {
      final ok = AppConfig.check(jsonEncode(validConfig()));
      expect(ok.errors, isEmpty);
      expect(ok.json, isNotNull);

      final http = AppConfig.check(
        jsonEncode(withServer('http://desk.example.com')),
      );
      expect(http.json, isNull);
      expect(http.errors.single, contains('https'));

      final broken = AppConfig.check('{not json');
      expect(broken.json, isNull);
      expect(broken.errors, isNotEmpty);
    });
  });

  group('load', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('desk-config'));
    tearDown(() => dir.deleteSync(recursive: true));

    Future<String> write(Object json) async {
      final file = File('${dir.path}/config.json');
      await file.writeAsString(jsonEncode(json));
      return file.path;
    }

    test('refuses a file on disk that fails validation', () async {
      final path = await write(withServer('http://desk.example.com'));
      expect(await AppConfig.load(customPath: path), isNull);
      expect(AppConfig.isLoaded, isFalse);
      expect(AppConfig.loadErrors.single, contains('https'));
    });

    test('only the server blocks a file already on disk', () async {
      final config = validConfig();
      config['webrtc']['iceServers'] = [
        {'url': 'stun:legacy.example.com'},
      ];
      config['telemetry']['console'] = 'yes';
      final loaded = await AppConfig.load(customPath: await write(config));
      expect(loaded?.baseUrl, 'https://desk.example.com');
      expect(AppConfig.loadErrors, isEmpty);
    });

    test(
      'a wrongly typed field on disk is reported, not "unreadable"',
      () async {
        final config = validConfig();
        config['telemetry']['file']['path'] = 42;
        expect(await AppConfig.load(customPath: await write(config)), isNull);
        expect(AppConfig.loadErrors.single, contains('telemetry.file.path'));
      },
    );

    test('a file that is not JSON is reported as such', () async {
      final file = File('${dir.path}/config.json')..writeAsStringSync('{x');
      expect(await AppConfig.load(customPath: file.path), isNull);
      expect(AppConfig.loadErrors.single, contains('not valid JSON'));
    });

    test('an unreadable policy locks with an invalid server', () async {
      AppConfig.serverPolicy = () => '';
      final loaded = await AppConfig.load(
        customPath: await write(validConfig()),
      );
      expect(loaded, isNull);
      expect(AppConfig.pinnedServer, isNotNull);
      expect(AppConfig.loadErrors.single, contains('administrator'));
    });

    test('a log path outside the folder does not block loading', () async {
      final config = validConfig();
      config['telemetry']['file']['path'] = '../../Startup/run.bat';
      final loaded = await AppConfig.load(customPath: await write(config));
      expect(loaded, isNotNull);
      expect(AppConfig.loadErrors, isEmpty);
    });

    test('an administrator policy pins the server', () async {
      AppConfig.serverPolicy = () => 'https://pinned.example.com';
      final path = await write(withServer('https://other.example.com'));

      final loaded = await AppConfig.load(customPath: path);
      expect(loaded?.baseUrl, 'https://pinned.example.com');
      expect(AppConfig.pinnedServer, 'https://pinned.example.com');
    });

    test('the policy alone is enough to start', () async {
      AppConfig.serverPolicy = () => 'https://pinned.example.com';
      final loaded = await AppConfig.load(
        customPath: '${dir.path}/missing.json',
      );
      expect(loaded?.baseUrl, 'https://pinned.example.com');
    });

    test('an http policy is refused like an http file', () async {
      AppConfig.serverPolicy = () => 'http://pinned.example.com';
      final loaded = await AppConfig.load(
        customPath: await write(validConfig()),
      );
      expect(loaded, isNull);
      expect(AppConfig.loadErrors.single, contains('administrator'));
    });

    test('without a policy the file decides', () async {
      final loaded = await AppConfig.load(
        customPath: await write(validConfig()),
      );
      expect(loaded?.baseUrl, 'https://desk.example.com');
      expect(AppConfig.pinnedServer, isNull);
    });
  });

  group('administrator config file', () {
    late Directory dir;
    late String agentFile;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('desk-managed');
      agentFile = '${dir.path}/agent.json';
      File(
        agentFile,
      ).writeAsStringSync(jsonEncode(withServer('https://agent.example.com')));
      AppConfig.fileProblem = (_) => null;
    });
    tearDown(() => dir.deleteSync(recursive: true));

    String adminFile(Object json) {
      final file = File('${dir.path}/admin.json')
        ..writeAsStringSync(jsonEncode(json));
      return file.path;
    }

    test('replaces the agent file', () async {
      final path = adminFile(withServer('https://admin.example.com'));
      AppConfig.configPolicy = () => path;

      final loaded = await AppConfig.load(customPath: agentFile);
      expect(loaded?.baseUrl, 'https://admin.example.com');
      expect(loaded?.webrtcIceTransportPolicy, 'relay');
      expect(AppConfig.managed, isTrue);
      expect(AppConfig.managedFile, path);
    });

    test('a pinned server still overrides it', () async {
      final path = adminFile(withServer('https://admin.example.com'));
      AppConfig.configPolicy = () => path;
      AppConfig.serverPolicy = () => 'https://pinned.example.com';

      final loaded = await AppConfig.load(customPath: agentFile);
      expect(loaded?.baseUrl, 'https://pinned.example.com');
    });

    for (final (name, value, message) in [
      ('an unusable value', '', 'full path'),
      ('a relative path', 'config.json', 'full path'),
      ('a missing file', '/nonexistent/desk/config.json', 'not found'),
    ]) {
      test('$name locks without falling back to the agent file', () async {
        AppConfig.configPolicy = () => value;

        expect(await AppConfig.load(customPath: agentFile), isNull);
        expect(AppConfig.loadErrors.single, contains(message));
        expect(AppConfig.managed, isTrue);
      });
    }

    test('a file the agent can change is refused', () async {
      final path = adminFile(validConfig());
      AppConfig.configPolicy = () => path;
      AppConfig.fileProblem =
          (p) => p == path ? 'can be changed by this user' : null;

      expect(await AppConfig.load(customPath: agentFile), isNull);
      expect(AppConfig.loadErrors.single, contains('can be changed'));
    });

    test('gets every check, unlike the agent file', () async {
      final config = validConfig();
      config['webrtc']['iceTransportPolicy'] = 'nearest';
      File(agentFile).writeAsStringSync(jsonEncode(config));
      expect(await AppConfig.load(customPath: agentFile), isNotNull);

      AppConfig.configPolicy = () => adminFile(config);
      expect(await AppConfig.load(customPath: agentFile), isNull);
      expect(AppConfig.loadErrors.single, contains('iceTransportPolicy'));
    });

    test('with a pinned server, other mistakes keep their own text', () async {
      final config = validConfig();
      config['webrtc']['iceTransportPolicy'] = 'nearest';
      AppConfig.configPolicy = () => adminFile(config);
      AppConfig.serverPolicy = () => 'https://pinned.example.com';

      expect(await AppConfig.load(customPath: agentFile), isNull);
      expect(AppConfig.loadErrors.single, contains('iceTransportPolicy'));

      AppConfig.serverPolicy = () => 'http://pinned.example.com';
      expect(await AppConfig.load(customPath: agentFile), isNull);
      expect(AppConfig.loadErrors, hasLength(2));
      expect(AppConfig.loadErrors.first, contains('ServerUrl'));
      expect(AppConfig.loadErrors.last, contains('iceTransportPolicy'));
    });

    test('nothing can be saved over it', () async {
      AppConfig.configPolicy = () => adminFile(validConfig());
      expect(() => AppConfig.save(validConfig()), throwsStateError);
    });
  });

  group(
    'configFileProblem on macOS and Linux',
    skip: Platform.isWindows ? 'see policy_windows_test.dart' : null,
    () {
      late Directory dir;
      setUp(() => dir = Directory.systemTemp.createTempSync('desk-modify'));
      tearDown(() {
        Process.runSync('chmod', ['-R', 'u+w', dir.path]);
        dir.deleteSync(recursive: true);
      });

      test('is true for the agent\'s own file', () {
        final file = File('${dir.path}/config.json')..writeAsStringSync('{}');
        expect(
          policy.configFileProblem(file.path),
          'can be changed by this user',
        );
      });

      test(
        'is false for a read-only file',
        () {
          final file = File('${dir.path}/config.json')..writeAsStringSync('{}');
          Process.runSync('chmod', ['444', file.path]);
          expect(policy.configFileProblem(file.path), isNull);
          expect(file.readAsStringSync(), '{}');
        },
        skip:
            Platform.environment['USER'] == 'root'
                ? 'root writes anything'
                : null,
      );
    },
  );
}
