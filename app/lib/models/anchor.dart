/// Anchor object for a note, exactly as it travels in meta.json
/// (spec 6.4 "Anchored notes", spec 8.5).
///
/// A text anchor is recorded against the PC-supplied text extract, never
/// against pixels: [blockId] is the deterministic extract block
/// (`p<page>-b<nnn>`) and [anchorQuote] is the verbatim span text —
/// mandatory, so the note stays locatable even if pagination differs.
/// A region anchor is the fallback for documents with no text layer.
class Anchor {
  const Anchor.text({
    required this.page,
    required this.blockId,
    required this.sentenceIndex,
    required this.charStart,
    required this.charEnd,
    required this.anchorQuote,
    this.endBlockId,
  })  : type = 'text',
        region = null;

  const Anchor.region({required this.page, required this.region})
      : type = 'region',
        blockId = null,
        endBlockId = null,
        sentenceIndex = null,
        charStart = null,
        charEnd = null,
        anchorQuote = null;

  /// 'text' | 'region'
  final String type;
  final int page;
  final String? blockId;

  /// Last block of a multi-block anchor (v1.9.23 "Include next /
  /// previous"). Null means the anchor covers one block only.
  final String? endBlockId;
  final int? sentenceIndex;
  final int? charStart;
  final int? charEnd;
  final String? anchorQuote;

  /// Normalised page coordinates {x, y, w, h} — region anchors only.
  final Map<String, double>? region;

  bool get isText => type == 'text';

  Map<String, dynamic> toJson() {
    if (isText) {
      return <String, dynamic>{
        'type': 'text',
        'page': page,
        'block_id': blockId,
        // end_block_id is written ONLY for multi-block anchors, so
        // single-block payloads are byte-identical to before v1.9.23.
        if (endBlockId != null) 'end_block_id': endBlockId,
        'sentence_index': sentenceIndex,
        'char_start': charStart,
        'char_end': charEnd,
        'anchor_quote': anchorQuote,
      };
    }
    return <String, dynamic>{
      'type': 'region',
      'page': page,
      'region': region,
    };
  }

  static Anchor? fromJson(dynamic json) {
    if (json == null) return null;
    final map = Map<String, dynamic>.from(json as Map);
    if (map['type'] == 'region') {
      final r = Map<String, dynamic>.from(map['region'] as Map);
      return Anchor.region(
        page: (map['page'] as num).toInt(),
        region: r.map((k, v) => MapEntry(k, (v as num).toDouble())),
      );
    }
    return Anchor.text(
      page: (map['page'] as num).toInt(),
      blockId: map['block_id'] as String?,
      endBlockId: map['end_block_id'] as String?,
      sentenceIndex: (map['sentence_index'] as num?)?.toInt(),
      charStart: (map['char_start'] as num?)?.toInt(),
      charEnd: (map['char_end'] as num?)?.toInt(),
      anchorQuote: map['anchor_quote'] as String?,
    );
  }
}
