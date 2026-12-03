import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/triggers.dart';
import '../models/note_meta.dart';
import '../models/transcript.dart';
import 'app_database.dart';
import 'packet_store.dart';

/// Note files and return-package assembly (spec 6.4, 8.5).
///
/// Transcripts live in Working/<packet>/notes/<note_id>/. The machine
/// transcript is immutable once written; user edits create a sibling
/// edited file (spec 10.5).
///
/// HARD RULE (spec 2.6, enforced in code, not by convention):
/// assembleReturnPackage copies ONLY transcript/note text + meta.json.
/// It never reads from LocalAudio. After assembly it scans the package
/// directory and destroys the package if any audio file is present —
/// a return package containing audio must not be able to exist.
class NoteStore {
  NoteStore(this.store, this.db);

  final PacketStore store;
  final PacketDatabase db;

  static const audioExtensions = {
    '.m4a', '.aac', '.wav', '.mp3', '.opus', '.ogg', '.flac', '.wma',
  };

  /// Note ID format: n-YYYYMMDD-HHMM-<seq> (spec 8.5 examples).
  Future<String> newNoteId(String packetId, DateTime when) async {
    final seq = await db.nextNoteSeq(packetId, '');
    final ymd =
        '${when.year}${when.month.toString().padLeft(2, '0')}${when.day.toString().padLeft(2, '0')}';
    final hm =
        '${when.hour.toString().padLeft(2, '0')}${when.minute.toString().padLeft(2, '0')}';
    return 'n-$ymd-$hm-${seq.toString().padLeft(2, '0')}';
  }

  Future<void> registerNote(NoteMeta meta, {String? typedText}) async {
    await Directory(p.join(store.notesDir(meta.packetId).path, meta.noteId))
        .create(recursive: true);
    String? typedRel;
    if (typedText != null) {
      final file = store.typedNoteFile(meta.packetId, meta.noteId);
      await file.writeAsString(typedText);
      typedRel = p.relative(file.path, from: store.root.path);
    }
    await db.insertNote(meta,
        audioRel: meta.noteType == 'voice'
            ? p.relative(store.localAudioFile(meta.noteId).path,
                from: store.root.path)
            : null,
        typedRel: typedRel);
  }

  /// Write the machine transcript. Immutable: refuses to overwrite.
  Future<void> writeMachineTranscript(
    NoteMeta meta,
    TranscriptDocument doc,
  ) async {
    final file = store.transcriptFile(meta.packetId, meta.noteId);
    if (await file.exists()) {
      throw StateError(
          'transcript.md for ${meta.noteId} already exists and is immutable');
    }
    await file.parent.create(recursive: true);
    await file.writeAsString(doc.render());
    final triggers = extractTriggers(doc.body);
    await db.updateNote(meta.noteId, {
      'transcript_rel': p.relative(file.path, from: store.root.path),
      'triggers_json': jsonEncode(triggers.map((t) => t.toJson()).toList()),
      'transcription_status': 'done',
    });
  }

  /// User edit pass (spec 6.4): creates transcript_user_edited.md; the
  /// machine transcript is never destroyed, and downstream the edited
  /// version is final (spec 10.5).
  Future<void> writeEditedTranscript(String packetId, String noteId,
      String editedBody) async {
    final machineFile = store.transcriptFile(packetId, noteId);
    final machine = TranscriptDocument.parse(await machineFile.readAsString());
    final edited = TranscriptDocument(
      header: TranscriptDocument.editedHeader(machine.header, DateTime.now()),
      body: editedBody,
    );
    final file = store.editedTranscriptFile(packetId, noteId);
    await file.writeAsString(edited.render());
    final triggers = extractTriggers(editedBody);
    await db.updateNote(noteId, {
      'edited_rel': p.relative(file.path, from: store.root.path),
      'triggers_json': jsonEncode(triggers.map((t) => t.toJson()).toList()),
    });
  }

