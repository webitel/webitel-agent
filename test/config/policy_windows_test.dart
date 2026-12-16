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
  Future<bool> setValue(String type, String data) async {
    if (!ownKey) {
      markTestSkipped('$key exists or is not writable here');
      return false;
    }
    final ok = await reg([
      'add',
      key,
      '/v',
      serverPolicyValue,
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
}
