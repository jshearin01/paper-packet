import 'dart:io';
import 'dart:typed_data';

/// Minimal PCM16 WAV reader/slicer.
///
/// Recording format decision (documented in DEVELOPMENT.md): the app
/// records WAV (PCM16, 16 kHz mono) instead of AAC/.m4a. Audio files are
/// tablet-local only and never leave the device in any format (spec
/// 2.6), so the container is an internal implementation detail — and WAV
/// makes spec 10.3 segmentation (<= 3-minute segments, split on silence
/// near the boundary) exact, sample-addressable, and dependency-free on
/// the Helio G80, with no media codec in the transcription path.
class WavFile {
  const WavFile({
    required this.sampleRate,
    required this.channels,
    required this.samples,
  });

  final int sampleRate;
  final int channels;

  /// Interleaved PCM samples normalised to -1..1.
  final Float32List samples;

  int get frames => channels == 0 ? 0 : samples.length ~/ channels;
  double get durationSec => sampleRate == 0 ? 0 : frames / sampleRate;

  /// Mono mixdown (recording is mono already; this is defensive).
  Float32List mono() {
    if (channels <= 1) return samples;
    final out = Float32List(frames);
    for (var i = 0; i < frames; i++) {
      var sum = 0.0;
      for (var c = 0; c < channels; c++) {
        sum += samples[i * channels + c];
      }
      out[i] = sum / channels;
    }
    return out;
  }

  static Future<WavFile> read(File file) async {
    final bytes = await file.readAsBytes();
    return parse(bytes);
  }

  static WavFile parse(Uint8List bytes) {
    final view = ByteData.view(bytes.buffer, bytes.offsetInBytes);
    if (bytes.length < 44 ||
        String.fromCharCodes(bytes.sublist(0, 4)) != 'RIFF' ||
        String.fromCharCodes(bytes.sublist(8, 12)) != 'WAVE') {
      throw const FormatException('not a WAV file');
    }
    var sampleRate = 16000;
    var channels = 1;
    var bitsPerSample = 16;
    var offset = 12;
    while (offset + 8 <= bytes.length) {
      final id = String.fromCharCodes(bytes.sublist(offset, offset + 4));
      final size = view.getUint32(offset + 4, Endian.little);
      if (id == 'fmt ') {
        final format = view.getUint16(offset + 8, Endian.little);
        if (format != 1) {
          throw FormatException('unsupported WAV format $format (need PCM)');
        }
        channels = view.getUint16(offset + 10, Endian.little);
        sampleRate = view.getUint32(offset + 12, Endian.little);
        bitsPerSample = view.getUint16(offset + 22, Endian.little);
      } else if (id == 'data') {
        if (bitsPerSample != 16) {
          throw FormatException('unsupported bitsPerSample $bitsPerSample');
        }
        final count = size ~/ 2;
        final samples = Float32List(count);
        for (var i = 0; i < count; i++) {
          samples[i] =
              view.getInt16(offset + 8 + i * 2, Endian.little) / 32768.0;
        }
        return WavFile(
            sampleRate: sampleRate, channels: channels, samples: samples);
      }
      offset += 8 + size + (size.isOdd ? 1 : 0);
    }
    throw const FormatException('WAV data chunk not found');
  }
}
