import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';

import '../core/checksums.dart';
import '../core/debug_log.dart';
import '../core/extract_parser.dart';
import '../models/manifest.dart';
import '../storage/app_database.dart';
import '../storage/packet_store.dart';
import 'inbox_scanner.dart';
import 'sync_engine.dart';

/// Failure building a personal packet. [message] is shown to the user
/// verbatim, so it names the problem and nothing else.
class PersonalPacketBuildException implements Exception {
  const PersonalPacketBuildException(this.message);

  final String message;

  @override
  String toString() => message;
}

class _ExtractBlock {
  const _ExtractBlock(this.text, this.bboxLine);

  final String text;

  /// `[[bbox:x0,y0,x1,y1]]` line for this block, or null when the page
  /// supplied no usable character boxes.
  final String? bboxLine;
}

/// Builds a personal packet from a picked PDF, on this tablet, and
/// imports it through the existing scan path ([SyncEngine]).
///
/// Personal profile ONLY (profile id `personal`): the packet is written
/// into this profile's Inbox/ and imported like any other packet in
/// that profile. Nothing here touches a sync source — no OneDrive, no
/// granted tree, no staging from a remote folder. The picked PDF is
/// copied in through the system document picker; the PDF bytes never
/// leave the tablet.
///
/// The packet matches what the PC build produces and the scanner
/// verifies: `packet.pdf`, `items/<item_id>.pdf` (the same file),
/// `text/<item_id>.txt` in the extract format, one PNG per page under
/// `pages/<item_id>/` fitted inside 1920x1200, and a `manifest.json`
/// with a SHA-256 for every file. No bundle is written: the bundle is
/// the OneDrive transport copy (spec 4.1) and personal packets are
/// local-only, so [Manifest.bundle] stays null.
///
/// Text extracts: one block per non-empty line of the page's text
/// layer, with a `[[bbox:]]` line (fractions of the rendered PNG size,
/// 4 decimals, top-left origin) when pdfrx supplied character boxes
/// for the page. The `[[bbox:]]` line sits immediately AFTER its
/// `[[block:]]` marker, exactly as pc/packet_common.py `build_extract`
/// writes it — the extract parser attaches it to that block. When a page
/// supplies no usable boxes, the whole page is one block with no bbox
/// line. A PDF with no text layer at all gets the
/// `[[no-text-layer]]` extract, exactly as the PC build writes it —
/// page images are still rendered.
class PersonalPacketBuilder {
  PersonalPacketBuilder({
    required this.store,
    required this.db,
    required this.sync,
    required this.profileId,
  });

  final PacketStore store;
  final PacketDatabase db;
  final SyncEngine sync;
  final String profileId;

  bool get isPersonal => profileId == 'personal';

  /// Build a packet from [pdfFile] (a local copy of the picked PDF)
  /// titled [displayName] (the picked file's name), write it into
  /// Inbox/, and import it through [SyncEngine]. Returns the import
  /// result. Throws [PersonalPacketBuildException] on any failure;
  /// a failed build leaves no packet folder behind.
  Future<ImportResult> buildAndImport(
    File pdfFile,
    String displayName, {
    void Function(String message)? onProgress,
  }) async {
    if (!isPersonal) {
      throw const PersonalPacketBuildException('Personal profile only.');
    }
    if (!await pdfFile.exists()) {
      throw const PersonalPacketBuildException(
          'The picked PDF could not be read.');
    }
    if (await pdfFile.length() == 0) {
      throw const PersonalPacketBuildException('The picked PDF is empty.');
    }

    final now = DateTime.now();
    final date =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final packetId = await _nextPacketId(date);
    final packetIndex = int.parse(packetId.split('_p').last);

    final title = _titleFrom(displayName);
    final itemId = _slugify(title);

    onProgress?.call('Opening PDF…');
    final staging =
        Directory(p.join(store.root.path, '.personal-build-$packetId'));
    if (await staging.exists()) {
      await staging.delete(recursive: true);
    }
    await staging.create(recursive: true);
    try {
      final packetPdf = File(p.join(staging.path, 'packet.pdf'));
      await pdfFile.copy(packetPdf.path);
      final packetPdfSha256 = await sha256File(packetPdf);

      final itemPdf = File(p.join(staging.path, 'items', '$itemId.pdf'));
      await itemPdf.parent.create(recursive: true);
      await pdfFile.copy(itemPdf.path);
      final itemSha256 = await sha256File(itemPdf);

      final pagesDir = Directory(p.join(staging.path, 'pages', itemId));
      await pagesDir.create(recursive: true);
      final pageImages = <PageImageRef>[];
      final extractText = await _renderPages(
        pdfFile,
        pagesDir,
        itemId,
        onProgress: onProgress,
        pageImages: pageImages,
      );

      final extractFile =
          File(p.join(staging.path, 'text', '$itemId.txt'));
      await extractFile.parent.create(recursive: true);
      await extractFile.writeAsString(extractText);
      final extractSha256 = await sha256File(extractFile);

      final manifest = Manifest(
        packetId: packetId,
        date: date,
        packetIndex: packetIndex,
        packetsPlanned: packetIndex,
        generatedAt: now,
        generatedBy: 'personal_packet_builder 1.0',
        packetPdfSha256: packetPdfSha256,
        bundle: null,
        schedule: const [],
        items: [
          PacketItem(
            itemId: itemId,
            order: 1,
            title: title,
            type: 'note',
            source: 'Personal PDF',
            file: 'items/$itemId.pdf',
            pages: pageImages.length,
            textExtractFile: 'text/$itemId.txt',
            sha256: itemSha256,
            textExtractSha256: extractSha256,
            pageImagesDir: 'pages/$itemId',
            pageImages: pageImages,
            split: null,
            carriedOver: false,
          ),
        ],
      );
      await File(p.join(staging.path, 'manifest.json')).writeAsString(
          '${JsonEncoder.withIndent('  ').convert(manifest.toJson())}\n');

      final dest = store.inboxPacketDir(packetId);
      if (await dest.exists()) {
        throw PersonalPacketBuildException(
            'Packet $packetId already exists in the Inbox.');
      }
      await staging.rename(dest.path);
      DebugLog.instance.log(
          'sync', 'personal build: $packetId (${pageImages.length} pages)');
    } catch (e) {
      if (await staging.exists()) {
        await staging.delete(recursive: true);
      }
      if (e is PersonalPacketBuildException) rethrow;
      throw PersonalPacketBuildException('Could not build the packet: $e');
    }

    onProgress?.call('Importing packet…');
    final candidates = await sync.scanInbox();
    PacketCandidate? candidate;
    for (final c in candidates) {
      if (c.packetId == packetId) candidate = c;
    }
    if (candidate == null || candidate.manifest == null) {
      throw PersonalPacketBuildException(
          'The built packet was not found in the Inbox.');
    }
    return sync.importPacket(candidate);
  }

