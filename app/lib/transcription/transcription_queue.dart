import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/note_meta.dart';
import '../models/transcript.dart';
import '../models/transcription.dart';
import '../core/debug_log.dart';
import '../policy/device_bridge.dart';
import '../search/search_index.dart';
import '../storage/app_database.dart';
import '../storage/note_store.dart';
import '../storage/packet_store.dart';
import 'segmenter.dart';
import 'transcriber.dart';
import 'transcription_worker.dart';
import 'wav.dart';

/// The background transcription queue (spec 10.3) — the performance
/// contract for the Helio G80:
///
///  * single-threaded: one segment transcribes at a time;
///  * FIFO by default; the note the user is looking at can be bumped to
///    the front ("Transcribe Now");
///  * yields to recording and reading: while either is active, no new
///    segment starts (an in-flight segment may finish);
///  * battery gates: below the configured threshold (default 20%) no new
///    segment starts until the user confirms or the tablet is charging;
///    below 10% the queue parks entirely;
///  * thermal: pauses BETWEEN segments if the device reports throttling;
///  * a note is returnable only when its transcript is Done (enforced in
///    NoteStore.assembleReturnPackage).
///
/// On Android this is driven from a foreground service in the full build
/// (see DEVELOPMENT.md); the queue state itself is durable — jobs live in
/// SQLite and segment texts on disk — so a killed process resumes
/// cleanly (AT-22).
class TranscriptionQueue extends ChangeNotifier {
  TranscriptionQueue({
    required this.db,
    required this.store,
    required this.notes,
    required this.transcriber,
    required this.device,
    required this.searchIndex,
    required this.segmentMaxSec,
    required this.lowBatteryPct,
    this.thermalThrottled,
    this.worker,
  });

  final PacketDatabase db;
  final PacketStore store;
  final NoteStore notes;
  final Transcriber transcriber;

  /// Background-isolate decoder (spec 10.3, v1.9.9). When set, every
  /// decode runs there and the UI never freezes; when null (tests, or a
  /// worker that could not spawn), decoding falls back to the
  /// transcriber on the calling isolate.
  final TranscriptionWorker? worker;
  final DeviceBridge device;
  final SearchIndex searchIndex;
  final int segmentMaxSec;
  final int lowBatteryPct;

  /// TODO(device): wire to Android PowerManager thermal status via the
  /// packet/device channel. Null = never throttled.
  final bool Function()? thermalThrottled;

  bool userRecording = false;
  bool userReading = false;
  String? statusMessage;
  bool _running = false;
  bool _forceNextJob = false;
  String? _priorityNoteId;
  final _wavCache = <String, WavFile>{};

  bool get isRunning => _running;

  // --- enqueue ---------------------------------------------------------------

  /// Split the note's audio into <= segmentMaxSec segments and queue
  /// them. Idempotent: re-enqueueing a note with jobs changes nothing.
  Future<void> enqueueNote(NoteMeta meta) async {
    DebugLog.instance.verbose('queue',
        'enqueue ${meta.noteId} kind=${meta.kind} packet=${meta.packetId}');
    final existing = await db.jobsForNote(meta.noteId);
    if (existing.isNotEmpty) {
      kick();
      return;
    }
    final audio = store.localAudioFile(meta.noteId);
    if (!await audio.exists()) {
      await db.updateNote(meta.noteId, {'transcription_status': 'failed'});
      statusMessage = 'Note ${meta.noteId}: audio file missing on tablet.';
      notifyListeners();
      return;
    }
    final wav = await WavFile.read(audio);
    _wavCache[meta.noteId] = wav;
    final plan = Segmenter(maxSec: segmentMaxSec)
        .plan(wav.mono(), wav.sampleRate);
    final planFile = File(p.join(
        store.notesDir(meta.packetId).path, meta.noteId, 'segments.json'));
    await planFile.parent.create(recursive: true);
    await planFile.writeAsString(jsonEncode({
      'sample_rate': wav.sampleRate,
      'segments': [
        for (final s in plan)
          {'index': s.index, 'start': s.startSec, 'end': s.endSec}
      ],
    }));
    for (final segment in plan) {
      await db.insertJob(meta.noteId, segment.index, plan.length);
    }
    kick();
  }

