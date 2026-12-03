import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import '../models/note_meta.dart';
import '../models/state_files.dart';
import '../storage/annotation_store.dart';
import '../storage/app_database.dart';
import '../storage/note_store.dart';
import '../storage/packet_store.dart';

class OutboxPackageInfo {
  const OutboxPackageInfo({
    required this.name,
    required this.kind,
    required this.sizeBytes,
    required this.status,
    required this.valid,
    this.problem,
    this.packetId,
  });

  final String name;
  final String kind;
  final int sizeBytes;

  /// ready | sent | confirmed
  final String status;

  /// False if the package is malformed or — critically — contains an
  /// audio file (spec 2.6). An invalid package is never offered for sync.
  final bool valid;
  final String? problem;

  /// The packet this return belongs to, from the package's meta.json
  /// (null when the meta is missing/unreadable). The Outbox groups by
  /// this so the user can see which packet each return goes back with.
  final String? packetId;
}

class ReturnSummary {
  const ReturnSummary({
    required this.packagedNotes,
    required this.waitingTranscription,
    required this.annotatedPages,
  });

  final List<String> packagedNotes;

  /// Notes excluded from this return because transcription is not Done
  /// (spec 10.3). They stay on the tablet for the next return — never
  /// returned as audio.
  final List<String> waitingTranscription;
  final int annotatedPages;

  String get waitingLine => waitingTranscription.isEmpty
      ? ''
      : '${waitingTranscription.length} notes not returned — still '
          'transcribing; they will go in the next return.';
}

/// SYNC RETURN (spec 6.9): assembles every ready return — note packages
/// (text only), annotated exports, and the item/day state files — into
/// Outbox/, and reports exactly what is and is not in it.
class OutboxManager {
  OutboxManager(this.store, this.db, this.notes, this.annotations);

  final PacketStore store;
  final PacketDatabase db;
  final NoteStore notes;
  final AnnotationStore annotations;

  Future<List<OutboxPackageInfo>> listPackages() async {
    final rows = await db.outboxPackages();
    final byName = {for (final r in rows) r['package_name'] as String: r};
    final out = <OutboxPackageInfo>[];
    if (!await store.outbox.exists()) return out;
    await for (final entity in store.outbox.list()) {
      if (entity is! Directory || p.basename(entity.path).startsWith('_')) {
        continue;
      }
      final name = p.basename(entity.path);
      var size = 0;
      String? problem;
      await for (final f in entity.list(recursive: true)) {
        if (f is File) {
          size += await f.length();
          if (NoteStore.audioExtensions
              .contains(p.extension(f.path).toLowerCase())) {
            problem = 'contains an audio file — must never be sent';
          }
        }
      }
      final metaFile = File(p.join(entity.path, 'meta.json'));
      NoteMeta? meta;
      if (await metaFile.exists()) {
        try {
          meta = NoteMeta.fromJson(
              jsonDecode(await metaFile.readAsString()) as Map<String, dynamic>);
          final body = File(p.join(entity.path, meta.bodyFileName));
          if (!await body.exists()) problem ??= 'body file missing';
        } on FormatException {
          problem ??= 'meta.json unreadable';
        }
      } else {
        problem ??= 'meta.json missing';
      }
      out.add(OutboxPackageInfo(
        name: name,
        kind: meta?.kind ?? (byName[name]?['kind'] as String? ?? 'note'),
        sizeBytes: size,
        status: byName[name]?['status'] as String? ?? 'ready',
        valid: problem == null,
        problem: problem,
        packetId: meta?.packetId,
      ));
    }
    out.sort((a, b) => a.name.compareTo(b.name));
    return out;
  }

  /// Header summary in plain counts (spec 6.9): "4 voice note transcripts,
  /// 1 typed note, 11 annotated pages, 2 actions — Ready."
  Future<String> headerSummary(String packetId) async {
    final packetNotes = await db.notesForPacket(packetId);
    final voice = packetNotes
        .where((n) => n.noteType == 'voice' && n.transcriptionStatus == 'done')
        .length;
    final typed = packetNotes.where((n) => n.noteType == 'text').length;
    final actions = packetNotes
        .expand((n) => n.triggers)
        .where((t) => t.type == 'action')
        .length;
    final manifest = await db.manifestOf(packetId);
    var annotated = 0;
    if (manifest != null) {
      for (final item in manifest.items) {
        annotated += await annotations.annotatedPages(packetId, item.itemId);
      }
    }
    return '$voice voice note transcripts, $typed typed notes, '
        '$annotated annotated pages, $actions actions';
  }

