import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

import '../core/debug_log.dart';

import '../storage/packet_store.dart';

/// Inline playback (spec 6.4): play/pause, scrub, speed 1x/1.5x/2x, and
/// tapping a page marker seeks so the reader can jump to that page's
/// moment. Playback is from LocalAudio/ only — audio never leaves the
/// tablet, and playback is one of the two reasons it exists (the other
/// is re-listening before the edit pass).
class PlaybackService extends ChangeNotifier {
  PlaybackService(this.store);

  final PacketStore store;
  final AudioPlayer _player = AudioPlayer();

  String? playingNoteId;
  bool isPlaying = false;
  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  double speed = 1.0;

  static const speeds = [1.0, 1.5, 2.0];

  PlaybackService init() {
    _player.onPositionChanged.listen((pos) {
      position = pos;
      notifyListeners();
    });
    _player.onDurationChanged.listen((d) {
      duration = d;
      notifyListeners();
    });
    _player.onPlayerStateChanged.listen((state) {
      isPlaying = state == PlayerState.playing;
      notifyListeners();
    });
    _player.onPlayerComplete.listen((_) {
      isPlaying = false;
      playingNoteId = null;
      notifyListeners();
    });
    return this;
  }

  Future<void> play(String noteId) async {
    DebugLog.instance.verbose('playback', 'play $noteId');
    final file = store.localAudioFile(noteId);
    playingNoteId = noteId;
    await _player.play(DeviceFileSource(file.path));
    await _player.setPlaybackRate(speed);
  }

  Future<void> pause() async {
    DebugLog.instance.verbose('playback', 'pause $playingNoteId');
    await _player.pause();
  }

  Future<void> resume() async {
    DebugLog.instance.verbose('playback', 'resume $playingNoteId');
    await _player.resume();
  }

  Future<void> stop() async {
    DebugLog.instance.verbose('playback', 'stop $playingNoteId');
    await _player.stop();
    playingNoteId = null;
    isPlaying = false;
    notifyListeners();
  }

  Future<void> seek(Duration to) => _player.seek(to);

  /// Page-marker tap: jump playback to the marker's timestamp (the
  /// reader jumps to the marker's page at the same time — spec 6.4).
  Future<void> seekToMarker(int tSec) => seek(Duration(seconds: tSec));

  Future<void> cycleSpeed() async {
    final idx = speeds.indexOf(speed);
    speed = speeds[(idx + 1) % speeds.length];
    await _player.setPlaybackRate(speed);
    notifyListeners();
  }

  @override
  void dispose() {
    unawaited(_player.dispose());
    super.dispose();
  }
}

void unawaited(Future<void> future) {
  future.then((_) {}, onError: (_) {});
}
