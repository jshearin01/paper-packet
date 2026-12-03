import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:path/path.dart' as p;

import 'app_database.dart';
import 'packet_store.dart';

/// Stylus annotation layers (spec 6.3): ink is stored as a separate
/// per-page stroke layer, never burned into the Inbox/ original or the
/// working PDF. Strokes use normalised page coordinates (0..1) so they
/// survive page-image size differences.
///
/// A layer serialises to JSON in the SQLite annotations table AND to
/// Working/<packet>/annotations/<item_id>/p<page>.json, which is what
/// ships in a return (under Outbox/_annotated/) alongside the flattened
/// annotated PDF when a flattener is available.
class InkPoint {
  const InkPoint(this.x, this.y, this.pressure);
  final double x;
  final double y;
  final double pressure;

  Map<String, dynamic> toJson() =>
      {'x': x, 'y': y, 'p': pressure};

  factory InkPoint.fromJson(Map<String, dynamic> json) => InkPoint(
        (json['x'] as num).toDouble(),
        (json['y'] as num).toDouble(),
        (json['p'] as num?)?.toDouble() ?? 0.5,
      );
}

class InkStroke {
  const InkStroke({required this.points, this.width = 2.0});
  final List<InkPoint> points;

  /// Stroke width in dp at capture time. Black ink only in v1 (spec 6.3:
  /// no colour selection).
  final double width;

  Map<String, dynamic> toJson() => {
        'width': width,
        'points': points.map((pt) => pt.toJson()).toList(),
      };

  factory InkStroke.fromJson(Map<String, dynamic> json) => InkStroke(
        width: (json['width'] as num?)?.toDouble() ?? 2.0,
        points: ((json['points'] as List?) ?? const [])
            .map((e) => InkPoint.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );
}

/// Flattens annotation layers onto a copy of an item PDF for return.
/// Returns null when no flattener is available in this build.
abstract class AnnotatedPdfFlattener {
  Future<File?> flatten({
    required File sourcePdf,
    required Map<int, List<InkStroke>> layersByPage,
    required File dest,
  });
}

/// TODO(device): implement with the native PdfRenderer / a PDF library on
/// the device build and register it in main.dart. Until then returns are
/// layer-JSON only (the layers are the system of record; the flattened
/// PDF is a rendering of them — spec 8.5 lists both in the full design).
class UnavailableFlattener implements AnnotatedPdfFlattener {
  const UnavailableFlattener();

  @override
  Future<File?> flatten({
    required File sourcePdf,
    required Map<int, List<InkStroke>> layersByPage,
    required File dest,
  }) async =>
      null;
}

class AnnotationStore {
  AnnotationStore(this.store, this.db,
      {this.flattener = const UnavailableFlattener()});

  final PacketStore store;
  final PacketDatabase db;
  final AnnotatedPdfFlattener flattener;

  Future<List<InkStroke>> loadPage(
      String packetId, String itemId, int page) async {
    final json = await db.annotationJson(packetId, itemId, page);
    if (json == null) return const [];
    final list = jsonDecode(json) as List;
    return list
        .map((e) => InkStroke.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<void> savePage(String packetId, String itemId, int page,
      List<InkStroke> strokes) async {
    final json = jsonEncode(strokes.map((s) => s.toJson()).toList());
    await db.upsertAnnotation(packetId, itemId, page, json);
    final dir = Directory(
        p.join(store.annotationsDir(packetId).path, itemId));
    await dir.create(recursive: true);
    await File(p.join(dir.path, 'p${page.toString().padLeft(3, '0')}.json'))
        .writeAsString(json);
  }

  Future<int> annotatedPages(String packetId, String itemId) =>
      db.annotatedPageCount(packetId, itemId);

  /// Copy this item's layers (and a flattened PDF if the flattener is
  /// available) into Outbox/_annotated/ for the return (spec 8.5).
  Future<List<File>> exportForReturn(
      String packetId, String itemId, File workingPdf) async {
    final out = <File>[];
    final destDir = Directory(
        p.join(store.outbox.path, '_annotated', itemId));
    final srcDir =
        Directory(p.join(store.annotationsDir(packetId).path, itemId));
    final layers = <int, List<InkStroke>>{};
    if (await srcDir.exists()) {
      await destDir.create(recursive: true);
      await for (final entity in srcDir.list()) {
        if (entity is File && entity.path.endsWith('.json')) {
          final dest = File(p.join(destDir.path, p.basename(entity.path)));
          await entity.copy(dest.path);
          out.add(dest);
          final page = int.tryParse(p.basenameWithoutExtension(entity.path)
                  .substring(1)) ??
              0;
          layers[page] = await loadPage(packetId, itemId, page);
        }
      }
    }
    if (layers.isNotEmpty) {
      final flat = await flattener.flatten(
        sourcePdf: workingPdf,
        layersByPage: layers,
        dest: File(p.join(store.outbox.path, '_annotated',
            '${itemId}_annotated.pdf')),
      );
      if (flat != null) out.add(flat);
    }
    return out;
  }

  /// Convert a drag position on the displayed page into a normalised
  /// ink point.
  static InkPoint normalised(Offset local, Size size, double pressure) =>
      InkPoint(
        (local.dx / size.width).clamp(0.0, 1.0),
        (local.dy / size.height).clamp(0.0, 1.0),
        pressure,
      );
}
