import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../app_services.dart';
import '../core/debug_log.dart';
import '../sync/inbox_scanner.dart';
import '../sync/sync_source.dart';
import '../transcription/model_downloader.dart';
import '../transcription/sherpa_onnx_transcriber.dart';
import '../widgets/common.dart';

/// Diagnostics (Settings → Diagnostics, spec 15 v1.9.1).
///
/// When sync or transcription misbehaves on the real tablet, this screen
/// shows the state the code actually sees — sync source, folder layout,
/// scan results, model files, microphone permission, recent queue
/// errors, and the persisted debug log — instead of leaving the user
/// to guess which folder or download is at fault. Nothing here changes
/// packet data; "Download model" is the only action that writes files
/// outside the debug log (into the engine's model directory).
class DiagnosticsScreen extends StatefulWidget {
  const DiagnosticsScreen({super.key, required this.services});

  final AppServices services;

  @override
  State<DiagnosticsScreen> createState() => _DiagnosticsScreenState();
}

class _DiagnosticsScreenState extends State<DiagnosticsScreen> {
  AppServices get s => widget.services;

  bool _busy = false;
  String _status = '';

  // Sync section.
  String _sourceKind = '';
  String _rootPath = '';
  String _inboxPath = '';
  bool _inboxExists = false;
  List<String> _rootChildren = const [];
  List<String> _inboxChildren = const [];
  String _safTreeUri = '';
  String _safProbe = '';

  // Scan section.
  List<PacketCandidate>? _candidates;
  String _scanNote = '';

  // Transcription section.
  String _engine = '';
  String _modelDir = '';
  bool? _modelReady;
  Map<String, String?> _roles = const {};
  bool? _micOk;
  List<Map<String, Object?>> _failedJobs = const [];
  String _modelNote = '';

  // Download state.
  bool _downloading = false;
  int _dlReceived = 0;
  int? _dlTotal;

  // Log section.
  List<String> _logLines = const [];

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<List<String>> _childNames(Directory dir) async {
    if (!await dir.exists()) return const ['(folder does not exist)'];
    final names = <String>[];
    try {
      await for (final e in dir.list()) {
        names.add(p.basename(e.path) + (e is Directory ? '/' : ''));
      }
    } catch (e) {
      return ['(cannot list: $e)'];
    }
    names.sort();
    return names.isEmpty ? const ['(empty)'] : names;
  }

