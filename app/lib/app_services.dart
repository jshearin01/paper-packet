import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'app_config.dart';
import 'policy/device_bridge.dart';
import 'policy/mode_controller.dart';
import 'reader/page_image_cache.dart';
import 'recorder/playback_service.dart';
import 'recorder/recorder_service.dart';
import 'search/search_index.dart';
import 'storage/annotation_store.dart';
import 'storage/app_database.dart';
import 'storage/note_store.dart';
import 'storage/packet_store.dart';
import 'sync/outbox_manager.dart';
import 'sync/saf_channel.dart';
import 'sync/sync_engine.dart';
import 'sync/sync_source.dart';
import 'core/debug_log.dart';
import 'profiles/profile.dart';
import 'transcription/model_download_controller.dart';
import 'transcription/sherpa_onnx_transcriber.dart';
import 'transcription/transcriber.dart';
import 'transcription/transcription_queue.dart';
import 'transcription/transcription_worker.dart';

/// Composition root: builds every service once and hands them to the
/// widget tree. No service locator framework — the G80 budget (spec 2.7
/// L1) argues for plain objects and constructor injection.
class AppServices {
  AppServices._();

  /// The profile these services belong to (spec 3.5). Every file below
  /// — database, config, packet tree — is keyed off this one value.
  late final AppProfile profile;
  late final AppConfig config;
  late final PacketDatabase db;
  late PacketStore store;
  late NoteStore notes;
  late AnnotationStore annotations;
  late final DeviceBridge device;
  late final ModeController mode;
  late final SearchIndex searchIndex;
  late SyncEngine sync;
  late SyncSource syncSource;
  late final SafChannel saf;
  late OutboxManager outbox;
  late RecorderService recorder;
  late PlaybackService playback;
  late TranscriptionQueue queue;
  late TranscriptionWorker transcriptionWorker;
  late ModelDownloadController modelDownload;
  late PageImageCache pageImages;
  late final Directory documentsDir;

  bool get firstRunDone => config.packetRoot.isNotEmpty;

  static Future<AppServices> create({String profileId = 'work'}) async {
    final s = AppServices._();
    s.profile = AppProfile.byId(profileId);
    s.documentsDir = await getApplicationDocumentsDirectory();
    DebugLog.instance
        .init(File(p.join(s.documentsDir.path, 'packet-debug.log')));
    DebugLog.instance.log('app',
        'Packet started; profile=${s.profile.id}; '
        'documents=${s.documentsDir.path}');
    s.config = await AppConfig.load(
        File(p.join(s.documentsDir.path, s.profile.cfgFileName)));
    s.db = await PacketDatabase.open(s.documentsDir.path,
        dbFileName: s.profile.dbFileName);
    s.device = DeviceBridge();

    final rootPath = s.config.packetRoot.isNotEmpty
        ? s.config.packetRoot
        : await _defaultRoot(s.documentsDir, s.profile.rootFolderName);
    s.store = PacketStore(Directory(rootPath));
    await s.store.ensureLayout();
    DebugLog.instance.verbose('app',
        'profile=${s.profile.id} root=$rootPath syncSource=${s.config.syncSource}');

    s.notes = NoteStore(s.store, s.db);
    s.annotations = AnnotationStore(s.store, s.db);
    s.searchIndex = SearchIndex(s.db);
    s.sync = SyncEngine(s.store, s.db, s.searchIndex);
    s.saf = SafChannel();
    s.syncSource = s._buildSyncSource();
    s.outbox = OutboxManager(s.store, s.db, s.notes, s.annotations);
    s.pageImages = PageImageCache(s.store, s.device);
    s.playback = PlaybackService(s.store).init();
    s.mode = ModeController(s.device, s.db,
        timeoutMinutes: s.config.maintenanceTimeoutMin);
    await s.mode.restore();

    final engineSpec = EngineModelSpec.specs[s.config.transcriber] ??
        EngineModelSpec.specs['parakeet']!;
    final transcriber = SherpaOnnxTranscriber(
      spec: engineSpec,
      modelDir: Directory(
          p.join(s.documentsDir.path, 'models', engineSpec.flag)),
    );
    // Decode runs in a background isolate (spec 10.3, v1.9.9): the
    // worker spawns lazily on the first decode, so launch costs
    // nothing. The main-isolate transcriber above only ever checks
    // model files; it never decodes.
    s.transcriptionWorker = TranscriptionWorker(
      spec: engineSpec,
      modelDirPath: p.join(s.documentsDir.path, 'models', engineSpec.flag),
    );
    s.queue = TranscriptionQueue(
      db: s.db,
      store: s.store,
      notes: s.notes,
      transcriber: transcriber,
      device: s.device,
      searchIndex: s.searchIndex,
      segmentMaxSec: s.config.segmentMaxSec,
      lowBatteryPct: s.config.lowBatteryTranscribePct,
      worker: s.transcriptionWorker,
    );
    s.recorder = RecorderService(
      store: s.store,
      notes: s.notes,
      device: s.device,
      queueYield: (recording) {
        s.queue.userRecording = recording;
        if (!recording) s.queue.kick();
      },
    );

    // Language-model auto-download (spec 10.1, v1.9.6): the model is
    // the app's voice, so it downloads itself on launch instead of
    // waiting to be found in Settings. Gated on setup being done — the
    // first-run screen lets the user pick the engine first. A closed
    // app retries on the next launch, resuming where it stopped.
    s.modelDownload = ModelDownloadController(
      transcriber: transcriber,
      modelDir: Directory(
          p.join(s.documentsDir.path, 'models', engineSpec.flag)),
    );
    var kickedForModel = false;
    s.modelDownload.addListener(() {
      if (!kickedForModel && s.modelDownload.isDone) {
        kickedForModel = true;
        // Transcribe notes parked while the model was away — and
        // re-queue any that failed against a damaged model (v1.9.12).
        unawaited(s.queue.retryFailedJobs());
        s.queue.kick();
      }
    });
    if (s.firstRunDone) {
      unawaited(s.modelDownload.startIfNeeded());
    }

    // Crash/kill recovery (spec 6.10) + resume any queued transcription.
    // Jobs stranded in 'transcribing' by a crash are marked failed, not
    // re-queued (v1.9.18): re-queuing them re-ran the crashing decode
    // on every launch. The note card offers Retry transcription.
    final interrupted = await s.db.failInterruptedJobs();
    if (interrupted > 0) {
      DebugLog.instance.log('transcribe',
          'startup: $interrupted interrupted job(s) marked failed');
    }
    final recovered = await s.recorder.recoverOrphanedAudio();
    for (final meta in recovered) {
      await s.queue.enqueueNote(meta);
    }
    final packets = await s.db.packetRows();
    for (final row in packets) {
      for (final meta in await s.db.notesForPacket(row['packet_id'] as String)) {
        if (meta.noteType == 'voice' && meta.transcriptionStatus == 'pending') {
          await s.queue.enqueueNote(meta);
        }
      }
    }
    return s;
  }

