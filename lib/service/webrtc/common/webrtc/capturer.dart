import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:webitel_desk_track/core/logger/logger.dart';

Future<List<MediaStream>> captureAllDesktopScreensWindows(
  RTCPeerConnection pc,
) async {
  try {
    if (!Platform.isWindows) {
      throw Exception('captureAllDesktopScreensWindows() is Windows only');
    }

    return await captureScreensAndMic();
  } catch (e, st) {
    logger.error('[Capturer] Global capture error', e, st);
    return [];
  }
}

@visibleForTesting
Future<List<MediaStream>> captureScreensAndMic() async {
  final List<MediaStream> streams = [];

  logger.info('[Capturer] Enumerating desktop sources...');
  final sources = await desktopCapturer.getSources(types: [SourceType.Screen]);
  logger.info(
    '[Capturer] Screens found: '
    '${sources.map((s) => '${s.id} (${s.name})').join(', ')}',
  );

  for (final source in sources) {
    try {
      final screenStream = await navigator.mediaDevices.getDisplayMedia({
        'video': {
          // The Windows plugin reads only the `exact` form; without it the
          // capture falls back to screen "0", which may not exist.
          'deviceId': {'exact': source.id},
          'mandatory': {'frameRate': 15.0},
        },
        // Each loopback session replaces the previous one, so one is enough.
        'audio': !streams.any((s) => s.getAudioTracks().isNotEmpty),
      });

      streams.add(screenStream);
      logger.info(
        '[Capturer] Capture started for monitor ${source.id} (${source.name})',
      );
      for (final t in screenStream.getAudioTracks()) {
        final settings = t.getSettings();
        logger.info(
          '[Capturer] Loopback track: id=${t.id} sampleRate=${settings['sampleRate']} channels=${settings['channelCount']}',
        );
      }
    } catch (e, st) {
      logger.error(
        '[Capturer] Capture failed for monitor ${source.id} (${source.name})',
        e,
        st,
      );
    }
  }

  if (streams.isEmpty) return [];

  // Microphone as a separate WebRTC audio track.
  try {
    final micStream = await navigator.mediaDevices.getUserMedia({
      'audio': true,
      'video': false,
    });
    streams.add(micStream);
    for (final t in micStream.getAudioTracks()) {
      final settings = t.getSettings();
      logger.info(
        '[Capturer] Mic track: id=${t.id} sampleRate=${settings['sampleRate']} channels=${settings['channelCount']}',
      );
    }
  } catch (e) {
    logger.warn('[Capturer] Mic capture failed (no mic?): $e');
  }

  return streams;
}

Future<MediaStream?> captureDesktopScreen() async {
  try {
    logger.info('[Capturer] Starting screen capture');

    final sources = await desktopCapturer.getSources(
      types: [SourceType.Screen],
    );
    final source = sources.first;

    final screenStream = await navigator.mediaDevices.getDisplayMedia({
      'video': {
        'deviceId': source.id,
        'mandatory': {'frameRate': 15.0},
      },
      'audio': true,
    });

    final audioTracks = screenStream.getAudioTracks();
    logger.info('[Capturer] Audio tracks captured: ${audioTracks.length}');

    return screenStream;
  } catch (e, st) {
    logger.error('[Capturer] Error capturing screen', e, st);
    return null;
  }
}
