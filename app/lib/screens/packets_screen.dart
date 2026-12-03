import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../app_services.dart';

/// Packets library (spec 6.2, v1.9.7): every imported packet, newest
/// first, across days.
///
/// Home shows one packet at a time, so this is where the user picks
/// which one is open — yesterday's, today's, tomorrow's, any of them.
/// Each row says what the packet is, how far through it they are, and
/// where its returns stand, so "which packet am I working with" and
/// "which packet am I sending back" both have a visible answer.
class PacketsScreen extends StatefulWidget {
  const PacketsScreen({super.key, required this.services});

  final AppServices services;

  @override
  State<PacketsScreen> createState() => _PacketsScreenState();
}

class _PacketSummary {
  _PacketSummary({
    required this.packetId,
    required this.dateLabel,
    required this.isToday,
    required this.isOpen,
    required this.packetIndex,
    required this.doneItems,
    required this.totalItems,
    required this.noteCount,
    required this.readyReturns,
    required this.sentReturns,
  });

  final String packetId;
  final String dateLabel;
  final bool isToday;
  final bool isOpen;
  final int packetIndex;
  final int doneItems;
  final int totalItems;
  final int noteCount;
  final int readyReturns;
  final int sentReturns;

  String get returnsLine {
    if (readyReturns > 0 && sentReturns > 0) {
      return 'Returns: $readyReturns ready to send · $sentReturns sent';
    }
    if (readyReturns > 0) {
      return 'Returns: $readyReturns ready to send';
    }
    if (sentReturns > 0) return 'Returns: sent';
    return 'No returns yet';
  }
}

class _PacketsScreenState extends State<PacketsScreen> {
  List<_PacketSummary> _packets = const [];
  bool _loading = true;

  AppServices get s => widget.services;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final rows = await s.db.packetRows();
    // packet_id is YYYY-MM-DD_pN, so newest first is a plain sort.
    final ids = rows.map((r) => r['packet_id'] as String).toList()
      ..sort((a, b) => b.compareTo(a));
    final selected = await s.db.getSetting('selected_packet');
    final packages = await s.outbox.listPackages();
    final today = DateFormat('yyyy-MM-dd').format(DateTime.now());
    final out = <_PacketSummary>[];
    for (final packetId in ids) {
      final manifest = await s.db.manifestOf(packetId);
      if (manifest == null) continue;
      final items = await s.db.itemRows(packetId);
      final done = items
          .where((r) =>
              r['status'] == 'decided' || r['status'] == 'parked')
          .length;
      final notes = await s.db.notesForPacket(packetId);
      final pkgs =
          packages.where((p) => p.packetId == packetId).toList();
      final datePart = packetId.substring(0, 10);
      DateTime? date;
      try {
        date = DateTime.parse(datePart);
      } catch (_) {
        date = null;
      }
      out.add(_PacketSummary(
        packetId: packetId,
        dateLabel: date == null
            ? datePart
            : DateFormat('EEE, MMM d').format(date),
        isToday: datePart == today,
        isOpen: selected == packetId,
        packetIndex: manifest.packetIndex,
        doneItems: done,
        totalItems: items.length,
        noteCount: notes.length,
        readyReturns:
            pkgs.where((p) => p.valid && p.status == 'ready').length,
        sentReturns: pkgs
            .where((p) => p.status == 'sent' || p.status == 'confirmed')
            .length,
      ));
    }
    if (mounted) {
      setState(() {
        _packets = out;
        _loading = false;
      });
    }
  }

  Future<void> _deletePacket(_PacketSummary p) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete ${p.dateLabel} — Packet ${p.packetIndex}?'),
        content: Text(
            'This removes the packet, its ${p.noteCount} note(s) and '
            'their recordings from this tablet. '
            '${p.readyReturns > 0 ? 'It has ${p.readyReturns} return(s) ready to send — those will be lost unsent. Send them first if you want them. ' : ''}'
            'The PC\'s copy stays in OneDrive, so Get new packets can '
            'bring it back.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Delete packet')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await s.deletePacket(p.packetId);
    await _load();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Deleted ${p.packetId}.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Packets')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (!_loading)
            Text(
              '${_packets.length} packet${_packets.length == 1 ? '' : 's'} '
              'on this tablet, newest first.',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          const Text(
            'One packet at a time is open on Home. Tap any packet to '
            'open it. New packets arrive with Get new packets. '
            'Delete removes a packet from this tablet only — the PC\'s '
            'copy stays in OneDrive, so Get new packets can bring it '
            'back.',
            style: TextStyle(fontSize: 14, color: Colors.black87),
          ),
          const SizedBox(height: 12),
          if (_loading)
            const Center(child: CircularProgressIndicator())
          else if (_packets.isEmpty)
            const Text('No packets imported yet. Tap Get new packets on '
                'Home when your PC has built one.'),
          for (final p in _packets)
            Card(
              elevation: 0,
              shape: RoundedRectangleBorder(
                  side: BorderSide(
                      color: p.isOpen ? Colors.black : Colors.black38,
                      width: p.isOpen ? 1.5 : 1),
                  borderRadius: BorderRadius.circular(6)),
              child: ListTile(
                title: Text(
                    '${p.dateLabel} — Packet ${p.packetIndex}'
                    '${p.isToday ? ' · Today' : ''}'
                    '${p.isOpen ? ' · Open now' : ''}',
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text(
                    '${p.doneItems} of ${p.totalItems} items done · '
                    '${p.noteCount} notes\n${p.returnsLine}'),
                isThreeLine: true,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.delete_outline),
                      tooltip: 'Delete this packet',
                      onPressed: () => _deletePacket(p),
                    ),
                    const Icon(Icons.chevron_right),
                  ],
                ),
                onTap: () async {
                  await s.db.setSetting('selected_packet', p.packetId);
                  if (context.mounted) Navigator.pop(context, true);
                },
              ),
            ),
        ],
      ),
    );
  }
}
