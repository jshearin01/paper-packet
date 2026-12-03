/// Parser for PC-supplied text extracts (spec 8.3).
///
/// Extract format: plain UTF-8 text with a page-break marker line
/// `--- page N ---` and a deterministic block marker line
/// `[[block:<block_id>]]` immediately before each paragraph/bullet, where
/// block_id is `p<page>-b<nnn>`. When the builder knows a block's real
/// position (v1.9.23), a `[[bbox:x0,y0,x1,y1]]` line follows the block
/// marker, with fractions of the rendered page image. A document with no
/// usable text layer states `[[no-text-layer]]` instead, and anchoring
/// degrades to region mode (spec 6.4).
///
/// The Dart implementation and pc/packet_common.py implement the same
/// contract and must produce the same block model for the same extract.

class ExtractBlock {
  const ExtractBlock({
    required this.blockId,
    required this.page,
    required this.indexOnPage,
    required this.text,
    this.bbox,
  });

  final String blockId;
  final int page;
  final int indexOnPage;
  final String text;

  /// Real geometry when the builder knew it: (x0, y0, x1, y1) as
  /// fractions of the rendered page image. Null for older extracts and
  /// generated-text items — the reader then falls back to estimated
  /// bands (BlockLayoutEstimator).
  final List<double>? bbox;
}

class ExtractDocument {
  const ExtractDocument({required this.pages, required this.noTextLayer});

  /// page number -> blocks in extraction (reading) order.
  final Map<int, List<ExtractBlock>> pages;
  final bool noTextLayer;

  int get pageCount => pages.isEmpty ? 0 : pages.keys.reduce((a, b) => a > b ? a : b);

  List<ExtractBlock> blocksOnPage(int page) => pages[page] ?? const [];

  List<ExtractBlock> get allBlocks =>
      [for (final p in pages.keys.toList()..sort()) ...pages[p]!];

  ExtractBlock? blockById(String blockId) {
    for (final b in allBlocks) {
      if (b.blockId == blockId) return b;
    }
    return null;
  }
}

final _pageMarker = RegExp(r'^--- page (\d+) ---$');
final _blockMarker = RegExp(r'^\[\[block:(p\d+-b\d{3,})\]\]$');
final _bboxMarker =
    RegExp(r'^\[\[bbox:([0-9.]+),([0-9.]+),([0-9.]+),([0-9.]+)\]\]$');
const noTextLayerMarker = '[[no-text-layer]]';

String blockIdFor(int page, int indexOnPage) =>
    'p$page-b${indexOnPage.toString().padLeft(3, '0')}';

ExtractDocument parseExtract(String text) {
  if (text.contains(noTextLayerMarker)) {
    return const ExtractDocument(pages: {}, noTextLayer: true);
  }
  final pages = <int, List<ExtractBlock>>{};
  var page = 0;
  String? pendingId;
  List<double>? pendingBbox;
  final buf = <String>[];

  void flush() {
    if (pendingId != null && buf.isNotEmpty) {
      final m = RegExp(r'^p(\d+)-b(\d+)$').firstMatch(pendingId!);
      final pg = m != null ? int.parse(m.group(1)!) : page;
      final idx = m != null
          ? int.parse(m.group(2)!)
          : (pages[pg]?.length ?? 0) + 1;
      pages.putIfAbsent(pg, () => []).add(ExtractBlock(
          blockId: pendingId!, page: pg, indexOnPage: idx,
          text: buf.join('\n').trim(), bbox: pendingBbox));
    }
    buf.clear();
    pendingId = null;
    pendingBbox = null;
  }

  for (final raw in text.split('\n')) {
    final line = raw.trimRight();
    final pm = _pageMarker.firstMatch(line.trim());
    if (pm != null) {
      flush();
      page = int.parse(pm.group(1)!);
      continue;
    }
    final bm = _blockMarker.firstMatch(line.trim());
    if (bm != null) {
      flush();
      pendingId = bm.group(1);
      continue;
    }
    final xm = _bboxMarker.firstMatch(line.trim());
    if (xm != null && pendingId != null) {
      pendingBbox = [
        for (var i = 1; i <= 4; i++) double.parse(xm.group(i)!)
      ];
      continue;
    }
    if (pendingId != null) buf.add(line);
  }
  flush();
  return ExtractDocument(pages: pages, noTextLayer: false);
}

/// Sentence splitter used by anchor selection: the "containing sentence"
/// of spec 6.4. Returns (start, end, text) spans within [blockText].
class SentenceSpan {
  const SentenceSpan(this.start, this.end, this.text, this.index);
  final int start;
  final int end;
  final String text;
  final int index;
}

List<SentenceSpan> splitSentences(String blockText) {
  final spans = <SentenceSpan>[];
  final re = RegExp("[^.!?]+(?:[.!?]+[\"”’')\\]]*|\$)");
  var index = 0;
  for (final m in re.allMatches(blockText)) {
    final raw = m.group(0)!;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) continue;
    final lead = raw.length - raw.trimLeft().length;
    spans.add(SentenceSpan(m.start + lead, m.start + lead + trimmed.length,
        trimmed, index++));
  }
  return spans;
}

/// Find the sentence span covering character offset [charPos].
SentenceSpan? sentenceAt(String blockText, int charPos) {
  for (final s in splitSentences(blockText)) {
    if (charPos >= s.start && charPos <= s.end) return s;
  }
  final spans = splitSentences(blockText);
  return spans.isEmpty ? null : spans.last;
}
