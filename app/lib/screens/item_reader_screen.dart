import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../app_services.dart';
import '../core/extract_parser.dart';
import '../core/text_anchor_resolver.dart';
import '../core/triggers.dart';
import '../handwriting/handwriting_recognizer.dart';
import '../models/anchor.dart';
import '../models/manifest.dart';
import '../models/note_meta.dart';
import '../recorder/recorder_service.dart';
import '../storage/annotation_store.dart';
import '../widgets/common.dart';
import '../widgets/note_card.dart';
import '../widgets/recording_bar.dart';

/// Screen 2 — Item Reader (spec 6.3, 6.4, 6.5, 6.6).
///
/// Persistent top bar: Back | title | Record | Done. Footer: page
/// position, prev/next, scrubber, bookmark. Pages are the pre-rendered
/// images shipped in the packet (disk cache fallback — never live PDF
/// decoding per turn, spec 6.3/L1). Tabs: Document | My Notes | Actions.
///
/// Gestures (spec 6.4, user call Oct 30, 2026): swipe left/right on the
/// document turns PAGES; the tabs change by tap only (the TabBarView
/// does not scroll). Tap — or double-tap — on a sentence selects it
/// for an anchored note: the selected block is highlighted with a
/// bold outline and an action card appears ("Add note" is the primary
/// action). Pen mode suspends both: drags draw ink instead of turning
/// pages, and taps do not select.
class ItemReaderScreen extends StatefulWidget {
  const ItemReaderScreen({
    super.key,
    required this.services,
    required this.packetId,
    required this.item,
    this.initialTab = 0,
    this.initialPage,
  });

  final AppServices services;
  final String packetId;
  final PacketItem item;
  final int initialTab;
  final int? initialPage;

  @override
  State<ItemReaderScreen> createState() => _ItemReaderScreenState();
}

