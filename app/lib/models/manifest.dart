import 'anchor.dart';

/// manifest.json — one per packet, written by packet_build on the PC and
/// verified at import on the tablet (spec 8.3; PC prompt manifest rules:
/// a SHA-256 for every file in the packet).

class ScheduleEvent {
  const ScheduleEvent({
    required this.eventId,
    required this.title,
    required this.start,
    required this.end,
    this.location,
    this.itemId,
    this.agendaFile,
  });

  final String eventId;
  final String title;
  final DateTime start;
  final DateTime end;
  final String? location;
  final String? itemId;
  final String? agendaFile;

  factory ScheduleEvent.fromJson(Map<String, dynamic> json) => ScheduleEvent(
        eventId: json['event_id'] as String,
        title: json['title'] as String,
        start: DateTime.parse(json['start'] as String),
        end: DateTime.parse(json['end'] as String),
        location: json['location'] as String?,
        itemId: json['item_id'] as String?,
        agendaFile: json['agenda_file'] as String?,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'event_id': eventId,
        'title': title,
        'start': start.toIso8601String(),
        'end': end.toIso8601String(),
        'location': location,
        'item_id': itemId,
        'agenda_file': agendaFile,
      };
}

class PageImageRef {
  const PageImageRef({required this.page, required this.file, required this.sha256});
  final int page;
  final String file;
  final String sha256;

  factory PageImageRef.fromJson(Map<String, dynamic> json) => PageImageRef(
        page: (json['page'] as num).toInt(),
        file: json['file'] as String,
        sha256: json['sha256'] as String,
      );

  Map<String, dynamic> toJson() =>
      <String, dynamic>{'page': page, 'file': file, 'sha256': sha256};
}

class SplitInfo {
  const SplitInfo({
    required this.part,
    required this.parts,
    required this.pagesInThisPacket,
    this.continuesInPacket,
    this.startedInPacket,
  });

  final int part;
  final int parts;
  final String pagesInThisPacket;
  final String? continuesInPacket;
  final String? startedInPacket;

  factory SplitInfo.fromJson(Map<String, dynamic> json) => SplitInfo(
        part: (json['part'] as num).toInt(),
        parts: (json['parts'] as num).toInt(),
        pagesInThisPacket: json['pages_in_this_packet'] as String? ?? '',
        continuesInPacket: json['continues_in_packet'] as String?,
        startedInPacket: json['started_in_packet'] as String?,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'part': part,
        'parts': parts,
        'pages_in_this_packet': pagesInThisPacket,
        'continues_in_packet': continuesInPacket,
        'started_in_packet': startedInPacket,
      };
}

/// One work item in a packet. [type] is one of prd|ticket|email|meeting|
/// data|note and [order] is the Today list order — the app never reorders
/// by type, recency, or inferred importance (spec 8.3).
class PacketItem {
  const PacketItem({
    required this.itemId,
    required this.order,
    required this.title,
    required this.type,
    required this.source,
    required this.file,
    required this.pages,
    required this.textExtractFile,
    required this.sha256,
    this.textExtractSha256,
    this.pageImagesDir,
    this.pageImages = const [],
    this.split,
    this.carriedOver = false,
  });

  final String itemId;
  final int order;
  final String title;
  final String type;
  final String source;
  final String file;
  final int pages;
  final String textExtractFile;
  final String sha256;
  final String? textExtractSha256;
  final String? pageImagesDir;
  final List<PageImageRef> pageImages;
  final SplitInfo? split;
  final bool carriedOver;

  bool get isNotesItem => itemId == 'notes-last-block';

