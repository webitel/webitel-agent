import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';
import 'package:webitel_desk_track/core/logger/logger.dart';

const serverPolicyKey = r'SOFTWARE\Policies\Webitel\DeskTrack';
const serverPolicyValue = 'ServerUrl';

// Only administrators can write under HKLM\SOFTWARE\Policies. A value that is
// there but unusable still locks, as an empty server the app refuses.
String? readServerPolicy() {
  if (!Platform.isWindows) return null;
  return using((arena) {
    const maxChars = 2048;
    final data = arena<Uint16>(maxChars);
    final size = arena<Uint32>()..value = maxChars * 2;
    // RRF_RT_REG_SZ also returns REG_EXPAND_SZ values, expanded.
    final result = RegGetValue(
      HKEY_LOCAL_MACHINE,
      serverPolicyKey.toNativeUtf16(allocator: arena),
      serverPolicyValue.toNativeUtf16(allocator: arena),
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
      logger.error('[Policy] $serverPolicyValue is not a usable string');
      return '';
    }
    if (result != ERROR_FILE_NOT_FOUND && result != ERROR_PATH_NOT_FOUND) {
      logger.warn('[Policy] Reading $serverPolicyValue failed: $result');
    }
    return null;
  });
}