  /// The next free `YYYY-MM-DD_pN` id for [date]: the first N whose id
  /// is neither already imported (DB) nor already sitting in Inbox/
  /// or Working/.
  Future<String> _nextPacketId(String date) async {
    var n = 1;
    while (true) {
      final id = '${date}_p$n';
      final inInbox = await store.inboxPacketDir(id).exists();
      final inWorking = await store.workingPacketDir(id).exists();
      if (!inInbox && !inWorking && !await db.packetExists(id)) return id;
      n++;
    }
  }

  /// Render every page to a PNG fitted inside 1920x1200 and extract
  /// its text, returning the extract text in the PC format.
  ///
  /// pdfrx API surface used here is deliberately the intersection of
  /// what `loadText` returns across the 2.x line: `fullText` plus
  /// `charRects` aligned with it. No fragment/structured-text API is
  /// used, so the code does not depend on which of those shapes the
  /// pinned version returns.
  Future<String> _renderPages(
    File pdfFile,
    Directory pagesDir,
    String itemId, {
    required List<PageImageRef> pageImages,
    void Function(String message)? onProgress,
  }) async {
    // Direct document-API use before any pdfrx widget: initialise
    // first, as the pdfrx README requires.
    await pdfrxFlutterInitialize();
    final PdfDocument doc;
    try {
      doc = await PdfDocument.openFile(pdfFile.path);
    } catch (e) {
      throw PersonalPacketBuildException(
          'Could not open the PDF: $e');
    }
    try {
      final pages = doc.pages;
      if (pages.isEmpty) {
        throw const PersonalPacketBuildException('The PDF has no pages.');
      }
      final pageBlocks = <int, List<_ExtractBlock>>{};
      for (var i = 0; i < pages.length; i++) {
        final pageNumber = i + 1;
        final page = pages[i];
        onProgress?.call(
            'Rendering page $pageNumber of ${pages.length}…');
        if (page.width <= 0 || page.height <= 0) {
          throw PersonalPacketBuildException(
              'Page $pageNumber has no size.');
        }
        // Same fit as pc/packet_build.py: zoom = min(1920/w, 1200/h)
        // applied to the page's point size.
        final zoom = math.min(1920.0 / page.width, 1200.0 / page.height);
        final width = math.max(1, (page.width * zoom).round());
        final height = math.max(1, (page.height * zoom).round());
        final rendered = await page.render(
          width: width,
          height: height,
          fullWidth: width.toDouble(),
          fullHeight: height.toDouble(),
        );
        if (rendered == null) {
          throw PersonalPacketBuildException(
              'Page $pageNumber could not be rendered.');
        }
        try {
          final uiImage = await rendered.createImage();
          try {
            final bytes = await uiImage.toByteData(
                format: ui.ImageByteFormat.png);
            if (bytes == null) {
              throw PersonalPacketBuildException(
                  'Page $pageNumber could not be encoded as PNG.');
            }
            final name = 'p${pageNumber.toString().padLeft(3, '0')}.png';
            final file = File(p.join(pagesDir.path, name));
            final png = bytes.buffer.asUint8List(
                bytes.offsetInBytes, bytes.lengthInBytes);
            await file.writeAsBytes(png, flush: true);
            pageImages.add(PageImageRef(
              page: pageNumber,
              file: 'pages/$itemId/$name',
              sha256: sha256Bytes(png),
            ));
          } finally {
            uiImage.dispose();
          }
        } finally {
          rendered.dispose();
        }
        pageBlocks[pageNumber] = await _blocksForPage(page);
      }
      return _buildExtract(pageBlocks);
    } finally {
      await doc.dispose();
    }
  }

