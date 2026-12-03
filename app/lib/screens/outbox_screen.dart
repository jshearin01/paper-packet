import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../app_services.dart';
import '../core/debug_log.dart';
import '../models/note_meta.dart';
import '../sync/outbox_manager.dart';
import '../sync/return_zip.dart';
import '../sync/saf_channel.dart';
import '../sync/sync_source.dart';
import '../widgets/common.dart';
import '../widgets/how_it_works.dart';

/// Screen 4 — Outbox (spec 6.9).
///
/// Lists every return package for the current packet with name, type,
/// size, created time, and status (Ready | Sent | Confirmed). Confirmed
/// is set only by PC acknowledgement in a later manifest, or manually
/// after a USB return — never faked from a share-sheet tap. SYNC RETURN
/// assembles everything ready and tells the user, in one line, which
/// transport completes it. Packages are not deleted after a return until
/// the next packet confirms ingest or the user purges the archive.
///
/// The Adapter 3 share sheet goes through the packet/policy channel's
/// native share intent (FileProvider) — no extra dependency is carried
/// for it, per the lean-dependency rule in pubspec.yaml.
class OutboxScreen extends StatefulWidget {
  const OutboxScreen({super.key, required this.services});

  final AppServices services;

  @override
  State<OutboxScreen> createState() => _OutboxScreenState();
}

class _OutboxScreenState extends State<OutboxScreen> {
  List<OutboxPackageInfo> _packages = const [];
  bool _sending = false;
  String _summary = '';
  String? _lastReturnLine;
  String? _packetId;

