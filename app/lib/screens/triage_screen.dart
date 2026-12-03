import 'package:flutter/material.dart';

import '../app_services.dart';
import '../models/note_meta.dart';
import '../widgets/common.dart';
import '../widgets/note_card.dart';

/// Triage (spec 6.8): every unattached note is a card with playback,
/// transcript, and two actions — Attach to item (a simple list; the
/// required fallback that must always exist, drag-to-attach is only a
/// preference where reliable) and Delete. A note can be left unattached
/// deliberately, marked "General", filing it under the day. Nothing
/// floats forever: older untriaged notes appear at the top with their
/// original date.
class TriageScreen extends StatefulWidget {
  const TriageScreen({super.key, required this.services});

  final AppServices services;

  @override
  State<TriageScreen> createState() => _TriageScreenState();
}

class _TriageScreenState extends State<TriageScreen> {
  List<NoteMeta> _notes = const [];

  AppServices get s => widget.services;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final notes = await s.db.untriagedNotes();
    notes.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    if (mounted) setState(() => _notes = notes);
  }

  Future<void> _attach(NoteMeta note) async {
    // Items from the note's own packet, plus today's packets.
    final items = <(String, String, String)>[]; // packetId, itemId, title
    final manifest = await s.db.manifestOf(note.packetId);
    if (manifest != null) {
      for (final item in manifest.items) {
        items.add((manifest.packetId, item.itemId, item.title));
      }
    }
    if (!mounted) return;
    final chosen = await showDialog<(String, String)>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Attach to item'),
        children: [
          for (final (pid, iid, title) in items)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, (pid, iid)),
              child: Text(title),
            ),
        ],
      ),
    );
    if (chosen != null) {
      await s.db.updateNote(note.noteId, {
        'item_id': chosen.$2,
        'packet_id': chosen.$1,
        'triage': 'attached',
      });
      await _load();
    }
  }

  Future<void> _markGeneral(NoteMeta note) async {
    await s.db.updateNote(note.noteId, {'triage': 'general'});
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final today = DateTime.now();
    return Scaffold(
      appBar: AppBar(title: const Text('Triage')),
      body: _notes.isEmpty
          ? const Center(child: Text('Nothing to triage.'))
          : ListView(
              padding: const EdgeInsets.all(12),
              children: [
                for (final note in _notes) ...[
                  if (note.createdAt.day != today.day ||
                      note.createdAt.month != today.month)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Text(
                        'From ${note.createdAt.toIso8601String().substring(0, 10)} — still untriaged',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  NoteCard(services: s, meta: note, onDeleted: _load),
                  Row(
                    children: [
                      TextButton.icon(
                        onPressed: () => _attach(note),
                        icon: const Icon(Icons.attach_file),
                        label: const Text('Attach to item'),
                      ),
                      TextButton(
                        onPressed: () => _markGeneral(note),
                        child: const Text('Mark General'),
                      ),
                    ],
                  ),
                  const Divider(),
                ],
              ],
            ),
    );
  }
}
