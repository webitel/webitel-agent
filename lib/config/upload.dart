import 'package:webitel_desk_track/config/model/app.dart';
import 'package:webitel_desk_track/config/service.dart';
import 'package:webitel_desk_track/core/logger/logger.dart';

// A tray upload: nothing is saved unless the file passes the checks and the
// agent confirms the server it points to. True when the file was saved.
Future<bool> uploadConfig(
  String content, {
  required Future<void> Function(List<String> errors) reject,
  required Future<bool> Function(String server, String? replaces) confirm,
  required Future<void> Function(Map<String, dynamic> json) save,
}) async {
  if (AppConfig.managedNow) {
    await reject(const ['the configuration is managed by your administrator']);
    return false;
  }
  final check = AppConfig.check(content);
  final json = check.json;
  if (json == null) {
    logger.warn('[Config] Upload rejected: ${check.errors.join('; ')}');
    await reject(check.errors);
    return false;
  }

  final server = AppConfigModel.fromJson(json).baseUrl;
  final current = AppConfig.isLoaded ? AppConfig.instance.baseUrl : '';
  final replaces =
      current.isNotEmpty && !AppConfig.sameServer(current, server)
          ? displayServer(current)
          : null;
  // Safe to show as written: validation allows no characters that would make
  // the text read differently from where the app connects.
  if (!await confirm(displayServer(server), replaces)) {
    logger.info('[Config] Upload cancelled by the user');
    return false;
  }
  try {
    await save(json);
  } catch (e) {
    logger.error('[Config] Upload could not be saved', e);
    await reject(const ['the configuration could not be saved']);
    return false;
  }
  return true;
}
