import 'dart:io';

import 'package:flutter/material.dart';
import 'package:webitel_desk_track/app/flow.dart';
import 'package:webitel_desk_track/config/service.dart';
import 'package:webitel_desk_track/core/logger/logger.dart';
import 'package:webitel_desk_track/presentation/page/main.dart';
import 'package:webitel_desk_track/presentation/page/missing_config.dart';
import 'package:webitel_desk_track/service/ffmpeg/manager/manager.dart';
import 'package:webitel_desk_track/service/tray/tray.dart';
import 'package:window_manager/window_manager.dart';

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
// Its own key: sharing navigatorKey would keep the setup page's route when
// runApp swaps in AppRoot after an upload.
final GlobalKey<NavigatorState> setupNavigatorKey = GlobalKey<NavigatorState>();

class AppInitializer {
  static Future<void> run() async {
    logger.info('[AppInitializer] Bootstrap sequence started');

    // 1. Window Configuration
    // [GUARD] Ensure window is initialized before any UI logic
    await windowManager.ensureInitialized();

    // [LOGIC] Set the flag that prevents the app from closing on 'X'
    await windowManager.setPreventClose(true);

    // 2. Load Config & Init Logger
    final config = await AppConfig.load();
    await logger.init(config);

    if (Platform.isWindows) _disableAudioDucking();

    // 3. System Tray Initialization
    // [LOGIC] Pass storage directly for consistent auth handling
    await TrayService.init(AppFlow.instance.storage);
    _activeBaseUrl = config?.baseUrl;
    TrayService.instance.onConfigUploaded = _applyUploadedConfig;

    if (config != null) {
      // 4. Heavy services setup (FFmpeg)
      FFmpegManager.instance.init();

      runApp(const AppRoot());

      // [LOGIC] Start the main application flow after the first frame is rendered
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await AppFlow.instance.start();
      });
    } else {
      // 5. Fallback if config is missing (fresh install)
      runApp(const MissingConfigRoot());
    }
  }

  static String? _activeBaseUrl;

  // No active server (fresh install, rejected config): a stored token may
  // belong to any server, so it must not go to this one.
  @visibleForTesting
  static bool uploadChangesServer(String? previous, String uploaded) =>
      previous == null || !AppConfig.sameServer(previous, uploaded);

  // Every upload restarts the services: they hold the server URLs and the
  // connection of the config they started with. A different server is another
  // environment, where the stored token and agent id mean nothing: drop them so
  // the agent signs in there.
  static Future<void> _applyUploadedConfig() async {
    final uploaded = await AppConfig.load();
    if (uploaded == null) {
      logger.error(
        '[AppInitializer] Config upload detected but failed to load',
      );
      return;
    }
    await logger.init(uploaded);

    final serverChanged = uploadChangesServer(_activeBaseUrl, uploaded.baseUrl);
    _activeBaseUrl = uploaded.baseUrl;
    await _restartApp(clearSession: serverChanged);
  }

  // Sets Windows "Communications" audio ducking to "Do nothing" so that
  // libwebrtc opening the mic via eCommunications endpoint does not cause
  // Windows to automatically reduce the volume of other audio sessions
  // (e.g. the browser playing an active Webitel call).
  static void _disableAudioDucking() {
    print('[DEBUG] _disableAudioDucking called');
    try {
      final result = Process.runSync('reg', [
        'add',
        r'HKCU\SOFTWARE\Microsoft\Multimedia\Audio\Communications',
        '/v',
        'DuckingPreference',
        '/t',
        'REG_DWORD',
        '/d',
        '3',
        '/f',
      ]);
      if (result.exitCode == 0) {
        logger.info('[AppInitializer] Audio ducking disabled');
      } else {
        logger.warn(
          '[AppInitializer] reg exited ${result.exitCode}: ${result.stderr}',
        );
      }
    } catch (e) {
      logger.warn('[AppInitializer] Failed to disable audio ducking: $e');
    }
  }

  /// Gracefully shuts down existing instances before re-running flow.
  static Future<void> _restartApp({bool clearSession = false}) async {
    logger.warn('[AppInitializer] Restarting application...');

    await AppFlow.instance.shutdown();
    if (clearSession) {
      logger.info('[AppInitializer] Server changed: signing out');
      await AppFlow.instance.storage.deleteAccessToken();
      await AppFlow.instance.storage.deleteAgentId();
      // The login page is coming; the window may be hidden in the tray.
      await AppFlow.instance.showWindow();
    }

    runApp(const AppRoot());

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await AppFlow.instance.start();
    });
  }
}

class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    // [LOGIC] Listen to the centralized status provided by AppFlow singleton
    return ValueListenableBuilder<AppStatus>(
      valueListenable: AppFlow.instance.status,
      builder: (context, status, child) {
        switch (status) {
          case AppStatus.ready:
            return const MainPage();
          case AppStatus.authenticating:
            return const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            );
          case AppStatus.failure:
            return const Scaffold(
              body: Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.error_outline, color: Colors.red, size: 48),
                    SizedBox(height: 16),
                    Text("Authentication Failed"),
                  ],
                ),
              ),
            );
          case AppStatus.idle:
          default:
            return const Scaffold(body: SizedBox.shrink());
        }
      },
    );
  }
}

class AppRoot extends StatelessWidget {
  const AppRoot({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: navigatorKey,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(useMaterial3: true),
      home: const AuthGate(),
    );
  }
}

class MissingConfigRoot extends StatelessWidget {
  const MissingConfigRoot({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: setupNavigatorKey,
      debugShowCheckedModeBanner: false,
      home: MissingConfigPage(
        errors: AppConfig.loadErrors,
        pinned: AppConfig.pinnedServer != null,
      ),
    );
  }
}