  AppServices get s => widget.services;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final packets = await s.db
        .packetRows(date: DateTime.now().toIso8601String().substring(0, 10));
    _packetId = packets.isEmpty ? null : packets.last['packet_id'] as String;
    final packages = await s.outbox.listPackages();
    final summary =
        _packetId == null ? '' : await s.outbox.headerSummary(_packetId!);
    if (mounted) {
      setState(() {
        _packages = packages;
        _summary = summary;
      });
    }
  }

  /// Pre-send preview: list exactly what sending would return, using
  /// the same readiness rule prepareReturn uses, and ask before
  /// anything is assembled or exported. Returns true only when the
  /// user taps Send.
  Future<bool> _showSendPreview(String packetId) async {
    final packetNotes = await s.db.notesForPacket(packetId);
    final ready = <NoteMeta>[];
    final waiting = <NoteMeta>[];
    for (final note in packetNotes) {
      if (note.status == 'superseded') continue;
      if (note.noteType == 'voice' &&
          note.transcriptionStatus != 'done') {
        waiting.add(note);
      } else {
        ready.add(note);
      }
    }
    final readyLines = <String>[];
    for (final note in ready) {
      final text = note.noteType == 'text'
          ? await s.notes.typedNoteText(packetId, note.noteId)
          : await s.notes.finalTranscriptBody(packetId, note.noteId);
      final preview =
          (text ?? '').trim().replaceAll(RegExp(r'\s+'), ' ');
      final shown = preview.length > 40
          ? '${preview.substring(0, 40)}…'
          : preview;
      readyLines.add(shown.isEmpty
          ? '${note.kind} — ${note.noteType == 'text' ? 'typed note' : 'voice note'}'
          : '${note.kind} — $shown');
    }
    var annotatedPages = 0;
    final manifest = await s.db.manifestOf(packetId);
    if (manifest != null) {
      for (final item in manifest.items) {
        annotatedPages +=
            await s.annotations.annotatedPages(packetId, item.itemId);
      }
    }
    final summary = await s.outbox.headerSummary(packetId);
    final packages = await s.outbox.listPackages();
    final assembledSizeBytes = packages
        .where((pkg) => pkg.packetId == packetId)
        .fold<int>(0, (sum, pkg) => sum + pkg.sizeBytes);
    // Already-assembled ready packages are something to send too: a
    // prepared return whose notes have since been superseded must still
    // be re-sendable (v1.9.23 review fix).
    final readyPackageCount = packages
        .where((pkg) =>
            pkg.packetId == packetId &&
            pkg.status == 'ready' &&
            pkg.valid)
        .length;
    final nothingToSend = ready.isEmpty &&
        annotatedPages == 0 &&
        readyPackageCount == 0;
    if (!mounted) return false;
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Send returns to PC'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (summary.isNotEmpty) Text(summary),
              const SizedBox(height: 8),
              if (nothingToSend) ...[
                const Text('Nothing to send.'),
              ] else ...[
                Text('Notes going back (${ready.length}):'),
                for (final line in readyLines) Text(line),
                if (ready.isEmpty && readyPackageCount > 0)
                  Text('$readyPackageCount package(s) already assembled '
                      'and ready to send.'),
                const SizedBox(height: 8),
                Text('Annotated pages: $annotatedPages'),
                Text('Size of packages already assembled: '
                    '${(assembledSizeBytes / 1024).toStringAsFixed(1)} KB '
                    '(new notes will add to it).'),
              ],
              if (waiting.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text('Held back (${waiting.length}):'),
                for (final note in waiting)
                  Text('${note.kind} — still transcribing — will go in '
                      'the next return'),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          if (!nothingToSend)
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Send'),
            ),
        ],
      ),
    );
    return result ?? false;
  }

  /// Send returns to PC (spec 6.9/4.6): assemble the return, then get
  /// it to the PC.
  ///
  /// - SAF OneDrive source: upload every ready, valid package into
  ///   `In/<package>/` in the granted OneDrive tree, plus the `_state`
  ///   and `_annotated` trees, and only after *every* write verifies,
  ///   mark the packages sent. Any failure marks nothing — the whole
  ///   step retries cleanly.
  /// - Local source: packages wait in Outbox/ for manual pickup,
  ///   as before — the line tells the user what to do.
  Future<void> _syncReturn() async {
    // Same double-tap guard as Home's sync (v1.9.9): a second send
    // while one runs stacks uploads and freezes the app.
    if (_sending) return;
    setState(() => _sending = true);
    try {
    final packetId = _packetId;
    if (packetId == null) return;
    if (!await _showSendPreview(packetId)) return;
    DebugLog.instance.verbose('outbox', 'send returns for $packetId');
    final result = await s.outbox.prepareReturn(packetId);
    final waiting =
        result.waitingLine.isNotEmpty ? ' ${result.waitingLine}' : '';
    if (s.syncSource is SafOneDriveSource) {
      try {
        final packages = await s.outbox.listPackages();
        final ready = packages
            .where((pkg) => pkg.valid && pkg.status == 'ready')
            .toList();
        if (ready.isEmpty) {
          setState(() => _lastReturnLine =
              'Nothing new to send — no ready return packages.$waiting');
          return;
        }
        final source = s.syncSource;
        // Phase 1: upload everything; any failure aborts here.
        for (final pkg in ready) {
          await source.exportReturn(
              Directory('${s.store.outbox.path}/${pkg.name}'),
              'In/${pkg.name}');
        }
        final stateDir = Directory('${s.store.outbox.path}/_state');
        if (await stateDir.exists()) {
          await source.exportReturn(stateDir, 'In/_state');
        }
        final annotatedDir = Directory('${s.store.outbox.path}/_annotated');
        if (await annotatedDir.exists()) {
          await source.exportReturn(annotatedDir, 'In/_annotated');
        }
        // Phase 2: everything landed — now mark sent.
        for (final pkg in ready) {
          await s.db.setOutboxStatus(pkg.name, 'sent');
        }
        await s.db.logSync('returns uploaded to OneDrive In/ (SAF): '
            '${ready.map((e) => e.name).join(', ')}');
        setState(() => _lastReturnLine =
            'Sent ${ready.length} return package(s) to the PC — they '
            'arrive when OneDrive syncs.$waiting');
      } on SyncSourceException catch (e) {
        // Nothing was marked sent — retry is safe.
        setState(() => _lastReturnLine =
            'Could not send returns: ${e.message} Nothing was marked '
            'sent.$waiting');
      }
    } else {
      // No OneDrive grant: save the ready returns as one zip in
      // Downloads (v1.9.10), then the user uploads that one file into
      // TabletPacket/In/ in the browser. Packages stay 'ready' — the
      // PC confirms by filing them, exactly like the old manual flow.
      try {
        final packages = await s.outbox.listPackages();
        final ready = packages
            .where((pkg) => pkg.valid && pkg.status == 'ready')
            .toList();
        if (ready.isEmpty) {
          setState(() => _lastReturnLine =
              'Nothing new to send — no ready return packages.$waiting');
          return;
        }
        final zipName = '${packetId}_return.zip';
        final staging =
            Directory(p.join(s.documentsDir.path, 'ReturnStaging'));
        final zipFile = await buildReturnZip(
          packageDirs: ready
              .map((pkg) =>
                  Directory('${s.store.outbox.path}/${pkg.name}'))
              .toList(),
          stateDir: Directory('${s.store.outbox.path}/_state'),
          annotatedDir: Directory('${s.store.outbox.path}/_annotated'),
          stagingDir: staging,
          zipName: zipName,
        );
        final uri = await s.saf.createDocument(zipName);
        if (uri == null) {
          setState(() => _lastReturnLine =
              'Save cancelled — nothing sent.$waiting');
          return;
        }
        final written = await s.saf.writeDocument(uri, zipFile.path);
        DebugLog.instance.verbose('outbox',
            'saved $zipName to Downloads ($written bytes)');
        await s.db.logSync('returns saved to Downloads: $zipName '
            '(${ready.map((e) => e.name).join(', ')})');
        setState(() => _lastReturnLine =
            'Saved $zipName to Downloads — upload it into '
            'TabletPacket/In/ in OneDrive (browser or OneDrive app). '
            'The PC files it when it arrives.$waiting');
      } on SafException catch (e) {
        setState(() => _lastReturnLine =
            'Could not save returns: ${e.message} Nothing was marked '
            'sent.$waiting');
      }
    }
    await _load();
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Outbox'),
        actions: [
          IconButton(
            icon: const Icon(Icons.help_outline),
            tooltip: 'How Packet works',
            onPressed: () => showHowItWorks(context),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Finished work waiting to go back to your PC, grouped by '
            'packet so you can see which packet each return belongs to. '
            'Nothing leaves this tablet until you tap Send returns to PC '
            'below — that sends everything marked Ready. In the OneDrive '
            'folder these land in In/ — the PC\'s name for returns '
            'coming in.',
            style: TextStyle(fontSize: 14, color: Colors.black87),
          ),
          const SizedBox(height: 8),
          if (_summary.isNotEmpty)
            Text('$_summary — Ready.',
                style: const TextStyle(fontSize: 16)),
          const SizedBox(height: 8),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.black,
              foregroundColor: Colors.white,
              minimumSize: const Size(0, 52),
            ),
            onPressed:
                _packetId == null || _sending ? null : _syncReturn,
            child: Text(_sending ? 'Sending…' : 'Send returns to PC'),
          ),
          if (_lastReturnLine != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_lastReturnLine!,
                  style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
          const SectionHeading('Packages'),
          const Text(
            'Long-press a package for more: Mark sent, Mark confirmed, '
            'or Share via Outlook.',
            style: TextStyle(fontSize: 12, color: Colors.black54),
          ),
          if (_packages.isEmpty) const Text('No return packages yet.'),
          for (final entry in _groupedPackages.entries) ...[
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('Packet ${entry.key}',
                  style: const TextStyle(
                      fontWeight: FontWeight.bold, fontSize: 15)),
            ),
            Text(_groupLine(entry.value),
                style: const TextStyle(fontSize: 12, color: Colors.black54)),
            for (final pkg in entry.value)
              Card(
                elevation: 0,
                shape: RoundedRectangleBorder(
                    side: const BorderSide(color: Colors.black),
                    borderRadius: BorderRadius.circular(6)),
                child: ListTile(
                  title: Text(pkg.name),
                  subtitle: Text(
                    '${pkg.kind} · ${(pkg.sizeBytes / 1024).toStringAsFixed(1)} KB'
                    '${pkg.valid ? '' : ' · INVALID: ${pkg.problem}'}',
                  ),
                  trailing: StatusPill(label: pkg.status),
                  onLongPress: pkg.valid
                      ? () => _packageMenu(pkg)
                      : null,
                ),
              ),
          ],
          const SizedBox(height: 12),
          const Text(
            'Packages stay on the tablet after a return until the next '
            'packet confirms ingest, or you purge the archive in Settings. '
            'Returns are text only — audio never leaves this tablet.',
          ),
        ],
      ),
    );
  }

  /// Packages grouped by the packet they belong to, newest packet
  /// first — so "which packet am I sending back" is visible, not
  /// something to work out from folder names.
  Map<String, List<OutboxPackageInfo>> get _groupedPackages {
    final groups = <String, List<OutboxPackageInfo>>{};
    for (final pkg in _packages) {
      (groups[pkg.packetId ?? 'Unknown packet'] ??= []).add(pkg);
    }
    final keys = groups.keys.toList()..sort((a, b) => b.compareTo(a));
    return {for (final k in keys) k: groups[k]!};
  }

  String _groupLine(List<OutboxPackageInfo> pkgs) {
    final ready =
        pkgs.where((p) => p.valid && p.status == 'ready').length;
    final sent = pkgs
        .where((p) => p.status == 'sent' || p.status == 'confirmed')
        .length;
    if (ready > 0 && sent > 0) return '$ready ready to send · $sent sent';
    if (ready > 0) return '$ready ready to send';
    if (sent > 0) return 'All sent';
    return '${pkgs.length} package(s)';
  }

  Future<void> _packageMenu(OutboxPackageInfo pkg) async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: const Text('Mark sent'),
              onTap: () async {
                await s.db.setOutboxStatus(pkg.name, 'sent');
                if (context.mounted) Navigator.pop(context);
                await _load();
              },
            ),
            ListTile(
              title: const Text('Mark confirmed (USB return)'),
              onTap: () async {
                await s.outbox.markConfirmedManually(pkg.name);
                if (context.mounted) Navigator.pop(context);
                await _load();
              },
            ),
            ListTile(
              title: const Text('Share via Outlook (zip)'),
              subtitle: const Text(
                  'Subject tag: [TABLET RETURN] — text only, as always.'),
              onTap: () async {
                final zip = await s.outbox.exportPackageZip(pkg.name);
                await s.device.shareFile(
                    zip.path, '[TABLET RETURN] ${pkg.name}');
                if (context.mounted) Navigator.pop(context);
              },
            ),
          ],
        ),
      ),
    );
  }
}