class _ItemReaderScreenState extends State<ItemReaderScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabs;
  late PageController _pages;
  int _page = 1;
  int _blankPages = 0;
  ExtractDocument? _extract;
  List<NoteMeta> _notes = const [];
  List<InkStroke> _strokes = const [];
  List<InkPoint> _currentStroke = const [];
  // v1.9.23: the page area's size, captured by _pageView's
  // LayoutBuilder. Stroke points are normalised against THIS, not the
  // whole screen (see _strokeUpdate) — the old whole-screen box is why
  // drawings landed ~1 inch above the finger.
  Size _pageAreaSize = Size.zero;
  // Displayed image rect per page (BoxFit.contain of the rendered page
  // image inside the page area), once the image's pixel size decodes.
  final _imageRects = <int, Rect>{};
  final _decodingImageSize = <int>{};
  final _imageSizeFailed = <int>{};
  bool _annotate = false;
  bool _inkReadingMode = true;
  final _handwriting = HandwritingRecognizer();
  AnchorSelection? _selection;
  String? _reanchorNoteId;
  bool _bookmarked = false;

  AppServices get s => widget.services;
  int get _totalPages => widget.item.pages + _blankPages;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 3, vsync: this, initialIndex: widget.initialTab);
    _pages = PageController(initialPage: (widget.initialPage ?? 1) - 1);
    _load();
  }

  @override
  void dispose() {
    s.queue.userReading = false;
    _handwriting.close();
    _tabs.dispose();
    _pages.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final row = await s.db.itemRow(widget.packetId, widget.item.itemId);
    final extract = await s.store.extractFor(widget.packetId, widget.item);
    final notes = await s.db.notesForItem(widget.packetId, widget.item.itemId);
    final bookmarks = await s.db.bookmarks(widget.packetId, widget.item.itemId);
    if (mounted) {
      setState(() {
        _page = widget.initialPage ??
            (row?['last_page'] as int? ?? 1);
        _blankPages = row?['handwritten_pages'] as int? ?? 0;
        _extract = extract;
        _notes = notes;
        _bookmarked = bookmarks.contains(_page);
      });
      // The saved last_page may differ from the controller's initial
      // page; jump (no animation) so the view and the footer agree.
      if (_pages.hasClients && (_pages.page?.round() ?? 0) != _page - 1) {
        _pages.jumpToPage(_page - 1);
      }
      await _loadStrokes();
    }
  }

  Future<void> _loadStrokes() async {
    final strokes = await s.annotations
        .loadPage(widget.packetId, widget.item.itemId, _page);
    if (mounted) setState(() => _strokes = strokes);
  }

  Future<void> _goToPage(int page) async {
    final clamped = page.clamp(1, _totalPages);
    if (_pages.hasClients) {
      await _pages.animateToPage(clamped - 1,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut);
    } else {
      await _onPageChanged(clamped - 1);
    }
  }

  /// Runs once a page settles — swipe, footer buttons, or slider.
  Future<void> _onPageChanged(int index) async {
    final page = index + 1;
    if (page == _page) {
      // Same page (e.g. the load jump): just refresh the ink layer.
      await _loadStrokes();
      return;
    }
    setState(() {
      _page = page;
      _selection = null;
    });
    await s.db.updateItem(
        widget.packetId, widget.item.itemId, {'last_page': page});
    if ((await s.db.itemRow(widget.packetId, widget.item.itemId))?['status'] ==
        'not_started') {
      await s.db.updateItem(
          widget.packetId, widget.item.itemId, {'status': 'reading'});
    }
    // Page markers while recording; reading yields the queue (10.3).
    if (s.recorder.isRecording) s.recorder.recordPageMarker(page);
    s.queue.userReading = true;
    Future.delayed(const Duration(seconds: 2), () {
      s.queue.userReading = false;
      s.queue.kick();
    });
    final bookmarks = await s.db.bookmarks(widget.packetId, widget.item.itemId);
    setState(() => _bookmarked = bookmarks.contains(page));
    await _loadStrokes();
  }

  // --- recording ---------------------------------------------------------------

  Future<void> _startRecording({Anchor? anchor, String kind = 'voice_note'}) async {
    if (await s.recorder.shouldWarnLowBattery() && mounted) {
      final go = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Battery below 15%'),
          content: const Text(
              'Recording still works, but consider charging first.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel')),
            TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Record anyway')),
          ],
        ),
      );
      if (go != true) return;
    }
    try {
      await s.recorder.start(
        packetId: widget.packetId,
        itemId: widget.item.itemId,
        kind: kind,
        startPage: _page,
        anchor: anchor,
      );
    } on RecordingRefused catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
    if (mounted) setState(() {});
  }

  Future<void> _stopRecording() async {
    final meta = await s.recorder.stop();
    if (meta != null) {
      await s.queue.enqueueNote(meta);
      if (meta.kind == 'closing_decision') {
        await s.db.updateItem(widget.packetId, widget.item.itemId, {
          'status': 'decided',
          'decided_at': DateTime.now().toIso8601String(),
          'decision_note_id': meta.noteId,
        });
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('Decided — closing note is transcribing.')));
        }
      }
      // The note is saved either way; if the language model is still
      // downloading (or missing), say so plainly instead of leaving
      // the user wondering why no transcript appears.
      if (!await s.queue.transcriber.isModelReady() && mounted) {
        final dl = s.modelDownload;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(dl.isDownloading
                ? 'Note saved — it will transcribe once the language '
                    'model finishes downloading (${dl.percent ?? 0}%).'
                : 'Note saved — the language model is not downloaded '
                    'yet, so transcription is waiting.')));
      }
    }
    await _load();
  }

  /// Done flow (spec 6.6): a closing voice note is REQUIRED before the
  /// item can be marked complete. Park is the alternative close and
  /// needs no voice note.
  Future<void> _doneFlow() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Close this item'),
        content: const Text('Decision in one sentence.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, 'park'),
              child: const Text('Park instead')),
          TextButton(
              onPressed: () => Navigator.pop(context, 'record'),
              child: const Text('Record decision')),
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
        ],
      ),
    );
    if (choice == 'park') {
      await s.db.updateItem(
          widget.packetId, widget.item.itemId, {'status': 'parked'});
      if (mounted) Navigator.pop(context);
    } else if (choice == 'record') {
      await _startRecording(kind: 'closing_decision');
    }
  }

  // --- anchored notes ------------------------------------------------------------

  /// Tap (or double-tap) a sentence to select it for an anchored note.
  /// [page] is the page actually touched — with a PageView the touched
  /// page can differ from [_page] mid-swipe. Taps on the outer margin
  /// bands select nothing. In pen mode this is never called: taps and
  /// drags there are ink.
  void _selectAt(Offset localPosition, Size size, int page) {
    final extract = _extract;
    if (extract == null || page > widget.item.pages) return;
    if (extract.noTextLayer) {
      _regionAnchorDialog(page);
      return;
    }
    final blocks = extract.blocksOnPage(page);
    if (blocks.isEmpty) return;
    // v1.9.23: map the tap into IMAGE fractions through the displayed
    // image rect (BoxFit.contain letterboxes the portrait page image
    // inside the wider page area). Until the image size has decoded,
    // fall back to container fractions so taps still work.
    var xFraction = localPosition.dx / size.width;
    var yFraction = localPosition.dy / size.height;
    final rect = _imageRects[page];
    if (rect != null) {
      xFraction = (localPosition.dx - rect.left) / rect.width;
      yFraction = (localPosition.dy - rect.top) / rect.height;
      if (xFraction < 0 ||
          xFraction > 1 ||
          yFraction < 0 ||
          yFraction > 1) {
        return; // tap landed on the letterbox margin, not the page
      }
    }
    if (yFraction < 0.06 || yFraction > 0.94 || xFraction < 0.04 || xFraction > 0.96) {
      return; // margin: no text to anchor to
    }
    const estimator = BlockLayoutEstimator();
    final hit = estimator.hitTest(blocks, xFraction, yFraction);
    if (hit == null) return;
    final (block, charPos) = hit;
    final resolver = TextAnchorResolver(extract);
    final selection = resolver.sentenceAnchor(block: block, charPos: charPos);
    if (selection != null) setState(() => _selection = selection);
  }

  Future<void> _regionAnchorDialog(int page) async {
    var x = 0.3, y = 0.3, w = 0.4, h = 0.2;
    final anchor = await showDialog<Anchor>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text(_reanchorNoteId != null
              ? 'Move note to a page region'
              : 'Pin note to a page region'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('No text layer — this note will be pinned to a '
                  'page region.'),
              for (final (label, get, set) in <(String, double Function(), void Function(double))>[
                ('Left', () => x, (v) => x = v),
                ('Top', () => y, (v) => y = v),
                ('Width', () => w, (v) => w = v),
                ('Height', () => h, (v) => h = v),
              ])
                Row(
                  children: [
                    SizedBox(width: 56, child: Text(label)),
                    Expanded(
                      child: Slider(
                        value: get(),
                        onChanged: (v) => setLocal(() => set(v)),
                      ),
                    ),
                  ],
                ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel')),
            TextButton(
              onPressed: () => Navigator.pop(
                  context,
                  Anchor.region(
                      page: page, region: {'x': x, 'y': y, 'w': w, 'h': h})),
              child: Text(_reanchorNoteId != null
                  ? 'Move note here'
                  : 'Use this region'),
            ),
          ],
        ),
      ),
    );
    if (anchor != null) await _anchorChosen(anchor);
  }

  Future<void> _anchorChosen(Anchor anchor) async {
    if (_reanchorNoteId != null) {
      await s.db.updateNote(_reanchorNoteId!, {
        'anchor_json': jsonEncode(anchor.toJson()),
      });
      _reanchorNoteId = null;
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Note moved to the new sentence.')));
        _tabs.animateTo(1);
      }
      return;
    }
    if (!mounted) return;
    final action = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Note on this span'),
        content: Text(anchor.anchorQuote ?? 'Pinned to page $_page region.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, 'voice'),
              child: const Text('Record voice note')),
          TextButton(
              onPressed: () => Navigator.pop(context, 'text'),
              child: const Text('Type note')),
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
        ],
      ),
    );
    if (action == 'voice') {
      await _startRecording(anchor: anchor);
    } else if (action == 'text') {
      await _typeAnchoredNote(anchor);
    }
    setState(() => _selection = null);
  }

  Future<void> _typeAnchoredNote(Anchor anchor) async {
    final controller = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Typed note'),
        content: TextField(
          controller: controller,
          maxLines: 6,
          autofocus: true,
          decoration: InputDecoration(
              helperText: anchor.anchorQuote == null
                  ? 'Pinned to a page region.'
                  : 'Anchored to: “${anchor.anchorQuote}”'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(context, controller.text),
              child: const Text('Save')),
        ],
      ),
    );
    if (text == null || text.trim().isEmpty) return;
    final noteId = await s.notes.newNoteId(widget.packetId, DateTime.now());
    final meta = NoteMeta(
      noteId: noteId,
      packetId: widget.packetId,
      itemId: widget.item.itemId,
      kind: 'voice_note',
      noteType: 'text',
      anchor: anchor,
      createdAt: DateTime.now(),
      durationSec: 0,
      startPage: _page,
      pageMarkers: const [],
      starMarkersSec: const [],
      triggers: const [],
      status: 'ready',
      engine: null,
      transcriptionStatus: 'not_applicable',
      supersedesNoteId: null,
    );
    await s.notes.registerNote(meta, typedText: text);
    await _load();
  }

  /// Handwriting to text (spec 6.3, v1.9.8): the ink on this page is
  /// read on-device and offered back as editable text. Nothing is
  /// decided for the user — they review it, fix it, and save it as an
  /// ordinary typed note (which then travels in the return like any
  /// note). The ink itself stays on the page either way.
  Future<void> _convertHandwriting() async {
    if (_strokes.isEmpty) return;
    if (!await _handwriting.isModelReady()) {
      final download = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Handwriting model needed'),
          content: const Text(
              'Reading handwriting needs a small model, downloaded once '
              'over the internet. After that it works fully offline. '
              'Your ink stays on the page either way.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Not now')),
            TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Download')),
          ],
        ),
      );
      if (download != true) return;
      if (mounted) {
        showDialog(
          context: context,
          barrierDismissible: false,
          builder: (context) => const AlertDialog(
            content: Row(children: [
              CircularProgressIndicator(),
              SizedBox(width: 16),
              Text('Downloading handwriting model…'),
            ]),
          ),
        );
      }
      try {
        await _handwriting.downloadModel();
      } catch (_) {
        if (mounted) Navigator.pop(context);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('Couldn\'t download the handwriting model — '
                  'it needs an internet connection once. The ink stays '
                  'on the page.')));
        }
        return;
      }
      if (mounted) Navigator.pop(context);
    }
    HandwritingResult? result;
    try {
      result = await _handwriting.recognizePage(_strokes);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Handwriting recognition failed: $e')));
      }
      return;
    }
    if (result == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Couldn\'t read that handwriting — it stays on '
                'the page as ink.')));
      }
      return;
    }
    final controller = TextEditingController(text: result.text);
    final text = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Handwriting as text'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Check it, fix it, then save it as a note. '
                  'The ink stays on the page.'),
              const SizedBox(height: 8),
              TextField(
                controller: controller,
                maxLines: 6,
                autofocus: true,
              ),
              if (result!.alternates.isNotEmpty) ...[
                const SizedBox(height: 8),
                const Text('Other readings:',
                    style: TextStyle(fontSize: 12, color: Colors.black54)),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final alt in result!.alternates)
                      ActionChip(
                        label: Text(alt),
                        onPressed: () => setDialogState(
                            () => controller.text = alt),
                      ),
                  ],
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel')),
            TextButton(
                onPressed: () => Navigator.pop(context, controller.text),
                child: const Text('Save as note')),
          ],
        ),
      ),
    );
    if (text == null || text.trim().isEmpty) return;
    final noteId = await s.notes.newNoteId(widget.packetId, DateTime.now());
    final meta = NoteMeta(
      noteId: noteId,
      packetId: widget.packetId,
      itemId: widget.item.itemId,
      kind: 'voice_note',
      noteType: 'text',
      anchor: Anchor.region(page: _page, region: _inkBounds()),
      createdAt: DateTime.now(),
      durationSec: 0,
      startPage: _page,
      pageMarkers: const [],
      starMarkersSec: const [],
      triggers: extractTriggers(text),
      status: 'ready',
      engine: null,
      transcriptionStatus: 'not_applicable',
      supersedesNoteId: null,
    );
    await s.notes.registerNote(meta, typedText: text.trim());
    await _load();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Handwriting saved as a text note.')));
    }
  }

  /// The ink's bounding box, normalised 0..1, for the note's region
  /// anchor — so the text note stays pinned to where it was written.
  Map<String, double> _inkBounds() {
    var minX = 1.0, minY = 1.0, maxX = 0.0, maxY = 0.0;
    for (final stroke in _strokes) {
      for (final pt in stroke.points) {
        if (pt.x < minX) minX = pt.x;
        if (pt.y < minY) minY = pt.y;
        if (pt.x > maxX) maxX = pt.x;
        if (pt.y > maxY) maxY = pt.y;
      }
    }
    minX = minX.clamp(0.0, 1.0);
    minY = minY.clamp(0.0, 1.0);
    maxX = maxX.clamp(0.0, 1.0);
    maxY = maxY.clamp(0.0, 1.0);
    return {
      'x': minX,
      'y': minY,
      'w': (maxX - minX).clamp(0.01, 1.0),
      'h': (maxY - minY).clamp(0.01, 1.0),
    };
  }

  // --- build ---------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.item.title,
            maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          TextButton.icon(
            onPressed: s.recorder.isRecording
                ? _stopRecording
                : () => _startRecording(),
            icon: Icon(s.recorder.isRecording ? Icons.stop : Icons.mic),
            label: Text(s.recorder.isRecording ? 'Stop' : 'Record'),
          ),
          TextButton(
            onPressed: _doneFlow,
            child: const Text('Done', style: TextStyle(fontSize: 16)),
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          labelColor: Colors.black,
          tabs: const [
            Tab(text: 'Document'),
            Tab(text: 'My Notes'),
            Tab(text: 'Actions'),
          ],
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: TabBarView(
              controller: _tabs,
              // Tabs change by tap only: a horizontal swipe on the
              // document turns pages, never tabs.
              physics: const NeverScrollableScrollPhysics(),
              children: [
                _documentTab(),
                _myNotesTab(),
                _actionsTab(),
              ],
            ),
          ),
          RecordingBar(services: s, onStop: _stopRecording),
        ],
      ),
    );
  }

  Widget _documentTab() {
    return Column(
      children: [
        // Move mode (v1.9.11): after "Move attachment" on a note, the
        // screen waits for the new sentence. The banner says so and
        // offers the way out — before this, only a snackbar said it,
        // and it vanished after a few seconds.
        if (_reanchorNoteId != null)
          Container(
            width: double.infinity,
            color: Colors.amber.shade100,
            padding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Moving a note — tap the new sentence, then tap '
                    'Move note here.',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                TextButton(
                  onPressed: () => setState(() {
                    _reanchorNoteId = null;
                    _selection = null;
                  }),
                  child: const Text('Cancel move'),
                ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
          child: Text(
            _annotate
                ? 'Pen mode: drag to write — swiping is locked while you write. Use the arrows below to change page.'
                : 'Swipe left / right to turn pages · Tap a sentence to attach a note.',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, color: Colors.black54),
          ),
        ),
        Expanded(
          child: Stack(
            children: [
              PageView.builder(
                controller: _pages,
                itemCount: _totalPages,
                onPageChanged: _onPageChanged,
                // v1.9.15: in pen mode the page view cannot scroll at
                // all — before this, a horizontal writing stroke (a
                // capital E or G, or any left-to-right draw) was claimed
                // by the page view and turned the page mid-word. The
                // footer arrows and slider still turn pages in pen mode.
                physics: _annotate
                    ? const NeverScrollableScrollPhysics()
                    : const PageScrollPhysics(),
                itemBuilder: (context, index) => _pageView(index + 1),
              ),
              if (_selection != null) _selectionBar(),
            ],
          ),
        ),
        _readerFooter(),
      ],
    );
  }

  /// One page of the document: image, ink + anchor overlay, and the
  /// tap/double-tap selection gesture. In pen mode the same gestures
  /// draw ink instead (selection and page swipes are suspended).
  Widget _pageView(int page) {
    final blank = page > widget.item.pages;
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        // The page area size is what stroke points normalise against
        // (v1.9.23). A size change (rotation) invalidates the cached
        // image rects, which depend on the area.
        if (size != _pageAreaSize) {
          _pageAreaSize = size;
          _imageRects.clear();
        }
        return GestureDetector(
          onTapUp: _annotate ? null : (d) => _selectAt(d.localPosition, size, page),
          onDoubleTapDown:
              _annotate ? null : (d) => _selectAt(d.localPosition, size, page),
          onPanStart: _annotate ? _strokeStart : null,
          onPanUpdate: _annotate ? _strokeUpdate : null,
          onPanEnd: _annotate ? (_) => _strokeEnd() : null,
          child: Stack(
            children: [
              Positioned.fill(
                child: blank
                    ? Container(color: Colors.white)
                    : FutureBuilder(
                        future: s.pageImages.pageFile(
                            widget.packetId, widget.item, page),
                        builder: (context, snap) {
                          if (snap.data == null) {
                            return const Center(
                                child: Text('Page image unavailable'));
                          }
                          _ensureImageRect(page, snap.data!, size);
                          final img =
                              Image.file(snap.data!, fit: BoxFit.contain);
                          // In-app reading mode (spec 6.3, L8): the
                          // reader keeps its own Ink Paper B/W
                          // presentation; no system tile involved.
                          return _inkReadingMode
                              ? ColorFiltered(
                                  colorFilter: const ColorFilter.matrix(
                                      <double>[
                                        0.33, 0.33, 0.33, 0, 0,
                                        0.33, 0.33, 0.33, 0, 0,
                                        0.33, 0.33, 0.33, 0, 0,
                                        0, 0, 0, 1, 0,
                                      ]),
                                  child: img)
                              : img;
                        },
                      ),
              ),
              // Annotation layer + anchor highlights/markers.
              Positioned.fill(
                child: CustomPaint(
                  painter: _OverlayPainter(
                    strokes: _strokes,
                    currentStroke: _currentStroke,
                    selection: _selection,
                    anchoredNotes: _anchoredHereOn(page),
                    extract: _extract,
                    page: page,
                    imageRect: _imageRects[page],
                  ),
                ),
              ),
              if (_anchoredHereOn(page).isNotEmpty)
                Positioned(
                  right: 4,
                  top: 40,
                  child: ActionChip(
                    avatar: const Icon(Icons.comment, size: 16),
                    label: Text('${_anchoredHereOn(page).length}'),
                    onPressed: () => _showAnchoredHere(page),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  List<NoteMeta> _anchoredHereOn(int page) => _notes
      .where((n) => n.anchor != null && n.anchor!.page == page)
      .toList();

  Widget _selectionBar() {
    final sel = _selection!;
    return Positioned(
      left: 8,
      right: 8,
      bottom: 8,
      child: Card(
        elevation: 0,
        shape: RoundedRectangleBorder(
            side: const BorderSide(color: Colors.black, width: 1.5),
            borderRadius: BorderRadius.circular(6)),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                  _reanchorNoteId != null
                      ? 'Move note here'
                      : (sel.expandedToBlock
                          ? 'Selected paragraph / bullets'
                          : 'Selected sentence'),
                  style: const TextStyle(
                      fontSize: 12, fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              Text(sel.anchor.anchorQuote ?? '',
                  maxLines: 3, overflow: TextOverflow.ellipsis),
              Row(
                children: [
                  TextButton(
                    onPressed: () {
                      final resolver = TextAnchorResolver(_extract!);
                      setState(() => _selection = sel.expandedToBlock
                          ? resolver.shrinkToSentence(sel, sel.anchor.charStart ?? 0)
                          : resolver.expandToBlock(sel));
                    },
                    child: Text(sel.expandedToBlock
                        ? 'Back to sentence'
                        : 'Expand to paragraph / bullet'),
                  ),
                  // v1.9.23: grow the selection across blocks — a whole
                  // paragraph run or several bullets — once expanded.
                  TextButton(
                    onPressed: sel.expandedToBlock
                        ? () {
                            final resolver = TextAnchorResolver(_extract!);
                            setState(
                                () => _selection = resolver.extendUp(sel));
                          }
                        : null,
                    child: const Text('Include previous'),
                  ),
                  TextButton(
                    onPressed: sel.expandedToBlock
                        ? () {
                            final resolver = TextAnchorResolver(_extract!);
                            setState(
                                () => _selection = resolver.extendDown(sel));
                          }
                        : null,
                    child: const Text('Include next'),
                  ),
                  const Spacer(),
                  TextButton(
                      // Cancel also leaves move mode: before v1.9.11 it
                      // only cleared the selection, so the app stayed
                      // silently armed to move the note.
                      onPressed: () => setState(() {
                            _selection = null;
                            _reanchorNoteId = null;
                          }),
                      child: const Text('Cancel')),
                  const SizedBox(width: 4),
                  ElevatedButton(
                      onPressed: () => _anchorChosen(sel.anchor),
                      child: Text(_reanchorNoteId != null
                          ? 'Move note here'
                          : 'Add note')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showAnchoredHere(int page) {
    showModalBottomSheet<void>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final note in _anchoredHereOn(page))
              ListTile(
                title: Text(note.anchor!.anchorQuote ??
                    'Region — page ${note.anchor!.page}'),
                subtitle: Text(
                    '${noteKindLabel(note)} — ${formatClock(note.createdAt)}'),
                onTap: () {
                  Navigator.pop(context);
                  _tabs.animateTo(1);
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _readerFooter() {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          children: [
            IconButton(
                icon: const Icon(Icons.chevron_left),
                onPressed: _page > 1 ? () => _goToPage(_page - 1) : null),
            Text('Page $_page of $_totalPages'),
            IconButton(
                icon: const Icon(Icons.chevron_right),
                onPressed:
                    _page < _totalPages ? () => _goToPage(_page + 1) : null),
            Expanded(
              child: Slider(
                value: _page.toDouble(),
                min: 1,
                max: _totalPages.toDouble(),
                divisions: _totalPages > 1 ? _totalPages - 1 : 1,
                onChanged: (v) => _goToPage(v.round()),
              ),
            ),
            IconButton(
              icon: Icon(_bookmarked ? Icons.bookmark : Icons.bookmark_border),
              tooltip: 'Bookmark this page',
              onPressed: () async {
                await s.db.toggleBookmark(
                    widget.packetId, widget.item.itemId, _page);
                setState(() => _bookmarked = !_bookmarked);
              },
            ),
            IconButton(
              icon: Icon(_annotate ? Icons.edit_off : Icons.edit),
              tooltip: _annotate ? 'Stop annotating' : 'Annotate with pen',
              onPressed: () => setState(() => _annotate = !_annotate),
            ),
            if (_annotate) ...[
              IconButton(
                icon: const Icon(Icons.undo),
                tooltip: 'Undo stroke',
                onPressed: _strokes.isEmpty
                    ? null
                    : () async {
                        final updated = [..._strokes]..removeLast();
                        setState(() => _strokes = updated);
                        await s.annotations.savePage(widget.packetId,
                            widget.item.itemId, _page, updated);
                      },
              ),
              IconButton(
                icon: const Icon(Icons.clear),
                tooltip: 'Erase page ink',
                onPressed: () async {
                  setState(() => _strokes = const []);
                  await s.annotations.savePage(
                      widget.packetId, widget.item.itemId, _page, const []);
                },
              ),
              IconButton(
                icon: const Icon(Icons.text_fields),
                tooltip: 'Convert handwriting to text',
                onPressed:
                    _strokes.isEmpty ? null : () => _convertHandwriting(),
              ),
            ],
            IconButton(
              icon: const Icon(Icons.note_add),
              tooltip: 'Add blank handwritten page',
              onPressed: () async {
                final next = _blankPages + 1;
                await s.db.updateItem(widget.packetId, widget.item.itemId,
                    {'handwritten_pages': next});
                setState(() => _blankPages = next);
                await _goToPage(widget.item.pages + next);
              },
            ),
            IconButton(
              icon: Icon(_inkReadingMode
                  ? Icons.contrast
                  : Icons.contrast_outlined),
              tooltip: 'Ink Paper reading mode (in-app)',
              onPressed: () =>
                  setState(() => _inkReadingMode = !_inkReadingMode),
            ),
          ],
        ),
      ),
    );
  }

  // --- annotation stroke capture -------------------------------------------------
  // Stylus input arrives as pointer events on the gesture detector; the
  // platform's palm rejection (official T-Pen, AT-33) keeps resting-palm
  // touches out of the pen path. Points are normalised to page coords.

  void _strokeStart(DragStartDetails d) {
    setState(() => _currentStroke = const []);
  }

  void _strokeUpdate(DragUpdateDetails d) {
    // v1.9.23: d.localPosition is relative to the GestureDetector (the
    // page area), so it MUST be normalised against the page area's
    // size. The old code used context.findRenderObject() — the whole
    // screen including AppBar/tabs/footer — which shrank every y
    // fraction and drew each stroke above the finger. _pageAreaSize is
    // captured by _pageView's LayoutBuilder; the context lookup stays
    // only as a fallback for the first stroke before layout runs.
    var size = _pageAreaSize;
    if (size.isEmpty) {
      final box = context.findRenderObject() as RenderBox?;
      if (box == null) return;
      size = box.size;
    }
    setState(() {
      _currentStroke = [
        ..._currentStroke,
        AnnotationStore.normalised(d.localPosition, size, 0.5),
      ];
    });
  }

  /// Displayed image rect for [page]: BoxFit.contain of the rendered
  /// page image inside the page area. Decoded once per page from the
  /// image file and cached; a null size keeps the old full-area mapping
  /// until the decode lands.
  void _ensureImageRect(int page, File file, Size area) {
    if (_imageRects.containsKey(page) ||
        _decodingImageSize.contains(page) ||
        _imageSizeFailed.contains(page)) {
      return;
    }
    _decodingImageSize.add(page);
    _decodeImageSize(file).then((imageSize) {
      _decodingImageSize.remove(page);
      if (!mounted) return;
      if (imageSize == null) {
        _imageSizeFailed.add(page);
        return;
      }
      final rect = _containRect(area, imageSize);
      if (_imageRects[page] != rect) {
        setState(() => _imageRects[page] = rect);
      }
    });
  }

  Future<Size?> _decodeImageSize(File file) async {
    try {
      final bytes = await file.readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final image = frame.image;
      final size = Size(image.width.toDouble(), image.height.toDouble());
      image.dispose();
      return size;
    } catch (_) {
      return null;
    }
  }

  Rect _containRect(Size container, Size image) {
    if (image.width <= 0 ||
        image.height <= 0 ||
        container.width <= 0 ||
        container.height <= 0) {
      return Rect.fromLTWH(0, 0, container.width, container.height);
    }
    final scale = math.min(
        container.width / image.width, container.height / image.height);
    final w = image.width * scale;
    final h = image.height * scale;
    return Rect.fromLTWH(
        (container.width - w) / 2, (container.height - h) / 2, w, h);
  }

  Future<void> _strokeEnd() async {
    if (_currentStroke.length < 2) {
      setState(() => _currentStroke = const []);
      return;
    }
    final updated = [..._strokes, InkStroke(points: _currentStroke)];
    setState(() {
      _strokes = updated;
      _currentStroke = const [];
    });
    await s.annotations
        .savePage(widget.packetId, widget.item.itemId, _page, updated);
  }

  // --- My Notes tab ----------------------------------------------------------------

  Widget _myNotesTab() {
    final anchored = _notes.where((n) => n.anchor != null).toList()
      ..sort((a, b) {
        final pa = a.anchor!.page.compareTo(b.anchor!.page);
        if (pa != 0) return pa;
        final ba = a.anchor!.blockId ?? '';
        final bb = b.anchor!.blockId ?? '';
        return ba.compareTo(bb);
      });
    final plain = _notes.where((n) => n.anchor == null).toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        if (_notes.isEmpty)
          const Text('No notes on this item yet. Record from the top bar, '
              'or tap text in the document to anchor a note.'),
        if (anchored.isNotEmpty) ...[
          const SectionHeading('Anchored notes (document order)'),
          for (final note in anchored)
            NoteCard(
              services: s,
              meta: note,
              onMarkerTap: (page, tSec) async {
                _tabs.animateTo(0);
                await _goToPage(page);
                await s.playback.play(note.noteId);
                await s.playback.seekToMarker(tSec);
              },
              onMoveAnchor: () {
                _reanchorNoteId = note.noteId;
                _tabs.animateTo(0);
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                    content: Text('Tap the new sentence, then tap '
                        'Move note here.')));
              },
              onDetachAnchor: _load,
              onDeleted: _load,
            ),
        ],
        if (plain.isNotEmpty) ...[
          const SectionHeading('Item notes (chronological)'),
          for (final note in plain)
            NoteCard(
              services: s,
              meta: note,
              onMarkerTap: (page, tSec) async {
                _tabs.animateTo(0);
                await _goToPage(page);
                await s.playback.play(note.noteId);
                await s.playback.seekToMarker(tSec);
              },
              onDeleted: _load,
            ),
        ],
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () => _startRecording(),
          icon: const Icon(Icons.mic),
          label: const Text('Record a note on this item'),
        ),
      ],
    );
  }

  // --- Actions tab ------------------------------------------------------------------
  // Entries are created ONLY by the trigger-phrase rule (spec 7.2) plus
  // lines the user adds manually here. Nothing else creates entries.

  Widget _actionsTab() {
    return FutureBuilder(
      future: _actionsData(),
      builder: (context, snap) {
        final data = snap.data;
        if (data == null) return const Center(child: Text('Loading…'));
        final (entries, checked) = data;
        final toDo = entries
            .where((e) => e.$1 == 'Actions' && !checked.contains(e.$3))
            .length;
        final done = entries
            .where((e) => e.$1 == 'Actions' && checked.contains(e.$3))
            .length;
        return ListView(
          padding: const EdgeInsets.all(12),
          children: [
            const Text('Actions are things to do that you mentioned in '
                'your notes. Say "Action item: …" in a voice note — or '
                'type it — and it appears here, word for word. Check it '
                'off when it is done. "Decision: …" and "Question: …" '
                'work the same way.'),
            if (entries.isEmpty) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                    border: Border.all(color: Colors.black, width: 1.5)),
                child: const Text('No actions yet. In your next voice '
                    'note, try saying: "Action item: Email Priya the '
                    'revised timeline" — it will appear here '
                    'automatically. Or add one by hand with the button '
                    'below.'),
              ),
            ],
            if (entries.any((e) => e.$1 == 'Actions')) ...[
              SectionHeading('Actions'),
              Text('$toDo to do · $done done — tap the box when one is '
                  'finished.',
                  style: const TextStyle(fontSize: 12, color: Colors.black54)),
            ],
            for (final heading in ['Actions', 'Decisions', 'Questions'])
              if (entries.any((e) => e.$1 == heading)) ...[
                if (heading != 'Actions') SectionHeading(heading),
                if (heading == 'Decisions')
                  const Text('Decisions you recorded in your notes.',
                      style: TextStyle(fontSize: 12, color: Colors.black54)),
                if (heading == 'Questions')
                  const Text('Questions to answer, or to ask someone.',
                      style: TextStyle(fontSize: 12, color: Colors.black54)),
                for (final (h, text, key) in entries.where((e) => e.$1 == heading))
                  if (h == 'Actions')
                    CheckboxListTile(
                      value: checked.contains(key),
                      title: Text(text),
                      onChanged: (v) async {
                        final updated = {...checked};
                        if (v == true) {
                          updated.add(key);
                        } else {
                          updated.remove(key);
                        }
                        await s.db.setSetting(_checkedKey, jsonEncode(updated.toList()));
                        setState(() {});
                      },
                    )
                  else
                    ListTile(title: Text(text), leading: const Icon(Icons.remove)),
              ],
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _addManualLine,
              icon: const Icon(Icons.add),
              label: const Text('Add a line manually'),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () async {
                await s.db.updateItem(widget.packetId, widget.item.itemId,
                    {'status': 'parked'});
                if (mounted) Navigator.pop(context);
              },
              child: const Text('Park this item'),
            ),
          ],
        );
      },
    );
  }

  String get _checkedKey =>
      'actions_checked_${widget.packetId}_${widget.item.itemId}';

  Future<(List<(String, String, String)>, Set<String>)> _actionsData() async {
    final notes = await s.db.notesForItem(widget.packetId, widget.item.itemId);
    final entries = <(String, String, String)>[];
    for (final note in notes) {
      for (var i = 0; i < note.triggers.length; i++) {
        final t = note.triggers[i];
        final heading = switch (t.type) {
          'action' => 'Actions',
          'decision' => 'Decisions',
          _ => 'Questions',
        };
        entries.add((heading, t.text, '${note.noteId}|$i'));
      }
    }
    final manual = await s.db.getSetting('manual_actions_${widget.packetId}_${widget.item.itemId}');
    if (manual != null) {
      for (final e in (jsonDecode(manual) as List)) {
        final m = Map<String, dynamic>.from(e as Map);
        entries.add((m['heading'] as String, m['text'] as String, 'manual|${m['text']}'));
      }
    }
    final stored = await s.db.getSetting(_checkedKey);
    final checked = stored == null
        ? <String>{}
        : (jsonDecode(stored) as List).map((e) => e as String).toSet();
    return (entries, checked);
  }

  Future<void> _addManualLine() async {
    final controller = TextEditingController();
    var kind = 'Actions';
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: const Text('Add a line'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButton<String>(
                value: kind,
                items: const [
                  DropdownMenuItem(value: 'Actions', child: Text('Action')),
                  DropdownMenuItem(value: 'Decisions', child: Text('Decision')),
                  DropdownMenuItem(value: 'Questions', child: Text('Question')),
                ],
                onChanged: (v) => setLocal(() => kind = v ?? 'Actions'),
              ),
              TextField(controller: controller, autofocus: true),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel')),
            TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Add')),
          ],
        ),
      ),
    );
    if (saved != true || controller.text.trim().isEmpty) return;
    final key = 'manual_actions_${widget.packetId}_${widget.item.itemId}';
    final existing = await s.db.getSetting(key);
    final list = existing == null ? <dynamic>[] : jsonDecode(existing) as List;
    list.add({'heading': kind, 'text': controller.text.trim()});
    await s.db.setSetting(key, jsonEncode(list));
    setState(() {});
  }
}

