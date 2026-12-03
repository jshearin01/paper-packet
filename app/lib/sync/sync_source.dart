import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import '../core/checksums.dart';
import '../models/manifest.dart';
import '../storage/packet_store.dart';
import 'inbox_scanner.dart';
import 'saf_channel.dart';

/// A sync failure the user must see. Thrown by sync sources; callers
/// surface [message] and leave local state untouched (nothing marked
/// sent, no half-staged packet kept) — spec 4.6.
class SyncSourceException implements Exception {
  const SyncSourceException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Where packets come from and returns go (spec 4). The app stays
/// transport-dumb below this line: a source stages packet folders into
/// the local `Inbox/` for the one existing import pipeline
/// (InboxScanner + SyncEngine), and exports the return packages that
/// OutboxManager assembled in the local `Outbox/`.
///
/// HARD RULE (spec 2.6) is preserved by construction: export only ever
/// receives directories that NoteStore/OutboxManager assembled, which
/// are text-only. Nothing here — or anywhere — reads LocalAudio/.
abstract class SyncSource {
  /// 'local' | 'saf_onedrive' (matches the SYNC_SOURCE config key).
  String get kind;

  /// Packet ids available at the source, sorted.
  Future<List<String>> listRemotePackets();

  /// Stage one packet into [stagingDir] and return its folder, fully
  /// verified (manifest present; every manifest file SHA-256-checked).
  /// Throws SyncSourceException on any failure, leaving no partial
  /// folder behind.
  Future<Directory> importPacket(String packetId, Directory stagingDir);

  /// Copy one assembled return package directory to [remoteRelDir] at
  /// the source ('/'-separated). Verifies every file landed; throws
  /// SyncSourceException otherwise. Marking the package "sent" is the
  /// caller's job, and only after this returns normally.
  Future<void> exportReturn(Directory packageDir, String remoteRelDir);
}

/// The original behaviour (spec 4.1/4.2 as built): the local
/// `TabletPacket/` tree IS the transport drop point. Packets arrive in
/// `Inbox/` by whatever manual means (Files app copy, USB where the
/// employer's DLP allows it); returns wait in `Outbox/` for manual
/// pickup. Kept as the offline/test fallback and for pre-SAF setups.
class LocalFolderSource implements SyncSource {
  LocalFolderSource(this.store);

  final PacketStore store;

  @override
  String get kind => 'local';

  @override
  Future<List<String>> listRemotePackets() async {
    final ids = <String>[];
    if (!await store.inbox.exists()) return ids;
    await for (final entity in store.inbox.list()) {
      if (entity is Directory &&
          await File(p.join(entity.path, 'manifest.json')).exists()) {
        ids.add(p.basename(entity.path));
      }
    }
    ids.sort();
    return ids;
  }

  @override
  Future<Directory> importPacket(
      String packetId, Directory stagingDir) async {
    // Already in place: in local mode the Inbox folder is the staging.
    return store.inboxPacketDir(packetId);
  }

  @override
  Future<void> exportReturn(Directory packageDir, String remoteRelDir) async {
    // Already at the destination: Outbox/ is the pickup point and the
    // transport out is manual. Nothing to copy, nothing to verify.
  }
}

/// One-tap OneDrive import/export through the OneDrive app's storage
/// provider (spec 4.1, SAF source; replaces the manual Files-app copy).
///
/// Remote layout inside the granted tree (the `TabletPacket` folder in
/// OneDrive that the user picks once):
///
///   Out/<packet_id>/                packets, written by the PC
///   Out/<packet_id>/manifest.json   read first — it carries the
///                                   bundle's expected SHA-256
///   Out/<packet_id>/packet_bundle.zip  one ZIP of the packet, when
///                                   present (preferred path)
///   In/<package folder>/            return packages land here
///
/// The OneDrive app uploads/downloads in the background under the
/// user's work sign-in; USB is not involved (and is DLP-blocked for
/// this user anyway).
class SafOneDriveSource implements SyncSource {
  SafOneDriveSource(this.channel, this.treeUri, this.store);

  final SafChannel channel;
  final String treeUri;
  final PacketStore store;

  static const bundleFileName = 'packet_bundle.zip';

  @override
  String get kind => 'saf_onedrive';

  @override
  Future<List<String>> listRemotePackets() async {
    final List<SafEntry> children;
    try {
      children = await channel.listChildren(treeUri, 'Out');
    } on SafException catch (e) {
      throw SyncSourceException('OneDrive listing failed — ${e.message}');
    }
    final ids = children.where((c) => c.isDirectory).map((c) => c.name).toList()
      ..sort();
    return ids;
  }

