@TestOn('windows')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:webitel_desk_track/config/policy.dart';

// Writes HKLM and C:\Windows, so it needs an elevated shell, as on the
// GitHub Windows runner; elsewhere those tests are skipped.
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

  test('an administrator is not checked', () {
    if (!runningAsAdmin()) return markTestSkipped('needs an elevated shell');
    expect(configFileProblem(r'\\server\share\config.json'), isNull);
  });

  group(
    'as a standard user',
    skip: !runningAsAdmin() ? 'needs an elevated shell' : null,
    () {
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
        List<String> fileGrants = const [],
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
        // Owners and explicit ACEs first, while inherited rights still allow it.
        await icacls([dir.path, '/setowner', '*S-1-5-18', '/t']);
        await icacls([dir.path, '/setowner', folderOwner]);
        if (fileGrants.isNotEmpty) {
          await icacls([file.path, '/grant', ...fileGrants]);
        }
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
        expect(modifiableItem(file.path), isNull);
        expect(itemNotOwnedByAdmins(file.path), isNull);
        expect(linkOnPath(file.path), isNull);
        expect(configFileProblem(file.path), isNull);
      });

      for (final (grant, right) in [
        ('WD', 'write'),
        ('AD', 'append'),
        ('WA', 'change attributes'),
        ('WDAC', 'change permissions'),
        ('WO', 'take ownership'),
        ('D', 'delete'),
      ]) {
        test('$right on the file is found', () async {
          final file = await lockedFile(fileGrants: ['*S-1-5-32-545:($grant)']);
          expect(modifiableItem(file.path), '${file.path} ($right)');
        });
      }

      test('delete-child on the folder makes the file deletable', () async {
        final file = await lockedFile(folderGrants: ['*S-1-5-32-545:(DC)']);
        expect(modifiableItem(file.path), '${file.path} (delete)');
      });

      test('take ownership on the folder is found', () async {
        final file = await lockedFile(folderGrants: ['*S-1-5-32-545:(WO)']);
        expect(
          modifiableItem(file.path),
          '${file.parent.path} (take ownership)',
        );
      });

      test('a right on a folder above the file is found', () async {
        final file = await lockedFile(folderGrants: ['*S-1-5-32-545:(WDAC)']);
        expect(
          modifiableItem(file.path),
          '${file.parent.path} (change permissions)',
        );
        expect(configFileProblem(file.path), contains('can be changed'));
      });

      test('a folder owned by a user is found', () async {
        final user = Platform.environment['USERNAME']!;
        final file = await lockedFile(folderOwner: user);
        expect(
          itemNotOwnedByAdmins(file.path),
          startsWith('${file.parent.path} '),
        );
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
    },
  );

  test('a file this user created can be modified', () {
    final dir = Directory.systemTemp.createTempSync('desk-modify');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}\\config.json')..writeAsStringSync('{}');
    expect(modifiableItem(file.path), isNotNull);
  });

  test('a system file cannot be modified, even from an elevated shell', () {
    final root = Platform.environment['SystemRoot'] ?? r'C:\Windows';
    final file = File('$root\\System32\\kernel32.dll');
    expect(modifiableItem(file.path), isNull);
    expect(itemNotOwnedByAdmins(file.path), isNull);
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
      itemNotOwnedByAdmins(file.path),
      startsWith('${file.path} (owner S-1-5-21-'),
    );
  });
}
