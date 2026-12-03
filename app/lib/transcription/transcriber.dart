import 'dart:typed_data';

/// The transcription seam (spec 10). One interface; the sherpa-onnx
/// implementation sits behind it, and the engine is chosen by the
/// TRANSCRIBER flag in app config — the fallback ladder (spec 10.6) is a
/// flag change plus a model download, never a code change:
///
///   parakeet (default) -> whisper-small / whisper-base / moonshine /
///   zipformer-small
///
/// There is no off-tablet implementation of this interface and none may
/// be added: transcription is tablet-only, offline, on-device (spec
/// 10.7). This interface is also the ONLY model interface in the app —
/// spec 7.3 prohibits any other model call in v1.
///
/// Recorded model file sizes, written by ModelDownloader next to the
/// model files (v1.9.12): the expected byte count per file, from the
/// HEAD round. The transcriber and the downloader both validate
/// against it — a truncated file is never treated as a complete one.
const modelSizesFileName = 'expected_sizes.json';

abstract class Transcriber {
  /// TRANSCRIBER flag value this instance serves, e.g. 'parakeet'.
  String get engineFlag;

  /// Engine id written into transcript headers and meta.json, e.g.
  /// 'sherpa-onnx-parakeet-tdt-0.6b-v3-int8'.
  String get engineId;

  Future<bool> isModelReady();

  /// Transcribe one segment of mono samples. The queue calls this one
  /// segment at a time, single-threaded (spec 10.3).
  Future<String> transcribe(Float32List samples, int sampleRate);

  Future<void> dispose();
}

/// Thrown when no model is available. Recording is NEVER blocked by
/// this (spec 10.7): capture works with no model downloaded; the queue
/// simply parks until a model exists.
class ModelNotReadyException implements Exception {
  ModelNotReadyException(this.message);
  final String message;
  @override
  String toString() => 'ModelNotReadyException: $message';
}

/// Model directory layout per engine flag. Files are discovered by role
/// prefix so exact export naming of a model build does not matter.
class EngineModelSpec {
  const EngineModelSpec({
    required this.flag,
    required this.engineId,
    required this.kind,
    required this.fileRoles,
  });

  final String flag;
  final String engineId;

  /// 'transducer' | 'whisper' | 'moonshine'
  final String kind;

  /// role -> filename prefixes to look for, in preference order.
  final Map<String, List<String>> fileRoles;

  static const specs = <String, EngineModelSpec>{
    'parakeet': EngineModelSpec(
      flag: 'parakeet',
      engineId: 'sherpa-onnx-parakeet-tdt-0.6b-v3-int8',
      kind: 'transducer',
      fileRoles: {
        'encoder': ['encoder.int8.onnx', 'encoder.onnx'],
        'decoder': ['decoder.int8.onnx', 'decoder.onnx'],
        'joiner': ['joiner.int8.onnx', 'joiner.onnx'],
        'tokens': ['tokens.txt'],
      },
    ),
    'whisper-small': EngineModelSpec(
      flag: 'whisper-small',
      engineId: 'sherpa-onnx-whisper-small-int8',
      kind: 'whisper',
      fileRoles: {
        'encoder': ['small-encoder.int8.onnx', 'encoder.int8.onnx'],
        'decoder': ['small-decoder.int8.onnx', 'decoder.int8.onnx'],
        'tokens': ['small-tokens.txt', 'tokens.txt'],
      },
    ),
    'whisper-base': EngineModelSpec(
      flag: 'whisper-base',
      engineId: 'sherpa-onnx-whisper-base-int8',
      kind: 'whisper',
      fileRoles: {
        'encoder': ['base-encoder.int8.onnx', 'encoder.int8.onnx'],
        'decoder': ['base-decoder.int8.onnx', 'decoder.int8.onnx'],
        'tokens': ['base-tokens.txt', 'tokens.txt'],
      },
    ),
    'moonshine': EngineModelSpec(
      flag: 'moonshine',
      // v1.9.19: the downloader fetches the tiny repo
      // (sherpa-onnx-moonshine-tiny-en-int8, 118 MB) — the fallback
      // when Parakeet's 652 MB encoder will not load.
      engineId: 'sherpa-onnx-moonshine-tiny-en-int8',
      kind: 'moonshine',
      fileRoles: {
        'preprocessor': ['preprocess.onnx'],
        'encoder': ['encode.int8.onnx', 'encode.onnx'],
        'uncached_decoder': ['uncached_decode.int8.onnx', 'uncached_decode.onnx'],
        'cached_decoder': ['cached_decode.int8.onnx', 'cached_decode.onnx'],
        'tokens': ['tokens.txt'],
      },
    ),
    'zipformer-small': EngineModelSpec(
      flag: 'zipformer-small',
      engineId: 'sherpa-onnx-zipformer-small',
      kind: 'transducer',
      fileRoles: {
        'encoder': ['encoder-epoch-99-avg-1.int8.onnx', 'encoder.int8.onnx', 'encoder.onnx'],
        'decoder': ['decoder-epoch-99-avg-1.onnx', 'decoder.onnx'],
        'joiner': ['joiner-epoch-99-avg-1.int8.onnx', 'joiner.int8.onnx', 'joiner.onnx'],
        'tokens': ['tokens.txt'],
      },
    ),
  };
}
