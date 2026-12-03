import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../app_services.dart';
import '../models/note_meta.dart';
import '../models/transcription.dart';
import '../recorder/recorder_service.dart';
import 'common.dart';

/// One note, shown inline under its item (spec 6.4): duration, page span,
/// transcription state, first transcript line, playback, and the edit /
/// re-record / delete actions. Anchored notes show their anchor quote
/// above the note — a returned note is never separated from the span it
/// was about (spec 6.5).
class NoteCard extends StatefulWidget {
  const NoteCard({
    super.key,
    required this.services,
    required this.meta,
    this.onMarkerTap,
    this.onMoveAnchor,
    this.onDetachAnchor,
    this.onDeleted,
  });

  final AppServices services;
  final NoteMeta meta;
  final void Function(int page, int tSec)? onMarkerTap;
  final VoidCallback? onMoveAnchor;
  final VoidCallback? onDetachAnchor;
  final VoidCallback? onDeleted;

  @override
  State<NoteCard> createState() => _NoteCardState();
}

class _NoteCardState extends State<NoteCard> {
  String? _body;
  List<TranscriptionJob> _jobs = const [];

  @override
  void initState() {
    super.initState();
    _load();
    widget.services.queue.addListener(_load);
  }

  @override
  void dispose() {
    widget.services.queue.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final s = widget.services;
    final body = widget.meta.noteType == 'text'
        ? await s.notes.typedNoteText(widget.meta.packetId, widget.meta.noteId)
        : await s.notes.finalTranscriptBody(
            widget.meta.packetId, widget.meta.noteId);
    final jobs = await s.db.jobsForNote(widget.meta.noteId);
    if (mounted) {
      setState(() {
        _body = body;
        _jobs = jobs;
      });
    }
  }

