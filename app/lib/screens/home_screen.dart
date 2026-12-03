import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;

import '../app_services.dart';
import '../core/debug_log.dart';
import '../models/manifest.dart';
import '../models/note_meta.dart';
import '../sync/downloads_import.dart';
import '../sync/inbox_scanner.dart';
import '../sync/saf_channel.dart';
import '../sync/sync_source.dart';
import '../widgets/common.dart';
import '../widgets/how_it_works.dart';
import '../widgets/profile_switcher.dart';
import 'item_reader_screen.dart';
import 'meeting_mode_screen.dart';
import 'packets_screen.dart';
import 'outbox_screen.dart';
import 'personal_packet_builder_screen.dart';
import 'quick_note_screen.dart';
import 'search_screen.dart';
import 'settings_screen.dart';
import 'triage_screen.dart';

/// Screen 1 — Home / Today (spec 6.2). The only home screen.
///
/// Header (date, packet indicator, last synced, airplane state, battery),
/// schedule timeline, numbered Work Item cards in manifest order, My
/// Notes (today, chronological), and the fixed actions: SYNC,
/// + Quick Note, Outbox (n), Triage (n).
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.services});

  final AppServices services;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  Manifest? _manifest;
  List<Map<String, Object?>> _packets = const [];
  Map<String, Map<String, Object?>> _itemRows = const {};
  List<NoteMeta> _todayNotes = const [];
  List<NoteMeta> _untriaged = const [];
  int _readyReturns = 0;
  int _battery = -1;
  bool _charging = false;
  bool _airplane = false;
  bool _wifi = false;
  int _wifiMhz = 0;
  String? _lastSync;
  bool _syncing = false;
  bool _importing = false;
  bool _hasAnyPackets = false;
  int _packetCount = 0;
  Timer? _ticker;
  DateTime? _lastSyncAt;

  AppServices get s => widget.services;

  String get _today =>
      DateFormat('yyyy-MM-dd').format(DateTime.now());

  @override
  void initState() {
    super.initState();
    _refresh();
    _ticker = Timer.periodic(const Duration(seconds: 30), (_) => _refreshDevice());
    _refreshDevice();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  Future<void> _refreshDevice() async {
    final battery = await s.device.batteryPct();
    final charging = await s.device.isCharging();
    final airplane = await s.device.isAirplaneModeOn();
    final wifi = await s.device.isWifiOn();
    final mhz = await s.device.wifiFrequencyMhz();
    final lastSync = await s.db.getSetting('last_sync_label');
    if (mounted) {
      setState(() {
        _battery = battery;
        _charging = charging;
        _airplane = airplane;
        _wifi = wifi;
        _wifiMhz = mhz;
        _lastSync = lastSync;
      });
    }
  }

  /// Import a packet downloaded in the browser (v1.9.10): pick the
  /// downloaded zip, verify and unzip it into this profile's Inbox,
  /// open it. The extra folder OneDrive wraps the download in is
  /// stripped automatically — no Files-app moves, no manual extract.
  Future<void> _importDownloaded() async {
    // Same double-tap guard as _sync: a second import while one runs
    // stacks staging work.
    if (_importing) return;
    setState(() => _importing = true);
    try {
      final uri = await s.saf.pickZipFile();
      if (uri == null) return; // user cancelled the picker
      final staging =
          Directory(p.join(s.documentsDir.path, 'ImportStaging'));
      await staging.create(recursive: true);
      final picked = File(p.join(staging.path, 'picked.zip'));
      await s.saf.readDocument(uri, picked.path);
      final packetId = await DownloadsImport.importPickedZip(
          store: s.store, pickedZip: picked, stagingDir: staging);
      final staged = Directory(p.join(staging.path, packetId));
      await moveDirectory(staged, s.store.inboxPacketDir(packetId));
      await s.db.setSetting('selected_packet', packetId);
      await _refresh();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Imported $packetId — open below.')));
      }
    } on SafException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Could not import: ${e.message}')));
      }
    } on DownloadsImportException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(e.message)));
      }
    } on SyncSourceException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Could not import: ${e.message}')));
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _refresh() async {
    final packets = await s.db.packetRows(date: _today);
    // Total count for the header / All packets chip (item 10): every
    // packet on this tablet, not just today's. Reused below as the
    // fallback source, so this is the only all-days query.
    final allPackets = await s.db.packetRows();
    // The open packet can come from any day (picked in the Packets
    // library), not just today: honour the saved selection first.
    Manifest? manifest;
    final selectedId = await s.db.getSetting('selected_packet');
    if (selectedId != null) {
      manifest = await s.db.manifestOf(selectedId);
    }
    manifest ??= packets.isNotEmpty
        ? await s.db.manifestOf(packets.last['packet_id'] as String)
        : null;
    // No packet today and none selected: open the newest packet there
    // is, from any day. Before v1.9.9 a packet synced for yesterday
    // left Home saying "no packet" even though the import had worked.
    _hasAnyPackets = packets.isNotEmpty;
    if (manifest == null) {
      final all = allPackets;
      if (all.isNotEmpty) {
        _hasAnyPackets = true;
        final ids = all.map((r) => r['packet_id'] as String).toList()
          ..sort((a, b) => b.compareTo(a));
        manifest = await s.db.manifestOf(ids.first);
      }
    }
    // Item rows for today's packets AND the open packet, so opening a
    // packet from another day shows its real statuses — and the notes
    // shown are the open packet's, not a mix of days.
    final ids = <String>{
      for (final row in packets) row['packet_id'] as String,
      if (manifest != null) manifest.packetId,
    };
    final itemRows = <String, Map<String, Object?>>{};
    final notes = <NoteMeta>[];
    for (final pid in ids) {
      for (final item in await s.db.itemRows(pid)) {
        itemRows['$pid/${item['item_id']}'] = item;
      }
    }
    if (manifest != null) {
      notes.addAll(await s.db.notesForPacket(manifest.packetId));
    } else {
      for (final pid in ids) {
        notes.addAll(await s.db.notesForPacket(pid));
      }
    }
    notes.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    DebugLog.instance.verbose('home',
        'refresh: ${packets.length} packet(s) today, open=${manifest?.packetId ?? 'none'}');
    final untriaged = await s.db.untriagedNotes();
    final packages = await s.outbox.listPackages();
    final readyReturns =
        packages.where((p) => p.valid && p.status == 'ready').length;
    if (mounted) {
      setState(() {
        _packets = packets;
        _manifest = manifest;
        _itemRows = itemRows;
        _todayNotes = notes;
        _untriaged = untriaged;
        _readyReturns = readyReturns;
        _packetCount = allPackets.length;
      });
    }
    await _refreshDevice();
  }

  bool get _stillOnlineTooLong {
    if (_airplane || _lastSyncAt == null) return false;
    return DateTime.now().difference(_lastSyncAt!) >
        const Duration(minutes: 5);
  }

  @override
  Widget build(BuildContext context) {
    final manifest = _manifest;
    final fullDate =
        DateFormat('EEEE, MMMM d').format(DateTime.now());
    return Scaffold(
      appBar: AppBar(
        title: const Text('Packet'),
        actions: [
          // v1.9.14: sync actions are small top buttons (they are used
          // occasionally, so they no longer take a big row of their own).
          Tooltip(
            message: 'Get new packets from the PC',
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                visualDensity: VisualDensity.compact,
              ),
              onPressed: _syncing ? null : _sync,
              child: Text(_syncing ? 'Getting…' : 'Get packets',
                  style: const TextStyle(fontSize: 13)),
            ),
          ),
          Tooltip(
            message: 'Import a packet you downloaded in the browser',
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                visualDensity: VisualDensity.compact,
              ),
              onPressed: _importing ? null : _importDownloaded,
              child: Text(_importing ? 'Importing…' : 'Import',
                  style: const TextStyle(fontSize: 13)),
            ),
          ),
          // v1.9.23: Personal only — build a packet from a PDF on the
          // tablet, without the PC or OneDrive.
          if (s.profile.id == 'personal')
            Tooltip(
              message: 'Build a packet from a PDF on this tablet',
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: _openPersonalPacketBuilder,
                child: const Text('Build packet',
                    style: TextStyle(fontSize: 13)),
              ),
            ),
          TextButton(
            onPressed: () => showProfilePicker(context, s),
            child: Text('${s.profile.displayName} ▾'),
          ),
          IconButton(
            icon: const Icon(Icons.help_outline),
            tooltip: 'How Packet works',
            onPressed: () => showHowItWorks(context),
          ),
          IconButton(
            icon: const Icon(Icons.search),
            tooltip: 'Search this packet',
            onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => SearchScreen(services: s))),
          ),
          IconButton(
            icon: const Icon(Icons.settings),
            tooltip: 'Settings',
            onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => SettingsScreen(services: s))),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _workingOnHeader(),
          Text(fullDate, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(manifest == null
              ? 'No packet imported'
              : 'Packet ${manifest.packetIndex} of ${manifest.packetsPlanned} · ${manifest.packetId.substring(0, 10)}'),
          Text(_lastSync == null ? 'Not synced today' : 'Synced $_lastSync'),
          Row(
            children: [
              Icon(_airplane ? Icons.check : Icons.warning, size: 18),
              const SizedBox(width: 4),
              Text(_airplane ? 'Airplane mode: ON' : 'Online'),
              const SizedBox(width: 16),
              Text(_battery < 0
                  ? 'Battery: —'
                  : 'Battery: $_battery%${_charging ? ' (charging)' : ''}'),
            ],
          ),
          ListenableBuilder(
            listenable: s.modelDownload,
            builder: (context, _) {
              final dl = s.modelDownload;
              if (dl.isDone) return const SizedBox.shrink();
              return Container(
                margin: const EdgeInsets.only(top: 8),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                    border: Border.all(color: Colors.black, width: 1.5)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(dl.statusLine,
                        style: const TextStyle(fontWeight: FontWeight.bold)),
                    if (dl.isDownloading) ...[
                      const SizedBox(height: 6),
                      LinearProgressIndicator(
                        value: dl.percent == null ? null : dl.percent! / 100,
                      ),
                      const SizedBox(height: 4),
                      const Text(
                          'Voice notes are saved while this runs, and '
                          'transcribe when it finishes.',
                          style: TextStyle(fontSize: 12)),
                    ],
                    if (dl.isFailed) ...[
                      const SizedBox(height: 4),
                      Text(dl.error ?? '',
                          style: const TextStyle(fontSize: 12)),
                      const SizedBox(height: 6),
                      OutlinedButton(
                        onPressed: () => dl.retry(),
                        child: const Text('Retry download'),
                      ),
                    ],
                    if (!dl.isDownloading && !dl.isFailed) ...[
                      const SizedBox(height: 6),
                      OutlinedButton(
                        onPressed: () => dl.retry(),
                        child: const Text('Download now'),
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
          if (_stillOnlineTooLong)
            Container(
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                  border: Border.all(color: Colors.black, width: 1.5)),
              child: const Text(
                'Still online — turn on airplane mode to start the block.',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          if (_packets.isNotEmpty) _packetSwitcher(),
          if (manifest != null) ...[
            _scheduleSection(manifest),
            const SectionHeading('Work Items'),
            for (final item in manifest.items)
              ItemCard(
                item: item,
                status: _itemRows['${manifest.packetId}/${item.itemId}']
                        ?['status'] as String? ??
                    'not_started',
                voiceNotes: _todayNotes
                    .where((n) =>
                        n.packetId == manifest.packetId &&
                        n.itemId == item.itemId &&
                        n.noteType == 'voice')
                    .length,
                handwrittenPages: _itemRows['${manifest.packetId}/${item.itemId}']
                        ?['handwritten_pages'] as int? ??
                    0,
                onTap: () => _openItem(manifest, item),
                onLongPress: () => _parkMenu(manifest, item),
              ),
            if (_allClosed(manifest))
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  'All items decided or parked. '
                  '${_todayNotes.length} notes today.',
                ),
              ),
          ] else ...[
            const SizedBox(height: 24),
            Text(_hasAnyPackets
                ? 'No packet open — but you have packets from other days. '
                    'Tap All packets above to pick one, or Get packets '
                    'at the top to fetch today\'s.'
                : 'No packet yet — nothing to read. When your PC has '
                    'built one, tap Get packets at the top and it appears here '
                    'under Work Items. Finished work goes back from Outbox → '
                    'Send returns to PC. Tap the ? above if the loop is '
                    'unclear.'),
          ],
          if (_todayNotes.isNotEmpty) ...[
            const SectionHeading('My Notes'),
            for (final note in _todayNotes)
              ListTile(
                leading: Icon(note.noteType == 'text'
                    ? Icons.notes
                    : Icons.mic_none),
                title: Text(
                    '${noteKindLabel(note)} — ${formatClock(note.createdAt)}'),
                subtitle: Text(note.itemId ?? 'Unattached — needs triage'),
                onTap: () => _openNote(note),
              ),
          ],
          const SizedBox(height: 80),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 56)),
                    onPressed: () async {
                      await Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => QuickNoteScreen(services: s)));
                      await _refresh();
                    },
                    child: const Text('+ Quick Note'),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 56)),
                    onPressed: () async {
                      await Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => OutboxScreen(services: s)));
                      await _refresh();
                    },
                    child: Text(_readyReturns > 0
                        ? 'Outbox ($_readyReturns to send)'
                        : 'Outbox'),
                  ),
                  if (_untriaged.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 56)),
                      onPressed: () async {
                        await Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) => TriageScreen(services: s)));
                        await _refresh();
                      },
                      child: Text('Triage (${_untriaged.length})'),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                'Get packets at the top brings packets in from the PC. '
                'Import at the top is for a packet you downloaded in the '
                'browser. To send finished work back, open Outbox and tap '
                'Send returns to PC.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: Colors.black54),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Packet-switching header (item 10): always at the top of the body,
  /// so which packet is open — and how far through it — is visible
  /// without scrolling, and switching is one tap away. Counts come
  /// from the rows _refresh already loads; nothing here changes which
  /// packet is selected.
  Widget _workingOnHeader() {
    final manifest = _manifest;
    if (manifest == null) {
      return const Padding(
        padding: EdgeInsets.only(bottom: 8),
        child: Text(
          'No packet open — Get packets or pick one below.',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
      );
    }
    final noteCount = _todayNotes
        .where((n) => n.packetId == manifest.packetId)
        .length;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Working on: ${_dateLabel(manifest)} — '
            'Packet ${manifest.packetIndex}',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          Text('· ${_doneItems(manifest)} of ${manifest.items.length} '
              'items done · $noteCount notes'),
          Text('$_packetCount packet${_packetCount == 1 ? '' : 's'} '
              'on this tablet'),
          const SizedBox(height: 4),
          OutlinedButton(
            onPressed: _openPacketsScreen,
            child: const Text('Switch packet'),
          ),
        ],
      ),
    );
  }

  String _dateLabel(Manifest manifest) {
    try {
      return DateFormat('EEE, MMM d').format(DateTime.parse(manifest.date));
    } catch (_) {
      return manifest.packetId.length >= 10
          ? manifest.packetId.substring(0, 10)
          : manifest.date;
    }
  }

  int _doneItems(Manifest manifest) {
    return manifest.items.where((item) {
      final status = _itemRows['${manifest.packetId}/${item.itemId}']
          ?['status'] as String?;
      return status == 'decided' || status == 'parked';
    }).length;
  }

  Future<void> _openPacketsScreen() async {
    await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => PacketsScreen(services: s)));
    await _refresh();
  }

  Future<void> _openPersonalPacketBuilder() async {
    await Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) =>
                PersonalPacketBuilderScreen(services: s)));
    await _refresh();
  }

  bool _allClosed(Manifest manifest) {
    if (manifest.items.isEmpty) return false;
    return manifest.items.every((item) {
      final status = _itemRows['${manifest.packetId}/${item.itemId}']
          ?['status'] as String?;
      return status == 'decided' || status == 'parked';
    });
  }

  Widget _packetSwitcher() {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final row in _packets)
            ChoiceChip(
              label: Text('Packet ${row['packet_index']}'),
              selected: _manifest?.packetId == row['packet_id'],
              onSelected: (_) async {
                await s.db.setSetting(
                    'selected_packet', row['packet_id'] as String);
                await _refresh();
              },
            ),
          ActionChip(
            label: Text('All packets ($_packetCount)'),
            avatar: const Icon(Icons.folder_open, size: 18),
            onPressed: _openPacketsScreen,
          ),
        ],
      ),
    );
  }

  Widget _scheduleSection(Manifest manifest) {
    final now = DateTime.now();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeading('Schedule'),
        if (manifest.schedule.isEmpty) const Text('No meetings in this packet.'),
        for (final ev in manifest.schedule)
          ListTile(
            leading: Text(
                '${formatClock(ev.start)}–${formatClock(ev.end)}'),
            title: Text(ev.title,
                style: TextStyle(
                    color: ev.end.isBefore(now) ? Colors.black54 : null)),
            subtitle: Text(ev.location ?? ''),
            trailing: (ev.start.isBefore(now.add(const Duration(minutes: 30))) &&
                    ev.end.isAfter(now.subtract(const Duration(hours: 2))))
                ? OutlinedButton(
                    onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => MeetingModeScreen(
                                services: s, event: ev, manifest: manifest))),
                    child: const Text('Meeting Mode'),
                  )
                : null,
          ),
      ],
    );
  }

  Future<void> _openItem(Manifest manifest, PacketItem item) async {
    await Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => ItemReaderScreen(
                services: s, packetId: manifest.packetId, item: item)));
    await _refresh();
  }

  Future<void> _openNote(NoteMeta note) async {
    final manifest = await s.db.manifestOf(note.packetId);
    if (manifest == null || !mounted) return;
    final item = manifest.items
        .where((i) => i.itemId == note.itemId)
        .firstOrNull;
    if (item == null) {
      await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => TriageScreen(services: s)));
    } else {
      await Navigator.push(
          context,
          MaterialPageRoute(
              builder: (_) => ItemReaderScreen(
                    services: s,
                    packetId: manifest.packetId,
                    item: item,
                    initialTab: 1,
                    initialPage: note.startPage,
                  )));
    }
    await _refresh();
  }

  Future<void> _parkMenu(Manifest manifest, PacketItem item) async {
    final row = _itemRows['${manifest.packetId}/${item.itemId}'];
    final parked = row?['status'] == 'parked';
    await showModalBottomSheet<void>(
      context: context,
      builder: (context) => SafeArea(
        child: ListTile(
          title: Text(parked ? 'Unpark item' : 'Park item'),
          onTap: () async {
            await s.db.updateItem(manifest.packetId, item.itemId,
                {'status': parked ? 'not_started' : 'parked'});
            if (context.mounted) Navigator.pop(context);
            await _refresh();
          },
        ),
      ),
    );
  }

  /// Get new packets (spec 6.2, 4.6): with the SAF OneDrive source,
  /// first pull new packets from the granted OneDrive tree into the
  /// Inbox; then scan Inbox, show per-file progress, import. Manual
  /// only — this runs because the user tapped the button. Nothing is
  /// ever sent by this action; sending happens only from the Outbox.
  Future<void> _sync() async {
    // Double-tap guard (v1.9.9): a second sync while one runs stacks
    // imports and freezes the app. The button is disabled while
    // _syncing, and this guard covers any other path in.
    if (_syncing) return;
    setState(() => _syncing = true);
    await s.device.setSyncWindow(true);
    try {
      if (s.syncSource is SafOneDriveSource) {
        try {
          final staged = await s.stageRemotePackets();
          DebugLog.instance.verbose(
              'sync', 'staged from OneDrive: ${staged.join(', ')}');
          if (staged.isNotEmpty && mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text('Got ${staged.length} new packet(s) from '
                    'the PC: ${staged.join(', ')}.')));
          }
        } on SyncSourceException catch (e) {
          DebugLog.instance.log('sync', 'SAF stage failed: ${e.message}');
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text('Could not get new packets: ${e.message}')));
          }
          return;
        }
      }
      final candidates = await s.sync.scanInbox();
      if (!mounted) return;
      final fresh = candidates
          .where((c) =>
              c.kind == PacketCandidateKind.fresh ||
              c.kind == PacketCandidateKind.revision)
          .toList();
      final already = candidates
          .where((c) => c.kind == PacketCandidateKind.alreadyImported)
          .length;
      final malformed = candidates
          .where((c) => c.kind == PacketCandidateKind.malformed)
          .toList();
      DebugLog.instance.verbose('sync',
          'scan: fresh=${fresh.map((c) => c.packetId).join(', ')} already=$already malformed=${malformed.map((c) => c.packetId).join(', ')}');
      if (fresh.isEmpty) {
        DebugLog.instance.log('sync',
            'SYNC: nothing fresh (already=$already, malformed='
            '${malformed.map((c) => c.packetId).join(', ')})');
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(already > 0
                ? 'Already imported — no new packets from the PC.'
                : 'No new packets from the PC.')));
        return;
      }
      for (final candidate in fresh) {
        if (!mounted) return;
        final result = await showDialog<String>(
          context: context,
          barrierDismissible: false,
          builder: (context) => _ImportProgressDialog(
              services: s, candidate: candidate),
        );
        if (result != null && mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(result)));
        }
      }
      if (malformed.isNotEmpty && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                '${malformed.length} packet folder(s) could not be read (no '
                'manifest) and were not imported.')));
      }
      // Open what just arrived: the newest imported packet becomes
      // the open packet, so Home shows it even when it is not today's.
      if (fresh.isNotEmpty) {
        await s.db
            .setSetting('selected_packet', fresh.last.packetId);
      }
      final label = formatClock(DateTime.now());
      await s.db.setSetting('last_sync_label', label);
      _lastSyncAt = DateTime.now();
      await _refresh();
    } finally {
      await s.device.setSyncWindow(false);
      if (mounted) setState(() => _syncing = false);
    }
  }
}

class _ImportProgressDialog extends StatefulWidget {
  const _ImportProgressDialog({required this.services, required this.candidate});

  final AppServices services;
  final PacketCandidate candidate;

  @override
  State<_ImportProgressDialog> createState() => _ImportProgressDialogState();
}

class _ImportProgressDialogState extends State<_ImportProgressDialog> {
  String _line = 'Starting…';
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    final result = await widget.services.sync.importPacket(
      widget.candidate,
      onProgress: (p) {
        if (mounted) {
          setState(() => _line =
              '${p.index}/${p.total}  ${p.relPath}  — ${p.state}');
        }
      },
    );
    if (mounted) {
      setState(() {
        _done = true;
        _line = result.summaryLine +
            (result.failedItems.isEmpty
                ? ''
                : '  Failed items: ${result.failedItems.join(', ')}');
      });
      Navigator.pop(context, _line);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text('Importing ${widget.candidate.packetId}'),
        content: Text(_line),
        actions: [
          if (_done)
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('OK')),
        ],
      );
}
