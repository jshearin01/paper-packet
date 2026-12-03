import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/manifest.dart';
import '../policy/device_bridge.dart';
import '../storage/packet_store.dart';

/// Page image access for the Item Reader (spec 6.3, L1 countermeasure).
///
/// Steady state: the reader displays the pre-rendered page images that
/// packet_build shipped (1920x1200) and that import copied into Working/.
/// It NEVER live-decodes the PDF on a page turn. Only when a packet
/// arrives without pre-rendered images (ad-hoc imports) is a page
/// rendered — once, via Android's PdfRenderer through the device bridge —
/// and disk-cached; every later turn reads the cache. That is what makes
/// the AT-30 page-turn budget (<= 300 ms) reachable on the Mali-G52.
class PageImageCache {
  PageImageCache(this.store, this.device);

  final PacketStore store;
  final DeviceBridge device;
  final _memory = <String, File>{};

  Future<File?> pageFile(String packetId, PacketItem item, int page) async {
    final key = '$packetId/${item.itemId}/$page';
    final hit = _memory[key];
    if (hit != null && await hit.exists()) return hit;

    final shipped = store.pageImageFile(packetId, item, page);
    if (await shipped.exists()) {
      _memory[key] = shipped;
      return shipped;
    }
    // First-open fallback: render once, cache on disk, reuse forever.
    final cacheFile = File(p.join(store.workingPacketDir(packetId).path,
        'render-cache', item.itemId, 'p${page.toString().padLeft(3, '0')}.png'));
    if (await cacheFile.exists()) {
      _memory[key] = cacheFile;
      return cacheFile;
    }
    await cacheFile.parent.create(recursive: true);
    final ok = await device.renderPdfPage(
      pdfPath: store.workingItemPdf(packetId, item).path,
      page: page - 1, // PdfRenderer is 0-based
      outPath: cacheFile.path,
    );
    if (ok && await cacheFile.exists()) {
      _memory[key] = cacheFile;
      return cacheFile;
    }
    return null;
  }

  /// Drop the in-memory map (files stay on disk) — called when leaving
  /// the reader to keep the G80's RAM for the document at hand.
  void evictMemory() => _memory.clear();
}
