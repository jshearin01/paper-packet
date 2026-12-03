import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../app_services.dart';
import '../core/debug_log.dart';
import '../models/transcription.dart';
import '../recorder/recorder_service.dart';
import '../transcription/wav.dart';
import '../widgets/common.dart';

/// The mandatory on-device benchmark (spec 10.4) — no model is locked
/// for v1 until this runs on the actual TCL device; emulator or desktop
/// numbers do not count.
///
/// Procedure (from the spec): record Sample A (60 s, with proper nouns, a
/// ticket-style ID, and a trigger phrase) and Sample B (180 s continuous)
/// in the app, transcribe both with the current TRANSCRIBER engine with
/// airplane mode on, and record wall-clock time, real-time factor, a
/// word-error judgement by eye, battery drop, and warmth. The log written
/// here (benchmark_log.json in app documents) is the evidence for the
/// lock decision and for any later fallback move down the ladder.
class BenchmarkScreen extends StatefulWidget {
  const BenchmarkScreen({super.key, required this.services});

  final AppServices services;

  @override
  State<BenchmarkScreen> createState() => _BenchmarkScreenState();
}

class _BenchmarkSampleRun {
  _BenchmarkSampleRun(this.label, this.audioSec);
  final String label;
  final int audioSec;
  File? audioFile;
  String transcript = '';
  double wallClockSec = 0;
  int batteryBefore = -1;
  int batteryAfter = -1;
}

class _BenchmarkScreenState extends State<BenchmarkScreen> {
  final _runs = <_BenchmarkSampleRun>[
    _BenchmarkSampleRun('A (60s)', 60),
    _BenchmarkSampleRun('B (180s)', 180),
  ];
  List<BenchmarkResult> _log = const [];
  final _subs = TextEditingController();
  final _dels = TextEditingController();
  final _inss = TextEditingController();
  final _words = TextEditingController();
  final _warmth = TextEditingController();
  final _nouns = TextEditingController();
  _BenchmarkSampleRun? _scoringRun;
  String? _status;
  bool _modelReady = false;

  AppServices get s => widget.services;

  File get _logFile =>
      File(p.join(s.documentsDir.path, 'benchmark_log.json'));

  @override
  void initState() {
    super.initState();
    _loadLog();
    _checkModel();
  }

  Future<void> _checkModel() async {
    final ready = await s.queue.transcriber.isModelReady();
    if (mounted) setState(() => _modelReady = ready);
  }

  Future<void> _loadLog() async {
    if (await _logFile.exists()) {
      final list = jsonDecode(await _logFile.readAsString()) as List;
      if (mounted) {
        setState(() => _log = list
            .map((e) =>
                BenchmarkResult.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList());
      }
    }
  }

  Future<void> _record(_BenchmarkSampleRun run) async {
    DebugLog.instance
        .verbose('benchmark', 'record ${run.label} start');
    setState(() => _status = 'Recording sample ${run.label} — speak for '
        'about ${run.audioSec} seconds, then tap Stop in the bar below.');
    final packetId = 'benchmark';
    // A refused start (no mic permission, low battery) used to throw
    // out of this handler with no message; now it reports plainly.
    try {
      await s.recorder.start(
          packetId: packetId, itemId: null, kind: 'quick_note', startPage: null);
    } on RecordingRefused catch (e) {
      if (mounted) setState(() => _status = e.message);
      return;
    }
    // The user stops via the standard flow: simplest is a dialog. The
    // dialog shows the live elapsed time (v1.9.9) — before this it
    // showed nothing while recording, so there was no way to tell it
    // had started.
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: Text('Recording sample ${run.label}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Speak now. Include at least two proper '
                'nouns, one ticket-style ID, numbers, and one trigger phrase '
                '("Action item: ...").'),
            const SizedBox(height: 12),
            ListenableBuilder(
              listenable: s.recorder,
              builder: (context, _) => Text(
                formatDurationSec(s.recorder.elapsed.inSeconds),
                style: const TextStyle(
                    fontSize: 28, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () async {
              final meta = await s.recorder.stop();
              if (meta != null) {
                run.audioFile = s.store.localAudioFile(meta.noteId);
                DebugLog.instance.verbose('benchmark',
                    'record ${run.label} stopped; file=${run.audioFile!.path}');
                // Do not enqueue benchmark audio into the note queue:
                // it is transcribed directly by the benchmark runner,
                // and it must not surface in Triage as a work note.
                await s.db.updateNote(meta.noteId, {
                  'transcription_status': 'not_applicable',
                  'triage': 'general',
                });
              }
              if (context.mounted) Navigator.pop(context);
            },
            child: const Text('Stop'),
          ),
        ],
      ),
    );
    setState(() => _status = 'Sample ${run.label} recorded '
        '(${run.audioFile != null ? 'saved on tablet' : 'no file'}).');
  }

