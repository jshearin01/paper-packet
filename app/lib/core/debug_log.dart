import 'dart:io';

import 'package:path/path.dart' as p;

/// Append-only debug log, persisted to `packet-debug.log` in the app
/// documents folder and surfaced on the Diagnostics screen (Settings).
///
/// Purpose (spec 15, v1.9.1): when sync or transcription misbehaves on
/// the real tablet, the cause must be readable on the device — not
/// reconstructed from memory in a chat. Every log call is best-effort
/// and never throws: a logging failure must not break the feature it
/// is logging.
///
/// Two levels (v1.9.9): [log] is always recorded — errors and major
/// events. [verbose] is fine-grained step-by-step tracing (recording,
/// transcription, sync, profiles) and is recorded only while detailed
/// debugging is on. The user turns it off on the Diagnostics screen
/// once everything works, so the app stops logging every step.
class DebugLog {
  static final DebugLog instance = DebugLog._();

  DebugLog._();

  static const _maxBytes = 256 * 1024;
  static const _keepBytes = 192 * 1024;

  File? _file;

  /// Detailed logging. On by default while the app is being debugged;
  /// persisted in `debug_verbose.txt` next to the log file.
  bool _verbose = true;
  bool get verboseEnabled => _verbose;

  /// Called once from AppServices.create() with the documents dir.
  /// Until then, lines are dropped (the log file does not exist yet).
  void init(File file) {
    _file = file;
    try {
      final flag = File(p.join(file.parent.path, 'debug_verbose.txt'));
      if (flag.existsSync()) {
        _verbose = flag.readAsStringSync().trim() != '0';
      }
    } catch (_) {
      // Default (on) stands.
    }
  }

  /// Turns detailed step logging on or off, persisted. Off means only
  /// [log] lines (errors + major events) are recorded.
  Future<void> setVerbose(bool on) async {
    _verbose = on;
    final file = _file;
    if (file == null) return;
    try {
      await File(p.join(file.parent.path, 'debug_verbose.txt'))
          .writeAsString(on ? '1' : '0');
    } catch (_) {}
  }

  String get path => _file?.path ?? '(not initialised)';

  /// Fine-grained step logging — recorded only while detailed debugging
  /// is on. Use for every step of recording, transcription, sync, and
  /// profile switching, so a broken flow leaves a complete trail.
  /// When verbose is off this is a no-op, so the app stops logging
  /// every step.
  void verbose(String tag, String message) {
    if (!_verbose) return;
    log(tag, message);
  }

  void log(String tag, String message) {
    final file = _file;
    if (file == null) return;
    final line =
        '${DateTime.now().toIso8601String()} [$tag] $message\n';
    try {
      file.writeAsStringSync(line, mode: FileMode.append);
      if (file.lengthSync() > _maxBytes) {
        final bytes = file.readAsBytesSync();
        final tail = bytes.sublist(bytes.length - _keepBytes);
        // Drop to the first newline so the file starts on a whole line.
        var start = 0;
        while (start < tail.length && tail[start] != 0x0A) {
          start++;
        }
        file.writeAsBytesSync(tail.sublist(start));
      }
    } catch (_) {
      // Logging must never break the caller.
    }
  }

  Future<List<String>> readTail([int maxLines = 120]) async {
    final file = _file;
    if (file == null || !await file.exists()) return const [];
    try {
      final lines = await file.readAsLines();
      return lines.length <= maxLines
          ? lines
          : lines.sublist(lines.length - maxLines);
    } catch (_) {
      return const [];
    }
  }

  Future<void> clear() async {
    final file = _file;
    if (file == null) return;
    try {
      if (await file.exists()) await file.writeAsString('');
    } catch (_) {}
  }
}