  void kick() {
    DebugLog.instance.verbose('queue', 'kick (running=$_running)');
    if (_running) return;
    unawaited(_processLoop());
  }

  /// "Transcribe Now" on the note the user is looking at (spec 10.3):
  /// moves it to the front of the FIFO and, if the only gate is the
  /// low-battery confirm rule, counts as the user's confirmation for its
  /// next segment.
  void transcribeNow(String noteId) {
    _priorityNoteId = noteId;
    _forceNextJob = true;
    kick();
  }

  /// Re-queue every failed job (v1.9.12): called when the model has
  /// just been (re-)downloaded, so notes that failed against a damaged
  /// model get another chance instead of sitting failed forever.
  Future<void> retryFailedJobs() async {
    final n = await db.resetFailedJobs();
    if (n > 0) {
      DebugLog.instance.log(
          'transcribe', 'model repaired: $n failed job(s) re-queued');
      kick();
    }
  }

  Future<void> retryJob(int jobId) async {
    await db.updateJob(jobId, {
      'state': 'queued',
      'error': null,
      'started_at': null,
      'finished_at': null,
    });
    kick();
  }

  // --- processing --------------------------------------------------------------

  Future<TranscriptionJob?> _nextJob() async {
    if (_priorityNoteId != null) {
      final jobs = await db.jobsForNote(_priorityNoteId!);
      for (final job in jobs) {
        if (job.state == JobState.queued) return job;
      }
      _priorityNoteId = null;
    }
    return db.nextQueuedJob();
  }

  Future<bool> _gatesAllow() async {
    // v1.9.17: never start a decode while the model is not
    // verified-ready. Before this the queue tried to load whatever
    // files existed, and a truncated model crashed the native layer
    // mid-decode — killing the app, stranding the job in
    // 'transcribing', and repeating on every new attempt. Parked jobs
    // wait here; the model-download-done listener kicks the queue once
    // the model is repaired.
    if (!await transcriber.isModelReady()) {
      statusMessage =
          'Waiting for the language model — it is downloading or being checked.';
      return false;
    }
    if (userRecording || userReading) {
      statusMessage = 'Transcription paused — you are recording/reading.';
      return false;
    }
    final pct = await device.batteryPct();
    if (pct >= 0 && pct < 10) {
      statusMessage =
          'Transcription parked — battery below 10%. Plug in to resume.';
      return false;
    }
    if (pct >= 0 && pct < lowBatteryPct && !_forceNextJob) {
      final charging = await device.isCharging();
      if (!charging) {
        statusMessage =
            'Transcription queued — battery below $lowBatteryPct%. '
            'Plug in, or tap Transcribe Now on a note to start anyway.';
        return false;
      }
    }
    if (thermalThrottled?.call() ?? false) {
      statusMessage = 'Transcription paused between segments (thermal).';
      return false;
    }
    statusMessage = null;
    return true;
  }

  Future<void> _processLoop() async {
    DebugLog.instance.verbose('queue', 'loop start');
    _running = true;
    notifyListeners();
    unawaited(device.startTranscriptionService());
    try {
      while (true) {
        final job = await _nextJob();
        if (job == null) break;
        if (!await _gatesAllow()) {
          DebugLog.instance.verbose('queue',
              'parked: gates closed (recording=$userRecording reading=$userReading)');
          notifyListeners();
          break; // parked; a later kick() (or user action) resumes
        }
        _forceNextJob = false;
        await _processJob(job);
        notifyListeners();
      }
    } finally {
      _running = false;
      unawaited(device.stopTranscriptionService());
      notifyListeners();
    }
  }

