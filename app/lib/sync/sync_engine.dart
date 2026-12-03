import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/checksums.dart';
import '../search/search_index.dart';
import '../storage/app_database.dart';
import '../storage/packet_store.dart';
import 'inbox_scanner.dart';

class FileProgress {
  const FileProgress(this.relPath, this.index, this.total, this.state);
  final String relPath;
  final int index;
  final int total;

  /// copied | resumed (already present + verified) | failed
  final String state;
}

class ImportResult {
  const ImportResult({
    required this.packetId,
    required this.itemsImported,
    required this.pagesImported,
    required this.failedItems,
    required this.revision,
  });

  final String packetId;
  final int itemsImported;
  final int pagesImported;

  /// Items whose files failed verification — flagged on Home as
  /// "Failed to import — re-sync this item" (spec 6.10). One bad file
  /// never blocks the rest of the packet.
  final List<String> failedItems;
  final bool revision;

  String get summaryLine =>
      'Packet ${packetId.split('_').last}: $itemsImported items, '
      '$pagesImported pages.';
}

/// Imports packets from Inbox/ into Working/ with per-file, resumable,
/// checksum-verified copies (spec 4.6). This is the ONLY import path and
/// it runs only when the user taps SYNC (spec 5.5, AT-14: no background
/// sync exists in this codebase).
class SyncEngine {
  SyncEngine(this.store, this.db, this.searchIndex);

  final PacketStore store;
  final PacketDatabase db;
  final SearchIndex searchIndex;

  Future<List<PacketCandidate>> scanInbox() {
    final scanner = InboxScanner(store);
    return scanner.scan(
      (id) => db.packetExists(id),
      (id) async {
        final manifest = await db.manifestOf(id);
        return manifest == null ? null : jsonEncode(manifest.toJson());
      },
    );
  }

  /// Copy src->dest only if dest does not already verify; a `.part`
  /// staging file makes an interrupted copy resumable and never leaves a
  /// half file at the final path.
  Future<bool> _copyVerified(File src, File dest, String? expectedSha) async {
    if (await dest.exists() && expectedSha != null) {
      if (await sha256File(dest) == expectedSha) return true; // resumed
    }
    await dest.parent.create(recursive: true);
    final part = File('${dest.path}.part');
    await src.copy(part.path);
    if (expectedSha != null && await sha256File(part) != expectedSha) {
      await part.delete();
      return false;
    }
    await part.rename(dest.path);
    return true;
  }

  Future<ImportResult> importPacket(
    PacketCandidate candidate, {
    void Function(FileProgress)? onProgress,
  }) async {
    final manifest = candidate.manifest!;
    final packetId = manifest.packetId;
    final revision = candidate.kind == PacketCandidateKind.revision;

    if (revision) {
      // Keep the previous working copy; never silently overwrite state
      // or annotations (spec 6.10).
      final existing = store.workingPacketDir(packetId);
      if (await existing.exists()) {
        final stamp =
            DateTime.now().toIso8601String().replaceAll(':', '').split('.').first;
        await existing.rename(p.join(
            store.archivePackets.path, '$packetId-previous-$stamp'));
      }
    }

    final workDir = store.workingPacketDir(packetId);
    await workDir.create(recursive: true);
    await store.audioTmpDir(packetId).create(recursive: true);
    await store.annotationsDir(packetId).create(recursive: true);
    await store.notesDir(packetId).create(recursive: true);

    final okByRel = {
      for (final c in candidate.fileChecks) c.relPath: c.ok,
    };
    final filesToCopy = <(String, String?)>[
      ('packet.pdf', manifest.packetPdfSha256),
      for (final item in manifest.items) ...[
        (item.file, item.sha256),
        (item.textExtractFile, item.textExtractSha256),
        for (final img in item.pageImages) (img.file, img.sha256),
      ],
    ];
    var index = 0;
    final failedItems = <String>{};
    for (final (rel, sha) in filesToCopy) {
      index++;
      final src = File(p.join(candidate.dir.path, rel));
      final dest = File(p.join(workDir.path, rel));
      var ok = okByRel[rel] ?? false;
      if (ok) ok = await _copyVerified(src, dest, sha);
      onProgress?.call(FileProgress(rel, index, filesToCopy.length,
          ok ? 'copied' : 'failed'));
      if (!ok) {
        for (final item in manifest.items) {
          if (rel == item.file || rel == item.textExtractFile ||
              item.pageImages.any((i) => i.file == rel)) {
            failedItems.add(item.itemId);
          }
        }
      }
    }

    await db.insertPacket(manifest, packetId, revision: revision);
    if (failedItems.isNotEmpty) {
      for (final itemId in failedItems) {
        await db.updateItem(packetId, itemId, {'status': 'import_failed'});
      }
    }

    // Build the offline search index from the PC extracts (spec 6.11).
    for (final item in manifest.items) {
      if (failedItems.contains(item.itemId)) continue;
      final doc = await store.extractFor(packetId, item);
      if (!doc.noTextLayer) {
        await searchIndex.indexItemExtract(packetId, item.itemId, doc);
      }
    }

    // Forward-compatible acknowledgement hook (spec 6.9): if a later
    // manifest carries acknowledged_note_ids, the PC has confirmed
    // ingest — mark those packages Confirmed and archive them.
    final rawManifest =
        await File(p.join(candidate.dir.path, 'manifest.json')).readAsString();
    final raw = jsonDecode(rawManifest) as Map<String, dynamic>;
    final acks = (raw['acknowledged_note_ids'] as List?) ?? const [];
    for (final noteId in acks.whereType<String>()) {
      await _confirmPackage(noteId);
    }

    await db.logSync(
        'imported $packetId (${manifest.items.length} items, revision=$revision, '
        'failed=${failedItems.toList()})');
    return ImportResult(
      packetId: packetId,
      itemsImported: manifest.items.length - failedItems.length,
      pagesImported: manifest.items
          .where((i) => !failedItems.contains(i.itemId))
          .fold(0, (sum, i) => sum + i.pages),
      failedItems: failedItems.toList(),
      revision: revision,
    );
  }

  Future<void> _confirmPackage(String noteId) async {
    final packages = await db.outboxPackages();
    for (final pkg in packages) {
      if (pkg['note_id'] == noteId && pkg['status'] != 'confirmed') {
        await db.setOutboxStatus(pkg['package_name'] as String, 'confirmed');
        final dir = Directory(p.join(store.outbox.path, pkg['package_name'] as String));
        if (await dir.exists()) {
          final dest = Directory(p.join(
              store.archiveSentReturns.path, pkg['package_name'] as String));
          await dest.parent.create(recursive: true);
          await dir.rename(dest.path);
        }
      }
    }
  }
}
