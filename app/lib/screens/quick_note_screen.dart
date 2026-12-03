import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../app_services.dart';
import '../core/debug_log.dart';
import '../core/triggers.dart';
import '../handwriting/handwriting_recognizer.dart';
import '../models/note_meta.dart';
import '../recorder/recorder_service.dart';
import '../storage/annotation_store.dart';
import '../widgets/common.dart';

/// Quick Note (spec 6.8): a capture with no item attached, stamped only
/// with time. It gets the same on-device transcription as attached
/// notes, counts on Home, and is not finished until triaged.
///
/// v1.9.12: the note is the user's choice of voice or text. Text mode
/// has a typed field plus a stylus pad: write or draw with the pen,
/// convert handwriting to text (same on-device ML Kit reading as the
/// reader), and the drawing itself is saved with the note as
/// drawing.png, so a sketch survives even when it is not words.
class QuickNoteScreen extends StatefulWidget {
  const QuickNoteScreen({super.key, required this.services});

  final AppServices services;

  @override
  State<QuickNoteScreen> createState() => _QuickNoteScreenState();
}

class _QuickNoteScreenState extends State<QuickNoteScreen> {
  bool _recording = false;
  String? _message;
  String _mode = 'voice';

  // Text mode.
  final _textController = TextEditingController();
  final _padKey = GlobalKey();
  final _handwriting = HandwritingRecognizer();
  List<InkStroke> _strokes = const [];
  List<InkPoint> _currentStroke = const [];
  bool _saving = false;
  bool _converting = false;
  // v1.9.16: the pad is a scrollable canvas, not a fixed 220px box.
  // The viewport shows ~420px; the canvas underneath is taller and
  // grows with More space. _drawing locks both scroll views while a
  // stroke is in progress, so writing never scrolls the screen.
  double _canvasHeight = 900;
  bool _drawing = false;
  final _padScroll = ScrollController();

  AppServices get s => widget.services;

  @override
  void dispose() {
    _textController.dispose();
    _padScroll.dispose();
    super.dispose();
  }