  @override
  Future<Directory> importPacket(String packetId, Directory stagingDir) async {
    final dest = Directory(p.join(stagingDir.path, packetId));
    if (await dest.exists()) await dest.delete(recursive: true);
    await dest.create(recursive: true);
    final remoteDir = 'Out/$packetId';
    try {
      final children = await channel.listChildren(treeUri, remoteDir);
      final hasBundle = children
          .any((c) => !c.isDirectory && c.name == bundleFileName);
      if (hasBundle) {
        await _importFromBundle(packetId, remoteDir, stagingDir, dest);
      } else {
        await _downloadTree(remoteDir, dest);
        await _verifyStaged(dest, packetId);
      }
    } on SyncSourceException {
      await _discard(dest);
      rethrow;
    } on SafException catch (e) {
      await _discard(dest);
      throw SyncSourceException(
          'OneDrive download of $packetId failed — ${e.message}');
    } on FileSystemException catch (e) {
      await _discard(dest);
      throw SyncSourceException(
          'Staging $packetId failed — ${e.message}');
    }
    return dest;
  }

  /// Preferred path: manifest.json first (it carries the bundle's
  /// expected SHA-256), then the bundle — verified BEFORE unzipping —
  /// then every file verified against the manifest.
  Future<void> _importFromBundle(String packetId, String remoteDir,
      Directory stagingDir, Directory dest) async {
    final scratchManifest =
        File(p.join(stagingDir.path, '$packetId.manifest.json'));
    final scratchZip = File(p.join(stagingDir.path, '$packetId.bundle.zip'));
    try {
      await channel.readFile(
          treeUri, '$remoteDir/manifest.json', scratchManifest.path);
      final Manifest manifest;
      try {
        manifest = Manifest.fromJson(
            jsonDecode(await scratchManifest.readAsString())
                as Map<String, dynamic>);
      } catch (_) {
        throw SyncSourceException(
            'Packet $packetId: manifest.json in OneDrive is unreadable.');
      }
      final bundle = manifest.bundle;
      if (bundle == null) {
        throw SyncSourceException('Packet $packetId: $bundleFileName is '
            'present but the manifest has no bundle entry — refusing to '
            'trust the bundle.');
      }
      final read = await channel.readFile(
          treeUri, '$remoteDir/${bundle.file}', scratchZip.path);
      if (read != bundle.bytes) {
        throw SyncSourceException('Packet $packetId: bundle size '
            'mismatch ($read of ${bundle.bytes} bytes) — download '
            'incomplete, nothing imported.');
      }
      // Shared with the Downloads import (v1.9.10): same size/SHA
      // checks, same unzip, same staged verification.
      await importVerifiedBundle(
          store: store,
          bundleFile: scratchZip,
          manifestFile: scratchManifest,
          manifest: manifest,
          dest: dest);
    } finally {
      if (await scratchZip.exists()) await scratchZip.delete();
      if (await scratchManifest.exists()) await scratchManifest.delete();
    }
  }

  /// Fallback path for a packet folder with no bundle: walk the
  /// provider tree file by file into staging, then verify identically.
  Future<void> _downloadTree(String remoteRel, Directory localDir) async {
    await localDir.create(recursive: true);
    final children = await channel.listChildren(treeUri, remoteRel);
    for (final child in children) {
      final childRemote = '$remoteRel/${child.name}';
      if (child.isDirectory) {
        await _downloadTree(
            childRemote, Directory(p.join(localDir.path, child.name)));
      } else {
        await channel.readFile(
            treeUri, childRemote, p.join(localDir.path, child.name));
      }
    }
  }

  Future<void> _verifyStaged(Directory dest, String packetId,
          {Manifest? manifest}) async =>
      verifyStagedFolder(store, dest, packetId, manifest: manifest);

  @override
  Future<void> exportReturn(Directory packageDir, String remoteRelDir) async {
    final files = <File>[];
    await for (final entity
        in packageDir.list(recursive: true, followLinks: false)) {
      if (entity is File) files.add(entity);
    }
    files.sort((a, b) => a.path.compareTo(b.path));
    try {
      for (final file in files) {
        final rel = p
            .relative(file.path, from: packageDir.path)
            .replaceAll('\\', '/');
        final written =
            await channel.writeFile(treeUri, '$remoteRelDir/$rel', file.path);
        final expected = await file.length();
        if (written != expected) {
          throw SyncSourceException('OneDrive write of $rel landed '
              '$written of $expected bytes — package not sent.');
        }
      }
      if (!await channel.exists(treeUri, remoteRelDir)) {
        throw SyncSourceException(
            'OneDrive export target $remoteRelDir missing after write.');
      }
    } on SafException catch (e) {
      throw SyncSourceException('OneDrive upload failed — ${e.message}');
    }
  }

