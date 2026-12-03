import 'note_meta.dart';

/// The transcript file format (spec 10.5): one format, whichever engine
/// produced the text. Fixed front-matter header, then the verbatim body
/// with [mm:ss · p.N] navigation annotations at segment and page-marker
/// boundaries and [star mm:ss] lines from Meeting Mode.
///
/// Rules enforced here:
///  * verbatim text with engine punctuation — no cleanup pass exists in
///    this codebase, and none may be added (spec 7.3);
///  * transcript.md is immutable once written; user edits live in
///    transcript_user_edited.md with the same header plus edited_from.
class TranscriptDocument {
  const TranscriptDocument({
    required this.header,
    required this.body,
  });

  final Map<String, String> header;
  final String body;

  static String formatDuration(int tSec) {
    final m = (tSec ~/ 60).toString().padLeft(2, '0');
    final s = (tSec % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  /// Build the exported transcript body from segment texts, in order,
  /// interleaving page markers and star markers at their timestamps.
  /// Segment boundaries structure the working view; in the exported body
  /// they appear only as the standard timestamp annotations.
  static String assembleBody({
    required List<String> segmentTexts,
    required List<int> segmentStartSec,
    required List<PageMarker> pageMarkers,
    required List<int> starMarkersSec,
  }) {
    final lines = <String>[];
    for (var i = 0; i < segmentTexts.length; i++) {
      final start = segmentStartSec[i];
      final page = _pageAt(pageMarkers, start);
      lines.add('[${formatDuration(start)}${page != null ? ' · p.$page' : ''}]');
      final segEnd = i + 1 < segmentTexts.length
          ? segmentStartSec[i + 1]
          : 1 << 30;
      for (final star in starMarkersSec.where((s) => s >= start && s < segEnd)) {
        lines.add('[star ${formatDuration(star)}]');
      }
      for (final marker
          in pageMarkers.where((m) => m.tSec > start && m.tSec < segEnd)) {
        lines.add(
            '[${formatDuration(marker.tSec)} · p.${marker.page}]');
      }
      lines.add(segmentTexts[i].trim());
      lines.add('');
    }
    return lines.join('\n').trimRight() + '\n';
  }

  static int? _pageAt(List<PageMarker> markers, int tSec) {
    int? page;
    for (final m in markers) {
      if (m.tSec <= tSec) page = m.page;
    }
    return page;
  }

  String render() {
    final buf = StringBuffer('---\n');
    header.forEach((k, v) => buf.writeln('$k: $v'));
    buf.writeln('---');
    buf.writeln();
    buf.write(body);
    return buf.toString();
  }

  static TranscriptDocument parse(String text) {
    final header = <String, String>{};
    var body = text;
    if (text.startsWith('---')) {
      final end = text.indexOf('\n---', 3);
      if (end != -1) {
        for (final line in text.substring(3, end).split('\n')) {
          final idx = line.indexOf(':');
          if (idx > 0) {
            header[line.substring(0, idx).trim()] = line.substring(idx + 1).trim();
          }
        }
        final nl = text.indexOf('\n', end + 1);
        body = nl != -1 ? text.substring(nl + 1).trimLeft() : '';
      }
    }
    return TranscriptDocument(header: header, body: body);
  }

  /// Header for a fresh machine transcript (spec 10.5 example shape).
  static Map<String, String> machineHeader({
    required NoteMeta meta,
    required String engineId,
    required int segments,
  }) {
    final markers = meta.pageMarkers
        .map((m) => '${m.tSec}s=p${m.page}')
        .join(', ');
    return <String, String>{
      'note_id': meta.noteId,
      'item_id': meta.itemId ?? '',
      'packet_id': meta.packetId,
      'created_at': meta.createdAt.toIso8601String(),
      'duration_sec': '${meta.durationSec}',
      'engine': engineId,
      'segments': '$segments',
      'page_markers': markers,
    };
  }

  /// Header for the user-edited copy: same header plus provenance.
  static Map<String, String> editedHeader(
    Map<String, String> machine,
    DateTime editedAt,
  ) =>
      <String, String>{
        ...machine,
        'edited_from': 'transcript.md',
        'edited_at': editedAt.toIso8601String(),
      };
}
