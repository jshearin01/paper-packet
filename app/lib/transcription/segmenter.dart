import 'dart:math' as math;
import 'dart:typed_data';

/// Segmentation for recordings longer than the segment cap (spec 10.3):
/// split into segments of at most [maxSec] (default 180 s), cutting on
/// silence near the boundary where detectable, otherwise a hard cut.
/// Segments are transcribed one at a time, in order, and the transcript
/// is assembled in segment order.
class Segment {
  const Segment(this.index, this.startSec, this.endSec);
  final int index;
  final double startSec;
  final double endSec;
  double get durationSec => endSec - startSec;
}

class Segmenter {
  const Segmenter({this.maxSec = 180, this.silenceWindowSec = 6});

  final int maxSec;
  final int silenceWindowSec;

  List<Segment> plan(Float32List monoSamples, int sampleRate) {
    final totalSec = monoSamples.length / sampleRate;
    if (totalSec <= maxSec) {
      return [Segment(0, 0, totalSec)];
    }
    final segments = <Segment>[];
    var start = 0.0;
    var index = 0;
    while (totalSec - start > maxSec) {
      final target = start + maxSec;
      final cut = _silenceCut(monoSamples, sampleRate, target) ?? target;
      segments.add(Segment(index++, start, cut));
      start = cut;
    }
    segments.add(Segment(index, start, totalSec));
    return segments;
  }

  /// Find the quietest 200 ms window within +/- [silenceWindowSec] of
  /// [targetSec]; returns its centre, or null if nothing is notably
  /// quieter than the surroundings (caller then hard-cuts).
  double? _silenceCut(Float32List samples, int sampleRate, double targetSec) {
    final winFrames = (0.2 * sampleRate).round();
    final from = math.max(0, ((targetSec - silenceWindowSec) * sampleRate).round());
    final to = math.min(samples.length - winFrames,
        ((targetSec + silenceWindowSec) * sampleRate).round());
    if (to <= from) return null;
    var bestAt = -1;
    var bestEnergy = double.infinity;
    var sumEnergy = 0.0;
    var windows = 0;
    final step = winFrames ~/ 2;
    for (var i = from; i < to; i += step) {
      var e = 0.0;
      for (var j = i; j < i + winFrames; j++) {
        e += samples[j] * samples[j];
      }
      sumEnergy += e;
      windows++;
      if (e < bestEnergy) {
        bestEnergy = e;
        bestAt = i;
      }
    }
    if (bestAt < 0 || windows == 0) return null;
    final mean = sumEnergy / windows;
    // Only prefer the silence cut when it is clearly quieter (a pause),
    // otherwise the hard cut at the target is just as good.
    if (bestEnergy > mean * 0.35) return null;
    return (bestAt + winFrames / 2) / sampleRate;
  }

  Float32List slice(Float32List monoSamples, int sampleRate, Segment segment) {
    final from = (segment.startSec * sampleRate).round();
    final to = math.min(monoSamples.length, (segment.endSec * sampleRate).round());
    return Float32List.sublistView(monoSamples, from, to);
  }
}
