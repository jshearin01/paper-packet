import '../core/extract_parser.dart';
import '../storage/app_database.dart';

/// Offline full-text search within the packet (spec 6.11).
///
/// Index source: the PC-supplied text extracts (document corpus) plus the
/// user's own transcripts and typed notes (notes corpus). Built at import
/// time into a local term table — no network, no embeddings, no semantic
/// search in v1. Results show the extract's own words as the snippet,
/// never a generated summary, and say which corpus matched.
class SearchHit {
  const SearchHit({
    required this.packetId,
    required this.itemId,
    required this.itemTitle,
    required this.page,
    required this.corpus,
    required this.snippet,
  });

  final String packetId;
  final String itemId;
  final String itemTitle;
  final int page;

  /// 'document' | 'your notes'
  final String corpus;
  final String snippet;
}

class SearchIndex {
  SearchIndex(this.db);

  final PacketDatabase db;

  Future<void> indexItemExtract(
      String packetId, String itemId, ExtractDocument doc) async {
    for (final block in doc.allBlocks) {
      await db.indexTerms(packetId, itemId, block.page, 'document', block.text);
    }
  }

  Future<void> indexNoteText(String packetId, String itemId, int page,
      String text) async {
    for (final para in text.split(RegExp(r'\n\s*\n'))) {
      final t = para.trim();
      if (t.isNotEmpty) {
        await db.indexTerms(packetId, itemId, page, 'your notes', t);
      }
    }
  }

  /// Plain substring match over indexed blocks — honest and sufficient at
  /// packet scale (<= 100 pages). Every query word must appear.
  Future<List<SearchHit>> search(String query, {String? packetId}) async {
    final words = query
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.isEmpty) return const [];
    final rows = await db.raw.query('search_terms');
    final titles = <String, String>{};
    final hits = <SearchHit>[];
    for (final row in rows) {
      if (packetId != null && row['packet_id'] != packetId) continue;
      final text = (row['snippet'] as String);
      final lower = text.toLowerCase();
      if (!words.every(lower.contains)) continue;
      final itemId = row['item_id'] as String;
      titles[itemId] ??= await _itemTitle(row['packet_id'] as String, itemId);
      hits.add(SearchHit(
        packetId: row['packet_id'] as String,
        itemId: itemId,
        itemTitle: titles[itemId]!,
        page: row['page'] as int,
        corpus: row['corpus'] as String,
        snippet: _snippetAround(text, words.first),
      ));
    }
    hits.sort((a, b) => a.page.compareTo(b.page));
    return hits;
  }

  Future<String> _itemTitle(String packetId, String itemId) async {
    final row = await db.itemRow(packetId, itemId);
    return (row?['title'] as String?) ?? itemId;
  }

  static String _snippetAround(String text, String word) {
    final idx = text.toLowerCase().indexOf(word.toLowerCase());
    if (idx < 0) return text.length > 160 ? '${text.substring(0, 160)}…' : text;
    final start = (idx - 60).clamp(0, text.length);
    final end = (idx + 100).clamp(0, text.length);
    return '${start > 0 ? '…' : ''}${text.substring(start, end)}${end < text.length ? '…' : ''}';
  }
}
