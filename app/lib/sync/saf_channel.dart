import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../core/debug_log.dart';

/// One child of a provider directory, as reported by the native SAF
/// bridge (documents provider listing).
class SafEntry {
  const SafEntry(
      {required this.name, required this.isDirectory, required this.size});

  final String name;
  final bool isDirectory;

  /// Byte size, or -1 when the provider does not report one.
  final int size;
}

/// A SAF failure with the native bridge's error code
/// (`not_found` | `io_error` | `permission_lost` | `busy`).
/// Sync code surfaces [message] verbatim to the user — a failed sync is
/// always visible, never silent (spec 4.6).
class SafException implements Exception {
  const SafException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'SAF $code: $message';
}

/// Dart side of the "packet/saf" platform channel (SafBridge.kt).
///
/// The channel talks to a DocumentsProvider through a persisted tree
/// grant the user made once (ACTION_OPEN_DOCUMENT_TREE) — in practice
/// the `TabletPacket` folder inside the OneDrive app. The provider app
/// owns sign-in, conditional access, download and upload; this app
/// never sees a credential and never calls a cloud API.
class SafChannel {
  static const MethodChannel _channel = MethodChannel('packet/saf');

  /// Launch the system folder picker. Returns the granted tree URI, or
  /// null when the user cancelled. The grant is persisted natively.
  Future<String?> pickTree() async {
    try {
      return await _channel.invokeMethod<String>('pickTree');
    } on PlatformException catch (e) {
      throw SafException(e.code, e.message ?? 'folder pick failed');
    }
  }

  /// Launch the system file picker for a zip file (a packet downloaded
  /// in the browser). Returns the picked document URI, or null when the
  /// user cancelled. The grant is one-shot: copy the file immediately
  /// with [readDocument] — nothing is persisted.
  Future<String?> pickZipFile() async {
    try {
      return await _channel.invokeMethod<String>('pickFile');
    } on PlatformException catch (e) {
      throw SafException(e.code, e.message ?? 'file pick failed');
    }
  }

  /// Launch the system file picker for a PDF (the Personal packet
  /// builder, item 9). Like [pickZipFile], the grant is one-shot: copy
  /// the file immediately with [readDocument]. This is the system
  /// document picker, not a sync source — it never touches OneDrive
  /// or any granted tree.
  Future<String?> pickPdfFile() async {
    try {
      return await _channel.invokeMethod<String>('pickFile', {
        'mimeType': 'application/pdf',
      });
    } on PlatformException catch (e) {
      throw SafException(e.code, e.message ?? 'file pick failed');
    }
  }

  /// The display name of a picked document URI (its file name as the
  /// provider reports it), or null when the provider reports none.
  /// Used to title a packet built from a picked PDF.
  Future<String?> documentName(String uri) async {
    try {
      return await _channel.invokeMethod<String>('documentName', {
        'uri': uri,
      });
    } on PlatformException catch (e) {
      throw SafException(e.code, e.message ?? 'document name failed');
    }
  }

  /// Stream-copy a picked document URI to a local file. Returns the
  /// byte count copied.
  Future<int> readDocument(String uri, String destPath) async {
    final n = await _invoke<int>('readDocument', {
      'uri': uri,
      'destPath': destPath,
    });
    return n ?? 0;
  }

  /// Launch the system save picker. Returns the created document URI,
  /// or null when the user cancelled.
  Future<String?> createDocument(String fileName) async {
    try {
      return await _channel.invokeMethod<String>('createDocument', {
        'fileName': fileName,
      });
    } on PlatformException catch (e) {
      throw SafException(e.code, e.message ?? 'save pick failed');
    }
  }

  /// Stream-copy a local file into a document created by
  /// [createDocument]. Returns the byte count written.
  Future<int> writeDocument(String uri, String srcPath) async {
    final n = await _invoke<int>('writeDocument', {
      'uri': uri,
      'srcPath': srcPath,
    });
    return n ?? 0;
  }

  Future<List<SafEntry>> listChildren(String treeUri, String relPath) async {
    final raw = await _invoke<List<dynamic>>('listChildren', {
      'treeUri': treeUri,
      'relPath': relPath,
    });
    return (raw ?? const [])
        .map((e) => SafEntry(
              name: (e as Map)['name'] as String? ?? '',
              isDirectory: e['isDirectory'] as bool? ?? false,
              size: (e['size'] as num?)?.toInt() ?? -1,
            ))
        .toList();
  }

  /// Stream-copy a provider document to a local file. Returns the byte
  /// count copied.
  Future<int> readFile(String treeUri, String relPath, String destPath) async {
    final n = await _invoke<int>('readFile', {
      'treeUri': treeUri,
      'relPath': relPath,
      'destPath': destPath,
    });
    return n ?? 0;
  }

  /// Create (replacing any same-named file) a provider document from a
  /// local file, creating parent directories as needed. Returns the
  /// byte count written.
  Future<int> writeFile(String treeUri, String relPath, String srcPath) async {
    final n = await _invoke<int>('writeFile', {
      'treeUri': treeUri,
      'relPath': relPath,
      'srcPath': srcPath,
    });
    return n ?? 0;
  }

  Future<bool> exists(String treeUri, String relPath) async {
    final ok = await _invoke<bool>('exists', {
      'treeUri': treeUri,
      'relPath': relPath,
    });
    return ok ?? false;
  }

  Future<bool> deleteFile(String treeUri, String relPath) async {
    final ok = await _invoke<bool>('deleteFile', {
      'treeUri': treeUri,
      'relPath': relPath,
    });
    return ok ?? false;
  }

  /// First-run / settings self-test against the granted tree
  /// (spec 6.1): write a probe file, read it back, compare, delete it.
  /// Any failure — including a revoked grant — returns false; the
  /// caller keeps the previous sync source in that case.
  Future<bool> selfTest(String treeUri, Directory scratchDir) async {
    const probeRel = '.packet-probe';
    const probeText = 'packet-saf-probe';
    try {
      await scratchDir.create(recursive: true);
      final src = File(p.join(scratchDir.path, 'saf-probe-src.txt'));
      await src.writeAsString(probeText);
      final written = await writeFile(treeUri, probeRel, src.path);
      if (written != probeText.length) return false;
      final back = File(p.join(scratchDir.path, 'saf-probe-back.txt'));
      final read = await readFile(treeUri, probeRel, back.path);
      if (read != written) return false;
      final ok = await back.readAsString() == probeText;
      await deleteFile(treeUri, probeRel);
      return ok;
    } on SafException {
      return false;
    } on FileSystemException {
      return false;
    }
  }

  Future<T?> _invoke<T>(String method, Map<String, Object> args) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on PlatformException catch (e) {
      DebugLog.instance.log(
          'saf', '$method failed: ${e.code} ${e.message ?? ''}');
      throw SafException(e.code, e.message ?? method);
    }
  }
}
