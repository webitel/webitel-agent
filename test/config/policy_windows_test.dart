@TestOn('windows')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:webitel_desk_track/config/policy.dart';

// Writes HKLM, so it needs an elevated shell (the GitHub Windows runner is).
void main() {
  const key = r'HKLM\SOFTWARE\Policies\Webitel\DeskTrack';
  var ownKey = false;

  Future<bool> reg(List<String> args) async =>
      (await Process.run('reg', [...args, '/reg:64'])).exitCode == 0;

  // False when the test can't own the key: a real policy is set here, or
  // HKLM is not writable.
  Future<bool> setValue(
    String type,
    String data, {
    String name = serverPolicyValue,
  }) async {
    if (!ownKey) {
      markTestSkipped('$key exists or is not writable here');
      return false;
    }
    final ok = await reg([
      'add',
      key,
      '/v',
      name,
      '/t',
      type,
      '/d',
      data,
      '/f',
    ]);
    if (!ok) markTestSkipped('needs an elevated shell to write HKLM');
    return ok;
  }

  setUp(() async => ownKey = !await reg(['query', key]));
  tearDown(() async {
    if (ownKey) await reg(['delete', key, '/f']);
  });

  test('no policy pins nothing', () {
    if (!ownKey) return markTestSkipped('$key exists here');
    expect(readServerPolicy(), isNull);
  });

  test('a string value pins the server', () async {
    if (!await setValue('REG_SZ', 'https://desk.example.com ')) return;
    expect(readServerPolicy(), 'https://desk.example.com');
  });

  test('an expandable string is read expanded', () async {
    if (!await setValue('REG_EXPAND_SZ', 'https://desk-%SystemDrive%')) return;
    final drive = Platform.environment['SystemDrive'];
    expect(readServerPolicy(), 'https://desk-$drive');
  });

  test('a value of another type still locks, as an invalid server', () async {
    if (!await setValue('REG_DWORD', '1')) return;
    expect(readServerPolicy(), '');
  });

  test('the config file value is read on its own', () async {
    const path = r'C:\ProgramData\Webitel\DeskTrack\config.json';
    if (!await setValue('REG_SZ', path, name: configPolicyValue)) return;
    expect(readConfigPolicy(), path);
    expect(readServerPolicy(), isNull);
  });

  test('the config file path may use environment variables', () async {
    const value = r'%ProgramData%\Webitel\DeskTrack\config.json';
    if (!await setValue('REG_EXPAND_SZ', value, name: configPolicyValue)) {
      return;
    }
    final data = Platform.environment['ProgramData'];
    expect(readConfigPolicy(), '$data\\Webitel\\DeskTrack\\config.json');
  });

  test('the CI shell runs as an administrator, so files are not checked', () {
    expect(runningAsAdmin(), isTrue);
    expect(configFileProblem(r'\\server\share\config.json'), isNull);
  });

  group('as a standard user', () {
    setUp(() => isAdmin = () => false);
    tearDown(() => isAdmin = runningAsAdmin);

    Future<void> icacls(List<String> args) async {
      final result = await Process.run('icacls', args);
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    }

    // A folder under C:\Windows: administrators lack delete-child and
    // permission rights on C:\Windows, unlike on C:\ProgramData.
    Future<File> lockedFile({
      String folderOwner = '*S-1-5-18',
      List<String> folderGrants = const [],
    }) async {
      final root = Platform.environment['SystemRoot'] ?? r'C:\Windows';
      final dir = Directory(
        '$root\\desk-test-${DateTime.now().microsecondsSinceEpoch}',
      )..createSync();
      final file = File('${dir.path}\\config.json')..writeAsStringSync('{}');
      addTearDown(() async {
        await Process.run('takeown', ['/f', dir.path, '/r', '/d', 'y']);
        await Process.run('icacls', [dir.path, '/reset', '/t', '/c']);
        dir.deleteSync(recursive: true);
      });
      // Owners first: once the ACL is locked this shell can't change them.
      await icacls([dir.path, '/setowner', '*S-1-5-18', '/t']);
      await icacls([dir.path, '/setowner', folderOwner]);
      await icacls([
        dir.path,
        '/inheritance:r',
        '/grant:r',
        '*S-1-5-18:(OI)(CI)F',
        '*S-1-5-32-545:(OI)(CI)RX',
        ...folderGrants,
      ]);
      return file;
    }

    test('a correctly locked file passes every check', () async {
      final file = await lockedFile();
      expect(userCanModify(file.path), isNull);
      expect(notOwnedByAdmins(file.path), isNull);
      expect(linkOnPath(file.path), isNull);
      expect(configFileProblem(file.path), isNull);
    });

    test('a right on a folder above the file is found', () async {
      final file = await lockedFile(folderGrants: ['*S-1-5-32-545:(WDAC)']);
      expect(
        userCanModify(file.path),
        '${file.parent.path} (change permissions)',
      );
      expect(configFileProblem(file.path), contains('can be changed'));
    });

    test('a folder owned by a user is found', () async {
      final user = Platform.environment['USERNAME']!;
      final file = await lockedFile(folderOwner: user);
      expect(notOwnedByAdmins(file.path), startsWith('${file.parent.path} '));
      expect(configFileProblem(file.path), contains('not owned'));
    });

    test('a network path is refused', () {
      expect(isRemotePath(r'\\server\share\config.json'), isTrue);
      expect(isRemotePath(r'C:\ProgramData\Webitel\config.json'), isFalse);
      expect(
        configFileProblem(r'\\server\share\config.json'),
        contains('local drive'),
      );
    });

    test('a junction on the path is refused', () async {
      final base = Directory.systemTemp.createTempSync('desk-link');
      addTearDown(() => base.deleteSync(recursive: true));
      final target = Directory('${base.path}\\target')..createSync();
      File('${target.path}\\config.json').writeAsStringSync('{}');
      final link = '${base.path}\\link';
      final made = await Process.run('cmd', [
        '/c',
        'mklink',
        '/J',
        link,
        target.path,
      ]);
      expect(made.exitCode, 0, reason: '${made.stdout}${made.stderr}');
      expect(linkOnPath('$link\\config.json'), link);
      expect(configFileProblem('$link\\config.json'), contains('link'));
    });
  });

  test('a file this user created can be modified', () {
    final dir = Directory.systemTemp.createTempSync('desk-modify');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}\\config.json')..writeAsStringSync('{}');
    expect(userCanModify(file.path), isNotNull);
  });

  test('a system file cannot be modified, even from an elevated shell', () {
    final root = Platform.environment['SystemRoot'] ?? r'C:\Windows';
    final file = File('$root\\System32\\kernel32.dll');
    expect(userCanModify(file.path), isNull);
    expect(notOwnedByAdmins(file.path), isNull);
    expect(file.existsSync(), isTrue);
  });

  test('a file owned by the user is reported with its path', () async {
    final dir = Directory.systemTemp.createTempSync('desk-owner');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}\\config.json')..writeAsStringSync('{}');
    final user = Platform.environment['USERNAME']!;
    final set = await Process.run('icacls', [file.path, '/setowner', user]);
    expect(set.exitCode, 0, reason: '${set.stdout}${set.stderr}');
    expect(
      notOwnedByAdmins(file.path),
      startsWith('${file.path} (owner S-1-5-21-'),
    );
  });
}