  Future<void> _transcribe(_BenchmarkSampleRun run) async {
    final file = run.audioFile;
    if (file == null) return;
    // A missing model must never crash the app: this was the only
    // direct transcribe() call without a readiness check or error
    // handling (the queue catches ModelNotReady per job; the benchmark
    // did not). Check fresh, then catch anything the run throws.
    if (!await s.queue.transcriber.isModelReady()) {
      await _checkModel();
      setState(() => _status = 'Model not downloaded yet — transcription '
          'cannot run. Open Settings → Diagnostics → Download model, '
          'wait until all four files show present, then try again.');
      return;
    }
    try {
      run.batteryBefore = await s.device.batteryPct();
      final wav = await WavFile.read(file);
      DebugLog.instance.log('benchmark',
          'transcribe ${run.label}: ${wav.mono().length} samples @ ${wav.sampleRate} Hz');
      final watch = Stopwatch()..start();
      // Decode on the worker isolate (v1.9.9): on-isolate decode froze
      // the UI for the whole sample and Android killed the app.
      final text = await s.transcriptionWorker
          .transcribe(wav.mono(), wav.sampleRate);
      watch.stop();
      DebugLog.instance.log('benchmark',
          'transcribe ${run.label} done in ${watch.elapsedMilliseconds} ms');
      run.transcript = text;
      run.wallClockSec = watch.elapsedMilliseconds / 1000.0;
      run.batteryAfter = await s.device.batteryPct();
      setState(() {
        _scoringRun = run;
        _status = 'Sample ${run.label}: RTF '
            '${(run.wallClockSec / run.audioSec).toStringAsFixed(2)}. '
            'Now judge errors by eye against what you said.';
      });
    } catch (e) {
      DebugLog.instance
          .log('benchmark', 'transcribe ${run.label} failed: $e');
      setState(() => _status = 'Transcription failed: $e');
    }
  }

  Future<void> _saveScore() async {
    final run = _scoringRun;
    if (run == null) return;
    final result = BenchmarkResult(
      ranAt: DateTime.now(),
      engine: s.config.transcriber,
      modelBuild: s.queue.transcriber.engineId,
      sampleLabel: run.label,
      audioSec: run.audioSec,
      wallClockSec: run.wallClockSec,
      substitutions: int.tryParse(_subs.text) ?? 0,
      deletions: int.tryParse(_dels.text) ?? 0,
      insertions: int.tryParse(_inss.text) ?? 0,
      spokenWords: int.tryParse(_words.text) ?? 0,
      batteryDropPct:
          (run.batteryBefore >= 0 && run.batteryAfter >= 0)
              ? run.batteryBefore - run.batteryAfter
              : 0,
      warmthNote: _warmth.text,
      properNounNote: _nouns.text,
    );
    final updated = [..._log, result];
    await _logFile.writeAsString(
        const JsonEncoder.withIndent('  ').convert(
            updated.map((e) => e.toJson()).toList()));
    setState(() {
      _log = updated;
      _scoringRun = null;
      _status = 'Logged. Pass bar (spec 10.4): the 180 s sample completes, '
          'RTF up to about 1.0 is workable given the background queue, and '
          'errors by eye do not change sentence meaning or destroy names, '
          'IDs, and numbers.';
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Transcription benchmark')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Engine under test: TRANSCRIBER=${s.config.transcriber} '
              '(${s.queue.transcriber.engineId}). Run plugged in, with '
              'airplane mode on (spec 10.4).'),
          if (!_modelReady)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                  'Model not downloaded yet — Transcribe stays disabled. '
                  'Open Settings → Diagnostics → Download model first; '
                  'recording works, transcription waits for the model.',
                  style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          if (_status != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(_status!,
                  style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
          for (final run in _runs)
            Card(
              elevation: 0,
              shape: RoundedRectangleBorder(
                  side: const BorderSide(color: Colors.black),
                  borderRadius: BorderRadius.circular(6)),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Sample ${run.label}',
                        style: const TextStyle(
                            fontSize: 16, fontWeight: FontWeight.bold)),
                    Row(
                      children: [
                        OutlinedButton(
                            onPressed: () => _record(run),
                            child: const Text('Record')),
                        const SizedBox(width: 8),
                        OutlinedButton(
                            onPressed: (run.audioFile == null || !_modelReady)
                                ? null
                                : () => _transcribe(run),
                            child: const Text('Transcribe')),
                      ],
                    ),
                    if (run.transcript.isNotEmpty)
                      Text(run.transcript,
                          style: const TextStyle(fontStyle: FontStyle.italic)),
                  ],
                ),
              ),
            ),
          if (_scoringRun != null) ...[
            const Text('Error judgement by eye (against what you said):',
                style: TextStyle(fontWeight: FontWeight.bold)),
            for (final (label, ctl) in [
              ('Substitutions', _subs),
              ('Deletions', _dels),
              ('Insertions', _inss),
              ('Words spoken', _words),
            ])
              TextField(
                controller: ctl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: label),
              ),
            TextField(
                controller: _warmth,
                decoration:
                    const InputDecoration(labelText: 'Warmth (subjective)')),
            TextField(
                controller: _nouns,
                decoration: const InputDecoration(
                    labelText: 'Proper nouns / IDs / numbers accuracy')),
            const SizedBox(height: 8),
            ElevatedButton(
                onPressed: _saveScore, child: const Text('Save to benchmark log')),
          ],
          const Text('Benchmark log',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          if (_log.isEmpty) const Text('No runs logged yet.'),
          for (final r in _log)
            ListTile(
              title: Text('${r.ranAt.toIso8601String().substring(0, 16)} — '
                  '${r.engine} — sample ${r.sampleLabel}'),
              subtitle: Text('RTF ${r.realTimeFactor.toStringAsFixed(2)} · '
                  'WER ${(r.wordErrorRate * 100).toStringAsFixed(1)}% · '
                  'battery -${r.batteryDropPct}% · ${r.properNounNote}'),
            ),
        ],
      ),
    );
  }
}