  /// Default root before the user picks a folder in first run: external
  /// app storage's TabletPacket folder. First run lets the user point at
  /// the shared TabletPacket/ tree (OneDrive local folder or microSD)
  /// instead — the folder choice is stored in config (spec 6.1: chosen
  /// on first run via SAF on the device; see DEVELOPMENT.md for the SAF
  /// seam). Each profile has its own root folder name (spec 3.5).
  static Future<String> _defaultRoot(Directory documents,
      [String rootFolderName = 'TabletPacket']) async {
    final ext = await getExternalStorageDirectory();
    final base = ext ?? documents;
    return p.join(base.path, rootFolderName);
  }

  /// The default packet root for a profile, without building services.
  /// Used by personal-profile setup, which writes its config before the
  /// first services for that profile exist.
  static Future<String> defaultRootFor(
      Directory documents, String profileId) async {
    return _defaultRoot(documents, AppProfile.byId(profileId).rootFolderName);
  }

  /// Sets up the Personal profile (spec 3.5): writes its config with
  /// the default root and local-only sync, so it opens straight onto
  /// Home with no wizard. Safe to call when it already exists — an
  /// existing config is left alone.
  static Future<void> setupPersonalProfile(Directory documents) async {
    final cfgFile =
        File(p.join(documents.path, AppProfile.personal.cfgFileName));
    if (await cfgFile.exists()) return;
    final root = await defaultRootFor(documents, AppProfile.personal.id);
    final cfg = await AppConfig.load(cfgFile);
    await cfg.set('PACKET_ROOT', root);
    await cfg.set('SYNC_SOURCE', 'local');
    DebugLog.instance.log(
        'app', 'Personal profile set up; root=$root');
  }

  /// Releases this profile's services (profile switching, spec 3.5).
  /// The database is the one handle that must close; the rest is
  /// dropped with the object.
  Future<void> dispose() async {
    await transcriptionWorker.dispose();
    await db.close();
  }

  /// Re-point the store at a user-chosen root (first run). The database
  /// lives in app documents and is unaffected.
  /// Delete a packet from the device (spec 6.2, v1.9.22): every DB
  /// row, its Inbox and Working folders, its notes' audio files, and
  /// its Outbox return packages; clears the open-packet selection when
  /// it pointed at this packet. On-device only — the PC's copy stays in
  /// OneDrive, so Get new packets will bring it back if wanted. The
  /// shared Outbox/_state and _annotated trees are left alone (they are
  /// not keyed by packet, so they may hold another packet's files).
  Future<void> deletePacket(String packetId) async {
    final noteIds = await db.deletePacket(packetId);
    final packages = await outbox.listPackages();
    for (final pkg in packages) {
      if (pkg.packetId == packetId) {
        final dir = Directory(p.join(store.outbox.path, pkg.name));
        try {
          if (await dir.exists()) await dir.delete(recursive: true);
        } catch (_) {}
      }
    }
    for (final id in noteIds) {
      final audio = store.localAudioFile(id);
      try {
        if (await audio.exists()) await audio.delete();
      } catch (_) {}
    }
    for (final dir in [
      store.inboxPacketDir(packetId),
      store.workingPacketDir(packetId),
    ]) {
      try {
        if (await dir.exists()) await dir.delete(recursive: true);
      } catch (_) {}
    }
    final selected = await db.getSetting('selected_packet');
    if (selected == packetId) await db.deleteSetting('selected_packet');
    await db.logSync('packet deleted on device: $packetId');
  }