  Future<ReturnSummary> prepareReturn(String packetId) async {
    final packaged = <String>[];
    final waiting = <String>[];
    final packetNotes = await db.notesForPacket(packetId);
    for (final note in packetNotes) {
      if (note.status == 'superseded') continue;
      if (note.noteType == 'voice' && note.transcriptionStatus != 'done') {
        waiting.add(note.noteId);
        continue;
      }
      final already = (await db.outboxPackages())
          .any((r) => r['note_id'] == note.noteId);
      if (!already) {
        await notes.assembleReturnPackage(note);
      }
      packaged.add(note.noteId);
    }

    // Annotated exports (layers + flattened PDF when available).
    final manifest = await db.manifestOf(packetId);
    var annotatedCount = 0;
    if (manifest != null) {
      for (final item in manifest.items) {
        final count = await annotations.annotatedPages(packetId, item.itemId);
        if (count > 0) {
          annotatedCount += count;
          await annotations.exportForReturn(
              packetId, item.itemId, store.workingItemPdf(packetId, item));
        }
      }
    }

    await _writeStateFiles(packetId, packetNotes);
    await db.logSync(
        'return prepared for $packetId: ${packaged.length} notes, '
        'waiting: ${waiting.length}');
    return ReturnSummary(
      packagedNotes: packaged,
      waitingTranscription: waiting,
      annotatedPages: annotatedCount,
    );
  }

  Future<void> _writeStateFiles(
      String packetId, List<NoteMeta> packetNotes) async {
    final itemRows = await db.itemRows(packetId);
    final states = <ItemState>[];
    for (final row in itemRows) {
      final itemId = row['item_id'] as String;
      final itemNotes =
          packetNotes.where((n) => n.itemId == itemId).toList();
      states.add(ItemState(
        itemId: itemId,
        status: row['status'] as String,
        lastPage: row['last_page'] as int,
        decidedAt: row['decided_at'] == null
            ? null
            : DateTime.parse(row['decided_at'] as String),
        decisionNoteId: row['decision_note_id'] as String?,
        noteIds: itemNotes.map((n) => n.noteId).toList(),
        handwrittenPages: row['handwritten_pages'] as int,
        bookmarks: await db.bookmarks(packetId, itemId),
      ));
    }
    final stateDir = Directory(p.join(store.outbox.path, '_state'));
    await stateDir.create(recursive: true);
    await File(p.join(stateDir.path, 'item_state.json')).writeAsString(
        const JsonEncoder.withIndent('  ').convert(
            ItemStateFile(packetId: packetId, items: states).toJson()) +
            '\n');

    final manifest = await db.manifestOf(packetId);
    final counts = <String, int>{};
    for (final n in packetNotes) {
      counts[n.kind] = (counts[n.kind] ?? 0) + 1;
    }
    final untriaged = await db.untriagedNotes();
    final day = DayState(
      date: manifest?.date ?? '',
      packetsImported: [packetId],
      packetsReturned: [packetId],
      noteCountsByKind: counts,
      untriagedCount: untriaged.length,
      appVersion: '0.1.0',
    );
    await File(p.join(stateDir.path, 'day_state.json')).writeAsString(
        const JsonEncoder.withIndent('  ').convert(day.toJson()) + '\n');
  }

  Future<void> markAllSent() async {
    for (final pkg in await db.outboxPackages()) {
      if (pkg['status'] == 'ready') {
        await db.setOutboxStatus(pkg['package_name'] as String, 'sent');
      }
    }
  }

  /// Manual confirmation after a USB return (spec 6.9).
  Future<void> markConfirmedManually(String packageName) =>
      db.setOutboxStatus(packageName, 'confirmed');

  /// Adapter 3 convenience (spec 4.3): zip one package for the Outlook
  /// "Share via" path. The zip is a transport envelope only — the package
  /// on disk stays a folder, and it still contains text only.
  Future<File> exportPackageZip(String packageName) async {
    final dir = Directory(p.join(store.outbox.path, packageName));
    final archive = Archive();
    await for (final entity in dir.list(recursive: true)) {
      if (entity is File) {
        final rel = p.relative(entity.path, from: dir.path);
        archive.addFile(ArchiveFile(
            '$packageName/$rel', await entity.length(), await entity.readAsBytes()));
      }
    }
    final zipFile =
        File(p.join(store.outbox.path, '$packageName.zip'));
    await zipFile.writeAsBytes(ZipEncoder().encode(archive));
    return zipFile;
  }
}
