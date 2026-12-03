import 'package:flutter/material.dart';

import '../app_services.dart';
import '../search/search_index.dart';
import 'item_reader_screen.dart';

/// Offline full-text search within the packet (spec 6.11): searches the
/// current day's packets over the PC-supplied extracts plus the user's
/// own transcripts. Results show item, page, and the extract's own words
/// as the snippet, and say which corpus matched. Tapping a result opens
/// the item at that page.
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key, required this.services});

  final AppServices services;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _controller = TextEditingController();
  List<SearchHit> _hits = const [];
  bool _searched = false;

  AppServices get s => widget.services;

  Future<void> _run() async {
    final hits = await s.searchIndex.search(_controller.text.trim());
    if (mounted) {
      setState(() {
        _hits = hits;
        _searched = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Search this packet')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _controller,
                    decoration: const InputDecoration(
                      hintText: 'Words to find (offline, this packet only)',
                      border: OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => _run(),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(onPressed: _run, child: const Text('Search')),
              ],
            ),
          ),
          Expanded(
            child: !_searched
                ? const Center(child: Text('Searches document text and '
                    'your own notes. Nothing leaves the tablet.'))
                : _hits.isEmpty
                    ? const Center(child: Text('No matches in this packet.'))
                    : ListView.builder(
                        itemCount: _hits.length,
                        itemBuilder: (context, i) {
                          final hit = _hits[i];
                          return ListTile(
                            title: Text('${hit.itemTitle} — p.${hit.page}'),
                            subtitle: Text(
                                '[${hit.corpus}] ${hit.snippet}'),
                            onTap: () async {
                              final manifest =
                                  await s.db.manifestOf(hit.packetId);
                              final item = manifest?.items
                                  .where((e) => e.itemId == hit.itemId)
                                  .firstOrNull;
                              if (item == null || !context.mounted) return;
                              await Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) => ItemReaderScreen(
                                            services: s,
                                            packetId: hit.packetId,
                                            item: item,
                                            initialPage: hit.page,
                                          )));
                            },
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}
