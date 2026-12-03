import 'dart:convert';
import 'dart:io';

import '../core/checksums.dart';
import '../core/debug_log.dart';
import '../models/manifest.dart';
import '../storage/packet_store.dart';

enum PacketCandidateKind {
  /// Not imported yet.
  fresh,

  /// Same packet_id, identical manifest — import changes nothing (6.10).
  alreadyImported,

  /// Same packet_id, different content — import as a revision, keep both.
  revision,

  /// Manifest unreadable or missing.
  malformed,
}

class FileVerification {
  const FileVerification(this.relPath, this.ok, this.problem);
  final String relPath;
  final bool ok;
  final String? problem;
}

class PacketCandidate {
  const PacketCandidate({
    required this.dir,
    required this.kind,
    this.manifest,
    this.fileChecks = const [],
  });

  final Directory dir;
  final PacketCandidateKind kind;
  final Manifest? manifest;
  final List<FileVerification> fileChecks;

  String get packetId =>
      manifest?.packetId ?? dir.path.split(Platform.pathSeparator).last;

  /// Files that verified — a packet is importable once its files verify;
  /// one bad file never blocks the rest (spec 4.6, 6.10).
  int get verifiedFiles => fileChecks.where((c) => c.ok).length;
  List<FileVerification> get failedFiles =>
      fileChecks.where((c) => !c.ok).toList();
}

/// Scans Inbox/ for packet folders and verifies every file the manifest
/// names against its SHA-256 (spec 4.6: resumable, per-file verified,
/// explicit — no silent background behaviour anywhere in sync).
class InboxScanner {
  InboxScanner(this.store);

  final PacketStore store;

  Future<List<PacketCandidate>> scan(
      Future<bool> Function(String packetId) isImported,
      Future<String?> Function(String packetId) storedManifestJson) async {
    final out = <PacketCandidate>[];
    if (!await store.inbox.exists()) {
      DebugLog.instance.log(
          'sync', 'scan: Inbox does not exist (${store.inbox.path})');
      return out;
    }
    await for (final entity in store.inbox.list()) {
      if (entity is! Directory) continue;
      final manifestFile = File('${entity.path}/manifest.json');
      if (!await manifestFile.exists()) {
        out.add(PacketCandidate(
            dir: entity, kind: PacketCandidateKind.malformed));
        continue;
      }
      try {
        final raw = await manifestFile.readAsString();
        final manifest =
            Manifest.fromJson(jsonDecode(raw) as Map<String, dynamic>);
        final checks = await _verify(entity, manifest);
        var kind = PacketCandidateKind.fresh;
        if (await isImported(manifest.packetId)) {
          final stored = await storedManifestJson(manifest.packetId);
          kind = stored == raw
              ? PacketCandidateKind.alreadyImported
              : PacketCandidateKind.revision;
        }
        out.add(PacketCandidate(
            dir: entity, kind: kind, manifest: manifest, fileChecks: checks));
      } on FormatException {
        out.add(PacketCandidate(
            dir: entity, kind: PacketCandidateKind.malformed));
      }
    }
    out.sort((a, b) => a.packetId.compareTo(b.packetId));
    DebugLog.instance.log('sync',
        'scan: Inbox ${store.inbox.path} -> ${out.length} candidate(s): '
        '${out.map((c) => '${c.packetId}:${c.kind.name}').join(', ')}');
    return out;
  }

  /// Verify an arbitrary packet folder (e.g. a SAF staging folder that
  /// is not inside Inbox/) against its manifest — the same per-file
  /// SHA-256 rules as an Inbox scan.
  Future<List<FileVerification>> verifyFolder(
          Directory dir, Manifest manifest) =>
      _verify(dir, manifest);

  Future<List<FileVerification>> _verify(
      Directory dir, Manifest manifest) async {
    final checks = <FileVerification>[];
    Future<void> check(String rel, String? expected) async {
      final file = File('${dir.path}/$rel');
      if (!await file.exists()) {
        checks.add(FileVerification(rel, false, 'missing'));
        return;
      }
      if (expected == null) {
        checks.add(FileVerification(rel, true, null));
        return;
      }
      final actual = await sha256File(file);
      checks.add(FileVerification(
          rel, actual == expected, actual == expected ? null : 'checksum mismatch'));
    }

    await check('packet.pdf', manifest.packetPdfSha256);
    for (final item in manifest.items) {
      await check(item.file, item.sha256);
      await check(item.textExtractFile, item.textExtractSha256);
      for (final image in item.pageImages) {
        await check(image.file, image.sha256);
      }
    }
    return checks;
  }
}
