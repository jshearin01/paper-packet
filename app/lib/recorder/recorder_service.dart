import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:record/record.dart';

import '../core/debug_log.dart';
import '../models/anchor.dart';
import '../models/note_meta.dart';
import '../policy/device_bridge.dart';
import '../storage/note_store.dart';
import '../storage/packet_store.dart';

class RecordingRefused implements Exception {
  RecordingRefused(this.message);
  final String message;
  @override
  String toString() => message;
}

class ActiveRecording {
  ActiveRecording({
    required this.noteId,
    required this.packetId,
    required this.itemId,
    required this.kind,
    required this.anchor,
    required this.startedAt,
    required this.tmpFile,
  });

  final String noteId;
  final String packetId;
  final String? itemId;
  final String kind;
  final Anchor? anchor;
  final DateTime startedAt;
  final File tmpFile;
  final List<PageMarker> pageMarkers = [];
  final List<int> starMarkers = [];
  bool softPromptShown = false;
}

/// Attached voice capture (spec 6.4). Recording starts immediately — no
/// naming dialog, no settings. At start the note is stamped with item,
/// page, and timestamp; turning a page inserts a page marker; in Meeting
/// Mode the Star button inserts a star marker.
///
/// Safety properties:
///  * audio is written incrementally to Working/<packet>/audio-tmp/ by
///    the recorder itself and moved into LocalAudio/ at Stop, BEFORE any
///    transcription is attempted — a transcription failure can never
///    lose audio, and a crash leaves a recoverable file (spec 6.10);
///  * the file lands in LocalAudio/ and nowhere else. It is never copied
///    into a return package (spec 2.6);
///  * battery gates from spec 6.10: warn below 15%, refuse below 5%;
///  * a soft prompt at 3 minutes ("short notes transcribe faster"), and
///    a hard safety stop at 30 minutes.
class RecorderService extends ChangeNotifier {
  RecorderService({
    required this.store,
    required this.notes,
    required this.device,
    required this.queueYield,
  });

  final PacketStore store;
  final NoteStore notes;
  final DeviceBridge device;

  /// Called while recording is active so the transcription queue yields
  /// (spec 10.3: the G80 cannot record and transcribe well at once).
  final void Function(bool recording) queueYield;

  final AudioRecorder _recorder = AudioRecorder();
  ActiveRecording? current;
  Timer? _ticker;
  Timer? _hardStop;
  final _softPrompt = StreamController<void>.broadcast();

  /// Fires once per recording at the 3-minute mark.
  Stream<void> get onSoftPrompt => _softPrompt.stream;

  Duration elapsed = Duration.zero;
  double amplitudeDb = -60;

  bool get isRecording => current != null;

  Future<void> start({
    required String packetId,
    required String? itemId,
    required String kind,
    required int? startPage,
    Anchor? anchor,
    String? supersedesNoteId,
  }) async {
    if (isRecording) throw StateError('already recording');
    final pct = await device.batteryPct();
    if (pct >= 0 && pct < 5) {
      throw RecordingRefused(
          'Battery below 5% — recording refused. Finish and return what '
          'exists (spec 6.10).');
    }
    if (!await _recorder.hasPermission()) {
      DebugLog.instance.log(
          'recorder', 'start refused: microphone permission not granted');
      throw RecordingRefused('Microphone permission not granted.');
    }
    final when = DateTime.now();
    final noteId = await notes.newNoteId(packetId, when);
    final tmpDir = store.audioTmpDir(packetId);
    await tmpDir.create(recursive: true);
    final tmpFile = File(p.join(tmpDir.path, '$noteId.wav'));
    final rec = ActiveRecording(
      noteId: noteId,
      packetId: packetId,
      itemId: itemId,
      kind: kind,
      anchor: anchor,
      startedAt: when,
      tmpFile: tmpFile,
    );
    if (startPage != null) {
      rec.pageMarkers.add(PageMarker(tSec: 0, page: startPage));
    }
    current = rec;
    elapsed = Duration.zero;
    await _recorder.start(
      const RecordConfig(
        encoder: AudioEncoder.wav,
        sampleRate: 16000,
        numChannels: 1,
      ),
      path: tmpFile.path,
    );
    DebugLog.instance.verbose('recorder',
        'start note=${rec.noteId} packet=${rec.packetId} kind=${rec.kind}');
    queueYield(true);
    _ticker = Timer.periodic(const Duration(milliseconds: 250), (_) {
      elapsed = DateTime.now().difference(rec.startedAt);
      if (elapsed.inMinutes >= 3 && !rec.softPromptShown) {
        rec.softPromptShown = true;
        _softPrompt.add(null); // "Consider stopping..." — a nudge (6.4)
      }
      notifyListeners();
    });
    _recorder
        .onAmplitudeChanged(const Duration(milliseconds: 200))
        .listen((a) => amplitudeDb = a.current);
    _hardStop = Timer(const Duration(minutes: 30), () {
      unawaited(stop()); // hard safety stop (spec 6.4)
    });
    notifyListeners();
  }