  Future<void> _processJob(TranscriptionJob job) async {
    await db.updateJob(job.id, {
      'state': 'transcribing',
      'started_at': DateTime.now().toIso8601String(),
    });
    DebugLog.instance.verbose('transcribe',
        'job ${job.id} note=${job.noteId} segment=${job.segmentIndex}');
    final meta = await db.noteById(job.noteId);
    if (meta == null) {
      await db.updateJob(job.id, {'state': 'failed', 'error': 'note gone'});
      return;
    }
    final segDir = Directory(p.join(
        store.notesDir(meta.packetId).path, meta.noteId, 'segments'));
    await segDir.create(recursive: true);
    final segFile = File(p.join(segDir.path, 'seg${job.segmentIndex}.txt'));
    try {
      if (!await segFile.exists()) {
        final wav = _wavCache[meta.noteId] ??
            await WavFile.read(store.localAudioFile(meta.noteId));
        _wavCache[meta.noteId] = wav;
        final plan = await _loadPlan(meta);
        final segment = plan[job.segmentIndex];
        final samples = const Segmenter()
            .slice(wav.mono(), wav.sampleRate, segment);
        // Decode off the main thread (v1.9.9): on-isolate decode froze
        // the UI for the whole segment and Android killed the app.
        final decodeWatch = Stopwatch()..start();
        final text = worker != null
            ? await worker!.transcribe(samples, wav.sampleRate)
            : await transcriber.transcribe(samples, wav.sampleRate);
        decodeWatch.stop();
        DebugLog.instance.verbose('transcribe',
            'job ${job.id} segment ${job.segmentIndex}: ${text.length} chars in ${decodeWatch.elapsedMilliseconds} ms');
        await segFile.writeAsString(text);
      }
      await db.updateJob(job.id, {
        'state': 'done',
        'finished_at': DateTime.now().toIso8601String(),
      });
    } on ModelNotReadyException catch (e) {
      await db.updateJob(job.id, {'state': 'failed', 'error': e.message});
      DebugLog.instance.log(
          'transcribe', 'job ${job.id} failed: ${e.message}');
      statusMessage = e.message;
      return;
    } catch (e) {
      await db.updateJob(job.id, {'state': 'failed', 'error': '$e'});
      DebugLog.instance.log('transcribe', 'job ${job.id} failed: $e');
      return;
    }
    await _maybeAssemble(meta);
  }

  Future<List<Segment>> _loadPlan(NoteMeta meta) async {
    final planFile = File(p.join(
        store.notesDir(meta.packetId).path, meta.noteId, 'segments.json'));
    final json = jsonDecode(await planFile.readAsString()) as Map<String, dynamic>;
    return [
      for (final s in (json['segments'] as List))
        Segment(
          (s['index'] as num).toInt(),
          (s['start'] as num).toDouble(),
          (s['end'] as num).toDouble(),
        )
    ];
  }

  Future<void> _maybeAssemble(NoteMeta meta) async {
    final jobs = await db.jobsForNote(meta.noteId);
    if (jobs.isEmpty || jobs.any((j) => j.state != JobState.done)) return;
    final plan = await _loadPlan(meta);
    final segDir = Directory(p.join(
        store.notesDir(meta.packetId).path, meta.noteId, 'segments'));
    final texts = <String>[];
    for (final segment in plan) {
      texts.add(await File(p.join(segDir.path, 'seg${segment.index}.txt'))
          .readAsString());
    }
    final body = TranscriptDocument.assembleBody(
      segmentTexts: texts,
      segmentStartSec: [for (final s in plan) s.startSec.round()],
      pageMarkers: meta.pageMarkers,
      starMarkersSec: meta.starMarkersSec,
    );
    final doc = TranscriptDocument(
      header: TranscriptDocument.machineHeader(
        meta: meta,
        engineId: transcriber.engineId,
        segments: plan.length,
      ),
      body: body,
    );
    await notes.writeMachineTranscript(meta, doc);
    if (meta.itemId != null) {
      await searchIndex.indexNoteText(
          meta.packetId, meta.itemId!, meta.startPage ?? 1, body);
    }
    _wavCache.remove(meta.noteId);
  }

  /// Long-queue battery note (spec 10.3): shown when the queue holds
  /// more than about 10 minutes of audio.
  Future<String?> queueBatteryNote() async {
    final seconds = await db.queuedAudioSeconds();
    if (seconds > 600) {
      return 'Long queue — transcribing uses battery. Plug in if you can.';
    }
    return null;
  }

  @override
  void dispose() {
    unawaited(transcriber.dispose());
    super.dispose();
  }
}
