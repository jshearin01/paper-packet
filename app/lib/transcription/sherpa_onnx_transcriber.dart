import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import '../core/debug_log.dart';
import 'transcriber.dart';

/// Parakeet TDT 0.6B v3 (and ladder engines) via sherpa-onnx, on-device,
/// offline (spec 10.1). The recogniser is loaded once and kept resident
/// for the queue session — never reloaded per segment.
///
/// Model files live in <app docs>/models/<flag>/. Downloading them is a
/// first-run / setup-window action (spec 6.1), never background work.
class SherpaOnnxTranscriber implements Transcriber {
  SherpaOnnxTranscriber({required this.spec, required this.modelDir});

  final EngineModelSpec spec;
  final Directory modelDir;

  sherpa.OfflineRecognizer? _recognizer;
  bool _bindingsReady = false;

  @override
  String get engineFlag => spec.flag;

  @override
  String get engineId => spec.engineId;

  /// App-documents model directory for this engine (Diagnostics).
  String get modelDirPath => modelDir.path;

  /// Resolved file per role, or null where the role's file is missing
  /// (Diagnostics: shows exactly which model file is absent).
  Future<Map<String, String?>> roleFiles() async {
    final out = <String, String?>{};
    for (final role in spec.fileRoles.keys) {
      out[role] = await _findFile(role);
    }
    return out;
  }

  Future<String?> _findFile(String role) async {
    final candidates = spec.fileRoles[role] ?? const [];
    for (final name in candidates) {
      final f = File(p.join(modelDir.path, name));
      if (await f.exists()) return f.path;
    }
    // Fall back to any file whose name contains the role stem.
    if (await modelDir.exists()) {
      await for (final entity in modelDir.list()) {
        if (entity is File &&
            p.basename(entity.path).contains(role.replaceAll('_', ''))) {
          return entity.path;
        }
      }
    }
    return null;
  }

  /// Expected byte counts per file, recorded by the downloader
  /// (v1.9.12). Empty when no download has recorded them yet — e.g. a
  /// model placed by hand — in which case readiness falls back to
  /// existence, as before.
  Future<Map<String, int>> _expectedSizes() async {
    try {
      final f = File(p.join(modelDir.path, modelSizesFileName));
      if (!await f.exists()) return const {};
      final raw = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      return {for (final e in raw.entries) e.key: (e.value as num).toInt()};
    } catch (_) {
      return const {};
    }
  }

  @override
  Future<bool> isModelReady() async {
    final sizes = await _expectedSizes();
    if (sizes.isEmpty) {
      // No recorded sizes yet: the model has never been validated
      // (v1.9.17). A truncated file from a failed download would read
      // as ready on existence alone — and loading it crashes the
      // native layer, killing the app on every decode. Treat it as not
      // ready until the launch download records the sizes and
      // validates the files. (A fresh install with no files at all
      // also lands here, and was already not ready.)
      DebugLog.instance.verbose('transcribe',
          'model sizes unrecorded — not ready until validated');
      return false;
    }
    for (final role in spec.fileRoles.keys) {
      final path = await _findFile(role);
      if (path == null) return false;
      // A truncated file is not a ready model (v1.9.12): loading one
      // crashed the native layer and bricked the app on every launch.
      final expected = sizes[p.basename(path)];
      if (expected != null) {
        final got = await File(path).length();
        if (got != expected) {
          DebugLog.instance.verbose('transcribe',
              'model file ${p.basename(path)} size mismatch: got $got, expected $expected — not ready');
          return false;
        }
      }
    }
    return true;
  }

