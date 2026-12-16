import 'package:flutter/material.dart';

// The uploaded file decides where the agent's token, screen and audio go, so
// the agent sees the exact server before anything is applied.
Future<bool> confirmConfigServer(
  BuildContext context, {
  required String server,
  String? replaces,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder:
        (context) => AlertDialog(
          title: const Text('Apply this configuration?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('DeskTrack will connect to:'),
              const SizedBox(height: 8),
              SelectableText(
                server,
                key: const Key('config-server'),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              if (replaces != null) ...[
                const SizedBox(height: 12),
                Text(
                  'This is a different server than $replaces. '
                  'You will be signed out.',
                ),
              ],
              const SizedBox(height: 12),
              const Text(
                'Continue only if this file came from your administrator.',
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Connect'),
            ),
          ],
        ),
  );
  return confirmed == true;
}

Future<void> showConfigRejected(BuildContext context, List<String> errors) {
  return showDialog<void>(
    context: context,
    builder:
        (context) => AlertDialog(
          title: const Text('Configuration rejected'),
          content: Text(errors.map((e) => '• $e').join('\n')),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
  );
}
