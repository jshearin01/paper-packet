import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/debug_log.dart';
import 'model_downloader.dart';
import 'transcriber.dart';

/// The language-model download, owned by the app rather than by any
/// one screen (spec 10.1, user call Oct 30, 2026).
///
/// Before this, the model only downloaded when the user found
/// Settings → Diagnostics → Download model — so a fresh install sat
/// with no transcription and no visible reason. Now the download
/// starts by itself on launch (once setup is done), shows its progress
/// on Home, and resumes where it stopped if the app is closed
/// mid-download (the downloader keeps resumable `.part` files, spec
/// v1.9.3). Recording never waits for it: notes taken while the model
/// is downloading are saved and transcribed when it finishes.
///
/// States: idle (never attempted this launch) → downloading → done
/// (model ready) or failed (error message kept; Retry restarts the
/// attempt, and the next app launch retries automatically).
class ModelDownloadController extends ChangeNotifier {
  ModelDownloadController({
    required this.transcriber,
    required this.modelDir,
  });

  final Transcriber transcriber;
  final Directory modelDir;

  String _state = 'idle';
  String get state => _state;
  bool get isDownloading => _state == 'downloading';
  bool get isDone => _state == 'done';
  bool get isFailed => _state == 'failed';

  String? _error;
  String? get error => _error;

  int _received = 0;
  int? _total;
  int get receivedBytes => _received;
  int? get totalBytes => _total;

  /// Whole percent, or null when the total is not known yet.
  int? get percent =>
      _total == null || _total == 0 ? null : (_received * 100 ~/ _total!);

  String get statusLine {
    if (isDone) return 'Language model ready.';
    if (isDownloading) {
      final pct = percent;
      return 'Downloading language model…'
          '${pct == null ? '' : ' $pct%'}'
          '${_total == null ? '' : ' — ${(_received / 1048576).toStringAsFixed(0)} MB of ${(_total! / 1048576).toStringAsFixed(0)} MB'}';
    }
    if (isFailed) return 'Language model download failed.';
    return 'Language model not downloaded yet.';
  }

  bool _started = false;

  /// Starts the download if the model is not ready and no download is
  /// running. Safe to call on every launch: a ready model resolves to
  /// done immediately, a running download is left alone, and a failed
  /// one retries.
  ///
  /// v1.9.17: isModelReady is false while the sizes file is missing,
  /// so this also runs the validation/repair pass for installs that
  /// predate size recording — it records the sizes, deletes any
  /// truncated final file, and re-downloads it. Once the sizes file
  /// exists and the files match, later launches skip this pass.
  Future<void> startIfNeeded() async {
    if (_state == 'downloading') return;
    if (await transcriber.isModelReady()) {
      _setState('done');
      return;
    }
    await _run();
  }

  Future<void> retry() async {
    if (_state == 'downloading') return;
    await _run();
  }

  Future<void> _run() async {
    if (_started && _state == 'downloading') return;
    _started = true;
    _error = null;
    _received = 0;
    _total = null;
    _setState('downloading');
    DebugLog.instance.log('model-download', 'auto-download started');
    String? err;
    try {
      err = await ModelDownloader.download(
        flag: transcriber.engineFlag,
        modelDir: modelDir,
        onProgress: (received, total) {
          _received = received;
          _total = total;
          notifyListeners();
        },
      );
    } catch (e) {
      // Never let an unexpected download error escape as an unhandled
      // async error from the unawaited launch call (v1.9.12): report
      // it as a failed download with a Retry.
      err = 'Download failed: $e';
    }
    if (err == null) {
      _setState('done');
      DebugLog.instance.log('model-download', 'auto-download done');
    } else {
      _error = err;
      _setState('failed');
      DebugLog.instance.log('model-download', 'auto-download failed: $err');
    }
  }

  void _setState(String next) {
    _state = next;
    notifyListeners();
  }
}