  /// The final transcript text: user-edited where present (spec 10.5).
  Future<String?> finalTranscriptBody(String packetId, String noteId) async {
    final edited = store.editedTranscriptFile(packetId, noteId);
    if (await edited.exists()) {
      return TranscriptDocument.parse(await edited.readAsString()).body;
    }
    final machine = store.transcriptFile(packetId, noteId);
    if (await machine.exists()) {
      return TranscriptDocument.parse(await machine.readAsString()).body;
    }
    return null;
  }

  Future<String?> typedNoteText(String packetId, String noteId) async {
    final file = store.typedNoteFile(packetId, noteId);
    return await file.exists() ? file.readAsString() : null;
  }

  /// Return package folder name: YYYY-MM-DD_HHMM_item-slug[-n] (spec 8.5).
  static String packageFolderName(NoteMeta meta, {int suffix = 0}) {
    final d = meta.createdAt;
    final date =
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    final hm =
        '${d.hour.toString().padLeft(2, '0')}${d.minute.toString().padLeft(2, '0')}';
    final slug = (meta.itemId ?? 'general')
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    return '${date}_${hm}_$slug${suffix > 0 ? '-$suffix' : ''}';
  }

  /// Assemble the text-only return package in Outbox/ for one note.
  ///
  /// A voice note whose transcription is not Done is NOT returnable
  /// (spec 10.3): it stays on the tablet — never returned "as audio
  /// instead". Throws StateError in that case.
  Future<Directory> assembleReturnPackage(NoteMeta meta) async {
    final fresh = await db.noteById(meta.noteId) ?? meta;
    if (fresh.noteType == 'voice' && fresh.transcriptionStatus != 'done') {
      throw StateError(
          'Note ${fresh.noteId} is still ${fresh.transcriptionStatus}; '
          'it is not returnable yet and is never returned as audio.');
    }
    var name = packageFolderName(fresh);
    var suffix = 0;
    var dir = Directory(p.join(store.outbox.path, name));
    while (await dir.exists()) {
      suffix++;
      name = packageFolderName(fresh, suffix: suffix);
      dir = Directory(p.join(store.outbox.path, name));
    }
    await dir.create(recursive: true);

    if (fresh.noteType == 'text') {
      final text = await typedNoteText(fresh.packetId, fresh.noteId);
      if (text == null) throw StateError('Typed note ${fresh.noteId} has no body');
      await File(p.join(dir.path, 'note.md')).writeAsString(text);
    } else {
      final machine = store.transcriptFile(fresh.packetId, fresh.noteId);
      await machine.copy(p.join(dir.path, 'transcript.md'));
      final edited = store.editedTranscriptFile(fresh.packetId, fresh.noteId);
      if (await edited.exists()) {
        await edited.copy(p.join(dir.path, 'transcript_user_edited.md'));
      }
    }
    // A stylus drawing saved with the note (Quick Note text mode,
    // v1.9.12) rides along next to the body text.
    final drawing = store.drawingFile(fresh.packetId, fresh.noteId);
    if (await drawing.exists()) {
      await drawing.copy(p.join(dir.path, 'drawing.png'));
    }
    final metaFile = File(p.join(dir.path, 'meta.json'));
    await metaFile.writeAsString(
        const JsonEncoder.withIndent('  ').convert(fresh.toJson()) + '\n');

    // Defense in depth (spec 2.6): if anything audio-shaped is in the
    // package, the package must not exist. There is no code path that
    // puts it there; this scan is the tripwire that keeps it that way.
    await for (final entity in dir.list(recursive: true)) {
      if (entity is File &&
          audioExtensions.contains(p.extension(entity.path).toLowerCase())) {
        await dir.delete(recursive: true);
        throw StateError(
            'Return package contained an audio file (${entity.path}); '
            'package destroyed. Audio never leaves the tablet.');
      }
    }
    await db.recordOutboxPackage(name, noteId: fresh.noteId, kind: fresh.kind);
    return dir;
  }
}
