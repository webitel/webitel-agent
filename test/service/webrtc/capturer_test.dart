import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webitel_desk_track/service/webrtc/common/webrtc/capturer.dart';

const _method = MethodChannel('FlutterWebRTC.Method');
const _events = MethodChannel('FlutterWebRTC.Event');

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  late List<String> screenIds;
  late Set<String> brokenIds;
  late bool micAvailable;
  late List<String> captured;
  late String? loopbackTrack;
  late Set<String> silentIds;
  late List<Object?> frameRates;

  Map<String, dynamic> stream(
    String id, {
    required bool video,
    bool audio = true,
  }) => {
    'streamId': id,
    'audioTracks': [
      if (audio)
        {'id': '$id-audio', 'label': id, 'kind': 'audio', 'enabled': true},
    ],
    'videoTracks': [
      if (video)
        {'id': '$id-video', 'label': id, 'kind': 'video', 'enabled': true},
    ],
  };

  // Mimics the Windows plugin: only `deviceId.exact` selects a screen, any
  // other shape falls back to id "0".
  String requestedScreen(MethodCall call) {
    final video = (call.arguments as Map)['constraints']['video'];
    final deviceId = video is Map ? video['deviceId'] : null;
    final exact = deviceId is Map ? deviceId['exact'] : null;
    return exact is String ? exact : '0';
  }

  Future<Object?> plugin(MethodCall call) async {
    switch (call.method) {
      case 'getDesktopSources':
        return {
          'sources': [
            for (final id in screenIds)
              {
                'id': id,
                'name': 'Screen $id',
                'type': 'screen',
                'thumbnailSize': {'width': 0, 'height': 0},
              },
          ],
        };
      case 'getDisplayMedia':
        final id = requestedScreen(call);
        final audio = (call.arguments as Map)['constraints']['audio'] == true;
        // A new loopback session replaces the previous one, even when the
        // screen itself then fails to start.
        if (audio) loopbackTrack = 'screen-$id-audio';
        if (!screenIds.contains(id) || brokenIds.contains(id)) {
          throw PlatformException(code: 'error', message: 'source not found!');
        }
        captured.add(id);
        frameRates.add(
          (call.arguments
              as Map)['constraints']['video']['mandatory']?['frameRate'],
        );
        return stream(
          'screen-$id',
          video: true,
          audio: audio && !silentIds.contains(id),
        );
      case 'getUserMedia':
        if (!micAvailable) throw PlatformException(code: 'error');
        return stream('mic', video: false);
      default:
        return null;
    }
  }

  setUp(() {
    screenIds = ['0'];
    brokenIds = {};
    micAvailable = true;
    captured = [];
    loopbackTrack = null;
    silentIds = {};
    frameRates = [];
    messenger.setMockMethodCallHandler(_method, plugin);
    messenger.setMockMethodCallHandler(_events, (_) async => null);
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(_method, null);
    messenger.setMockMethodCallHandler(_events, null);
  });

  Future<List<String>> capture() async =>
      (await captureScreensAndMic()).map((s) => s.id).toList();

  test('a single screen whose id is not 0 is captured', () async {
    screenIds = ['1'];
    expect(await capture(), ['screen-1', 'mic']);
  });

  test('each screen is captured once by its own id', () async {
    screenIds = ['0', '2'];
    expect(await capture(), ['screen-0', 'screen-2', 'mic']);
    expect(captured, ['0', '2']);
  });

  test('a screen that fails to start does not cancel the others', () async {
    screenIds = ['0', '1', '2'];
    brokenIds = {'0'};
    expect(await capture(), ['screen-1', 'screen-2', 'mic']);
  });

  test('the returned system audio track is the live one', () async {
    for (final (ids, broken) in [
      (['0', '1'], <String>{}),
      (['0', '1'], {'0'}),
      (['0', '1'], {'1'}),
    ]) {
      screenIds = ids;
      brokenIds = broken;
      final screens = (await captureScreensAndMic()).where(
        (s) => s.id != 'mic',
      );
      expect(
        screens.expand((s) => s.getAudioTracks()).map((t) => t.id),
        [loopbackTrack],
        reason: 'failed screens: $broken',
      );
    }
  });

  test('system audio is requested again until a screen provides it', () async {
    screenIds = ['0', '1', '2'];
    silentIds = {'0'};
    final screens = (await captureScreensAndMic()).where((s) => s.id != 'mic');
    expect(screens.expand((s) => s.getAudioTracks()).map((t) => t.id), [
      'screen-1-audio',
    ]);
  });

  test('every screen is captured at 15 fps', () async {
    screenIds = ['0', '1'];
    await capture();
    expect(frameRates, [15.0, 15.0]);
  });

  test('nothing is returned when every screen fails', () async {
    brokenIds = {'0'};
    expect(await capture(), isEmpty, reason: 'no recording with audio only');
  });

  test('nothing is returned when there are no screens', () async {
    screenIds = [];
    expect(await capture(), isEmpty);
  });

  test('screens are captured without a microphone', () async {
    micAvailable = false;
    expect(await capture(), ['screen-0']);
  });
}