  Future<void> _refresh() async {
    setState(() => _busy = true);
    try {
      // --- Sync ---
      _sourceKind = s.syncSource.kind;
      _rootPath = s.store.root.path;
      _inboxPath = s.store.inbox.path;
      _inboxExists = await s.store.inbox.exists();
      _rootChildren = await _childNames(s.store.root);
      _inboxChildren = await _childNames(s.store.inbox);
      _safTreeUri = s.config.safTreeUri;

      // --- Transcription ---
      _engine = s.config.transcriber;
      final t = s.queue.transcriber;
      if (t is SherpaOnnxTranscriber) {
        _modelDir = t.modelDirPath;
        _roles = await t.roleFiles();
        _modelReady = await t.isModelReady();
      } else {
        _modelDir = '(unknown engine)';
        _modelReady = false;
      }
      try {
        _micOk = await s.recorder.hasMicPermission();
      } catch (_) {
        _micOk = null;
      }
      try {
        _failedJobs = await s.db.recentFailedJobs();
      } catch (_) {
        _failedJobs = const [];
      }

      _logLines = await DebugLog.instance.readTail();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _runScan() async {
    setState(() {
      _busy = true;
      _scanNote = '';
    });
    try {
      final candidates = await s.sync.scanInbox();
      setState(() {
        _candidates = candidates;
        _scanNote = candidates.isEmpty
            ? 'Scan found no packet folders in Inbox/.'
            : 'Scan found ${candidates.length} folder(s).';
      });
      DebugLog.instance.log(
          'diagnostics', 'manual inbox scan: ${candidates.length} candidate(s)');
    } catch (e) {
      setState(() => _scanNote = 'Scan failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _probeSafOut() async {
    setState(() {
      _busy = true;
      _safProbe = '';
    });
    try {
      final children = await s.saf.listChildren(_safTreeUri, 'Out');
      final lines = <String>[
        'Out/ lists ${children.length} entry(ies): '
            '${children.map((c) => c.name).join(', ')}'
      ];
      // List the top level of each packet folder too: a packet stages
      // only when manifest.json and packet_bundle.zip sit directly
      // inside it, so a nested folder is the first thing to see.
      for (final child in children) {
        if (!child.isDirectory) continue;
        try {
          final inner = await s.saf
              .listChildren(_safTreeUri, 'Out/${child.name}');
          lines.add('  ${child.name}/ contains: '
              '${inner.map((c) => c.name + (c.isDirectory ? '/' : '')).join(', ')}');
        } catch (e) {
          lines.add('  ${child.name}/ contents unreadable: $e');
        }
      }
      setState(() => _safProbe = lines.join('\n'));
    } catch (e) {
      setState(() => _safProbe = 'Out/ probe failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _checkModel() async {
    final t = s.queue.transcriber;
    if (t is SherpaOnnxTranscriber) {
      final ready = await t.isModelReady();
      final roles = await t.roleFiles();
      setState(() {
        _modelReady = ready;
        _roles = roles;
        _modelNote = ready
            ? 'Model ready — all role files present.'
            : 'Model NOT ready — a file below is missing.';
      });
    }
  }

  Future<void> _downloadModel() async {
    // The auto-download (Home banner) may already be running — never
    // run two downloads into the same files.
    if (s.modelDownload.isDownloading) {
      setState(() => _modelNote =
          'Download already in progress — watch it on Home.');
      return;
    }
    final files = ModelDownloader.filesFor(_engine);
    if (files == null) {
      setState(() => _modelNote =
          'No download is configured for engine "$_engine". '
          'Place its model files in $_modelDir manually.');
      return;
    }
    final t = s.queue.transcriber;
    if (t is! SherpaOnnxTranscriber) return;
    setState(() {
      _downloading = true;
      _dlReceived = 0;
      _dlTotal = null;
      _modelNote = switch (_engine) {
        'moonshine' => 'Downloading (~120 MB — stay on Wi-Fi)…',
        'whisper-base' => 'Downloading (~155 MB — stay on Wi-Fi)…',
        'whisper-small' => 'Downloading (~360 MB — stay on Wi-Fi)…',
        _ => 'Downloading (~600 MB — stay on Wi-Fi)…',
      };
    });
    final err = await ModelDownloader.download(
      flag: _engine,
      modelDir: Directory(_modelDir),
      onProgress: (received, total) {
        if (mounted) {
          setState(() {
            _dlReceived = received;
            _dlTotal = total;
          });
        }
      },
    );
    setState(() => _downloading = false);
    if (err == null) {
      DebugLog.instance.log('diagnostics', 'model download done: $_engine');
      await _checkModel();
      setState(() => _modelNote = 'Download finished. ${_modelNote}');
    } else {
      DebugLog.instance.log('diagnostics', 'model download failed: $err');
      setState(() => _modelNote = err);
    }
  }

  /// Delete the language model files (v1.9.18): the way to remove a
  /// damaged model without reinstalling the app. The next launch
  /// re-downloads it (or tap Download model here). Never runs while a
  /// download is in progress.
  Future<void> _deleteModel() async {
    if (s.modelDownload.isDownloading || _downloading) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete language model?'),
        content: const Text(
            'This removes the downloaded model files. Transcription waits '
            'until the model is downloaded again — the app re-downloads it '
            'on the next launch, or you can tap Download model here. Your '
            'notes and packets are not touched.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (confirm != true) return;
    setState(() => _busy = true);
    try {
      final dir = Directory(_modelDir);
      if (await dir.exists()) {
        await for (final entity in dir.list()) {
          await entity.delete(recursive: true);
        }
      }
      DebugLog.instance.log('diagnostics', 'model deleted by user');
      await _checkModel();
      setState(() => _modelNote =
          'Model deleted. Tap Download model, or restart the app to re-download it.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _snapshot() {
    final b = StringBuffer()
      ..writeln('PACKET DIAGNOSTICS ${DateTime.now().toIso8601String()}')
      ..writeln('sync source: $_sourceKind (config: ${s.config.syncSource})')
      ..writeln('packet root: $_rootPath')
      ..writeln('inbox: $_inboxPath exists=$_inboxExists')
      ..writeln('root children: ${_rootChildren.join(' ')}')
      ..writeln('inbox children: ${_inboxChildren.join(' ')}')
      ..writeln('saf tree: ${_safTreeUri.isEmpty ? '(none)' : _safTreeUri}')
      ..writeln('saf probe: ${_safProbe.isEmpty ? '(not run)' : _safProbe}')
      ..writeln('scan: ${_scanNote.isEmpty ? '(not run)' : _scanNote}');
    if (_candidates != null) {
      for (final c in _candidates!) {
        b.writeln(
            '  ${c.packetId} kind=${c.kind.name} failed=${c.failedFiles.length}');
      }
    }
    b
      ..writeln('detailed logging: ${DebugLog.instance.verboseEnabled ? 'on' : 'off'}')
      ..writeln('engine: $_engine ready=$_modelReady dir=$_modelDir')
      ..writeln('roles: ${_roles.entries.map((e) => '${e.key}=${e.value ?? 'MISSING'}').join(' ')}')
      ..writeln('mic permission: $_micOk')
      ..writeln('failed jobs: ${_failedJobs.length}');
    for (final j in _failedJobs) {
      b.writeln('  ${j['note_id']} seg ${j['segment_index']}: ${j['error']}');
    }
    b.writeln('--- debug log (tail) ---');
    for (final line in _logLines) {
      b.writeln(line);
    }
    return b.toString();
  }

  String get _layoutHint {
    final hasOut = _rootChildren.any((n) => n == 'Out/');
    final hasInbox = _rootChildren.any((n) => n == 'Inbox/');
    if (_sourceKind == 'saf_onedrive' && hasInbox && !hasOut) {
      return 'Mismatch: this folder uses the LOCAL layout (Inbox/Outbox) '
          'but the sync source is OneDrive (SAF), which reads Out/ and In/. '
          'Rename Inbox → Out and Outbox → In, or switch the sync source '
          'to Local folder.';
    }
    if (_sourceKind == 'local' && hasOut && !hasInbox) {
      return 'Mismatch: this folder uses the OneDrive layout (Out/In) but '
          'the sync source is Local folder, which reads Inbox/. Rename '
          'Out → Inbox and In → Outbox, or switch the sync source to the '
          'OneDrive folder.';
    }
    return '';
  }

  @override
  Widget build(BuildContext context) {
    final hint = _layoutHint;
    return Scaffold(
      appBar: AppBar(title: const Text('Diagnostics')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
              'What the app actually sees, so a sync or transcription '
              'failure can be read off this screen instead of guessed at. '
              'Nothing here changes packet data.'),
          const SizedBox(height: 8),
          Row(
            children: [
              ElevatedButton(
                onPressed: _busy ? null : _refresh,
                child: const Text('Refresh'),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: () async {
                  await Clipboard.setData(
                      ClipboardData(text: _snapshot()));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                            content: Text('Debug info copied.')));
                  }
                },
                child: const Text('Copy debug info'),
              ),
            ],
          ),
          if (_status.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(_status),
          ],
          const SectionHeading('Sync'),
          Text('Source: $_sourceKind'
              '${_sourceKind == 'saf_onedrive' ? ' (OneDrive folder, SAF)' : ' (local folder)'}'),
          Text('Packet root: $_rootPath'),
          Text('Inbox: $_inboxPath'
              ' — ${_inboxExists ? 'exists' : 'does NOT exist'}'),
          Text('Folders in packet root: ${_rootChildren.join(' ')}'),
          Text('Folders in Inbox: ${_inboxChildren.join(' ')}'),
          if (_safTreeUri.isNotEmpty) ...[
            Text('Granted tree: …${_safTreeUri.length > 60 ? _safTreeUri.substring(_safTreeUri.length - 60) : _safTreeUri}'),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: _busy ? null : _probeSafOut,
              child: const Text('Probe Out/ in granted tree'),
            ),
            if (_safProbe.isNotEmpty) Text(_safProbe),
          ],
          if (hint.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('⚠ $hint',
                style: const TextStyle(fontWeight: FontWeight.bold)),
          ],
          const SectionHeading('Inbox scan'),
          Text(_scanNote.isEmpty
              ? 'Runs the same scan Get new packets runs, and shows every '
                  'folder it finds — including malformed ones the sync '
                  'stays quiet about.'
              : _scanNote),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: _busy ? null : _runScan,
            child: const Text('Run inbox scan'),
          ),
          if (_candidates != null)
            for (final c in _candidates!)
              Text('• ${c.packetId} — ${c.kind.name}'
                  '${c.failedFiles.isEmpty ? '' : ' — failed files: ${c.failedFiles.map((f) => '${f.relPath} (${f.problem})').take(3).join(', ')}'}'),
          const SectionHeading('Transcription'),
          Text('Engine: $_engine'),
          Text('Model folder: $_modelDir'),
          Text('Model ready: ${_modelReady == null ? '…' : _modelReady! ? 'YES' : 'NO — download it below'}'),
          for (final e in _roles.entries)
            Text('• ${e.key}: ${e.value == null ? '✗ MISSING' : '✓ ${p.basename(e.value!) }'}'),
          Text('Microphone permission: ${_micOk == null ? 'unknown' : _micOk! ? 'granted' : 'NOT granted'}'),
          if (_failedJobs.isNotEmpty) ...[
            const Text('Recent failed jobs:'),
            for (final j in _failedJobs)
              Text('• ${j['note_id']} seg ${j['segment_index']}: ${j['error']}'),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              OutlinedButton(
                onPressed: _busy ? null : _checkModel,
                child: const Text('Check model'),
              ),
              const SizedBox(width: 8),
              ElevatedButton(
                onPressed: (_busy || _downloading) ? null : _downloadModel,
                child: const Text('Download model'),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed:
                    (_busy || _downloading) ? null : _deleteModel,
                child: const Text('Delete model'),
              ),
            ],
          ),
          if (_downloading) ...[
            const SizedBox(height: 8),
            LinearProgressIndicator(
                value: _dlTotal == null || _dlTotal == 0
                    ? null
                    : _dlReceived / _dlTotal!),
            Text('Downloaded ${(_dlReceived / 1048576).toStringAsFixed(1)} MB'
                '${_dlTotal == null ? '' : ' of ${(_dlTotal! / 1048576).toStringAsFixed(0)} MB'}'),
          ],
          if (_modelNote.isNotEmpty) Text(_modelNote),
          const SectionHeading('Debug log'),
          SwitchListTile(
            title: const Text('Detailed debug logging'),
            subtitle: const Text('On: records every step — recording, '
                'transcription, sync, profiles. Off: only errors and '
                'major events. Turn it off once everything works.'),
            value: DebugLog.instance.verboseEnabled,
            onChanged: (v) async {
              await DebugLog.instance.setVerbose(v);
              setState(() {});
            },
          ),
          Text('Saved at: ${DebugLog.instance.path}'),
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(
                border: Border.all(color: Colors.grey),
                borderRadius: BorderRadius.circular(4)),
            padding: const EdgeInsets.all(8),
            constraints: const BoxConstraints(maxHeight: 260),
            child: SingleChildScrollView(
              child: SelectableText(
                _logLines.isEmpty
                    ? '(log is empty — sync or record something first, then Refresh)'
                    : _logLines.join('\n'),
                style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
              ),
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: () async {
              await DebugLog.instance.clear();
              await _refresh();
            },
            child: const Text('Clear log'),
          ),
        ],
      ),
    );
  }
}
