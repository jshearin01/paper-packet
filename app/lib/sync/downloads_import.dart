import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import '../core/debug_log.dart';
import '../models/manifest.dart';
import '../storage/packet_store.dart';
import 'sync_source.dart';

/// A downloaded packet the app cannot use, in plain words.
class DownloadsImportException implements Exception {
  const DownloadsImportException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Import a packet from a zip file the user downloaded in the browser
/// (spec 4.1, v1.9.10) — the flow for tablets where OneDrive never
/// appears in the system file picker, so the SAF one-tap sync cannot
/// run.
///
/// Accepted file: the whole packet folder downloaded from onedrive.com
/// (one top-level folder wrapping manifest.json, packet_bundle.zip and
/// the rest), or a zip whose root holds manifest.json. A bare
/// packet_bundle.zip is refused with a plain message — it carries no
/// manifest, so the app cannot tell which packet it is or verify it.
///
/// The extra folder OneDrive wraps the download in is stripped
/// automatically (the "move everything up one level" step the user
/// used to do by hand in Files). The bundle inside is verified exactly
/// like the SAF import ([importVerifiedBundle]): size + SHA-256
/// against the manifest before unzipping, `..` entries refused, every
/// staged file SHA-256-checked. A failed import leaves no partial
/// folder behind.
class DownloadsImport {
  /// Unzip [pickedZip] into a staged folder under [stagingDir] and
  /// return the packet id. The caller moves the staged folder into
  /// the Inbox (see `moveDirectory`) and selects the packet.
  static Future<String> importPickedZip({
    required PacketStore store,
    required File pickedZip,
    required Directory stagingDir,
  }) async {
    final size = await pickedZip.length();
    DebugLog.instance.verbose(
        'import', 'picked ${pickedZip.path} ($size bytes)');
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(await pickedZip.readAsBytes());
    } catch (_) {
      throw const DownloadsImportException('That file is not a readable '
          'zip file. Download the packet folder from OneDrive and pick '
          'that download.');
    }
    // Normalise entry names and strip the single top-level folder
    // OneDrive wraps a folder download in, when present.
    final names = archive.files
        .map((f) => f.name.replaceAll('\\', '/'))
        .where((n) => n.isNotEmpty && !n.endsWith('/'))
        .toList();
    final prefix = _wrapperPrefix(names);
    String strip(String name) =>
        prefix.isEmpty ? name : name.substring(prefix.length);
    ArchiveFile? manifestEntry;
    ArchiveFile? bundleEntry;
    for (final file in archive.files) {
      final rel = strip(file.name.replaceAll('\\', '/'));
      if (rel.isEmpty || rel.endsWith('/')) continue;
      if (rel.split('/').contains('..')) {
        throw DownloadsImportException(
            'That zip contains an entry that escapes its folder: $rel');
      }
      if (rel == 'manifest.json') manifestEntry = file;
      if (rel == SafOneDriveSource.bundleFileName) bundleEntry = file;
    }
    if (manifestEntry == null) {
      throw const DownloadsImportException('That file has no manifest — '
          'it is probably just the packet bundle on its own, which does '
          'not say which packet it is. In the browser, download the '
          'whole packet folder instead and pick that download.');
    }
    final Manifest manifest;
    try {
      manifest = Manifest.fromJson(jsonDecode(
          utf8.decode(manifestEntry.content as List<int>))
          as Map<String, dynamic>);
    } catch (_) {
      throw const DownloadsImportException(
          'That file has a manifest the app cannot read. Download the '
          'packet folder again from OneDrive and pick that download.');
    }
    final packetId = manifest.packetId;
    DebugLog.instance.verbose(
        'import', 'manifest parsed: $packetId (bundle: ${manifest.bundle != null})');
    final dest = Directory(p.join(stagingDir.path, packetId));
    if (await dest.exists()) await dest.delete(recursive: true);
    await dest.create(recursive: true);
    try {
      if (bundleEntry != null) {
        // Preferred path: the verified bundle, exactly like SAF.
        final bundleFile =
            File(p.join(stagingDir.path, '$packetId.bundle.zip'));
        await bundleFile.writeAsBytes(bundleEntry.content as List<int>);
        final manifestFile =
            File(p.join(stagingDir.path, '$packetId.manifest.json'));
        await manifestFile
            .writeAsBytes(manifestEntry.content as List<int>);
        try {
          await importVerifiedBundle(
              store: store,
              bundleFile: bundleFile,
              manifestFile: manifestFile,
              manifest: manifest,
              dest: dest);
        } finally {
          if (await bundleFile.exists()) await bundleFile.delete();
          if (await manifestFile.exists()) await manifestFile.delete();
        }
      } else {
        // No bundle inside (an older or hand-made folder zip): import
        // the tree itself, then verify it the same way.
        for (final file in archive.files) {
          final rel = strip(file.name.replaceAll('\\', '/'));
          if (rel.isEmpty || rel.endsWith('/') || !file.isFile) continue;
          final out = File(p.join(dest.path, rel));
          await out.parent.create(recursive: true);
          await out.writeAsBytes(file.content as List<int>);
        }
        await verifyStagedFolder(store, dest, packetId, manifest: manifest);
      }
    } catch (e) {
      if (await dest.exists()) await dest.delete(recursive: true);
      rethrow;
    }
    DebugLog.instance.log('import', 'imported $packetId from download');
    return packetId;
  }

  /// The one top-level folder a folder-download zip wraps everything
  /// in (e.g. `2026-11-01_p1/`), or '' when the zip is already flat.
  /// Only unwraps when manifest.json sits under that folder — a zip
  /// of loose files that happen to share a first segment is not
  /// rewritten.
  static String _wrapperPrefix(List<String> names) {
    final firsts = names.map((n) => n.split('/').first).toSet();
    if (firsts.length != 1) return '';
    final prefix = firsts.first;
    if (names.any((n) => n == '$prefix/manifest.json')) return '$prefix/';
    return '';
  }
}
