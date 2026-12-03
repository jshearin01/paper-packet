import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/anchor.dart';
import '../models/manifest.dart';
import '../models/note_meta.dart';
import '../models/transcription.dart';

/// SQLite metadata and state (spec 3.4): item state, note metadata, page
/// markers, trigger tags, triage state, sync log. PDFs and audio live on
/// the filesystem; the database stores paths and metadata only.
///
/// State is written as it changes, not at clean exit (spec 8.6 flat-
/// battery guarantee, AT-34): every mutation below is its own committed
/// transaction.
///
/// sqflite was chosen over drift deliberately: no build_runner/codegen
/// step, which keeps CI builds simple on the Helio G80 (see DEVELOPMENT.md).
class PacketDatabase {
  PacketDatabase._(this._db);

  final Database _db;
  Database get raw => _db;

  /// Closes the database (profile switching, spec 3.5).
  Future<void> close() => _db.close();

  static Future<PacketDatabase> open(String documentsDir,
      {String dbFileName = 'app.db'}) async {
    final db = await openDatabase(
      p.join(documentsDir, dbFileName),
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE packets(
            packet_id TEXT PRIMARY KEY,
            date TEXT NOT NULL,
            packet_index INTEGER NOT NULL,
            packets_planned INTEGER NOT NULL,
            folder TEXT NOT NULL,
            manifest_json TEXT NOT NULL,
            revision INTEGER NOT NULL DEFAULT 0,
            imported_at TEXT NOT NULL
          )''');
        await db.execute('''
          CREATE TABLE items(
            packet_id TEXT NOT NULL,
            item_id TEXT NOT NULL,
            ord INTEGER NOT NULL,
            title TEXT NOT NULL,
            type TEXT NOT NULL,
            source TEXT NOT NULL,
            pages INTEGER NOT NULL,
            status TEXT NOT NULL DEFAULT 'not_started',
            last_page INTEGER NOT NULL DEFAULT 1,
            decided_at TEXT,
            decision_note_id TEXT,
            handwritten_pages INTEGER NOT NULL DEFAULT 0,
            PRIMARY KEY(packet_id, item_id)
          )''');
        await db.execute('''
          CREATE TABLE schedule_events(
            packet_id TEXT NOT NULL,
            event_id TEXT NOT NULL,
            title TEXT NOT NULL,
            start TEXT NOT NULL,
            end TEXT NOT NULL,
            location TEXT,
            item_id TEXT,
            PRIMARY KEY(packet_id, event_id)
          )''');
        await db.execute('''
          CREATE TABLE notes(
            note_id TEXT PRIMARY KEY,
            packet_id TEXT NOT NULL,
            item_id TEXT,
            kind TEXT NOT NULL,
            note_type TEXT NOT NULL DEFAULT 'voice',
            created_at TEXT NOT NULL,
            seq INTEGER NOT NULL,
            duration_sec INTEGER NOT NULL DEFAULT 0,
            start_page INTEGER,
            audio_rel TEXT,
            transcript_rel TEXT,
            edited_rel TEXT,
            typed_rel TEXT,
            anchor_json TEXT,
            page_markers_json TEXT NOT NULL DEFAULT '[]',
            star_markers_json TEXT NOT NULL DEFAULT '[]',
            triggers_json TEXT NOT NULL DEFAULT '[]',
            status TEXT NOT NULL DEFAULT 'ready',
            engine TEXT,
            transcription_status TEXT NOT NULL DEFAULT 'pending',
            supersedes_note_id TEXT,
            triage TEXT
          )''');
        await db.execute('''
          CREATE TABLE transcription_jobs(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            note_id TEXT NOT NULL,
            segment_index INTEGER NOT NULL,
            segments_total INTEGER NOT NULL,
            state TEXT NOT NULL DEFAULT 'queued',
            created_at TEXT NOT NULL,
            started_at TEXT,
            finished_at TEXT,
            error TEXT
          )''');
        await db.execute('''
          CREATE TABLE annotations(
            packet_id TEXT NOT NULL,
            item_id TEXT NOT NULL,
            page INTEGER NOT NULL,
            strokes_json TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            PRIMARY KEY(packet_id, item_id, page)
          )''');
        await db.execute('''
          CREATE TABLE bookmarks(
            packet_id TEXT NOT NULL,
            item_id TEXT NOT NULL,
            page INTEGER NOT NULL,
            PRIMARY KEY(packet_id, item_id, page)
          )''');
        await db.execute('''
          CREATE TABLE search_terms(
            term TEXT NOT NULL,
            packet_id TEXT NOT NULL,
            item_id TEXT NOT NULL,
            page INTEGER NOT NULL,
            corpus TEXT NOT NULL,
            snippet TEXT NOT NULL
          )''');
        await db.execute(
            'CREATE INDEX idx_search_term ON search_terms(term)');
        await db.execute('''
          CREATE TABLE outbox_packages(
            package_name TEXT PRIMARY KEY,
            note_id TEXT,
            kind TEXT NOT NULL,
            created_at TEXT NOT NULL,
            size_bytes INTEGER NOT NULL DEFAULT 0,
            status TEXT NOT NULL DEFAULT 'ready'
          )''');
        await db.execute('''
          CREATE TABLE mode_log(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            mode TEXT NOT NULL,
            entered_at TEXT NOT NULL,
            exited_at TEXT,
            duration_sec INTEGER
          )''');
        await db.execute('''
          CREATE TABLE settings(key TEXT PRIMARY KEY, value TEXT NOT NULL)''');
        await db.execute('''
          CREATE TABLE sync_log(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            at TEXT NOT NULL,
            message TEXT NOT NULL
          )''');
      },
    );
    return PacketDatabase._(db);
  }

  // --- settings -------------------------------------------------------------
  Future<String?> getSetting(String key) async {
    final rows = await _db.query('settings', where: 'key = ?', whereArgs: [key]);
    return rows.isEmpty ? null : rows.first['value'] as String;
  }

  Future<void> setSetting(String key, String value) => _db.insert(
      'settings', {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace);

  Future<void> deleteSetting(String key) async =>
      _db.delete('settings', where: 'key = ?', whereArgs: [key]);

  Future<void> logSync(String message) => _db.insert(
      'sync_log', {'at': DateTime.now().toIso8601String(), 'message': message});

  // --- packets & items --------------------------------------------------------
  Future<bool> packetExists(String packetId) async {
    final rows = await _db.query('packets',
        where: 'packet_id = ?', whereArgs: [packetId], limit: 1);
    return rows.isNotEmpty;
  }

  Future<void> insertPacket(Manifest manifest, String folder,
      {bool revision = false}) async {
    await _db.transaction((txn) async {
      await txn.insert(
          'packets',
          {
            'packet_id': manifest.packetId,
            'date': manifest.date,
            'packet_index': manifest.packetIndex,
            'packets_planned': manifest.packetsPlanned,
            'folder': folder,
            'manifest_json': jsonEncode(manifest.toJson()),
            'revision': revision ? 1 : 0,
            'imported_at': DateTime.now().toIso8601String(),
          },
          conflictAlgorithm: ConflictAlgorithm.replace);
      for (final item in manifest.items) {
        await txn.insert(
            'items',
            {
              'packet_id': manifest.packetId,
              'item_id': item.itemId,
              'ord': item.order,
              'title': item.title,
              'type': item.type,
              'source': item.source,
              'pages': item.pages,
            },
            conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      for (final ev in manifest.schedule) {
        await txn.insert(
            'schedule_events',
            {
              'packet_id': manifest.packetId,
              'event_id': ev.eventId,
              'title': ev.title,
              'start': ev.start.toIso8601String(),
              'end': ev.end.toIso8601String(),
              'location': ev.location,
              'item_id': ev.itemId,
            },
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
  }

  Future<List<Map<String, Object?>>> packetRows({String? date}) => _db.query(
      'packets',
      where: date == null ? null : 'date = ?',
      whereArgs: date == null ? null : [date],
      orderBy: 'packet_index ASC');

  Future<Manifest?> manifestOf(String packetId) async {
    final rows = await _db.query('packets',
        where: 'packet_id = ?', whereArgs: [packetId], limit: 1);
    if (rows.isEmpty) return null;
    return Manifest.fromJson(
        jsonDecode(rows.first['manifest_json'] as String) as Map<String, dynamic>);
  }

  Future<List<Map<String, Object?>>> itemRows(String packetId) => _db.query(
      'items', where: 'packet_id = ?', whereArgs: [packetId], orderBy: 'ord ASC');

  Future<Map<String, Object?>?> itemRow(String packetId, String itemId) async {
    final rows = await _db.query('items',
        where: 'packet_id = ? AND item_id = ?',
        whereArgs: [packetId, itemId],
        limit: 1);
    return rows.isEmpty ? null : rows.first;
  }

  Future<void> updateItem(String packetId, String itemId,
      Map<String, Object?> values) async {
    // Written immediately (spec 8.6): page position and status survive a
    // flat battery because every change is its own committed update.
    await _db.update('items', values,
        where: 'packet_id = ? AND item_id = ?', whereArgs: [packetId, itemId]);
  }

  Future<List<Map<String, Object?>>> scheduleRows(String packetId) =>
      _db.query('schedule_events',
          where: 'packet_id = ?', whereArgs: [packetId], orderBy: 'start ASC');

  // --- notes ---------------------------------------------------------------
  Future<int> nextNoteSeq(String packetId, String dateCompact) async {
    final rows = await _db.rawQuery(
        'SELECT COUNT(*) AS c FROM notes WHERE packet_id = ?', [packetId]);
    return (rows.first['c'] as int) + 1;
  }

  Future<void> insertNote(NoteMeta meta,
      {String? audioRel, String? typedRel}) async {
    await _db.insert('notes', {
      'note_id': meta.noteId,
      'packet_id': meta.packetId,
      'item_id': meta.itemId,
      'kind': meta.kind,
      'note_type': meta.noteType,
      'created_at': meta.createdAt.toIso8601String(),
      'seq': int.tryParse(meta.noteId.split('-').last) ?? 0,
      'duration_sec': meta.durationSec,
      'start_page': meta.startPage,
      'audio_rel': audioRel,
      'typed_rel': typedRel,
      'anchor_json': meta.anchor == null ? null : jsonEncode(meta.anchor!.toJson()),
      'page_markers_json':
          jsonEncode(meta.pageMarkers.map((m) => m.toJson()).toList()),
      'star_markers_json': jsonEncode(meta.starMarkersSec),
      'triggers_json': jsonEncode(meta.triggers.map((t) => t.toJson()).toList()),
      'status': meta.status,
      'engine': meta.engine,
      'transcription_status': meta.transcriptionStatus,
      'supersedes_note_id': meta.supersedesNoteId,
    });
  }

  Future<void> updateNote(String noteId, Map<String, Object?> values) =>
      _db.update('notes', values, where: 'note_id = ?', whereArgs: [noteId]);

  Future<void> deleteNote(String noteId) async {
    await _db.delete('transcription_jobs',
        where: 'note_id = ?', whereArgs: [noteId]);
    // v1.9.23: also drop the note's outbox package rows, or deleting an
    // unsent note leaves orphan rows pointing at a removed package.
    await _db.delete('outbox_packages',
        where: 'note_id = ?', whereArgs: [noteId]);
    await _db.delete('notes', where: 'note_id = ?', whereArgs: [noteId]);
  }

  /// Delete every record of a packet (spec 6.2, v1.9.22): the packet
  /// row, items, schedule, notes + their transcription jobs, annotations,
  /// bookmarks, search terms, and its outbox package rows. Returns the
  /// deleted note ids so the caller can remove their audio files. One
  /// transaction, so a half-deleted packet is impossible.
  Future<List<String>> deletePacket(String packetId) async {
    final noteRows = await _db.query('notes',
        columns: ['note_id'],
        where: 'packet_id = ?',
        whereArgs: [packetId]);
    final noteIds =
        noteRows.map((r) => r['note_id'] as String).toList();
    await _db.transaction((txn) async {
      for (final id in noteIds) {
        await txn.delete('transcription_jobs',
            where: 'note_id = ?', whereArgs: [id]);
        await txn.delete('outbox_packages',
            where: 'note_id = ?', whereArgs: [id]);
      }
      await txn.delete('notes',
          where: 'packet_id = ?', whereArgs: [packetId]);
      await txn.delete('items',
          where: 'packet_id = ?', whereArgs: [packetId]);
      await txn.delete('schedule_events',
          where: 'packet_id = ?', whereArgs: [packetId]);
      await txn.delete('annotations',
          where: 'packet_id = ?', whereArgs: [packetId]);
      await txn.delete('bookmarks',
          where: 'packet_id = ?', whereArgs: [packetId]);
      await txn.delete('search_terms',
          where: 'packet_id = ?', whereArgs: [packetId]);
      await txn.delete('packets',
          where: 'packet_id = ?', whereArgs: [packetId]);
    });
    return noteIds;
  }

  NoteMeta _noteFromRow(Map<String, Object?> row) {
    List<T> decodeList<T>(String key, T Function(Map<String, dynamic>) f) =>
        ((jsonDecode((row[key] as String?) ?? '[]') as List))
            .map((e) => f(Map<String, dynamic>.from(e as Map)))
            .toList();
    return NoteMeta(
      noteId: row['note_id'] as String,
      packetId: row['packet_id'] as String,
      itemId: row['item_id'] as String?,
      kind: row['kind'] as String,
      noteType: row['note_type'] as String,
      anchor: row['anchor_json'] == null
          ? null
          : Anchor.fromJson(jsonDecode(row['anchor_json'] as String)),
      createdAt: DateTime.parse(row['created_at'] as String),
      durationSec: row['duration_sec'] as int,
      startPage: row['start_page'] as int?,
      pageMarkers: decodeList('page_markers_json', PageMarker.fromJson),
      starMarkersSec: ((jsonDecode((row['star_markers_json'] as String?) ?? '[]')
              as List))
          .map((e) => (e as num).toInt())
          .toList(),
      triggers: decodeList('triggers_json', TriggerLine.fromJson),
      status: row['status'] as String,
      engine: row['engine'] as String?,
      transcriptionStatus: row['transcription_status'] as String,
      supersedesNoteId: row['supersedes_note_id'] as String?,
    );
  }

  Future<NoteMeta?> noteById(String noteId) async {
    final rows =
        await _db.query('notes', where: 'note_id = ?', whereArgs: [noteId]);
    return rows.isEmpty ? null : _noteFromRow(rows.first);
  }

  Future<List<NoteMeta>> notesForItem(String packetId, String itemId) async {
    final rows = await _db.query('notes',
        where: 'packet_id = ? AND item_id = ?',
        whereArgs: [packetId, itemId],
        orderBy: 'created_at ASC, seq ASC');
    return rows.map(_noteFromRow).toList();
  }

  Future<List<NoteMeta>> notesForPacket(String packetId) async {
    final rows = await _db.query('notes',
        where: 'packet_id = ?', whereArgs: [packetId],
        orderBy: 'created_at ASC, seq ASC');
    return rows.map(_noteFromRow).toList();
  }

  /// Unattached (Quick) notes not yet triaged — Triage screen (spec 6.8).
  Future<List<NoteMeta>> untriagedNotes() async {
    final rows = await _db.query('notes',
        where: 'item_id IS NULL AND triage IS NULL AND status != ?',
        whereArgs: ['superseded'],
        orderBy: 'created_at ASC, seq ASC');
    return rows.map(_noteFromRow).toList();
  }

  Future<Map<String, Object?>?> noteRow(String noteId) async {
    final rows =
        await _db.query('notes', where: 'note_id = ?', whereArgs: [noteId]);
    return rows.isEmpty ? null : rows.first;
  }

  // --- transcription jobs ---------------------------------------------------
  Future<int> insertJob(String noteId, int segmentIndex, int total) =>
      _db.insert('transcription_jobs', {
        'note_id': noteId,
        'segment_index': segmentIndex,
        'segments_total': total,
        'state': 'queued',
        'created_at': DateTime.now().toIso8601String(),
      });

  Future<TranscriptionJob?> nextQueuedJob() async {
    final rows = await _db.query('transcription_jobs',
        where: 'state = ?', whereArgs: ['queued'],
        orderBy: 'id ASC', limit: 1);
    return rows.isEmpty ? null : TranscriptionJob.fromRow(rows.first);
  }

  Future<void> updateJob(int id, Map<String, Object?> values) =>
      _db.update('transcription_jobs', values, where: 'id = ?', whereArgs: [id]);

  /// Mark jobs stranded in 'transcribing' by a crash/kill as failed
  /// (v1.9.18): _processJob marks a job transcribing when it starts, so
  /// a process death mid-decode leaves it there — and the queue only
  /// picks 'queued' jobs. v1.9.17 re-queued them at startup, which
  /// re-ran the crashing decode on every launch and bricked the app
  /// seconds after opening. Failed jobs do NOT auto-run: the note card
  /// shows Retry transcription, so the user retries deliberately, one
  /// crash at most per retry, and the app stays open between attempts.
  /// Called at startup, before the queue kicks. Returns the count.
  Future<int> failInterruptedJobs() async => _db.update(
      'transcription_jobs',
      {
        'state': 'failed',
        'error':
            'Stopped mid-transcription when the app closed — tap Retry transcription on the note to try again.',
        'started_at': null,
        'finished_at': null,
      },
      where: 'state = ?',
      whereArgs: ['transcribing']);

  /// Reset every failed transcription job to queued (v1.9.12): after a
  /// damaged model is repaired by re-download, the notes that failed
  /// against it get another chance. Returns the count reset.
  Future<int> resetFailedJobs() async => _db.update('transcription_jobs',
      {
        'state': 'queued',
        'error': null,
        'started_at': null,
        'finished_at': null,
      },
      where: 'state = ?',
      whereArgs: ['failed']);

  /// Most recent failed transcription jobs, newest first (Diagnostics:
  /// shows the actual queue error instead of "transcription is not
  /// working"). Raw rows: note_id, segment_index, error.
  Future<List<Map<String, Object?>>> recentFailedJobs({int limit = 5}) async {
    return _db.query('transcription_jobs',
        where: 'state = ?',
        whereArgs: ['failed'],
        orderBy: 'id DESC',
        limit: limit);
  }

  Future<List<TranscriptionJob>> jobsForNote(String noteId) async {
    final rows = await _db.query('transcription_jobs',
        where: 'note_id = ?', whereArgs: [noteId], orderBy: 'segment_index ASC');
    return rows.map(TranscriptionJob.fromRow).toList();
  }

  Future<int> queuedAudioSeconds() async {
    final rows = await _db.rawQuery('''
      SELECT COALESCE(SUM(n.duration_sec), 0) AS s FROM notes n
      JOIN transcription_jobs j ON j.note_id = n.note_id
      WHERE j.state IN ('queued', 'transcribing')''');
    return rows.first['s'] as int;
  }

  // --- annotations & bookmarks ------------------------------------------------
  Future<void> upsertAnnotation(
          String packetId, String itemId, int page, String strokesJson) =>
      _db.insert(
          'annotations',
          {
            'packet_id': packetId,
            'item_id': itemId,
            'page': page,
            'strokes_json': strokesJson,
            'updated_at': DateTime.now().toIso8601String(),
          },
          conflictAlgorithm: ConflictAlgorithm.replace);

  Future<String?> annotationJson(String packetId, String itemId, int page) async {
    final rows = await _db.query('annotations',
        where: 'packet_id = ? AND item_id = ? AND page = ?',
        whereArgs: [packetId, itemId, page],
        limit: 1);
    return rows.isEmpty ? null : rows.first['strokes_json'] as String;
  }

  Future<int> annotatedPageCount(String packetId, String itemId) async {
    final rows = await _db.rawQuery(
        'SELECT COUNT(*) AS c FROM annotations WHERE packet_id = ? AND item_id = ?',
        [packetId, itemId]);
    return rows.first['c'] as int;
  }

  Future<void> toggleBookmark(String packetId, String itemId, int page) async {
    final rows = await _db.query('bookmarks',
        where: 'packet_id = ? AND item_id = ? AND page = ?',
        whereArgs: [packetId, itemId, page]);
    if (rows.isEmpty) {
      await _db.insert('bookmarks',
          {'packet_id': packetId, 'item_id': itemId, 'page': page});
    } else {
      await _db.delete('bookmarks',
          where: 'packet_id = ? AND item_id = ? AND page = ?',
          whereArgs: [packetId, itemId, page]);
    }
  }

  Future<List<int>> bookmarks(String packetId, String itemId) async {
    final rows = await _db.query('bookmarks',
        where: 'packet_id = ? AND item_id = ?',
        whereArgs: [packetId, itemId],
        orderBy: 'page ASC');
    return rows.map((r) => r['page'] as int).toList();
  }

  // --- search index -----------------------------------------------------------
  Future<void> indexTerms(String packetId, String itemId, int page,
          String corpus, String text) async =>
      _db.insert('search_terms', {
        'term': text,
        'packet_id': packetId,
        'item_id': itemId,
        'page': page,
        'corpus': corpus,
        'snippet': text,
      });

  // --- outbox ------------------------------------------------------------------
  Future<void> recordOutboxPackage(String name,
          {String? noteId, required String kind}) async =>
      _db.insert(
          'outbox_packages',
          {
            'package_name': name,
            'note_id': noteId,
            'kind': kind,
            'created_at': DateTime.now().toIso8601String(),
            'status': 'ready',
          },
          conflictAlgorithm: ConflictAlgorithm.replace);

  Future<List<Map<String, Object?>>> outboxPackages() =>
      _db.query('outbox_packages', orderBy: 'created_at ASC');

  Future<void> setOutboxStatus(String name, String status) => _db.update(
      'outbox_packages', {'status': status},
      where: 'package_name = ?', whereArgs: [name]);

  // --- mode log ------------------------------------------------------------------
  Future<int> logModeEntry(String mode) => _db.insert('mode_log', {
        'mode': mode,
        'entered_at': DateTime.now().toIso8601String(),
      });

  Future<void> logModeExit(int id) async {
    final rows =
        await _db.query('mode_log', where: 'id = ?', whereArgs: [id]);
    if (rows.isEmpty) return;
    final entered = DateTime.parse(rows.first['entered_at'] as String);
    final now = DateTime.now();
    await _db.update(
        'mode_log',
        {
          'exited_at': now.toIso8601String(),
          'duration_sec': now.difference(entered).inSeconds,
        },
        where: 'id = ?',
        whereArgs: [id]);
  }

  Future<List<Map<String, Object?>>> modeLog({int limit = 100}) =>
      _db.query('mode_log', orderBy: 'id DESC', limit: limit);
}
