import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/debug_log.dart';
import 'transcriber.dart';

/// Downloads an on-device transcription model into its model directory
/// (spec 10.1/10.6).
///
/// v1.9.2: files are streamed to disk one by one (the v1.9.1 tarball
/// decompressed entirely in memory and OOM-crashed the tablet).
/// v1.9.3: each file RESUMES after a dropped connection (HTTP Range)
/// and retries up to 3 times per file — the tablet's slow Wi-Fi drops
/// long streams, and restarting a ~600 MB file from zero on every drop
/// never finishes. A partial `.part` file is a valid prefix: it is
/// kept across attempts and across runs, and only deleted once its
/// file is complete. Only `.part` files that belong to no known model
/// file (e.g. the v1.9.1 tarball's leftover) are cleaned up at start.
///
/// v1.9.12 (the bricked-app fix): a truncated download used to be
/// renamed to its final name with no size check, and then counted as
/// a complete model forever — the transcriber loaded the truncated
/// file, the native sherpa layer crashed the process, and every
/// relaunch crashed again on the same parked jobs until the app was
/// reinstalled. Now a file is renamed to final ONLY when its received
/// bytes match the HEAD size, the expected sizes are recorded in
/// `expected_sizes.json`, and a final file whose size does not match
/// is deleted and re-downloaded instead of trusted.
///
/// Source: the sherpa-onnx community model repo on Hugging Face
/// (same file layout as the sherpa-onnx release tarball:
/// encoder/decoder/joiner int8 ONNX + tokens.txt). Plain HTTPS GETs,
/// no credentials, no account, no work data leaves the tablet.
class ModelDownloader {
  /// Engine flag -> Hugging Face model repo (resolve/main). Plain
  /// HTTPS GETs, no credentials, no account, no work data leaves the
  /// tablet.
  static const _hfBases = <String, String>{
    'parakeet':
        'https://huggingface.co/csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8/resolve/main',
    // v1.9.19: Moonshine tiny (118 MB total) — the fallback when the
    // 652 MB Parakeet encoder will not load on the tablet. Same file
    // names as the moonshine spec entry; the tiny repo, not base.
    'moonshine':
        'https://huggingface.co/csukuangfj/sherpa-onnx-moonshine-tiny-en-int8/resolve/main',
    // v1.9.21: Whisper base (153 MB int8) and small (358 MB int8).
    // Only the int8 files are downloaded, never the fp32 .onnx files.
    'whisper-base':
        'https://huggingface.co/csukuangfj/sherpa-onnx-whisper-base/resolve/main',
    'whisper-small':
        'https://huggingface.co/csukuangfj/sherpa-onnx-whisper-small/resolve/main',
    // zipformer-small has no download source yet: its Hugging Face
    // repo is not under the csukuangfj name above, so picking it still
    // reports "No download is configured" and needs manual files.
  };

  /// Engine flag -> model files, in download order (largest first so a
  /// failure happens early). Filenames are the first (preferred) entry
  /// of each role in EngineModelSpec.fileRoles.
  static const downloadFiles = <String, List<String>>{
    'parakeet': [
      'encoder.int8.onnx',
      'decoder.int8.onnx',
      'joiner.int8.onnx',
      'tokens.txt',
    ],
    'moonshine': [
      'uncached_decode.int8.onnx',
      'cached_decode.int8.onnx',
      'encode.int8.onnx',
      'preprocess.onnx',
      'tokens.txt',
    ],
    'whisper-base': [
      'base-decoder.int8.onnx',
      'base-encoder.int8.onnx',
      'base-tokens.txt',
    ],
    'whisper-small': [
      'small-decoder.int8.onnx',
      'small-encoder.int8.onnx',
      'small-tokens.txt',
    ],
  };

  static const _maxAttemptsPerFile = 3;

  static List<String>? filesFor(String flag) => downloadFiles[flag];

