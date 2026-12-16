import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:webitel_desk_track/config/model/app.dart';
import 'package:webitel_desk_track/core/logger/logger.dart';

void main() {
  test(
    'the log file stays in Documents/logs and holds one line per entry',
    () async {
      final docs = Directory.systemTemp.createTempSync('desk-docs');
      addTearDown(() => docs.deleteSync(recursive: true));
      logger.documentsDirectory = () async => Directory('${docs.path}/a/b');

      logger.warn('before init: line\nnext');
      await logger.init(
        AppConfigModel.fromJson({
          'server': {'baseUrl': 'https://desk.example.com'},
          'telemetry': {
            'file': {'enabled': true, 'path': '../../Startup/run.bat'},
          },
        }),
      );
      logger.debug('[SOCKET_RAW] << {"token":"test-token-a"}\r\n[INFO] next');
      logger.error(
        'WebView Error: URL=https://desk.example.com/?accessToken=test-token-b',
      );
      await logger.dispose();

      final written =
          docs
              .listSync(recursive: true)
              .whereType<File>()
              .map((f) => f.path.substring(docs.path.length))
              .toList();
      expect(written, ['/a/b/logs/app.log']);

      final text = File('${docs.path}/a/b/logs/app.log').readAsStringSync();
      expect(text, contains(r'before init: line\nnext'));
      expect(text, contains(r'{"token":"***"}\r\n[INFO] next'));
      expect(text, contains('accessToken=***'));
      expect(text, isNot(contains('test-token')));
      expect(text, isNot(contains('\n[INFO] next')));
    },
  );
}
