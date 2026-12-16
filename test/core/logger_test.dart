import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:webitel_desk_track/core/logger/logger.dart';

void main() {
  group('safeLogFileName', () {
    test('keeps a plain .log name', () {
      expect(safeLogFileName('agent.log'), 'agent.log');
      expect(safeLogFileName('desk-track_2.log'), 'desk-track_2.log');
    });

    test('takes the file name from older relative paths', () {
      expect(safeLogFileName('logs/app.log'), 'app.log');
      expect(safeLogFileName(r'logs\agent.log'), 'agent.log');
    });

    test('never leaves the log folder', () {
      for (final path in [
        '../app.log',
        r'..\..\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup\a.log',
        '../../x.bat',
        '..',
      ]) {
        expect(safeLogFileName(path), defaultLogFileName, reason: path);
      }
    });

    test('drops absolute paths to their file name', () {
      expect(safeLogFileName(r'C:\Users\agent\Desktop\agent.log'), 'agent.log');
      expect(safeLogFileName('/tmp/agent.log'), 'agent.log');
    });

    test('rejects names that are not plain .log files', () {
      for (final name in [
        'run.bat',
        'run.bat:x.log',
        'app.log.bat',
        'app',
        '',
        '.log',
        'a b.log',
        'CON.log',
        'nul.log',
        'com1.log',
        'LPT9.log',
        '${'a' * 61}.log',
      ]) {
        expect(safeLogFileName(name), defaultLogFileName, reason: name);
      }
    });
  });

  test('the log file always lands in Documents/logs', () {
    expect(
      logFilePath('/home/agent/Documents', '../../.config/autostart/x.log'),
      '/home/agent/Documents/logs/app.log',
    );
    expect(
      logFilePath('/home/agent/Documents', 'logs/agent.log'),
      '/home/agent/Documents/logs/agent.log',
    );
  });

  test('a file entry is one line plus one for the error', () {
    final lines = fileLogLines(
      DateTime(2026, 1, 2, 3, 4, 5),
      Level.debug,
      '[SOCKET_RAW] << {"event":"x"}\n[03:04:06][ERROR] next',
      'boom\r\nmore',
    );
    expect(lines, [
      r'[03:04:05][DEBUG] [SOCKET_RAW] << {"event":"x"}\n[03:04:06][ERROR] next',
      r'  ↳ Error: boom\r\nmore',
    ]);
  });

  group('sanitizeLogText', () {
    test('keeps every entry on one line', () {
      expect(
        sanitizeLogText('ok\r\n[12:00:00][INFO] next\nline'),
        r'ok\r\n[12:00:00][INFO] next\nline',
      );
      expect(
        sanitizeLogText('a\u2028b\u0085c\u0000d\u001be'),
        r'a\u2028b\u0085c\u0000d\u001be',
      );
    });

    test('leaves ordinary text and tabs alone', () {
      const text = '[SOCKET_RAW] << {"event":"call","data":{"id":"x"}}\tend';
      expect(sanitizeLogText(text), text);
    });

    test('masks tokens in urls, headers and json', () {
      expect(
        sanitizeLogText(
          'URL=https://example.com/app?accessToken=test-token-a&x=1',
        ),
        'URL=https://example.com/app?accessToken=***&x=1',
      );
      expect(
        sanitizeLogText('{"action":"auth","data":{"token":"test-token-b"}}'),
        '{"action":"auth","data":{"token":"***"}}',
      );
      expect(
        sanitizeLogText('X-Webitel-Access: test-token-c'),
        'X-Webitel-Access: ***',
      );
      expect(sanitizeLogText('access_token=test-token-d'), 'access_token=***');
      expect(
        sanitizeLogText(r'{\"token\":\"test-token-e\"}'),
        r'{\"token\":\"***\"}',
      );
      expect(
        sanitizeLogText('Authorization: Bearer test-token-f'),
        'Authorization: Bearer ***',
      );
      expect(
        sanitizeLogText('{"refresh_token":"test-token-g"}'),
        '{"refresh_token":"***"}',
      );
      expect(
        sanitizeLogText('next=%2Fapp%3FaccessToken%3Dtest-token-h'),
        'next=%2Fapp%3FaccessToken%3D***',
      );
      expect(
        sanitizeLogText('[TokenWatcher] Token expired (401).'),
        '[TokenWatcher] Token expired (401).',
      );
    });
  });
}
