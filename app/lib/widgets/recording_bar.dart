import 'package:flutter/material.dart';

import '../app_services.dart';
import 'common.dart';

/// The slim recording bar that overlays the reader without covering the
/// page (spec 6.4): elapsed timer, live waveform (amplitude blocks),
/// Pause and Stop — large, usable while holding the tablet.
class RecordingBar extends StatelessWidget {
  const RecordingBar({super.key, required this.services, required this.onStop});

  final AppServices services;
  final Future<void> Function() onStop;

  @override
  Widget build(BuildContext context) {
    final recorder = services.recorder;
    return AnimatedBuilder(
      animation: recorder,
      builder: (context, _) {
        if (!recorder.isRecording) return const SizedBox.shrink();
        final level = ((recorder.amplitudeDb + 60) / 60).clamp(0.0, 1.0);
        return Material(
          color: Colors.black,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                children: [
                  const Icon(Icons.fiber_manual_record,
                      color: Colors.white, size: 16),
                  const SizedBox(width: 8),
                  Text(formatDurationSec(recorder.elapsed.inSeconds),
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.bold)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: LinearProgressIndicator(
                      value: level,
                      backgroundColor: Colors.white24,
                      color: Colors.white,
                      minHeight: 8,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.pause, color: Colors.white),
                    tooltip: 'Pause',
                    onPressed: () => recorder.pause(),
                  ),
                  IconButton(
                    icon: const Icon(Icons.play_arrow, color: Colors.white),
                    tooltip: 'Resume',
                    onPressed: () => recorder.resume(),
                  ),
                  const SizedBox(width: 4),
                  ElevatedButton(
                    onPressed: onStop,
                    child: const Text('STOP'),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