  /// Battery warning for the UI before start (spec 6.10): below 15%.
  /// Read-only microphone-permission probe (Diagnostics). Does not
  /// prompt; the record flow requests it when a recording starts.
  Future<bool> hasMicPermission() => _recorder.hasPermission();

  Future<bool> shouldWarnLowBattery() async {
    final pct = await device.batteryPct();
    return pct >= 0 && pct < 15;
  }

  void recordPageMarker(int page) {
    final rec = current;
    if (rec == null) return;
    final t = elapsed.inSeconds;
    if (rec.pageMarkers.isNotEmpty && rec.pageMarkers.last.page == page) {
      return;
    }
    rec.pageMarkers.add(PageMarker(tSec: t, page: page));
  }

  void recordStar() {
    current?.starMarkers.add(elapsed.inSeconds);
  }

  Future<void> pause() => _recorder.pause();
  Future<void> resume() => _recorder.resume();

  /// Stop, persist audio to LocalAudio/, register the note, and hand it
  /// to the caller's transcription enqueue (via the returned meta).
  Future<NoteMeta?> stop({String? supersedesNoteId}) async {
    final rec = current;
    DebugLog.instance.verbose(
        'recorder', 'stop requested; active=${rec != null}');
    if (rec == null) return null;
    _ticker?.cancel();
    _hardStop?.cancel();
    final path = await _recorder.stop();
    current = null;
    queueYield(false);
    notifyListeners();
    final recorded = File(path ?? rec.tmpFile.path);
    final dest = store.localAudioFile(rec.noteId);
    await dest.parent.create(recursive: true);
    if (await recorded.exists()) {
      await recorded.rename(dest.path);
    }
    final bytes = await dest.length();
    DebugLog.instance.verbose('recorder',
        'stop note=${rec.noteId} ${elapsed.inSeconds}s -> ${dest.path} ($bytes bytes)');
    final meta = NoteMeta(
      noteId: rec.noteId,
      packetId: rec.packetId,
      itemId: rec.itemId,
      kind: rec.kind,
      noteType: 'voice',
      anchor: rec.anchor,
      createdAt: rec.startedAt,
      durationSec: elapsed.inSeconds,
      startPage: rec.pageMarkers.isEmpty ? null : rec.pageMarkers.first.page,
      pageMarkers: rec.pageMarkers,
      starMarkersSec: rec.starMarkers,
      triggers: const [],
      status: 'ready',
      engine: null,
      transcriptionStatus: 'pending',
      supersedesNoteId: supersedesNoteId,
    );
    await notes.registerNote(meta);
    if (supersedesNoteId != null) {
      // Re-record keeps the old note, marked superseded, until the user
      // deletes it — never silently replaced (spec 6.4).
      await notes.db.updateNote(supersedesNoteId, {'status': 'superseded'});
    }
    return meta;
  }

  /// Crash/kill recovery (spec 6.10): any WAV left in an audio-tmp
  /// folder becomes a recovered note surfaced in Triage.
  Future<List<NoteMeta>> recoverOrphanedAudio() async {
    DebugLog.instance
        .verbose('recorder', 'recovering orphaned audio');
    final recovered = <NoteMeta>[];
    if (!await store.working.exists()) return recovered;
    await for (final packetDir in store.working.list()) {
      if (packetDir is! Directory) continue;
      final packetId = p.basename(packetDir.path);
      final tmpDir = store.audioTmpDir(packetId);
      if (!await tmpDir.exists()) continue;
      await for (final file in tmpDir.list()) {
        if (file is! File || !file.path.endsWith('.wav')) continue;
        final noteId = p.basenameWithoutExtension(file.path);
        if (await notes.db.noteById(noteId) != null) continue;
        final dest = store.localAudioFile(noteId);
        await file.rename(dest.path);
        final stat = await dest.stat();
        final meta = NoteMeta(
          noteId: noteId,
          packetId: packetId,
          itemId: null,
          kind: 'quick_note',
          noteType: 'voice',
          anchor: null,
          createdAt: stat.modified,
          durationSec: 0,
          startPage: null,
          pageMarkers: const [],
          starMarkersSec: const [],
          triggers: const [],
          status: 'recovered',
          engine: null,
          transcriptionStatus: 'pending',
          supersedesNoteId: null,
        );
        await notes.registerNote(meta);
        recovered.add(meta);
      }
    }
    return recovered;
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _hardStop?.cancel();
    unawaited(_recorder.dispose());
    super.dispose();
  }
}
