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
  if (isAdmin()) return null;
  if (isRemotePath(path)) return 'must be on a local drive';
  final link = linkOnPath(path);
  if (link != null) return 'is reached through a link: $link';
  final untrusted = notOwnedByAdmins(path);
  if (untrusted != null) {
    return 'is in a location not owned by administrators: $untrusted';
  }
  final writable = userCanModify(path);
  if (writable != null) return 'can be changed by this user: $writable';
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
const _invalidAttributes = 0xFFFFFFFF;
const _adminOwners = {
  'S-1-5-18', // SYSTEM
  'S-1-5-32-544', // Administrators
  'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464', // TrustedInstaller
};

@visibleForTesting
bool runningAsAdmin() => _isUserAnAdmin() != 0;

@visibleForTesting
bool Function() isAdmin = runningAsAdmin;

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

// A junction or symlink could point the checked path somewhere else.
@visibleForTesting
String? linkOnPath(String path) => using((arena) {
  for (final entry in _withFolders(path)) {
    final attributes = GetFileAttributes(entry.toNativeUtf16(allocator: arena));
    if (attributes != _invalidAttributes &&
        attributes & FILE_ATTRIBUTE_REPARSE_POINT != 0) {
      return entry;
    }
  }
  return null;
});

// A folder a user owns can be swapped even if its ACL looks right.
@visibleForTesting
String? notOwnedByAdmins(String path) {
  for (final entry in _withFolders(path)) {
    final owner = _ownerSid(entry);
    if (!_adminOwners.contains(owner)) {
      return '$entry (owner ${owner ?? 'unreadable'})';
    }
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

// Where and how this user could edit, replace or re-permission the file. Each
// right is asked for alone: CreateFile fails if any requested one is missing.
@visibleForTesting
String? userCanModify(String path) {
  if (!Platform.isWindows) return _canAppend(path) ? path : null;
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

    const fileRights = {
      FILE_WRITE_DATA: 'write',
      FILE_APPEND_DATA: 'append',
      FILE_WRITE_ATTRIBUTES: 'change attributes',
      WRITE_DAC: 'change permissions',
      WRITE_OWNER: 'take ownership',
      DELETE: 'delete',
    };
    // The drive root is skipped: only administrators control it.
    const folderRights = {
      FILE_DELETE_CHILD: 'delete files in it',
      WRITE_DAC: 'change permissions',
      WRITE_OWNER: 'take ownership',
    };
    for (final MapEntry(key: right, value: name) in fileRights.entries) {
      if (opens(path, right)) return '$path ($name)';
    }
    final folders = _withFolders(path).skip(1).toList()..removeLast();
    for (final folder in folders) {
      for (final MapEntry(key: right, value: name) in folderRights.entries) {
        if (opens(folder, right, FILE_FLAG_BACKUP_SEMANTICS)) {
          return '$folder ($name)';
        }
      }
    }
    return null;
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