  /// Downloads every file for [flag] into [modelDir], streaming each
  /// one to disk and resuming partial files. [onProgress] reports
  /// cumulative bytes received and the total across all files (null
  /// until every size is known). Returns null on success, or a
  /// human-readable error on failure.
  static Future<String?> download({
    required String flag,
    required Directory modelDir,
    required void Function(int received, int? total) onProgress,
  }) async {
    final files = downloadFiles[flag];
    if (files == null) {
      return 'No download is configured for engine "$flag". '
          'Place its model files in:\n${modelDir.path}';
    }
    final base = _hfBases[flag];
    if (base == null) {
      return 'No download source is configured for engine "$flag". '
          'Place its model files in:\n${modelDir.path}';
    }
    await modelDir.create(recursive: true);
    // Clean up only stale .part files: a .part for a file we download
    // is a resumable prefix and must survive; anything else (e.g. the
    // v1.9.1 tarball's leftover) is dead weight.
    final keepParts =
        files.map((f) => '$f.part').toSet();
    await for (final e in modelDir.list()) {
      if (e is File &&
          e.path.endsWith('.part') &&
          !keepParts.contains(p.basename(e.path))) {
        try {
          await e.delete();
        } catch (_) {}
      }
    }

    final client = HttpClient();
    try {
      // Sizes first (HEAD), so progress has a real total.
      var total = 0;
      final sizes = <String, int?>{};
      for (final name in files) {
        try {
          final head =
              await client.headUrl(Uri.parse('$base/$name'));
          final res = await head.close();
          final len = res.contentLength;
          sizes[name] = len > 0 ? len : null;
          if (len > 0) total += len;
        } catch (_) {
          sizes[name] = null;
        }
      }
      final knownTotal = total > 0 ? total : null;
      // Record the expected sizes (v1.9.12): the transcriber and the
      // next download run both validate final files against these, so
      // a truncated file can never pose as complete. Best-effort —
      // a failure here must not fail the download.
      try {
        final recorded = <String, int>{};
        for (final entry in sizes.entries) {
          if (entry.value != null) recorded[entry.key] = entry.value!;
        }
        if (recorded.isNotEmpty) {
          await File(p.join(modelDir.path, modelSizesFileName))
              .writeAsString(jsonEncode(recorded));
        }
      } catch (_) {}

      // Bytes already on disk (finished files + resumable prefixes).
      var received = 0;
      for (final name in files) {
        final dest = File(p.join(modelDir.path, name));
        if (await dest.exists()) {
          received += await dest.length();
        } else {
          final part = File('${dest.path}.part');
          if (await part.exists()) received += await part.length();
        }
      }
      onProgress(received, knownTotal);

      for (final name in files) {
        final dest = File(p.join(modelDir.path, name));
        if (await dest.exists()) {
          final expected = sizes[name];
          if (expected == null || await dest.length() == expected) {
            continue; // complete (or unverifiable size): keep it
          }
          // Truncated final from an earlier run (v1.9.12): delete it
          // and re-download instead of trusting it forever.
          DebugLog.instance.log('model-download',
              'discarding truncated $name (${await dest.length()} of $expected bytes)');
          await dest.delete();
        }
        DebugLog.instance
            .verbose('model-download', 'file $name start');
        final part = File('${dest.path}.part');
        final expected = sizes[name];

        // Finished in a previous run but never renamed (killed between
        // the last chunk and the rename): adopt it — but only at exactly
        // the expected size (v1.9.17). More bytes than the file holds
        // means a bad resume duplicated content; drop the prefix and
        // start that file clean instead of trusting it.
        if (expected != null && expected > 0 && await part.exists()) {
          final partLen = await part.length();
          if (partLen == expected) {
            await part.rename(dest.path);
            continue;
          }
          if (partLen > expected) {
            DebugLog.instance.log('model-download',
                'discarding oversized $name.part ($partLen of $expected bytes)');
            await part.delete();
          }
        }

        String? fileError;
        for (var attempt = 1;
            attempt <= _maxAttemptsPerFile;
            attempt++) {
          var partLen =
              await part.exists() ? await part.length() : 0;
          try {
            final request =
                await client.getUrl(Uri.parse('$base/$name'));
            if (partLen > 0) {
              request.headers.set('Range', 'bytes=$partLen-');
            }
            final response = await request.close();
            if (response.statusCode != 200 &&
                response.statusCode != 206) {
              fileError = 'Download failed: $name — '
                  'HTTP ${response.statusCode}. '
                  'Check the tablet is online and retry.';
              break;
            }
            if (partLen > 0 && response.statusCode == 200) {
              // Server ignored the Range header: the prefix cannot be
              // reused, so restart this file cleanly rather than
              // appending duplicate bytes.
              received -= partLen;
              await part.delete();
              partLen = 0;
            }
            final sink = part.openWrite(mode: FileMode.append);
            await for (final chunk in response) {
              received += chunk.length;
              sink.add(chunk);
              onProgress(received, knownTotal);
            }
            await sink.flush();
            await sink.close();
            // The stream can end early WITHOUT throwing (the server
            // closes the connection cleanly): a short file must never
            // be renamed to final (v1.9.12). Keep the prefix and retry
            // — the next attempt resumes from it.
            if (expected != null && await part.length() < expected) {
              fileError = 'Download stopped early on $name '
                  '(${await part.length()} of $expected bytes).';
              if (attempt < _maxAttemptsPerFile) {
                await Future<void>.delayed(Duration(seconds: 2 * attempt));
              }
              continue;
            }
            await part.rename(dest.path);
            fileError = null;
            break;
          } catch (e) {
            // Dropped connection or other transport failure: keep the
            // .part prefix and retry from where it stopped.
            fileError = 'Download failed on $name: $e';
            if (attempt < _maxAttemptsPerFile) {
              await Future.delayed(
                  Duration(seconds: 2 * attempt));
            }
          }
        }
        if (fileError != null) {
          return '$fileError Tap Download model again — it resumes '
              'from where it stopped instead of starting over.';
        }
      }

      // Verify every role file the transcriber looks for is present.
      final spec = EngineModelSpec.specs[flag];
      if (spec != null) {
        for (final role in spec.fileRoles.keys) {
          final names = spec.fileRoles[role]!;
          var found = false;
          for (final n in names) {
            final f = File(p.join(modelDir.path, n));
            final exp = sizes[n];
            if (await f.exists() &&
                (exp == null || await f.length() == exp)) {
              found = true;
              break;
            }
          }
          if (!found) {
            return 'Download finished but the ${role} file is missing. '
                'Retry the download.';
          }
        }
      }
      return null;
    } finally {
      client.close();
    }
  }
}