  /// Add another 450px of canvas and scroll to it (v1.9.16).
  void _moreSpace() {
    setState(() => _canvasHeight += 450);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_padScroll.hasClients) {
        _padScroll.animateTo(
          _padScroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<String> _currentPacketId() async {
    final packets = await s.db
        .packetRows(date: DateTime.now().toIso8601String().substring(0, 10));
    if (packets.isNotEmpty) return packets.last['packet_id'] as String;
    // No packet today: file under a dated ad-hoc packet id so the note
    // still exists inside the folder contract.
    final now = DateTime.now();
    return '${now.toIso8601String().substring(0, 10)}_p0';
  }

  Future<void> _toggle() async {
    if (_recording) {
      final meta = await s.recorder.stop();
      if (meta != null) await s.queue.enqueueNote(meta);
      final modelReady = await s.queue.transcriber.isModelReady();
      final dl = s.modelDownload;
      setState(() {
        _recording = false;
        _message = 'Quick note saved — it will appear in Triage until '
            'you attach it to an item or mark it General.'
            '${modelReady ? '' : dl.isDownloading ? ' The language model is still downloading (${dl.percent ?? 0}%), so transcription waits until it finishes.' : ' The language model is not downloaded yet, so transcription is waiting.'}';
      });
      return;
    }
    try {
      final packetId = await _currentPacketId();
      await s.recorder.start(
        packetId: packetId,
        itemId: null,
        kind: 'quick_note',
        startPage: null,
      );
      setState(() {
        _recording = true;
        _message = null;
      });
    } on RecordingRefused catch (e) {
      setState(() => _message = e.message);
    }
  }

  // --- text mode ------------------------------------------------------------

  // Raw pointer events, not a GestureDetector: the pad lives inside
  // a scroll view, and a GestureDetector would lose vertical strokes
  // to scrolling. Pointer events go straight to the pad.
  void _padStart(Offset local) {
    setState(() {
      _drawing = true;
      _currentStroke = const [];
    });
  }

  void _padUpdate(Offset local) {
    final box =
        _padKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    setState(() {
      _currentStroke = [
        ..._currentStroke,
        AnnotationStore.normalised(local, box.size, 0.5),
      ];
    });
  }

  void _padEnd() {
    if (_currentStroke.length < 2) {
      setState(() {
        _drawing = false;
        _currentStroke = const [];
      });
      return;
    }
    setState(() {
      _drawing = false;
      _strokes = [..._strokes, InkStroke(points: _currentStroke)];
      _currentStroke = const [];
    });
  }

  /// Read the pad's handwriting into the text field for review — the
  /// same on-device reading as the reader's Convert button. The ink
  /// stays on the pad, so more writing can be converted after it.
  Future<void> _convertPad() async {
    if (_strokes.isEmpty || _converting) return;
    setState(() => _converting = true);
    try {
      if (!await _handwriting.isModelReady()) {
        final download = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Handwriting model needed'),
            content: const Text(
                'Reading handwriting needs a small model, downloaded once '
                'over the internet. After that it works fully offline. '
                'Your ink stays on the pad either way.'),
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
                    'on the pad.')));
          }
          return;
        }
        if (mounted) Navigator.pop(context);
      }
      HandwritingResult? result;
      try {
        final box =
            _padKey.currentContext?.findRenderObject() as RenderBox?;
        result = await _handwriting.recognizePage(
          _strokes,
          width: box?.size.width,
          height: box?.size.height,
        );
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
              content: Text('Couldn\'t read that handwriting — it stays '
                  'on the pad as ink.')));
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
                const Text('Check it, fix it, then use it — it goes into '
                    'the text field above.'),
                const SizedBox(height: 8),
                TextField(
                  controller: controller,
                  maxLines: 6,
                  autofocus: true,
                ),
                if (result!.alternates.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  const Text('Other readings:',
                      style:
                          TextStyle(fontSize: 12, color: Colors.black54)),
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
                  child: const Text('Use this text')),
            ],
          ),
        ),
      );
      if (text != null && text.trim().isNotEmpty && mounted) {
        setState(() {
          final existing = _textController.text;
          _textController.text = existing.trim().isEmpty
              ? text.trim()
              : '${existing.trim()}\n${text.trim()}';
        });
      }
    } finally {
      if (mounted) setState(() => _converting = false);
    }
  }

  /// Render the pad's ink to a PNG (2x for crispness) for the note,
  /// cropped to the ink's bounding box (v1.9.16) — the canvas may be
  /// much taller than the writing once More space has been used, and
  /// the blank space should not bloat the image.
  Future<Uint8List?> _renderInkPng() async {
    final box =
        _padKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || _strokes.isEmpty) return null;
    final size = box.size;
    var minX = 1.0, minY = 1.0, maxX = 0.0, maxY = 0.0;
    for (final stroke in _strokes) {
      for (final pt in stroke.points) {
        if (pt.x < minX) minX = pt.x;
        if (pt.y < minY) minY = pt.y;
        if (pt.x > maxX) maxX = pt.x;
        if (pt.y > maxY) maxY = pt.y;
      }
    }
    const margin = 0.03;
    minX = (minX - margin).clamp(0.0, 1.0);
    minY = (minY - margin).clamp(0.0, 1.0);
    maxX = (maxX + margin).clamp(0.0, 1.0);
    maxY = (maxY + margin).clamp(0.0, 1.0);
    final w = (maxX - minX) * size.width;
    final h = (maxY - minY) * size.height;
    if (w <= 0 || h <= 0) return null;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawColor(Colors.white, BlendMode.src);
    // Shift the crop region to the origin, then scale 2x.
    canvas.translate(-minX * size.width * 2, -minY * size.height * 2);
    canvas.scale(2);
    final paint = Paint()
      ..color = Colors.black
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.0;
    for (final stroke in _strokes) {
      if (stroke.points.length < 2) continue;
      final path = Path()
        ..moveTo(stroke.points.first.x * size.width,
            stroke.points.first.y * size.height);
      for (final pt in stroke.points.skip(1)) {
        path.lineTo(pt.x * size.width, pt.y * size.height);
      }
      canvas.drawPath(path, paint);
    }
    final picture = recorder.endRecording();
    final image =
        await picture.toImage((w * 2).round(), (h * 2).round());
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    return bytes?.buffer.asUint8List();
  }

  Future<void> _saveTextNote() async {
    final text = _textController.text.trim();
    final hasInk = _strokes.isNotEmpty;
    if ((text.isEmpty && !hasInk) || _saving) return;
    setState(() => _saving = true);
    try {
      final packetId = await _currentPacketId();
      final noteId = await s.notes.newNoteId(packetId, DateTime.now());
      final meta = NoteMeta(
        noteId: noteId,
        packetId: packetId,
        itemId: null,
        kind: 'voice_note',
        noteType: 'text',
        anchor: null,
        createdAt: DateTime.now(),
        durationSec: 0,
        startPage: null,
        pageMarkers: const [],
        starMarkersSec: const [],
        triggers: extractTriggers(text),
        status: 'ready',
        engine: null,
        transcriptionStatus: 'not_applicable',
        supersedesNoteId: null,
      );
      await s.notes.registerNote(meta, typedText: text);
      if (hasInk) {
        final png = await _renderInkPng();
        if (png != null) {
          await s.store.drawingFile(packetId, noteId).writeAsBytes(png);
        }
      }
      DebugLog.instance.verbose('quick-note',
          'text note $noteId saved (ink: $hasInk)');
      setState(() {
        _message = 'Text note saved — it will appear in Triage until you '
            'attach it to an item or mark it General.'
            '${hasInk ? ' The drawing is saved with it.' : ''}';
        _textController.clear();
        _strokes = const [];
        _currentStroke = const [];
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Quick Note')),
      body: SingleChildScrollView(
        physics: _drawing
            ? const NeverScrollableScrollPhysics()
            : const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(
                    value: 'voice',
                    label: Text('Voice'),
                    icon: Icon(Icons.mic)),
                ButtonSegment(
                    value: 'text',
                    label: Text('Text'),
                    icon: Icon(Icons.edit)),
              ],
              selected: {_mode},
              onSelectionChanged:
                  _recording ? null : (v) => setState(() => _mode = v.first),
            ),
            const SizedBox(height: 24),
            if (_mode == 'voice') ...[
              // The recorder ticks every 250 ms while recording; this
              // rebuilds on those ticks, so the timer actually moves.
              // Before v1.9.9 nothing listened, and the display sat at
              // 00:00 for the whole recording.
              ListenableBuilder(
                listenable: s.recorder,
                builder: (context, _) => Text(
                  _recording
                      ? formatDurationSec(s.recorder.elapsed.inSeconds)
                      : 'Unattached voice note',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: 200,
                height: 200,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.black,
                    foregroundColor: Colors.white,
                    shape: const CircleBorder(),
                  ),
                  onPressed: _toggle,
                  child: Text(_recording ? 'STOP' : 'RECORD',
                      style: const TextStyle(fontSize: 24)),
                ),
              ),
            ] else ...[
              TextField(
                controller: _textController,
                maxLines: 6,
                minLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Type your note',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Or write / draw with the stylus below — scroll the pad '
                'for more room, or tap More space to add a fresh stretch. '
                'Convert to text puts the words above; the drawing itself '
                'is saved with the note.',
                style: TextStyle(fontSize: 12, color: Colors.black54),
              ),
              const SizedBox(height: 8),
              Container(
                height: 420,
                width: double.infinity,
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: Border.all(color: Colors.grey),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: SingleChildScrollView(
                  controller: _padScroll,
                  physics: _drawing
                      ? const NeverScrollableScrollPhysics()
                      : const ClampingScrollPhysics(),
                  child: SizedBox(
                    key: _padKey,
                    height: _canvasHeight,
                    width: double.infinity,
                    child: Listener(
                      onPointerDown: (e) => _padStart(e.localPosition),
                      onPointerMove: (e) => _padUpdate(e.localPosition),
                      onPointerUp: (_) => _padEnd(),
                      onPointerCancel: (_) => _padEnd(),
                      child: CustomPaint(
                        painter: _InkPainter(_strokes, _currentStroke),
                        size: Size.infinite,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: _strokes.isEmpty || _converting
                        ? null
                        : _convertPad,
                    icon: const Icon(Icons.text_fields),
                    label: Text(
                        _converting ? 'Reading…' : 'Convert to text'),
                  ),
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: _strokes.isEmpty
                        ? null
                        : () => setState(
                            () => _strokes = _strokes.sublist(
                                0, _strokes.length - 1)),
                    child: const Text('Undo'),
                  ),
                  TextButton(
                    onPressed: _strokes.isEmpty
                        ? null
                        : () => setState(() => _strokes = const []),
                    child: const Text('Clear'),
                  ),
                  const Spacer(),
                  OutlinedButton.icon(
                    onPressed: _moreSpace,
                    icon: const Icon(Icons.add),
                    label: const Text('More space'),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.black,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(0, 52),
                  ),
                  onPressed: _saving ? null : _saveTextNote,
                  child: Text(_saving ? 'Saving…' : 'Save text note',
                      style: const TextStyle(fontSize: 18)),
                ),
              ),
            ],
            if (_message != null) ...[
              const SizedBox(height: 24),
              Text(_message!, textAlign: TextAlign.center),
            ],
          ],
        ),
      ),
    );
  }
}

/// Paints the pad's finished strokes plus the stroke in progress.
class _InkPainter extends CustomPainter {
  _InkPainter(this.strokes, this.current);

  final List<InkStroke> strokes;
  final List<InkPoint> current;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.black
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5;
    void drawPoints(List<InkPoint> points) {
      if (points.length < 2) return;
      final path = Path()
        ..moveTo(points.first.x * size.width, points.first.y * size.height);
      for (final pt in points.skip(1)) {
        path.lineTo(pt.x * size.width, pt.y * size.height);
      }
      canvas.drawPath(path, paint);
    }

    for (final stroke in strokes) {
      drawPoints(stroke.points);
    }
    drawPoints(current);
  }

  @override
  bool shouldRepaint(_InkPainter old) =>
      old.strokes != strokes || old.current != current;
}
