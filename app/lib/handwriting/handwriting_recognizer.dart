import 'package:google_mlkit_digital_ink_recognition/google_mlkit_digital_ink_recognition.dart';

import '../core/debug_log.dart';
import '../storage/annotation_store.dart';

/// Handwriting recognition (spec 6.3, v1.9.8): turns pen strokes on a
/// page into text, on-device, with Google's ML Kit digital-ink model.
///
/// The model downloads once (needs a connection for that one download,
/// via Google Play services) and recognition is fully offline after
/// that — the same shape as the speech model (spec 10.1). Nothing
/// leaves the tablet: strokes go to the on-device recognizer, and the
/// text comes back as an ordinary typed note. The ink itself stays on
/// the page and still ships in the return as annotated pages, so a
/// misread costs nothing.
///
/// Strokes carry no timestamps (InkPoint is x/y/pressure), so
/// recognition gets evenly spaced synthetic times — order is what the
/// model needs, not wall-clock accuracy. Ink is normalised 0..1, so it
/// is scaled to the 1920x1200 page to keep the writing's aspect ratio.
class HandwritingResult {
  const HandwritingResult({required this.text, required this.alternates});

  /// Best candidate.
  final String text;

  /// Next-best readings, best first, for the review step.
  final List<String> alternates;
}

class HandwritingRecognizer {
  static const languageCode = 'en';

  static const _pageWidth = 1920.0;
  static const _pageHeight = 1200.0;

  final _manager = DigitalInkRecognizerModelManager();
  DigitalInkRecognizer? _recognizer;

  Future<bool> isModelReady() async {
    try {
      return await _manager.isModelDownloaded(languageCode);
    } catch (e) {
      DebugLog.instance.log('handwriting', 'model check failed: $e');
      return false;
    }
  }

  /// One-time download. Throws on failure — the caller explains that it
  /// needs a connection and the ink stays put.
  Future<void> downloadModel() async {
    final ok = await _manager.downloadModel(languageCode,
        isWifiRequired: false);
    if (!ok) throw StateError('Handwriting model download failed.');
    DebugLog.instance.log('handwriting', 'model downloaded');
  }

  /// Returns null when there is nothing recognisable (no strokes, or
  /// the model read nothing). Best candidate first; alternates follow.
  /// [width]/[height] override the writing-area size (v1.9.16): the
  /// reader passes nothing and gets the 1920x1200 page frame; the
  /// Quick Note pad passes its own canvas size so a tall canvas is
  /// not squashed into the page frame and the reading stays true.
  Future<HandwritingResult?> recognizePage(List<InkStroke> strokes,
      {double? width, double? height}) async {
    final areaWidth = width ?? _pageWidth;
    final areaHeight = height ?? _pageHeight;
    final ink = Ink();
    var t = 0;
    for (final stroke in strokes) {
      if (stroke.points.length < 2) continue;
      final points = <StrokePoint>[];
      for (final pt in stroke.points) {
        points.add(StrokePoint(
          x: pt.x * areaWidth,
          y: pt.y * areaHeight,
          t: t,
        ));
        t += 16;
      }
      ink.strokes.add(Stroke()..points = points);
    }
    if (ink.strokes.isEmpty) return null;
    _recognizer ??= DigitalInkRecognizer(languageCode: languageCode);
    final candidates = await _recognizer!.recognize(
      ink,
      context: DigitalInkRecognitionContext(
        writingArea: WritingArea(width: areaWidth, height: areaHeight),
      ),
    );
    final sorted = [...candidates]
      ..sort((a, b) => a.score.compareTo(b.score));
    final texts = sorted
        .map((c) => c.text.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (texts.isEmpty) return null;
    return HandwritingResult(
      text: texts.first,
      alternates: texts.skip(1).take(4).toList(),
    );
  }

  Future<void> close() async {
    await _recognizer?.close();
    _recognizer = null;
  }
}
