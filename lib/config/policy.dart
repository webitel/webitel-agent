import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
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

// Whether this user could edit, replace or re-permission the file. CreateFile
// fails if any requested right is missing, so each right is asked for alone.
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
      if (handle == INVALID_HANDLE_VALUE) return false;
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
    const folderRights = [FILE_DELETE_CHILD, WRITE_DAC, WRITE_OWNER];
    final folder = File(path).parent.path;
    return fileRights.any((right) => opens(path, right)) ||
        folderRights.any(
          (right) => opens(folder, right, FILE_FLAG_BACKUP_SEMANTICS),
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
