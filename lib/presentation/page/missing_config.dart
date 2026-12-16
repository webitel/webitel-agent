import 'package:flutter/material.dart';
import 'package:webitel_desk_track/presentation/theme/text_style.dart';

class MissingConfigPage extends StatelessWidget {
  final List<String> errors;
  final bool pinned;

  const MissingConfigPage({
    super.key,
    this.errors = const [],
    this.pinned = false,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        width: double.infinity,
        height: double.infinity,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment(-0.47, -1.0),
            end: Alignment(1.0, 1.0),
            colors: [Color(0xFFD93DF5), Color(0xFF1A2EB2)],
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              errors.isEmpty
                  ? 'Configuration file not found'
                  : 'Configuration is not valid',
              style: AppTextStyles.captureTitle,
              textAlign: TextAlign.center,
            ),
            for (final error in errors.take(5)) ...[
              const SizedBox(height: 8),
              Text(
                error,
                style: AppTextStyles.captureSubtitle,
                textAlign: TextAlign.center,
              ),
            ],
            const SizedBox(height: 12),
            Text(
              pinned
                  ? 'Please contact your administrator.'
                  : 'Please upload the configuration file via the tray to continue.',
              style: AppTextStyles.captureSubtitle,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