  factory PacketItem.fromJson(Map<String, dynamic> json) => PacketItem(
        itemId: json['item_id'] as String,
        order: (json['order'] as num).toInt(),
        title: json['title'] as String,
        type: json['type'] as String,
        source: json['source'] as String? ?? '',
        file: json['file'] as String,
        pages: (json['pages'] as num).toInt(),
        textExtractFile: json['text_extract_file'] as String,
        sha256: json['sha256'] as String,
        textExtractSha256: json['text_extract_sha256'] as String?,
        pageImagesDir: json['page_images_dir'] as String?,
        pageImages: ((json['page_images'] as List?) ?? const [])
            .map((e) => PageImageRef.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        split: json['split'] == null
            ? null
            : SplitInfo.fromJson(Map<String, dynamic>.from(json['split'] as Map)),
        carriedOver: json['carried_over'] as bool? ?? false,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'item_id': itemId,
        'order': order,
        'title': title,
        'type': type,
        'source': source,
        'file': file,
        'pages': pages,
        'text_extract_file': textExtractFile,
        'sha256': sha256,
        'text_extract_sha256': textExtractSha256,
        'page_images_dir': pageImagesDir,
        'page_images': pageImages.map((e) => e.toJson()).toList(),
        'split': split?.toJson(),
        'carried_over': carriedOver,
      };
}

/// The packet bundle (spec 4.1, SAF OneDrive import): a single ZIP of
/// the packet folder's contents — everything except manifest.json and
/// the bundle itself — so a sync source can move one file instead of
/// hundreds of page images. manifest.json ships alongside the bundle
/// and records the bundle's SHA-256 here, which is why there is no
/// self-reference problem: the bundle never contains manifest.json.
class BundleInfo {
  const BundleInfo({required this.file, required this.sha256, required this.bytes});

  final String file;
  final String sha256;
  final int bytes;

  factory BundleInfo.fromJson(Map<String, dynamic> json) => BundleInfo(
        file: json['file'] as String? ?? 'packet_bundle.zip',
        sha256: json['sha256'] as String,
        bytes: (json['bytes'] as num).toInt(),
      );

  Map<String, dynamic> toJson() =>
      <String, dynamic>{'file': file, 'sha256': sha256, 'bytes': bytes};
}

class Manifest {
  const Manifest({
    required this.packetId,
    required this.date,
    required this.packetIndex,
    required this.packetsPlanned,
    required this.generatedAt,
    required this.generatedBy,
    this.packetPdfSha256,
    this.bundle,
    this.schedule = const [],
    this.items = const [],
  });

  final String packetId;
  final String date;
  final int packetIndex;
  final int packetsPlanned;
  final DateTime generatedAt;
  final String generatedBy;
  final String? packetPdfSha256;
  final BundleInfo? bundle;
  final List<ScheduleEvent> schedule;
  final List<PacketItem> items;

  int get totalPages => items.fold(0, (sum, i) => sum + i.pages);

  factory Manifest.fromJson(Map<String, dynamic> json) => Manifest(
        packetId: json['packet_id'] as String,
        date: json['date'] as String,
        packetIndex: (json['packet_index'] as num).toInt(),
        packetsPlanned: (json['packets_planned'] as num).toInt(),
        generatedAt: DateTime.parse(json['generated_at'] as String),
        generatedBy: json['generated_by'] as String? ?? '',
        packetPdfSha256: json['packet_pdf_sha256'] as String?,
        bundle: json['bundle'] == null
            ? null
            : BundleInfo.fromJson(Map<String, dynamic>.from(json['bundle'] as Map)),
        schedule: ((json['schedule'] as List?) ?? const [])
            .map((e) => ScheduleEvent.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        items: ((json['items'] as List?) ?? const [])
            .map((e) => PacketItem.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList()
          ..sort((a, b) => a.order.compareTo(b.order)),
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'packet_id': packetId,
        'date': date,
        'packet_index': packetIndex,
        'packets_planned': packetsPlanned,
        'generated_at': generatedAt.toIso8601String(),
        'generated_by': generatedBy,
        'packet_pdf_sha256': packetPdfSha256,
        'bundle': bundle?.toJson(),
        'schedule': schedule.map((e) => e.toJson()).toList(),
        'items': items.map((e) => e.toJson()).toList(),
      };
}

/// Re-export so reader code can import anchors via the manifest models.
typedef ItemAnchor = Anchor;