  Future<void> setPacketRoot(String path) async {
    await config.set('PACKET_ROOT', path);
    store = PacketStore(Directory(path));
    await store.ensureLayout();
    // Stores hold a reference to the old PacketStore; rebuild the chain.
    notes = NoteStore(store, db);
    annotations = AnnotationStore(store, db);
    sync = SyncEngine(store, db, searchIndex);
    syncSource = _buildSyncSource();
    outbox = OutboxManager(store, db, notes, annotations);
    pageImages = PageImageCache(store, device);
    playback = PlaybackService(store).init();
    queue = TranscriptionQueue(
      db: db,
      store: store,
      notes: notes,
      transcriber: queue.transcriber,
      device: device,
      searchIndex: searchIndex,
      segmentMaxSec: config.segmentMaxSec,
      lowBatteryPct: config.lowBatteryTranscribePct,
      worker: transcriptionWorker,
    );
    recorder = RecorderService(
      store: store,
      notes: notes,
      device: device,
      queueYield: (recording) {
        queue.userRecording = recording;
        if (!recording) queue.kick();
      },
    );
  }

  // --- sync source (spec 4.1) ----------------------------------------------

  SyncSource _buildSyncSource() {
    // Personal is local-only (spec 3.5): even a stale OneDrive setting
    // in its config can never build a OneDrive source.
    if (config.safConfigured && profile.allowOneDrive) {
      return SafOneDriveSource(saf, config.safTreeUri, store);
    }
    return LocalFolderSource(store);
  }

  /// Persist a new sync source choice and rebuild the live source.
  /// [kind] is 'local' or 'saf_onedrive'; [treeUri] is required (and
  /// only meaningful) for the SAF source. A OneDrive choice for a
  /// profile that does not allow it is ignored.
  Future<void> applySyncSource({required String kind, String? treeUri}) async {
    if (kind == 'saf_onedrive' && !profile.allowOneDrive) return;
    await config.set('SYNC_SOURCE', kind);
    if (treeUri != null) await config.set('SAF_TREE_URI', treeUri);
    syncSource = _buildSyncSource();
  }

  Directory get _safStagingDir =>
      Directory(p.join(documentsDir.path, 'SafStaging'));

  /// SAF only: pull every new or revised packet from the granted
  /// OneDrive tree into the local Inbox/, verified, so the existing
  /// scan → import pipeline runs on it unchanged. Returns the packet
  /// ids staged. Local mode has nothing to stage (Inbox/ is itself the
  /// drop point) and returns an empty list.
  ///
  /// Throws SyncSourceException on any failure — the caller shows it;
  /// a failed stage imports nothing.
  Future<List<String>> stageRemotePackets() async {
    final source = syncSource;
    if (source is! SafOneDriveSource) return const [];
    final staging = _safStagingDir;
    await staging.create(recursive: true);
    final ids = await source.listRemotePackets();
    DebugLog.instance.log('sync',
        'SAF Out/ lists ${ids.length} packet(s): ${ids.join(', ')}');
    final staged = <String>[];
    for (final id in ids) {
      if (await db.packetExists(id)) {
        // Already imported: stage only a genuine revision (same packet
        // id, different content) — compare the cheap identity fields
        // of the remote manifest against the stored one.
        final stored = await db.manifestOf(id);
        final probe = File(p.join(staging.path, '$id.probe.json'));
        try {
          await saf.readFile(
              source.treeUri, 'Out/$id/manifest.json', probe.path);
        } on SafException catch (e) {
          throw SyncSourceException(
              'OneDrive read of $id/manifest.json failed — ${e.message}');
        }
        try {
          final remote = jsonDecode(await probe.readAsString())
              as Map<String, dynamic>;
          final remoteGenerated = remote['generated_at'] as String?;
          if (stored != null &&
              remote['packet_pdf_sha256'] == stored.packetPdfSha256 &&
              remoteGenerated != null &&
              DateTime.parse(remoteGenerated) == stored.generatedAt) {
            continue;
          }
        } on FormatException {
          continue; // unreadable remote manifest: the scan reports it
        } finally {
          if (await probe.exists()) await probe.delete();
        }
      }
      final folder = await source.importPacket(id, staging);
      await moveDirectory(folder, store.inboxPacketDir(id));
      staged.add(id);
    }
    DebugLog.instance.log('sync',
        'SAF stage done: ${staged.length} staged (${staged.join(', ')})');
    if (staged.isNotEmpty) {
      await db.logSync('staged from OneDrive (SAF): ${staged.join(', ')}');
    }
    return staged;
  }
}
