import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../app_config.dart';
import '../app_services.dart';
import '../recorder/recorder_service.dart';
import '../transcription/wav.dart';
import '../widgets/common.dart';
import '../widgets/how_it_works.dart';
import '../widgets/profile_switcher.dart';
import 'benchmark_screen.dart';
import 'diagnostics_screen.dart';
import 'maintenance_screen.dart';

/// Settings: provisioning state (stated plainly, never faked — spec
/// 6.1), the Maintenance Mode entry point, notification defaults
/// (user-configurable — spec 5.4), the TRANSCRIBER flag (spec 10.6: a
/// flag change, not a code change), the "How capture works" contract
/// page (spec 7.2), and archive purge.
///
/// There is deliberately NO setting anywhere in this app to include
/// audio in a return, send audio, or return a note "as audio" — that
/// feature is prohibited, not defaulted off (spec 2.6, 7.3).
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.services});

  final AppServices services;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool? _deviceOwner;
  bool? _provisioned;
  bool _voiceChecking = false;
  String? _voiceCheckStatus;
  int? _packetBytes;
  int? _modelBytes;

  /// Download size / behaviour note per engine flag, matching what
  /// ModelDownloader actually downloads for that flag.
  static const _engineNotes = <String, String>{
    'parakeet':
        '670 MB total — will not load on this tablet (652 MB encoder)',
    'moonshine':
        '118 MB (tiny) — fastest, least accurate, repeats sentences / drops words',
    'whisper-base': '153 MB int8',
    'whisper-small': '358 MB int8',
    'zipformer-small':
        'no download configured — needs manual model files',
  };

  AppServices get s => widget.services;

  @override
  void initState() {
    super.initState();
    _load();
    _loadStorage();
  }

  Future<void> _load() async {
    final owner = await s.device.isDeviceOwner();
    final prov = await s.device.isProvisioned();
    if (mounted) {
      setState(() {
        _deviceOwner = owner;
        _provisioned = prov;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const SectionHeading('Install mode'),
          Text(_provisioned == null
              ? 'Checking…'
              : _provisioned!
                  ? 'Provisioned — ${_deviceOwner == true ? 'Packet is Device Owner' : 'policy applied'}. '
                      'Mode: ${s.mode.inMaintenance ? 'Maintenance' : 'Work'}.'
                  : 'Standard install — Packet is not Device Owner '
                      '(decided Oct 22, 2026: no provisioning). Work Mode '
                      'is in-app only: other apps are not suspended and '
                      'traffic is not filtered.'),
          const SectionHeading('Profile'),
          Text('Open as ${s.profile.displayName}. Work and Personal keep '
              'separate packets, notes, and returns. Personal is '
              'local-only — it never uses OneDrive.'),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: () => showProfilePicker(context, s),
            child: Text(s.profile.id == 'work'
                ? 'Switch to Personal'
                : 'Switch to Work'),
          ),
          const SectionHeading('Sync source'),
          Text(s.config.safConfigured
              ? 'OneDrive folder — packets download from, and returns '
                  'upload to, the TabletPacket folder in OneDrive with '
                  'one tap (SAF grant, spec 4.1).'
              : 'Local folder — packets and returns move by hand. '
                  'Switch to the OneDrive folder for one-tap sync.'),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: _changeSyncSource,
            child: const Text('Change sync source'),
          ),
          const SizedBox(height: 8),
          // Which folder this profile actually uses (v1.9.9): each
          // profile has its own folder, and it changes on switch.
          const Text('Sync folder for this profile:',
              style: TextStyle(fontWeight: FontWeight.bold)),
          SelectableText(s.store.root.path,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
          const SizedBox(height: 4),
          const Text(
              'Each profile has its own folder — switching profiles changes '
              'this. Work syncs through OneDrive; Personal stays on this '
              'tablet.',
              style: TextStyle(fontSize: 12, color: Colors.black54)),
          const SectionHeading('Diagnostics'),
          const Text('What the app actually sees when sync or transcription '
              'fails — folder layout, inbox scan, model files, microphone, '
              'recent errors, and the saved debug log. Includes the model '
              'check/download button.'),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => DiagnosticsScreen(services: s))),
            child: const Text('Open Diagnostics'),
          ),
          const SectionHeading('How Packet works'),
          const Text('The loop in plain words — what the buttons do, how '
              'finished work gets back to the PC, and what Inbox and '
              'Outbox mean.'),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: () => showHowItWorks(context),
            child: const Text('How Packet works'),
          ),
          const SectionHeading('Maintenance Mode'),
          const Text('App upkeep and the settings that stay out of Work '
              'Mode. PIN-gated and time-boxed (spec 5.2).'),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => MaintenanceScreen(services: s))),
            child: Text(s.mode.inMaintenance
                ? 'Maintenance active — view session'
                : 'Enter Maintenance Mode'),
          ),
          const SectionHeading('Notifications (Work Mode)'),
          SwitchListTile(
            title: const Text('Teams meeting reminders / starting alerts'),
            subtitle: const Text(
                'The one Outlook/Teams notification class allowed in Work '
                'Mode. Outlook mail and Teams chat stay silent (spec 5.4). '
                'Changing this is recorded, not blocked.'),
            value: s.config.notificationsMeetingAlertsOnly,
            onChanged: (v) async {
              await s.config.set('NOTIFY_TEAMS_MEETING_ALERTS_ONLY', '$v');
              await s.device.setMeetingAlertsOnly(v);
              await s.db.logSync('notification default changed: '
                  'teams_meeting_alerts_only=$v');
              setState(() {});
            },
          ),
          const SectionHeading('Transcription engine (on-device)'),
          const Text('TRANSCRIBER flag — the fallback ladder is a flag '
              'change plus a model download, never a code change '
              '(spec 10.6). Existing transcripts are never re-generated.'),
          for (final flag in AppConfig.knownTranscribers)
            RadioListTile<String>(
              title: Text(flag),
              subtitle: Text(_engineNotes[flag] ?? ''),
              value: flag,
              groupValue: s.config.transcriber,
              onChanged: (v) async {
                if (v == null) return;
                await s.config.set('TRANSCRIBER', v);
                await s.db.logSync('TRANSCRIBER flag set to $v '
                    '(restart the app to load that engine)');
                setState(() {});
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                      content: Text(
                          'Engine flag saved. The new engine loads on the '
                          'next app start; download its model first while '
                          'online.')));
                }
              },
            ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: _voiceChecking ? null : _voiceCheck,
            child: const Text('10-second voice check'),
          ),
          if (_voiceCheckStatus != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_voiceCheckStatus!,
                  style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => BenchmarkScreen(services: s))),
            child: const Text('Transcription benchmark (spec 10.4)'),
          ),
          const SectionHeading('How capture works'),
          const Text(
            'A sentence is copied to an item\'s Actions tab ONLY when you '
            'say one of these literal phrases at the start of the '
            'sentence:\n\n'
            '• "Action item:" — an action checkbox\n'
            '• "Decision:" — a decision log entry\n'
            '• "Question:" — an open-question entry\n\n'
            'Nothing else is extracted. There are no summaries, no '
            'drafts, no recommendations, and no chat over your packet '
            'anywhere in this system (spec 7). Transcription happens '
            'only on this tablet. Audio never leaves this tablet.',
          ),
          const SectionHeading('Storage'),
          Text(_packetBytes == null
              ? 'Packets and notes: …'
              : 'Packets and notes: ${_formatMb(_packetBytes!)} MB'),
          Text(_modelBytes == null
              ? 'Language models: …'
              : 'Language models: ${_formatMb(_modelBytes!)} MB'),
          // PacketStore.freeBytes is a stub returning a sentinel, so
          // free space is reported as unknown rather than faked.
          const Text('Free space: unknown'),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: _purgeArchive,
            child: const Text('Purge confirmed sent returns archive'),
          ),
        ],
      ),
    );
  }

  /// 10-second voice check: record 10 seconds with the current engine
  /// and show the transcript. The check recording is marked
  /// not_applicable / general (as in the benchmark) so it never
  /// surfaces in Triage as a work note.
  Future<void> _voiceCheck() async {
    if (!await s.queue.transcriber.isModelReady()) {
      if (!mounted) return;
      await _showVoiceCheckDialog(
          'The language model is not verified yet — download it first.');
      return;
    }
    if (s.recorder.isRecording) {
      if (!mounted) return;
      await _showVoiceCheckDialog(
          'Already recording — stop the current recording first.');
      return;
    }
    if (mounted) {
      setState(() {
        _voiceChecking = true;
        _voiceCheckStatus = 'Recording — speak now. '
            'Stops automatically after 10 seconds.';
      });
    }
    try {
      await s.recorder.start(
          packetId: 'voice-check',
          itemId: null,
          kind: 'quick_note',
          startPage: null);
    } on RecordingRefused catch (e) {
      if (mounted) {
        setState(() {
          _voiceChecking = false;
          _voiceCheckStatus = null;
        });
        await _showVoiceCheckDialog(e.message);
      }
      return;
    }
    await Future<void>.delayed(const Duration(seconds: 10));
    final meta = await s.recorder.stop();
    if (meta != null) {
      await s.db.updateNote(meta.noteId, {
        'transcription_status': 'not_applicable',
        'triage': 'general',
      });
    }
    if (!mounted) return;
    if (meta == null) {
      setState(() {
        _voiceChecking = false;
        _voiceCheckStatus = null;
      });
      await _showVoiceCheckDialog('No recording was captured.');
      return;
    }
    setState(() {
      _voiceCheckStatus = 'Transcribing…';
    });
    try {
      final file = s.store.localAudioFile(meta.noteId);
      final wav = await WavFile.read(file);
      final text = await s.transcriptionWorker
          .transcribe(wav.mono(), wav.sampleRate);
      if (!mounted) return;
      setState(() {
        _voiceChecking = false;
        _voiceCheckStatus = null;
      });
      await _showVoiceCheckDialog(
          text.isEmpty ? '(No speech recognised.)' : text);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _voiceChecking = false;
        _voiceCheckStatus = null;
      });
      await _showVoiceCheckDialog('Transcription failed: $e');
    }
  }

  Future<void> _showVoiceCheckDialog(String text) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Voice check'),
        content: SingleChildScrollView(child: SelectableText(text)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close')),
        ],
      ),
    );
  }

  Future<void> _loadStorage() async {
    final packets = await _dirBytes(s.store.root);
    final models =
        await _dirBytes(Directory(p.join(s.documentsDir.path, 'models')));
    if (mounted) {
      setState(() {
        _packetBytes = packets;
        _modelBytes = models;
      });
    }
  }

  /// Recursive byte total for [dir]; a missing dir (or any walk
  /// failure) totals 0 rather than throwing.
  Future<int> _dirBytes(Directory dir) async {
    try {
      if (!await dir.exists()) return 0;
      var total = 0;
      await for (final entity
          in dir.list(recursive: true, followLinks: false)) {
        if (entity is File) {
          try {
            total += await entity.length();
          } catch (_) {}
        }
      }
      return total;
    } catch (_) {
      return 0;
    }
  }

  String _formatMb(int bytes) => (bytes / 1048576).toStringAsFixed(1);

  /// Change the sync source (spec 4.1). Switching to OneDrive runs the
  /// folder picker and the write/read probe; the new source is applied
  /// only when the probe passes — a failed or cancelled pick keeps the
  /// current source untouched.
  Future<void> _changeSyncSource() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Sync source'),
        children: [
          // Personal is local-only (spec 3.5): no OneDrive option here.
          if (s.profile.allowOneDrive)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, 'saf_onedrive'),
              child: const Text('OneDrive folder (recommended) — pick the '
                  'TabletPacket folder in OneDrive'),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, 'local'),
            child: Text(s.profile.allowOneDrive
                ? 'Local folder — move files by hand'
                : 'Local folder — move files by hand (Personal is '
                    'local-only)'),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'local') {
      await s.applySyncSource(kind: 'local');
      await s.db.logSync('sync source set to local');
      setState(() {});
      return;
    }
    final uri = await s.saf.pickTree();
    if (uri == null) return; // cancelled — keep the current source
    final ok = await s.saf.selfTest(
        uri, Directory(p.join(s.documentsDir.path, 'SafProbe')));
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('That folder failed the write/read probe — '
              'sync source unchanged.')));
      return;
    }
    await s.applySyncSource(kind: 'saf_onedrive', treeUri: uri);
    await s.db.logSync('sync source set to saf_onedrive');
    setState(() {});
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('OneDrive sync source saved.')));
    }
  }

  Future<void> _purgeArchive() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Purge archive?'),
        content: const Text(
            'Deletes archived sent returns that the PC has confirmed. '
            'Local audio in LocalAudio/ is NOT touched.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Purge')),
        ],
      ),
    );
    if (ok != true) return;
    final dir = s.store.archiveSentReturns;
    if (await dir.exists()) {
      await for (final entity in dir.list()) {
        await entity.delete(recursive: true);
      }
    }
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Archive purged.')));
    }
  }
}
