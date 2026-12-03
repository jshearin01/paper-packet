import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/extract_parser.dart';
import '../models/manifest.dart';

/// The TabletPacket folder tree (spec 8.2). The app is transport-dumb
/// (spec 3.2): it reads `Inbox/` and writes `Outbox/`; how files arrive
/// and leave (OneDrive, USB, email) is not the app's business.
///
/// HARD RULE (spec 2.6): `LocalAudio/` is physically separate from
/// `Outbox/` and nothing in this class — or anywhere in the app — copies
/// from LocalAudio into Outbox. Return packages are assembled by
/// NoteStore from transcript text files only.
class PacketStore {
  PacketStore(this.root);

  final Directory root;

  Directory get inbox => Directory(p.join(root.path, 'Inbox'));
  Directory get working => Directory(p.join(root.path, 'Working'));
  Directory get outbox => Directory(p.join(root.path, 'Outbox'));
  Directory get localAudio => Directory(p.join(root.path, 'LocalAudio'));
  Directory get archivePackets =>
      Directory(p.join(root.path, 'Archive', 'Packets'));
  Directory get archiveSentReturns =>
      Directory(p.join(root.path, 'Archive', 'SentReturns'));

  Future<void> ensureLayout() async {
    for (final dir in [
      inbox, working, outbox, localAudio, archivePackets, archiveSentReturns
    ]) {
      await dir.create(recursive: true);
    }
  }

  /// First-run read/write self-test (spec 6.1): write, read back, delete.
  Future<bool> selfTest() async {
    try {
      await ensureLayout();
      final probe = File(p.join(root.path, '.packet-selftest'));
      await probe.writeAsString('packet');
      final ok = await probe.readAsString() == 'packet';
      await probe.delete();
      return ok;
    } on FileSystemException {
      return false;
    }
  }

  Directory workingPacketDir(String packetId) =>
      Directory(p.join(working.path, packetId));
  Directory workingItemsDir(String packetId) =>
      Directory(p.join(workingPacketDir(packetId).path, 'items'));
  Directory annotationsDir(String packetId) =>
      Directory(p.join(workingPacketDir(packetId).path, 'annotations'));
  Directory audioTmpDir(String packetId) =>
      Directory(p.join(workingPacketDir(packetId).path, 'audio-tmp'));
  Directory notesDir(String packetId) =>
      Directory(p.join(workingPacketDir(packetId).path, 'notes'));

  File workingItemPdf(String packetId, PacketItem item) =>
      File(p.join(workingItemsDir(packetId).path, p.basename(item.file)));

  File extractFile(String packetId, PacketItem item) => File(p.join(
      workingPacketDir(packetId).path, 'text', p.basename(item.textExtractFile)));

  /// Pre-rendered page image copied from the packet at import (spec 6.3:
  /// the reader displays these; it never live-decodes the PDF per turn).
  File pageImageFile(String packetId, PacketItem item, int page) {
    final name = item.pageImages.length >= page
        ? p.basename(item.pageImages[page - 1].file)
        : 'p${page.toString().padLeft(3, '0')}.png';
    return File(p.join(
        workingPacketDir(packetId).path, 'pages', item.itemId, name));
  }

  Directory inboxPacketDir(String packetId) =>
      Directory(p.join(inbox.path, packetId));

  /// The single audio file for a note — LocalAudio only, never Outbox.
  File localAudioFile(String noteId) =>
      File(p.join(localAudio.path, '$noteId.wav'));

  File transcriptFile(String packetId, String noteId) =>
      File(p.join(notesDir(packetId).path, noteId, 'transcript.md'));

  File editedTranscriptFile(String packetId, String noteId) =>
      File(p.join(notesDir(packetId).path, noteId, 'transcript_user_edited.md'));

  File typedNoteFile(String packetId, String noteId) =>
      File(p.join(notesDir(packetId).path, noteId, 'note.md'));

  /// Stylus drawing saved with a text note (Quick Note text mode,
  /// v1.9.12): the pad's ink rendered to PNG. Travels in the return
  /// package next to note.md.
  File drawingFile(String packetId, String noteId) =>
      File(p.join(notesDir(packetId).path, noteId, 'drawing.png'));

  final _extractCache = <String, ExtractDocument>{};

  Future<ExtractDocument> extractFor(String packetId, PacketItem item) async {
    final key = '$packetId/${item.itemId}';
    final cached = _extractCache[key];
    if (cached != null) return cached;
    final file = extractFile(packetId, item);
    final doc = await file.exists()
        ? parseExtract(await file.readAsString())
        : const ExtractDocument(pages: {}, noTextLayer: true);
    _extractCache[key] = doc;
    return doc;
  }

  /// Free-space check for the spec 6.10 storage gates. Uses the
  /// filesystem of the root itself; returns bytes available to the user
  /// where the platform reports it, otherwise a large sentinel.
  Future<int> freeBytes() async {
    // dart:io exposes no statvfs; the device bridge reports it.
    // TODO(device): wire PacketStore.freeBytes to the packet/device
    // channel (StatFs) — see policy/device_bridge.dart. Until then the
    // storage gates treat space as sufficient rather than blocking work.
    return 1 << 62;
  }
}
