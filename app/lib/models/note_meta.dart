import 'anchor.dart';

/// Page marker inserted while recording (spec 6.4): turning a page during
/// a recording links transcript time to the page being read.
class PageMarker {
  const PageMarker({required this.tSec, required this.page});
  final int tSec;
  final int page;

  factory PageMarker.fromJson(Map<String, dynamic> json) => PageMarker(
        tSec: (json['t_sec'] as num).toInt(),
        page: (json['page'] as num).toInt(),
      );

  Map<String, dynamic> toJson() => <String, dynamic>{'t_sec': tSec, 'page': page};
}

/// A trigger-phrase copy extracted from a transcript (spec 7.2): the only
/// extraction the system performs, on literal sentence-start phrases.
class TriggerLine {
  const TriggerLine({required this.type, required this.text});

  /// 'action' | 'decision' | 'question'
  final String type;

  /// The sentence text after the trigger phrase, verbatim.
  final String text;

  factory TriggerLine.fromJson(Map<String, dynamic> json) => TriggerLine(
        type: json['type'] as String,
        text: json['text'] as String,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{'type': type, 'text': text};
}

/// meta.json of a return package — one folder per note (spec 8.5).
///
/// HARD RULE (spec 2.6): this object deliberately has NO audio filename,
/// audio checksum, audio size, or "include audio" field, because a return
/// package never contains audio. Do not add one.
class NoteMeta {
  const NoteMeta({
    required this.noteId,
    required this.packetId,
    required this.itemId,
    required this.kind,
    required this.noteType,
    required this.anchor,
    required this.createdAt,
    required this.durationSec,
    required this.startPage,
    required this.pageMarkers,
    required this.starMarkersSec,
    required this.triggers,
    required this.status,
    required this.engine,
    required this.transcriptionStatus,
    required this.supersedesNoteId,
  });

  final String noteId;
  final String packetId;

  /// Null for a Quick Note that has not been triaged to an item yet.
  final String? itemId;

  /// voice_note | closing_decision | meeting_recording | meeting_debrief
  /// | quick_note
  final String kind;

  /// 'voice' (body is transcript.md) | 'text' (body is note.md)
  final String noteType;
  final Anchor? anchor;
  final DateTime createdAt;
  final int durationSec;
  final int? startPage;
  final List<PageMarker> pageMarkers;
  final List<int> starMarkersSec;
  final List<TriggerLine> triggers;

  /// ready | sent | confirmed | recovered | superseded
  final String status;

  /// Engine id that produced the transcript, e.g.
  /// 'sherpa-onnx-parakeet-tdt-0.6b-v3-int8'; null for typed notes.
  final String? engine;

  /// done | pending | failed | not_applicable
  final String transcriptionStatus;
  final String? supersedesNoteId;

  NoteMeta copyWith({
    String? itemId,
    String? status,
    String? transcriptionStatus,
    List<TriggerLine>? triggers,
  }) =>
      NoteMeta(
        noteId: noteId,
        packetId: packetId,
        itemId: itemId ?? this.itemId,
        kind: kind,
        noteType: noteType,
        anchor: anchor,
        createdAt: createdAt,
        durationSec: durationSec,
        startPage: startPage,
        pageMarkers: pageMarkers,
        starMarkersSec: starMarkersSec,
        triggers: triggers ?? this.triggers,
        status: status ?? this.status,
        engine: engine,
        transcriptionStatus: transcriptionStatus ?? this.transcriptionStatus,
        supersedesNoteId: supersedesNoteId,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'note_id': noteId,
        'packet_id': packetId,
        'item_id': itemId,
        'kind': kind,
        'note_type': noteType,
        'anchor': anchor?.toJson(),
        'created_at': createdAt.toIso8601String(),
        'duration_sec': durationSec,
        'start_page': startPage,
        'page_markers': pageMarkers.map((m) => m.toJson()).toList(),
        'star_markers_sec': starMarkersSec,
        'triggers': triggers.map((t) => t.toJson()).toList(),
        'status': status,
        'engine': engine,
        'transcription_status': transcriptionStatus,
        'supersedes_note_id': supersedesNoteId,
      };

  factory NoteMeta.fromJson(Map<String, dynamic> json) => NoteMeta(
        noteId: json['note_id'] as String,
        packetId: json['packet_id'] as String,
        itemId: json['item_id'] as String?,
        kind: json['kind'] as String,
        noteType: json['note_type'] as String? ?? 'voice',
        anchor: Anchor.fromJson(json['anchor']),
        createdAt: DateTime.parse(json['created_at'] as String),
        durationSec: (json['duration_sec'] as num?)?.toInt() ?? 0,
        startPage: (json['start_page'] as num?)?.toInt(),
        pageMarkers: ((json['page_markers'] as List?) ?? const [])
            .map((e) => PageMarker.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        starMarkersSec: ((json['star_markers_sec'] as List?) ?? const [])
            .map((e) => (e as num).toInt())
            .toList(),
        triggers: ((json['triggers'] as List?) ?? const [])
            .map((e) => TriggerLine.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        status: json['status'] as String? ?? 'ready',
        engine: json['engine'] as String?,
        transcriptionStatus: json['transcription_status'] as String? ?? 'done',
        supersedesNoteId: json['supersedes_note_id'] as String?,
      );

  /// Body filename inside the return package (spec 8.5).
  String get bodyFileName => noteType == 'text' ? 'note.md' : 'transcript.md';
}
