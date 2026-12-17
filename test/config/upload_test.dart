import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:webitel_desk_track/config/service.dart';
import 'package:webitel_desk_track/config/upload.dart';

String configFor(String baseUrl) => jsonEncode({
  'server': {'baseUrl': baseUrl},
});

void main() {
  late List<List<String>> rejected;
  late List<(String, String?)> asked;
  late List<Map<String, dynamic>> saved;
  late bool answer;

  setUp(() {
    AppConfig.resetForTest();
    rejected = [];
    asked = [];
    saved = [];
    answer = true;
  });

  Future<bool> upload(String content) => uploadConfig(
    content,
    reject: (errors) async => rejected.add(errors),
    confirm: (server, replaces) async {
      asked.add((server, replaces));
      return answer;
    },
    save: (json) async => saved.add(json),
  );

  test('a rejected file is never offered or saved', () async {
    expect(await upload(configFor('http://desk.example.com')), isFalse);
    expect(rejected.single.single, contains('https'));
    expect(asked, isEmpty);
    expect(saved, isEmpty);

    expect(await upload('not json'), isFalse);
    expect(saved, isEmpty);
  });

  test('the agent confirms the host the app will connect to', () async {
    expect(await upload(configFor('https://desk.example.com/base')), isTrue);
    expect(asked.single, ('https://desk.example.com/base', null));
    expect(saved.single['server'], {
      'baseUrl': 'https://desk.example.com/base',
    });
  });

  test('a pinned server refuses every upload', () async {
    AppConfig.serverPolicy = () => 'https://pinned.example.com';
    expect(await upload(configFor('https://desk.example.com')), isFalse);
    expect(rejected.single.single, contains('administrator'));
    expect(asked, isEmpty);
    expect(saved, isEmpty);
  });

  test('an administrator config file refuses every upload', () async {
    AppConfig.configPolicy = () => r'C:\ProgramData\Webitel\config.json';
    expect(await upload(configFor('https://desk.example.com')), isFalse);
    expect(rejected.single.single, contains('administrator'));
    expect(asked, isEmpty);
    expect(saved, isEmpty);
  });

  test('a save that fails is reported to the agent', () async {
    final result = await uploadConfig(
      configFor('https://desk.example.com'),
      reject: (errors) async => rejected.add(errors),
      confirm: (_, _) async => true,
      save: (_) async => throw const FileSystemException('denied'),
    );
    expect(result, isFalse);
    expect(rejected.single.single, contains('could not be saved'));
  });

  test('Cancel saves nothing', () async {
    answer = false;
    expect(await upload(configFor('https://desk.example.com')), isFalse);
    expect(asked, hasLength(1));
    expect(saved, isEmpty);
  });

  test('a different server is named as the one being replaced', () async {
    final dir = Directory.systemTemp.createTempSync('desk-upload');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/config.json')
      ..writeAsStringSync(configFor('https://old.example.com/base'));
    await AppConfig.load(customPath: file.path);

    await upload(configFor('https://old.example.com/base/'));
    await upload(configFor('https://new.example.com'));
    expect(asked, [
      ('https://old.example.com/base', null),
      ('https://new.example.com', 'https://old.example.com/base'),
    ]);
  });
}