/// Draws ink strokes, the current selection highlight, and anchor bands.
class _OverlayPainter extends CustomPainter {
  _OverlayPainter({
    required this.strokes,
    required this.currentStroke,
    required this.selection,
    required this.anchoredNotes,
    required this.extract,
    required this.page,
    this.imageRect,
  });

  final List<InkStroke> strokes;
  final List<InkPoint> currentStroke;
  final AnchorSelection? selection;
  final List<NoteMeta> anchoredNotes;
  final ExtractDocument? extract;
  final int page;

  /// Displayed image rect (BoxFit.contain) for this page, or null while
  /// the image size is still decoding — then image fractions map onto
  /// the whole area, as before.
  final Rect? imageRect;

  /// Map an image-fraction rectangle onto container coordinates through
  /// the displayed image rect (v1.9.23 letterbox fix). Strokes are NOT
  /// mapped here: they are stored in container fractions already.
  /// [size] is the paint area, passed in from [paint] — it is not a
  /// field of this painter.
  Rect _mapRect(
      Size size, double left, double top, double right, double bottom) {
    final r = imageRect;
    if (r == null) {
      return Rect.fromLTRB(left * size.width, top * size.height,
          right * size.width, bottom * size.height);
    }
    return Rect.fromLTRB(r.left + left * r.width, r.top + top * r.height,
        r.left + right * r.width, r.top + bottom * r.height);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final ink = Paint()
      ..color = Colors.black
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    void drawStroke(List<InkPoint> points, double width) {
      if (points.length < 2) return;
      ink.strokeWidth = width;
      final path = Path()
        ..moveTo(points.first.x * size.width, points.first.y * size.height);
      for (final pt in points.skip(1)) {
        path.lineTo(pt.x * size.width, pt.y * size.height);
      }
      canvas.drawPath(path, ink);
    }

    for (final stroke in strokes) {
      drawStroke(stroke.points, stroke.width);
    }
    drawStroke(currentStroke, 2.0);

    // Anchor highlights: real block boxes when the extract carries them,
    // estimated bands otherwise (see BlockLayoutEstimator).
    if (extract != null && !extract!.noTextLayer) {
      final blocks = extract!.blocksOnPage(page);
      const estimator = BlockLayoutEstimator();
      final boxes = estimator.boxes(blocks);
      final highlight = Paint()..color = Colors.black.withValues(alpha: 0.10);

      /// Merged image-fraction rect covering the boxes from [firstId]
      /// through [lastId] in page order, or null when either is absent.
      Rect? rangeRect(String firstId, String? lastId) {
        final first = boxes.indexWhere((b) => b.$1.blockId == firstId);
        final last = boxes.indexWhere(
            (b) => b.$1.blockId == (lastId ?? firstId));
        if (first < 0 || last < 0 || last < first) return null;
        var left = double.infinity;
        var top = double.infinity;
        var right = double.negativeInfinity;
        var bottom = double.negativeInfinity;
        for (var i = first; i <= last; i++) {
          final box = boxes[i];
          if (box.$2 < left) left = box.$2;
          if (box.$3 < top) top = box.$3;
          if (box.$4 > right) right = box.$4;
          if (box.$5 > bottom) bottom = box.$5;
        }
        return _mapRect(size, left, top, right, bottom);
      }

      for (final note in anchoredNotes) {
        final a = note.anchor!;
        if (a.isText && a.blockId != null) {
          final rect = rangeRect(a.blockId!, a.endBlockId);
          if (rect != null) canvas.drawRect(rect, highlight);
        } else if (a.region != null) {
          final r = a.region!;
          canvas.drawRect(
            _mapRect(size, r['x']!, r['y']!, r['x']! + r['w']!,
                r['y']! + r['h']!),
            highlight,
          );
        }
      }
      final sel = selection;
      if (sel != null) {
        final rect = rangeRect(sel.block.blockId, sel.lastBlock.blockId);
        if (rect != null) {
          // Strong fill, bold outline, and a solid left bar — the
          // selection must read as a selection at a glance, not as
          // a faint smudge (the old 0.18 alpha band did not).
          canvas.drawRect(
              rect, Paint()..color = Colors.black.withValues(alpha: 0.22));
          canvas.drawRect(
              rect,
              Paint()
                ..color = Colors.black
                ..style = PaintingStyle.stroke
                ..strokeWidth = 2);
          canvas.drawRect(
              Rect.fromLTWH(rect.left, rect.top, 6, rect.height),
              Paint()..color = Colors.black);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_OverlayPainter old) =>
      old.strokes != strokes ||
      old.currentStroke != currentStroke ||
      old.selection != selection ||
      old.anchoredNotes.length != anchoredNotes.length ||
      old.page != page ||
      old.imageRect != imageRect;
}