  /// One page's extract blocks: one block per non-empty line when
  /// character boxes are available (each with its `[[bbox:]]` line),
  /// otherwise a single block for the whole page.
  Future<List<_ExtractBlock>> _blocksForPage(PdfPage page) async {
    final raw = await page.loadText();
    final fullText = raw?.fullText ?? '';
    if (fullText.trim().isEmpty) return const [];
    final lines = fullText.split('\n');
    final charRects = raw?.charRects ?? const [];
    if (charRects.length != fullText.length) {
      return [
        _ExtractBlock(
            lines
                .map((l) => l.replaceAll(RegExp(r'\s+'), ' ').trim())
                .where((l) => l.isNotEmpty)
                .join('\n'),
            null),
      ];
    }
    final blocks = <_ExtractBlock>[];
    var offset = 0;
    for (final rawLine in lines) {
      final text = rawLine.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (text.isNotEmpty) {
        blocks.add(_ExtractBlock(
            text, _bboxLine(charRects, offset, rawLine.length, page)));
      }
      offset += rawLine.length + 1;
    }
    return blocks;
  }

  /// `[[bbox:x0,y0,x1,y1]]` for the characters in [start, start+length)
  /// of the page: the union of their PDF boxes, as fractions of the
  /// rendered PNG size (4 decimals). PDF boxes are bottom-left
  /// origin with `top >= bottom`; the rendered image is top-left
  /// origin, so the vertical axis is flipped. Null when the boxes
  /// are unusable.
  String? _bboxLine(
      List<dynamic> charRects, int start, int length, PdfPage page) {
    var left = double.infinity;
    var right = double.negativeInfinity;
    var top = double.negativeInfinity;
    var bottom = double.infinity;
    var any = false;
    for (var i = start; i < start + length && i < charRects.length; i++) {
      final rect = charRects[i];
      final l = (rect.left as num).toDouble();
      final r = (rect.right as num).toDouble();
      final t = (rect.top as num).toDouble();
      final b = (rect.bottom as num).toDouble();
      if (l > r || b > t) continue;
      left = math.min(left, l);
      right = math.max(right, r);
      top = math.max(top, t);
      bottom = math.min(bottom, b);
      any = true;
    }
    if (!any || page.width <= 0 || page.height <= 0) return null;
    String frac(double v) => v.clamp(0.0, 1.0).toStringAsFixed(4);
    final x0 = frac(left / page.width);
    final x1 = frac(right / page.width);
    final y0 = frac((page.height - top) / page.height);
    final y1 = frac((page.height - bottom) / page.height);
    return '[[bbox:$x0,$y0,$x1,$y1]]';
  }

  /// Serialise per-page blocks into extract text, mirroring
  /// pc/packet_common.py `build_extract`: a page marker, then per
  /// block the `[[block:]]` marker, a `[[bbox:]]` line when the block
  /// has one, and the block text. No block on any page means no text layer.
  String _buildExtract(Map<int, List<_ExtractBlock>> pageBlocks) {
    final hasText = pageBlocks.values.any((b) => b.isNotEmpty);
    if (!hasText) return '[[no-text-layer]]\n';
    final lines = <String>[];
    for (final page in pageBlocks.keys.toList()..sort()) {
      lines.add('--- page $page ---');
      final blocks = pageBlocks[page]!;
      for (var i = 0; i < blocks.length; i++) {
        final block = blocks[i];
        lines.add('[[block:${blockIdFor(page, i + 1)}]]');
        if (block.bboxLine != null) lines.add(block.bboxLine!);
        lines.add(block.text);
      }
      lines.add('');
    }
    return '${lines.join('\n').trimRight()}\n';
  }

  String _titleFrom(String displayName) {
    var title = displayName.trim();
    if (title.toLowerCase().endsWith('.pdf')) {
      title = title.substring(0, title.length - 4).trim();
    }
    return title.isEmpty ? 'Document' : title;
  }

  /// Same slug rule as pc/packet_common.py `slugify`.
  String _slugify(String text) {
    final slug =
        text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(
            RegExp(r'^-+|-+$'), '');
    return slug.isEmpty ? 'document' : slug;
  }
}