  Future<sherpa.OfflineRecognizer> _ensureRecognizer() async {
    if (_recognizer != null) return _recognizer!;
    if (!await isModelReady()) {
      throw ModelNotReadyException(
          'Model for TRANSCRIBER=${spec.flag} is not downloaded. '
          'Recording still works; transcription queues until the model '
          'exists (spec 10.7).');
    }
    if (!_bindingsReady) {
      sherpa.initBindings();
      _bindingsReady = true;
    }
    final tokens = await _findFile('tokens');
    sherpa.OfflineModelConfig model;
    switch (spec.kind) {
      case 'whisper':
        model = sherpa.OfflineModelConfig(
          whisper: sherpa.OfflineWhisperModelConfig(
            encoder: (await _findFile('encoder'))!,
            decoder: (await _findFile('decoder'))!,
          ),
          tokens: tokens ?? '',
          numThreads: 2,
          debug: false,
          modelType: 'whisper',
        );
      case 'moonshine':
        model = sherpa.OfflineModelConfig(
          moonshine: sherpa.OfflineMoonshineModelConfig(
            preprocessor: (await _findFile('preprocessor'))!,
            encoder: (await _findFile('encoder'))!,
            uncachedDecoder: (await _findFile('uncached_decoder'))!,
            cachedDecoder: (await _findFile('cached_decoder'))!,
          ),
          tokens: tokens ?? '',
          numThreads: 2,
          debug: false,
          modelType: 'moonshine',
        );
      default: // transducer: Parakeet TDT + Zipformer rungs
        model = sherpa.OfflineModelConfig(
          transducer: sherpa.OfflineTransducerModelConfig(
            encoder: (await _findFile('encoder'))!,
            decoder: (await _findFile('decoder'))!,
            joiner: (await _findFile('joiner'))!,
          ),
          tokens: tokens ?? '',
          numThreads: 2,
          debug: false,
          modelType: 'transducer',
        );
    }
    final config = sherpa.OfflineRecognizerConfig(
      feat: const sherpa.FeatureConfig(sampleRate: 16000, featureDim: 80),
      model: model,
      decodingMethod: 'greedy_search',
    );
    // v1.9.18: log the load itself — the crash happens here (about 6s
    // in), with no Dart error. The sizes + process memory before the
    // load tell the next diagnosis whether it is a bad file or the
    // 652 MB encoder running the tablet out of memory; the 'ready'
    // line proves the load survived.
    final sizes = <String>[];
    for (final role in spec.fileRoles.keys) {
      final path = await _findFile(role);
      if (path != null) {
        sizes.add('$role=${(await File(path).length() / 1048576).toStringAsFixed(0)}MB');
      }
    }
    DebugLog.instance.log('transcribe',
        'loading recognizer… ${sizes.join(' ')} rss=${(ProcessInfo.currentRss / 1048576).toStringAsFixed(0)}MB');
    try {
      _recognizer = sherpa.OfflineRecognizer(config);
      DebugLog.instance.log('transcribe',
          'recognizer ready rss=${(ProcessInfo.currentRss / 1048576).toStringAsFixed(0)}MB');
    } catch (e) {
      // A model that loads wrong must never brick the app (v1.9.12):
      // set the files aside so the next download repairs them, and
      // report the model as not ready so the queue parks the job
      // instead of retrying the same load on every launch. (A native
      // crash inside the loader itself cannot be caught — the size
      // checks in the downloader and isModelReady are what keep a
      // truncated file from ever reaching this line.)
      DebugLog.instance.log('transcribe',
          'recognizer load failed — quarantining model files: $e');
      await _quarantineModelFiles();
      _recognizer = null;
      throw ModelNotReadyException(
          'The language model files look damaged and were set aside. '
          'Re-download the model — no reinstall needed.');
    }
    return _recognizer!;
  }

  /// Move every file in the model dir aside into a dated `corrupt-*`
  /// folder, so the model reads as not-downloaded and the next
  /// download run repairs it from scratch.
  Future<void> _quarantineModelFiles() async {
    try {
      final stamp = DateTime.now()
          .toIso8601String()
          .replaceAll(':', '-')
          .substring(0, 19);
      final dir = Directory(p.join(modelDir.path, 'corrupt-$stamp'));
      await dir.create(recursive: true);
      await for (final entity in modelDir.list()) {
        if (entity is File) {
          try {
            await entity
                .rename(p.join(dir.path, p.basename(entity.path)));
          } catch (_) {}
        }
      }
    } catch (_) {
      // Quarantine is best-effort; the ModelNotReadyException below
      // still keeps the queue from retrying the load.
    }
  }

  @override
  Future<String> transcribe(Float32List samples, int sampleRate) async {
    final recognizer = await _ensureRecognizer();
    final stream = recognizer.createStream();
    try {
      stream.acceptWaveform(samples: samples, sampleRate: sampleRate);
      recognizer.decode(stream);
      return recognizer.getResult(stream).text.trim();
    } finally {
      stream.free();
    }
  }

  @override
  Future<void> dispose() async {
    _recognizer?.free();
    _recognizer = null;
  }
}
