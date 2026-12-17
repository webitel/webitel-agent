import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:win32/win32.dart';
import 'package:webitel_desk_track/core/logger/logger.dart';

const policyKey = r'SOFTWARE\Policies\Webitel\DeskTrack';
const serverPolicyValue = 'ServerUrl';
const configPolicyValue = 'ConfigFile';

String? readServerPolicy() => readPolicy(serverPolicyValue);
String? readConfigPolicy() => readPolicy(configPolicyValue);

// Only administrators can write under HKLM\SOFTWARE\Policies. A value that is
// there but unusable still locks, as an empty string the app refuses.
String? readPolicy(String name) {
  if (!Platform.isWindows) return null;
  return using((arena) {
    const maxChars = 2048;
    final data = arena<Uint16>(maxChars);
    final size = arena<Uint32>()..value = maxChars * 2;
    // RRF_RT_REG_SZ also returns REG_EXPAND_SZ values, expanded.
    final result = RegGetValue(
      HKEY_LOCAL_MACHINE,
      policyKey.toNativeUtf16(allocator: arena),
      name.toNativeUtf16(allocator: arena),
      RRF_RT_REG_SZ | RRF_SUBKEY_WOW6464KEY,
      nullptr,
      data,
      size,
    );
    if (result == ERROR_SUCCESS) {
      return data.cast<Utf16>().toDartString().trim();
    }
    if (result == ERROR_MORE_DATA ||
        result == ERROR_UNSUPPORTED_TYPE ||
        result == ERROR_ACCESS_DENIED) {
      logger.error('[Policy] $name is not a usable string');
      return '';
    }
    if (result != ERROR_FILE_NOT_FOUND && result != ERROR_PATH_NOT_FOUND) {
      logger.warn('[Policy] Reading $name failed: $result');
    }
    return null;
  });
}

// Why a standard user could change or swap the administrator's file, or null.
// Administrators are not checked: they can change the policy itself.
String? configFileProblem(String path) {
  if (!Platform.isWindows) {
    return _canAppend(path) ? 'can be changed by this user' : null;
  }
  if (runningAsAdmin()) return null;
  if (isRemotePath(path)) return 'must be on a local drive';
  final untrusted = notOwnedByAdmins(path);
  if (untrusted != null) return 'is in a location not owned by administrators';
  if (userCanModify(path)) return 'can be changed by this user';
  return null;
}

final _advapi32 = DynamicLibrary.open('advapi32.dll');
final _getNamedSecurityInfo = _advapi32.lookupFunction<
  Uint32 Function(
    Pointer<Utf16>,
    Int32,
    Uint32,
    Pointer<Pointer>,
    Pointer<Pointer>,
    Pointer<Pointer>,
    Pointer<Pointer>,
    Pointer<Pointer>,
  ),
  int Function(
    Pointer<Utf16>,
    int,
    int,
    Pointer<Pointer>,
    Pointer<Pointer>,
    Pointer<Pointer>,
    Pointer<Pointer>,
    Pointer<Pointer>,
  )
>('GetNamedSecurityInfoW');
final _convertSidToStringSid = _advapi32.lookupFunction<
  Int32 Function(Pointer, Pointer<Pointer<Utf16>>),
  int Function(Pointer, Pointer<Pointer<Utf16>>)
>('ConvertSidToStringSidW');
final _isUserAnAdmin = DynamicLibrary.open(
  'shell32.dll',
).lookupFunction<Int32 Function(), int Function()>('IsUserAnAdmin');

const _seFileObject = 1;
const _adminOwners = {
  'S-1-5-18', // SYSTEM
  'S-1-5-32-544', // Administrators
  'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464', // TrustedInstaller
};

@visibleForTesting
bool runningAsAdmin() => _isUserAnAdmin() != 0;

@visibleForTesting
bool isRemotePath(String path) {
  if (path.startsWith(r'\\') || path.startsWith('//')) return true;
  if (!Platform.isWindows || path.length < 2 || path[1] != ':') return false;
  return using(
    (arena) =>
        GetDriveType(
          '${path.substring(0, 2)}\\'.toNativeUtf16(allocator: arena),
        ) ==
        DRIVE_REMOTE,
  );
}

// The file and every folder above it, up to the drive root.
List<String> _withFolders(String path) {
  final chain = <String>[];
  var current = File(path).absolute.path;
  while (true) {
    chain.add(current);
    final parent = File(current).parent.path;
    if (parent == current) return chain;
    current = parent;
  }
}

// A folder a user owns can be swapped even if its ACL looks right.
@visibleForTesting
String? notOwnedByAdmins(String path) {
  for (final entry in _withFolders(path)) {
    if (!_adminOwners.contains(_ownerSid(entry))) return entry;
  }
  return null;
}

String? _ownerSid(String path) => using((arena) {
  final owner = arena<Pointer>();
  final descriptor = arena<Pointer>();
  final result = _getNamedSecurityInfo(
    path.toNativeUtf16(allocator: arena),
    _seFileObject,
    OWNER_SECURITY_INFORMATION,
    owner,
    nullptr,
    nullptr,
    nullptr,
    descriptor,
  );
  if (result != ERROR_SUCCESS) return null;
  try {
    final text = arena<Pointer<Utf16>>();
    if (_convertSidToStringSid(owner.value, text) == 0) return null;
    final sid = text.value.toDartString();
    LocalFree(text.value);
    return sid;
  } finally {
    LocalFree(descriptor.value);
  }
});

// Whether this user could edit, replace or re-permission the file. CreateFile
// fails if any requested right is missing, so each right is asked for alone.
@visibleForTesting
bool userCanModify(String path) {
  if (!Platform.isWindows) return _canAppend(path);
  return using((arena) {
    bool opens(String target, int access, [int flags = 0]) {
      final handle = CreateFile(
        target.toNativeUtf16(allocator: arena),
        access,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
        nullptr,
        OPEN_EXISTING,
        flags,
        NULL,
      );
      if (handle == INVALID_HANDLE_VALUE) {
        // Someone holding the file without sharing hides the answer.
        return GetLastError() == ERROR_SHARING_VIOLATION;
      }
      CloseHandle(handle);
      return true;
    }

    const fileRights = [
      FILE_WRITE_DATA,
      FILE_APPEND_DATA,
      FILE_WRITE_ATTRIBUTES,
      WRITE_DAC,
      WRITE_OWNER,
      DELETE,
    ];
    // The drive root is skipped: only administrators control it.
    const folderRights = [FILE_DELETE_CHILD, WRITE_DAC, WRITE_OWNER];
    final folders = _withFolders(path).skip(1).toList()..removeLast();
    return fileRights.any((right) => opens(path, right)) ||
        folders.any(
          (folder) => folderRights.any(
            (right) => opens(folder, right, FILE_FLAG_BACKUP_SEMANTICS),
          ),
        );
  });
}

bool _canAppend(String path) {
  try {
    File(path).openSync(mode: FileMode.append).closeSync();
    return true;
  } on FileSystemException {
    return false;
  }
}
