import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import '../core/debug_log.dart';

import 'sherpa_onnx_transcriber.dart';
import 'transcriber.dart';

/// Transcription on a background isolate (spec 10.3, v1.9.9).
///
/// Before this, every decode ran on the main isolate: the UI froze for
/// the whole decode — minutes for a long sample on the Helio G80 — and
/// Android killed the app as not responding. That is what "tap Stop and
/// the app crashes", the benchmark freeze, and "transcription never
/// happens" were. The recognizer is FFI-based, so it can live in
/// another isolate: the worker loads the model there once and serves
/// decode jobs over ports. The main isolate never creates a recognizer
/// anymore — its transcriber only checks model files (isModelReady).
///
/// Protocol (plain maps, all sendable):
///   main -> worker: {'type': 'decode', 'id': int,
///                    'samples': Float32List, 'sampleRate': int}
///   worker -> main: {'id': int, 'text': String}
///               or: {'id': int, 'error': String}
///   main -> worker: {'type': 'shutdown'}
///
/// The isolate spawns lazily on the first decode (no startup cost) and
/// respawns on the next call if it ever dies mid-job; a dead worker
/// fails the waiting jobs with an error the queue already handles per
/// job, instead of taking the app down with it.
class TranscriptionWorker {
  TranscriptionWorker({required this.spec, required this.modelDirPath});

  final EngineModelSpec spec;
  final String modelDirPath;

  Isolate? _isolate;
  SendPort? _workerPort;
  ReceivePort? _replyPort;
  StreamSubscription? _replySub;
  Completer<void>? _ready;
  int _nextId = 0;
  final _pending = <int, Completer<String>>{};

  bool get _alive => _isolate != null && _workerPort != null;

  Future<String> transcribe(Float32List samples, int sampleRate) async {
    await _ensureSpawned();
    final id = _nextId++;
    DebugLog.instance.verbose('worker',
        'decode #$id: ${samples.length} samples @ $sampleRate Hz');
    final watch = Stopwatch()..start();
    final completer = Completer<String>();
    _pending[id] = completer;
    _workerPort!.send({
      'type': 'decode',
      'id': id,
      'samples': samples,
      'sampleRate': sampleRate,
    });
    try {
      final text = await completer.future;
      watch.stop();
      DebugLog.instance.verbose('worker',
          'decode #$id done in ${watch.elapsedMilliseconds} ms (${text.length} chars)');
      return text;
    } catch (e) {
      watch.stop();
      DebugLog.instance.verbose('worker',
          'decode #$id failed after ${watch.elapsedMilliseconds} ms: $e');
      rethrow;
    }
  }

  Future<void> _ensureSpawned() async {
    if (_alive) return;
    final existing = _ready;
    if (existing != null) return existing.future;
    final ready = Completer<void>();
    _ready = ready;
    try {
      _replyPort = ReceivePort();
      _replySub = _replyPort!.listen(_onMessage);
      _isolate = await Isolate.spawn(
        _workerMain,
        _WorkerInit(
          replyPort: _replyPort!.sendPort,
          spec: spec,
          modelDirPath: modelDirPath,
        ),
      );
      _isolate!.addOnExitListener(_replyPort!.sendPort,
          response: 'worker-exit');
      await ready.future;
      DebugLog.instance.verbose('worker', 'isolate ready');
    } catch (e) {
      _ready = null;
      await _teardownPorts();
      rethrow;
    }
  }

  void _onMessage(dynamic message) {
    if (message == 'worker-exit') {
      DebugLog.instance.log('worker',
          'worker isolate exited; ${_pending.length} job(s) failed');
      final pending = _pending.values.toList();
      _pending.clear();
      _isolate = null;
      _workerPort = null;
      _ready = null;
      unawaited(_teardownPorts());
      for (final c in pending) {
        if (!c.isCompleted) {
          c.completeError(StateError(
              'Transcription worker stopped unexpectedly. Try the note again.'));
        }
      }
      return;
    }
    if (message is SendPort) {
      _workerPort = message;
      _ready?.complete();
      return;
    }
    if (message is Map) {
      final id = message['id'] as int?;
      final completer = id == null ? null : _pending.remove(id);
      if (completer == null || completer.isCompleted) return;
      if (message.containsKey('error')) {
        final text = message['error'] as String? ?? 'decode failed';
        // Keep the queue's missing-model path (parked, not failed):
        // the worker reports the kind, the main side rethrows the
        // matching exception type.
        if (message['kind'] == 'model-not-ready') {
          completer.completeError(ModelNotReadyException(text));
        } else {
          completer.completeError(StateError(text));
        }
      } else {
        completer.complete(message['text'] as String? ?? '');
      }
    }
  }

  Future<void> _teardownPorts() async {
    await _replySub?.cancel();
    _replySub = null;
    _replyPort?.close();
    _replyPort = null;
  }

  Future<void> dispose() async {
    final pending = _pending.values.toList();
    _pending.clear();
    try {
      _workerPort?.send({'type': 'shutdown'});
    } catch (_) {}
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _workerPort = null;
    _ready = null;
    await _teardownPorts();
    for (final c in pending) {
      if (!c.isCompleted) {
        c.completeError(StateError('Transcription worker shut down.'));
      }
    }
  }
}

class _WorkerInit {
  const _WorkerInit({
    required this.replyPort,
    required this.spec,
    required this.modelDirPath,
  });

  final SendPort replyPort;
  final EngineModelSpec spec;
  final String modelDirPath;
}

/// Runs in the worker isolate: owns the only recognizer in the app.
/// Decodes are serialised — the queue is single-threaded by design
/// (spec 10.3) and the recognizer is not asked to decode two streams
/// at once.
void _workerMain(_WorkerInit init) {
  final inbox = ReceivePort();
  init.replyPort.send(inbox.sendPort);
  SherpaOnnxTranscriber? transcriber;
  var busy = Future<void>.value();
  inbox.listen((message) {
    if (message is! Map) return;
    if (message['type'] == 'shutdown') {
      busy = busy.then((_) async {
        await transcriber?.dispose();
        inbox.close();
        Isolate.exit();
      });
      return;
    }
    if (message['type'] != 'decode') return;
    final job = message;
    busy = busy.then((_) async {
      final id = job['id'] as int;
      try {
        transcriber ??= SherpaOnnxTranscriber(
          spec: init.spec,
          modelDir: Directory(init.modelDirPath),
        );
        final text = await transcriber!.transcribe(
          job['samples'] as Float32List,
          job['sampleRate'] as int,
        );
        init.replyPort.send({'id': id, 'text': text});
      } catch (e) {
        init.replyPort.send({
          'id': id,
          'error': '$e',
          'kind':
              e is ModelNotReadyException ? 'model-not-ready' : 'error',
        });
      }
    });
  });
}