  Future<void> _discard(Directory dest) async {
    if (await dest.exists()) await dest.delete(recursive: true);
  }
}

/// Move a staged packet folder into place (rename, with a copy fallback
/// across filesystems). Used by AppServices to hand a SAF-staged folder
/// to the local Inbox the existing import pipeline reads.
Future<void> moveDirectory(Directory src, Directory dest) async {
  if (await dest.exists()) await dest.delete(recursive: true);
  await dest.parent.create(recursive: true);
  try {
    await src.rename(dest.path);
    return;
  } on FileSystemException {
    // Different filesystems (app storage → shared storage): copy, then
    // remove the staging copy.
  }
  await dest.create(recursive: true);
  await for (final entity in src.list(recursive: true, followLinks: false)) {
    final rel = p.relative(entity.path, from: src.path);
    if (entity is Directory) {
      await Directory(p.join(dest.path, rel)).create(recursive: true);
    } else if (entity is File) {
      final target = File(p.join(dest.path, rel));
      await target.parent.create(recursive: true);
      await entity.copy(target.path);
    }
  }
  await src.delete(recursive: true);
}

/// Verify a staged packet folder against its manifest: manifest.json
/// present and readable, every manifest file SHA-256-checked
/// (InboxScanner). Shared by the SAF import and the Downloads import
/// (v1.9.10) — one verification, two ways in.
Future<void> verifyStagedFolder(PacketStore store, Directory dest,
    String packetId,
    {Manifest? manifest}) async {
  final manifestFile = File(p.join(dest.path, 'manifest.json'));
  if (!await manifestFile.exists()) {
    throw SyncSourceException(
        'Packet $packetId: no manifest.json after download.');
  }
  final Manifest parsed;
  try {
    parsed = manifest ??
        Manifest.fromJson(jsonDecode(await manifestFile.readAsString())
            as Map<String, dynamic>);
  } catch (_) {
    throw SyncSourceException(
        'Packet $packetId: manifest.json unreadable after download.');
  }
  final checks = await InboxScanner(store).verifyFolder(dest, parsed);
  final bad = checks.where((c) => !c.ok).toList();
  if (bad.isNotEmpty) {
    throw SyncSourceException('Packet $packetId failed verification '
        '(${bad.map((c) => c.relPath).join(', ')}) — nothing imported.');
  }
}

/// Unzip a verified bundle into [dest] and verify the staged folder.
/// The bundle's size and SHA-256 are checked against the manifest
/// BEFORE anything is unzipped; entries escaping the folder (`..`)
/// are refused. Shared by the SAF import and the Downloads import.
Future<void> importVerifiedBundle(
    {required PacketStore store,
    required File bundleFile,
    required File manifestFile,
    required Manifest manifest,
    required Directory dest}) async {
  final packetId = manifest.packetId;
  final bundle = manifest.bundle;
  if (bundle == null) {
    throw SyncSourceException('Packet $packetId: the manifest has no '
        'bundle entry — refusing to trust the bundle.');
  }
  final bytes = await bundleFile.length();
  if (bytes != bundle.bytes) {
    throw SyncSourceException('Packet $packetId: bundle size mismatch '
        '($bytes of ${bundle.bytes} bytes) — download incomplete, '
        'nothing imported.');
  }
  final sha = await sha256File(bundleFile);
  if (sha != bundle.sha256) {
    throw SyncSourceException('Packet $packetId: bundle checksum '
        'mismatch — download corrupted, nothing imported.');
  }
  final archive = ZipDecoder().decodeBytes(await bundleFile.readAsBytes());
  for (final file in archive.files) {
    final rel = file.name.replaceAll('\\', '/');
    if (rel.split('/').contains('..')) {
      throw SyncSourceException(
          'Packet $packetId: bundle entry escapes the folder: $rel');
    }
    if (!file.isFile) continue;
    final out = File(p.join(dest.path, rel));
    await out.parent.create(recursive: true);
    await out.writeAsBytes(file.content as List<int>);
  }
  await manifestFile.copy(p.join(dest.path, 'manifest.json'));
  await verifyStagedFolder(store, dest, packetId, manifest: manifest);
}
