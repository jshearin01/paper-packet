import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../app_services.dart';

/// First run (spec 6.1): three steps only — choose where packets come
/// from, run a read/write self-test against that source, choose the
/// transcription model. No account creation, no sign-in, no onboarding
/// carousel. Packet runs as a standard install — no Device Owner
/// provisioning (decided Oct 22, 2026); modes are in-app states only
/// (spec 12.6), never part of first run.
///
/// The sync source choice (spec 4.1): "OneDrive folder" (recommended)
/// grants the app one-time SAF access to the `TabletPacket` folder
/// inside the OneDrive app, and packets/returns then move with a
/// single SYNC tap. "Local folder" keeps the original behaviour — the
/// app reads and writes a local folder tree only, and files move by
/// hand. Either way the app works on a local `TabletPacket/` tree; the
/// source only decides how that tree is fed and emptied.
class FirstRunScreen extends StatefulWidget {
  const FirstRunScreen({super.key, required this.services});

  final AppServices services;

  @override
  State<FirstRunScreen> createState() => _FirstRunScreenState();
}

class _FirstRunScreenState extends State<FirstRunScreen> {
  late final TextEditingController _path;
  bool? _selfTestOk;
  String _model = 'parakeet';
  bool _working = false;

  String _source = 'saf_onedrive';
  String? _treeUri;
  String? _safStatus;
  bool _safWorking = false;

  AppServices get s => widget.services;

  @override
  void initState() {
    super.initState();
    _path = TextEditingController(text: s.store.root.path);
    _model = s.config.transcriber;
    // Personal is local-only (spec 3.5): no OneDrive option here.
    if (!s.profile.allowOneDrive) _source = 'local';
  }

  Future<void> _connectOneDrive() async {
    setState(() {
      _safWorking = true;
      _safStatus = 'Opening the folder picker — in OneDrive, open the '
          'TabletPacket folder and tap "Use this folder", then allow '
          'access.';
    });
    final uri = await s.saf.pickTree();
    if (uri == null) {
      setState(() {
        _safWorking = false;
        _safStatus = 'No folder chosen — tap Connect to try again.';
      });
      return;
    }
    final ok = await s.saf.selfTest(
        uri, Directory(p.join(s.documentsDir.path, 'SafProbe')));
    setState(() {
      _treeUri = uri;
      _safWorking = false;
      _safStatus = ok
          ? 'Connected — the OneDrive folder is readable and writable.'
          : 'Connected, but the write/read probe failed. Check that '
              'OneDrive is signed in, then tap Connect to pick again.';
    });
  }

  Future<void> _finish() async {
    setState(() => _working = true);
    await s.setPacketRoot(_path.text.trim());
    await s.config.set('TRANSCRIBER', _model);
    final bool ok;
    if (_source == 'saf_onedrive') {
      final uri = _treeUri;
      if (uri == null) {
        setState(() {
          _safStatus =
              'Connect the OneDrive folder first, or choose the local '
              'folder option.';
          _working = false;
        });
        return;
      }
      await s.applySyncSource(kind: 'saf_onedrive', treeUri: uri);
      ok = await s.saf.selfTest(
          uri, Directory(p.join(s.documentsDir.path, 'SafProbe')));
    } else {
      await s.applySyncSource(kind: 'local');
      ok = await s.store.selfTest();
    }
    setState(() {
      _selfTestOk = ok;
      _working = false;
    });
    if (ok && mounted) {
      // firstRunDone flips because PACKET_ROOT is now set; rebuild app.
      setState(() {});
      Navigator.pushReplacement(
          context,
          MaterialPageRoute(
              builder: (_) => const _RestartHint()));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Packet — first run')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text('1. Where packets come from',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          if (s.profile.allowOneDrive)
            RadioListTile<String>(
              title: const Text('OneDrive folder (recommended)'),
              subtitle: const Text('One tap syncs: the app reads new '
                  'packets from, and writes returns to, the TabletPacket '
                  'folder inside OneDrive. You grant access once; the '
                  'OneDrive app handles sign-in and sync.'),
              value: 'saf_onedrive',
              groupValue: _source,
              onChanged: (v) => setState(() => _source = v ?? 'local'),
            ),
          if (!s.profile.allowOneDrive)
            const Text('Personal is local-only — packets move by hand, '
                'never through OneDrive (spec 3.5).'),
          if (_source == 'saf_onedrive') ...[
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.black,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, 52)),
              onPressed: _safWorking ? null : _connectOneDrive,
              child: const Text('Connect OneDrive folder'),
            ),
            if (_safStatus != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_safStatus!),
              ),
          ],
          RadioListTile<String>(
            title: const Text('Local folder only'),
            subtitle: const Text('The app works in a folder on this '
                'tablet; you move packet and return files yourself. '
                'Useful offline and for testing.'),
            value: 'local',
            groupValue: _source,
            onChanged: (v) => setState(() => _source = v ?? 'local'),
          ),
          if (_source == 'local')
            TextField(
              controller: _path,
              decoration: const InputDecoration(
                labelText: 'TabletPacket folder path',
                helperText: 'The local working tree the app reads and '
                    'writes. Packets are copied into its Inbox by hand.',
              ),
            ),
          const SizedBox(height: 20),
          const Text('2. Self-test',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          Text(_selfTestOk == null
              ? 'Runs when you finish: write, read back, delete a probe '
                  'file — against the source you chose above.'
              : _selfTestOk!
                  ? 'Self-test passed — the source is readable and writable.'
                  : 'Self-test FAILED — the source is not writable. For '
                      'OneDrive, check the sign-in and pick the folder '
                      'again; for a local folder, pick another location.'),
          const SizedBox(height: 20),
          const Text('3. Choose the transcription model',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const Text('On-device only, downloaded while online in a setup '
              'window. Default: Parakeet TDT 0.6B v3 via sherpa-onnx '
              '(spec 10.1). The section 10.4 benchmark on this device '
              'decides the final lock.'),
          for (final flag in const [
            'parakeet',
            'whisper-small',
            'whisper-base',
            'moonshine',
            'zipformer-small',
          ])
            RadioListTile<String>(
              title: Text(flag),
              value: flag,
              groupValue: _model,
              onChanged: (v) => setState(() => _model = v ?? 'parakeet'),
            ),
          const SizedBox(height: 16),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: Colors.black,
                foregroundColor: Colors.white,
                minimumSize: const Size(0, 52)),
            onPressed: _working ? null : _finish,
            child: const Text('Finish setup'),
          ),
        ],
      ),
    );
  }
}

class _RestartHint extends StatelessWidget {
  const _RestartHint();

  @override
  Widget build(BuildContext context) => const Scaffold(
        body: Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text('Setup saved. Restart the app to open Today.'),
          ),
        ),
      );
}
