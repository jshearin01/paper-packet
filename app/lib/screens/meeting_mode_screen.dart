import 'package:flutter/material.dart';

import '../app_services.dart';
import '../models/manifest.dart';
import '../recorder/recorder_service.dart';
import '../widgets/common.dart';
import '../widgets/recording_bar.dart';

/// Screen 3 — Meeting Mode (spec 6.7).
///
/// Teams is the meeting client: the user joins in Microsoft Teams (an
/// allowlisted app, never suspended). Packet sits alongside: agenda and
/// talking points from the packet, a giant Record button and a large
/// Star button for Packet's OWN capture, a stylus note area, and the
/// post-meeting solo debrief — the recommended default pattern, stated
/// in the UI. Packet never joins, hosts, or embeds the meeting.
class MeetingModeScreen extends StatefulWidget {
  const MeetingModeScreen({
    super.key,
    required this.services,
    required this.event,
    required this.manifest,
  });

  final AppServices services;
  final ScheduleEvent event;
  final Manifest manifest;

  @override
  State<MeetingModeScreen> createState() => _MeetingModeScreenState();
}

class _MeetingModeScreenState extends State<MeetingModeScreen> {
  String? _agendaText;
  final List<int> _stars = [];

  AppServices get s => widget.services;

  @override
  void initState() {
    super.initState();
    _loadAgenda();
  }

  Future<void> _loadAgenda() async {
    final itemId = widget.event.itemId;
    if (itemId == null) return;
    final item =
        widget.manifest.items.where((i) => i.itemId == itemId).firstOrNull;
    if (item == null) return;
    final doc = await s.store.extractFor(widget.manifest.packetId, item);
    if (mounted) {
      setState(() => _agendaText =
          doc.noTextLayer ? null : doc.allBlocks.map((b) => b.text).join('\n\n'));
    }
  }

  Future<bool> _consentGate() async {
    final key = 'consent_shown_${DateTime.now().toIso8601String().substring(0, 10)}';
    if (await s.db.getSetting(key) != null) return true;
    if (!mounted) return false;
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Before you record'),
        content: const Text(
          'Recording other people may require their consent and may be '
          'restricted by company policy. The post-meeting debrief avoids '
          'both issues.',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Record debrief later')),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Continue')),
        ],
      ),
    );
    await s.db.setSetting(key, 'shown');
    return go == true;
  }

  Future<void> _startCapture(String kind) async {
    if (!await _consentGate()) return;
    try {
      await s.recorder.start(
        packetId: widget.manifest.packetId,
        itemId: widget.event.itemId,
        kind: kind,
        startPage: null,
      );
    } on RecordingRefused catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
    if (mounted) setState(() {});
  }

  Future<void> _stopCapture() async {
    final meta = await s.recorder.stop();
    if (meta != null) await s.queue.enqueueNote(meta);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final ev = widget.event;
    final recording = s.recorder.isRecording;
    return Scaffold(
      appBar: AppBar(title: Text(ev.title)),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text('${formatClock(ev.start)}–${formatClock(ev.end)}'
                    '${ev.location != null ? ' · ${ev.location}' : ''}',
                    style: const TextStyle(fontSize: 16)),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () =>
                      s.device.launchApp('com.microsoft.teams'),
                  icon: const Icon(Icons.video_call),
                  label: const Text('Open Teams and join the meeting'),
                ),
                const SectionHeading('Agenda & talking points'),
                Text(_agendaText ??
                    'No agenda text in the packet for this meeting.'),
                const SectionHeading('Debrief'),
                const Text(
                  'Recommended: record a solo debrief immediately after '
                  'the meeting instead of recording the meeting itself.',
                ),
                if (_stars.isNotEmpty)
                  Text('Starred at: '
                      '${_stars.map(formatDurationSec).join(', ')}'),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 96,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.black,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: recording
                              ? _stopCapture
                              : () => _startCapture('meeting_debrief'),
                          child: Text(
                            recording ? 'STOP' : 'RECORD DEBRIEF',
                            style: const TextStyle(fontSize: 22),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    SizedBox(
                      height: 96,
                      width: 96,
                      child: OutlinedButton(
                        onPressed: recording
                            ? () {
                                s.recorder.recordStar();
                                setState(() => _stars.add(
                                    s.recorder.elapsed.inSeconds));
                              }
                            : null,
                        child: const Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.star, size: 32),
                            Text('STAR'),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: recording
                      ? _stopCapture
                      : () => _startCapture('meeting_recording'),
                  child: const Text('Record the meeting instead'),
                ),
              ],
            ),
          ),
          RecordingBar(services: s, onStop: _stopCapture),
        ],
      ),
    );
  }
}