  String get _stateLabel {
    final m = widget.meta;
    if (m.noteType == 'text') return 'Typed note';
    final fresh = _jobs;
    if (fresh.any((j) => j.state == JobState.failed)) return 'Transcription failed';
    if (fresh.any((j) => j.state == JobState.transcribing)) {
      final done = fresh.where((j) => j.state == JobState.done).length;
      return 'Transcribing — segment ${done + 1} of ${fresh.length}';
    }
    if (fresh.any((j) => j.state == JobState.queued)) return 'Queued';
    if (m.transcriptionStatus == 'done') return 'Transcribed';
    return 'Queued';
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.services;
    final m = widget.meta;
    final pages = m.pageMarkers.map((e) => e.page).toSet();
    final pageSpan = pages.isEmpty
        ? ''
        : pages.length == 1
            ? ' — p.${pages.first}'
            : ' — pages ${pages.first}–${pages.last}';
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        side: const BorderSide(color: Colors.black),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (m.anchor?.anchorQuote != null) ...[
              const Text('Anchored to:',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
              Text('“${m.anchor!.anchorQuote}”',
                  style: const TextStyle(fontSize: 13, fontStyle: FontStyle.italic)),
              const SizedBox(height: 6),
            ],
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${noteKindLabel(m)} — ${formatDurationSec(m.durationSec)}'
                    '$pageSpan — ${formatClock(m.createdAt)}'
                    '${m.status == 'recovered' ? ' — RECOVERED' : ''}'
                    '${m.status == 'superseded' ? ' — SUPERSEDED' : ''}',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                StatusPill(label: _stateLabel),
              ],
            ),
            if (_body != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(_body!.trim(),
                    maxLines: 6, overflow: TextOverflow.ellipsis),
              ),
            if (m.pageMarkers.length > 1)
              Wrap(
                spacing: 6,
                children: [
                  for (final marker in m.pageMarkers)
                    ActionChip(
                      label: Text(
                          '${formatDurationSec(marker.tSec)} · p.${marker.page}'),
                      onPressed: () =>
                          widget.onMarkerTap?.call(marker.page, marker.tSec),
                    ),
                ],
              ),
            Row(
              children: [
                if (m.noteType == 'voice')
                  IconButton(
                    icon: Icon(s.playback.playingNoteId == m.noteId &&
                            s.playback.isPlaying
                        ? Icons.pause
                        : Icons.play_arrow),
                    tooltip: 'Play',
                    onPressed: () async {
                      if (s.playback.playingNoteId == m.noteId &&
                          s.playback.isPlaying) {
                        await s.playback.pause();
                      } else if (s.playback.playingNoteId == m.noteId) {
                        await s.playback.resume();
                      } else {
                        await s.playback.play(m.noteId);
                      }
                      setState(() {});
                    },
                  ),
                if (_jobs.any((j) => j.state == JobState.failed))
                  TextButton(
                    onPressed: () {
                      for (final j
                          in _jobs.where((j) => j.state == JobState.failed)) {
                        s.queue.retryJob(j.id);
                      }
                    },
                    child: const Text('Retry transcription'),
                  ),
                if (m.transcriptionStatus != 'done' && m.noteType == 'voice')
                  TextButton(
                    onPressed: () async {
                      // v1.9.18: the queue's model gate parks the job
                      // silently when the model is not verified — say so
                      // instead of looking dead.
                      if (!await s.queue.transcriber.isModelReady()) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                  content: Text(
                                      'The language model is not verified yet — it is downloading or being checked. Try again in a bit.')));
                        }
                        return;
                      }
                      s.queue.transcribeNow(m.noteId);
                    },
                    child: const Text('Transcribe now'),
                  ),
                IconButton(
                  icon: const Icon(Icons.delete),
                  tooltip: 'Delete this note',
                  onPressed: () => _delete(context),
                ),
                const Spacer(),
                PopupMenuButton<String>(
                  onSelected: (value) async {
                    switch (value) {
                      case 'edit':
                        await _editTranscript(context);
                      case 'rerecord':
                        await _rerecord(context);
                      case 'move_anchor':
                        widget.onMoveAnchor?.call();
                      case 'detach':
                        await _detach();
                      case 'delete':
                        await _delete(context);
                    }
                  },
                  itemBuilder: (context) => [
                    if (m.noteType == 'voice')
                      const PopupMenuItem(
                          value: 'edit', child: Text('Edit with pen')),
                    if (m.noteType == 'voice')
                      const PopupMenuItem(
                          value: 'rerecord', child: Text('Re-record')),
                    if (m.anchor != null && widget.onMoveAnchor != null)
                      const PopupMenuItem(
                          value: 'move_anchor', child: Text('Move anchor')),
                    if (m.anchor != null)
                      const PopupMenuItem(
                          value: 'detach', child: Text('Detach to item')),
                    const PopupMenuItem(
                        value: 'delete', child: Text('Delete')),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _editTranscript(BuildContext context) async {
    final s = widget.services;
    final current = _body ?? '';
    final controller = TextEditingController(text: current);
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Edit transcript'),
        content: TextField(
          controller: controller,
          maxLines: 10,
          decoration: const InputDecoration(
            helperText:
                'Your edit becomes transcript_user_edited.md — the final '
                'version. The machine transcript is kept unchanged.',
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(context, controller.text),
              child: const Text('Save edit')),
        ],
      ),
    );
    if (result != null) {
      await s.notes
          .writeEditedTranscript(widget.meta.packetId, widget.meta.noteId, result);
      await _load();
    }
  }

  Future<void> _rerecord(BuildContext context) async {
    final s = widget.services;
    try {
      await s.recorder.start(
        packetId: widget.meta.packetId,
        itemId: widget.meta.itemId,
        kind: widget.meta.kind,
        startPage: widget.meta.startPage,
        anchor: widget.meta.anchor,
      );
      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          title: const Text('Re-recording'),
          content: const Text('Recording… tap Stop when done. The old note '
              'is kept, marked superseded, until you delete it.'),
          actions: [
            TextButton(
              onPressed: () async {
                final meta = await s.recorder
                    .stop(supersedesNoteId: widget.meta.noteId);
                if (meta != null) await s.queue.enqueueNote(meta);
                if (context.mounted) Navigator.pop(context);
              },
              child: const Text('Stop'),
            ),
          ],
        ),
      );
    } on RecordingRefused catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
    await _load();
  }

  Future<void> _detach() async {
    final s = widget.services;
    await s.db.updateNote(widget.meta.noteId, {'anchor_json': null});
    widget.onDetachAnchor?.call();
    await _load();
  }

  Future<void> _delete(BuildContext context) async {
    final s = widget.services;
    final m = widget.meta;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this note?'),
        content: const Text(
            'Its recording, transcript, and return package will be '
            'removed from this tablet. This cannot be undone.'),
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
    if (ok != true) return;

    // Find this note's return package, if one exists. Two links, both
    // checked: the outbox_packages DB rows carry note_id (written by
    // recordOutboxPackage), and a package folder's meta.json names its
    // note via NoteMeta.note_id. OutboxPackageInfo itself has no note
    // id — only name/kind/status/packetId — so the meta.json read is
    // what ties a listed package to this note. A sent/confirmed
    // package blocks the delete: its contents already left the tablet.
    final packageNames = <String>{};
    var packageSent = false;
    for (final row in await s.db.outboxPackages()) {
      if (row['note_id'] == m.noteId) {
        final name = row['package_name'] as String?;
        if (name != null) packageNames.add(name);
        final status = row['status'] as String?;
        if (status == 'sent' || status == 'confirmed') packageSent = true;
      }
    }
    for (final pkg in await s.outbox.listPackages()) {
      if (pkg.packetId != m.packetId) continue;
      final metaFile =
          File(p.join(s.store.outbox.path, pkg.name, 'meta.json'));
      if (!await metaFile.exists()) continue;
      NoteMeta pkgMeta;
      try {
        pkgMeta = NoteMeta.fromJson(
            jsonDecode(await metaFile.readAsString()) as Map<String, dynamic>);
      } catch (_) {
        continue;
      }
      if (pkgMeta.noteId != m.noteId) continue;
      packageNames.add(pkg.name);
      if (pkg.status == 'sent' || pkg.status == 'confirmed') {
        packageSent = true;
      }
    }
    if (packageSent) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content:
                Text('This note was already sent — it cannot be deleted.')));
      }
      return;
    }

    // (1) Ready/unsent return package folder, if one exists. NOTE:
    // PacketDatabase.deleteNote does not remove the outbox_packages
    // row (it removes only the note row and its transcription_jobs
    // rows), so the row for a deleted unsent package is left orphaned
    // — this file has no API to delete a single outbox row. Flagged
    // for the database owner; the folder itself is gone either way.
    for (final name in packageNames) {
      await _deletePackageFolder(name);
    }
    // (2) Note row and its transcription_jobs rows (see
    // PacketDatabase.deleteNote — not reimplemented here).
    await s.db.deleteNote(m.noteId);
    // (3) Audio.
    await _deleteFileIfExists(s.store.localAudioFile(m.noteId));
    // (4) Working files, each guarded so one missing file cannot abort
    // the rest.
    await _deleteFileIfExists(s.store.transcriptFile(m.packetId, m.noteId));
    await _deleteFileIfExists(
        s.store.editedTranscriptFile(m.packetId, m.noteId));
    await _deleteFileIfExists(s.store.typedNoteFile(m.packetId, m.noteId));
    await _deleteFileIfExists(s.store.drawingFile(m.packetId, m.noteId));
    // (5) The note's folder, only if it is now empty (best-effort).
    try {
      final noteDir = Directory(
          p.join(s.store.notesDir(m.packetId).path, m.noteId));
      if (await noteDir.exists() && await noteDir.list().isEmpty) {
        await noteDir.delete();
      }
    } catch (_) {}

    await _load();
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Note deleted.')));
    }
    widget.onDeleted?.call();
  }

  /// Delete one file if it exists; a missing file or a filesystem
  /// error never aborts the rest of the delete.
  Future<void> _deleteFileIfExists(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  /// Delete the return-package folder [name] under Outbox/, but only
  /// after confirming it belongs to this note: if its meta.json parses
  /// and names a different note, the folder is left alone. A name that
  /// could escape Outbox/ is never used.
  Future<void> _deletePackageFolder(String name) async {
    if (name.isEmpty ||
        name == '.' ||
        name == '..' ||
        name.contains('/') ||
        name.contains('\\')) {
      return;
    }
    final dir = Directory(p.join(widget.services.store.outbox.path, name));
    try {
      if (!await dir.exists()) return;
      final metaFile = File(p.join(dir.path, 'meta.json'));
      if (await metaFile.exists()) {
        try {
          final pkgMeta = NoteMeta.fromJson(jsonDecode(
              await metaFile.readAsString()) as Map<String, dynamic>);
          if (pkgMeta.noteId != widget.meta.noteId) return;
        } catch (_) {
          // Unreadable meta: the outbox_packages DB row is the link
          // that named this folder, so proceed with the delete.
        }
      }
      await dir.delete(recursive: true);
    } catch (_) {}
  }
}
