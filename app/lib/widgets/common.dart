import 'package:flutter/material.dart';

import '../models/manifest.dart';
import '../models/note_meta.dart';

/// Status as TEXT, always (spec 6.1: no colour-dependent meaning — the
/// pill is an outline + label, readable in pure B/W).
class StatusPill extends StatelessWidget {
  const StatusPill({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          border: Border.all(color: Colors.black, width: 1.2),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(label.toUpperCase(),
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
      );
}

String itemStatusLabel(String status) {
  switch (status) {
    case 'decided':
      return 'Decided';
    case 'parked':
      return 'Parked';
    case 'reading':
      return 'Reading';
    case 'import_failed':
      return 'Failed to import — re-sync this item';
    default:
      return 'Not started';
  }
}

/// One numbered work-item card on Today (spec 6.2). One item per card.
class ItemCard extends StatelessWidget {
  const ItemCard({
    super.key,
    required this.item,
    required this.status,
    required this.voiceNotes,
    required this.handwrittenPages,
    required this.onTap,
    required this.onLongPress,
  });

  final PacketItem item;
  final String status;
  final int voiceNotes;
  final int handwrittenPages;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        side: const BorderSide(color: Colors.black, width: 1.2),
        borderRadius: BorderRadius.circular(6),
      ),
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text('${item.order}.',
                      style: const TextStyle(
                          fontSize: 18, fontWeight: FontWeight.bold)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(item.title,
                        style: const TextStyle(
                            fontSize: 17, fontWeight: FontWeight.bold)),
                  ),
                  StatusPill(label: itemStatusLabel(status)),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '${item.type.toUpperCase()} · ${item.source} · ${item.pages} pages'
                '${item.carriedOver ? ' · carried over' : ''}'
                '${item.split != null ? ' · part ${item.split!.part} of ${item.split!.parts}' : ''}',
                style: const TextStyle(fontSize: 13),
              ),
              if (voiceNotes > 0 || handwrittenPages > 0)
                Text(
                  '$voiceNotes voice notes · $handwrittenPages handwritten pages',
                  style: const TextStyle(fontSize: 13),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Section heading used across screens — plain text, no decoration.
class SectionHeading extends StatelessWidget {
  const SectionHeading(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(0, 16, 0, 8),
        child: Text(text,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
      );
}

String formatClock(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

String formatDurationSec(int sec) {
  final m = sec ~/ 60;
  final s = sec % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}

String noteKindLabel(NoteMeta meta) {
  switch (meta.kind) {
    case 'closing_decision':
      return 'Closing decision';
    case 'meeting_recording':
      return 'Meeting recording';
    case 'meeting_debrief':
      return 'Meeting debrief';
    case 'quick_note':
      return 'Quick note';
    default:
      return 'Voice note';
  }
}
