import '../models/anchor.dart';
import 'extract_parser.dart';

/// Resolves reader selections into spec 6.4 anchors.
///
/// Anchors are recorded against the PC text extract, not pixels. The
/// reader renders pre-rendered page images, so a tap's position is
/// mapped to a block by [BlockLayoutEstimator] — against the block's
/// REAL bounding box when the extract carries one (v1.9.23), against
/// approximate bands otherwise — then to a sentence within the block by
/// the vertical fraction. The sentence within a block is always an
/// estimate: the extract carries block geometry, not sentence geometry.
class AnchorSelection {
  const AnchorSelection({
    required this.anchor,
    required this.block,
    required this.expandedToBlock,
    this.endBlock,
  });

  final Anchor anchor;
  final ExtractBlock block;

  /// Last block of a multi-block selection (v1.9.23). Null means the
  /// selection covers [block] only.
  final ExtractBlock? endBlock;
  final bool expandedToBlock;

  /// The last block the selection covers: [endBlock], or [block].
  ExtractBlock get lastBlock => endBlock ?? block;
}

class TextAnchorResolver {
  const TextAnchorResolver(this.doc);

  final ExtractDocument doc;

  /// Default selection on tap: the containing sentence.
  AnchorSelection? sentenceAnchor({
    required ExtractBlock block,
    required int charPos,
  }) {
    final span = sentenceAt(block.text, charPos);
    if (span == null) return null;
    return AnchorSelection(
      anchor: Anchor.text(
        page: block.page,
        blockId: block.blockId,
        sentenceIndex: span.index,
        charStart: span.start,
        charEnd: span.end,
        anchorQuote: span.text,
      ),
      block: block,
      expandedToBlock: false,
    );
  }

  /// "Expand to paragraph / bullet" toggle (spec 6.4 step 2).
  AnchorSelection expandToBlock(AnchorSelection selection) {
    final block = selection.block;
    return AnchorSelection(
      anchor: Anchor.text(
        page: block.page,
        blockId: block.blockId,
        sentenceIndex: null,
        charStart: 0,
        charEnd: block.text.length,
        anchorQuote: block.text,
      ),
      block: block,
      expandedToBlock: true,
      endBlock: block,
    );
  }

  AnchorSelection shrinkToSentence(AnchorSelection selection, int charPos) =>
      sentenceAnchor(block: selection.block, charPos: charPos) ?? selection;

  /// Blocks covered by [selection], in page order, first to last.
  List<ExtractBlock> rangeBlocks(AnchorSelection selection) {
    final blocks = doc.blocksOnPage(selection.block.page);
    final first = blocks.indexWhere((b) => b.blockId == selection.block.blockId);
    final last =
        blocks.indexWhere((b) => b.blockId == selection.lastBlock.blockId);
    if (first < 0 || last < 0 || last < first) return [selection.block];
    return blocks.sublist(first, last + 1);
  }

  AnchorSelection _rangeSelection(
      AnchorSelection selection, List<ExtractBlock> range) {
    final first = range.first;
    final last = range.last;
    return AnchorSelection(
      anchor: Anchor.text(
        page: first.page,
        blockId: first.blockId,
        endBlockId: last.blockId == first.blockId ? null : last.blockId,
        sentenceIndex: null,
        charStart: 0,
        charEnd: last.text.length,
        anchorQuote: range.map((b) => b.text).join('\n\n'),
      ),
      block: first,
      expandedToBlock: true,
      endBlock: last,
    );
  }

  /// "Include next" (v1.9.23): grow the selection by one block down the
  /// page. Only meaningful once expanded to block; a sentence selection
  /// is returned unchanged.
  AnchorSelection extendDown(AnchorSelection selection) {
    if (!selection.expandedToBlock) return selection;
    final range = rangeBlocks(selection);
    final blocks = doc.blocksOnPage(selection.block.page);
    final nextIndex = blocks.indexWhere(
            (b) => b.blockId == selection.lastBlock.blockId) +
        1;
    if (nextIndex < 0 || nextIndex >= blocks.length) return selection;
    return _rangeSelection(selection, [...range, blocks[nextIndex]]);
  }

  /// "Include previous" (v1.9.23): grow the selection by one block up
  /// the page. Only meaningful once expanded to block.
  AnchorSelection extendUp(AnchorSelection selection) {
    if (!selection.expandedToBlock) return selection;
    final range = rangeBlocks(selection);
    final blocks = doc.blocksOnPage(selection.block.page);
    final prevIndex =
        blocks.indexWhere((b) => b.blockId == selection.block.blockId) - 1;
    if (prevIndex < 0) return selection;
    return _rangeSelection(selection, [blocks[prevIndex], ...range]);
  }
}

/// On-page geometry for extract blocks.
///
/// When every block on the page carries a real bbox (v1.9.23
/// `[[bbox:...]]` lines from the PC build), [boxes] returns those exact
/// rectangles and [hitTest] is a true point-in-box test on x AND y.
/// Otherwise the extract carries no coordinates, and block bands are
/// estimated: blocks stack in reading order down the page, each band's
/// height proportional to its text length. That estimate is what made
/// taps land on the wrong sentence on dense pages; the real-geometry
/// path replaces it wherever the PC knew the positions.
class BlockLayoutEstimator {
  const BlockLayoutEstimator();

  /// Rectangles as (block, left, top, right, bottom), all fractions of
  /// the rendered page image. Real bboxes when all blocks have them,
  /// estimated full-width bands otherwise.
  List<(ExtractBlock, double, double, double, double)> boxes(
      List<ExtractBlock> blocks) {
    if (blocks.isEmpty) return const [];
    if (blocks.every(
        (b) => b.bbox != null && b.bbox!.length == 4)) {
      return [
        for (final b in blocks)
          (b, b.bbox![0], b.bbox![1], b.bbox![2], b.bbox![3])
      ];
    }
    return [
      for (final (block, top, bottom) in bands(blocks))
        (block, 0.0, top, 1.0, bottom)
    ];
  }

  /// Returns block bands as (block, topFraction, bottomFraction) over the
  /// page height, with a small inter-block gap. Estimated only — used
  /// when no real geometry is available.
  List<(ExtractBlock, double, double)> bands(List<ExtractBlock> blocks) {
    if (blocks.isEmpty) return const [];
    final weights = [
      for (final b in blocks) (b.text.length.clamp(40, 4000)).toDouble()
    ];
    final total = weights.fold<double>(0, (a, b) => a + b);
    const topMargin = 0.04;
    const bottomMargin = 0.96;
    final usable = bottomMargin - topMargin;
    final gap = blocks.length > 1 ? 0.008 : 0.0;
    final out = <(ExtractBlock, double, double)>[];
    var y = topMargin;
    for (var i = 0; i < blocks.length; i++) {
      final h = usable * (weights[i] / total) - gap;
      out.add((blocks[i], y, y + h));
      y += h + gap;
    }
    return out;
  }

  /// Map a tap (as fractions of the rendered page image) to a block and
  /// a character position estimate inside it. The sentence within the
  /// block stays a vertical-fraction estimate: the extract carries
  /// block geometry, not sentence geometry.
  (ExtractBlock, int)? hitTest(
      List<ExtractBlock> blocks, double xFraction, double yFraction) {
    for (final (block, left, top, right, bottom) in boxes(blocks)) {
      if (xFraction >= left &&
          xFraction <= right &&
          yFraction >= top &&
          yFraction <= bottom) {
        final frac = ((yFraction - top) / (bottom - top)).clamp(0.0, 1.0);
        final charPos = (block.text.length * frac).round();
        return (block, charPos);
      }
    }
    return null;
  }
}
