/// Transcription queue + benchmark data models (spec 10.3, 10.4).

/// Per-note/per-segment transcription states, shown wherever the note
/// appears (spec 10.3): Queued, Transcribing (with segment progress),
/// Done, Failed (with retry).
enum JobState { queued, transcribing, done, failed }

class TranscriptionJob {
  const TranscriptionJob({
    required this.id,
    required this.noteId,
    required this.segmentIndex,
    required this.segmentsTotal,
    required this.state,
    required this.createdAt,
    this.startedAt,
    this.finishedAt,
    this.error,
  });

  final int id;
  final String noteId;
  final int segmentIndex;
  final int segmentsTotal;
  final JobState state;
  final DateTime createdAt;
  final DateTime? startedAt;
  final DateTime? finishedAt;
  final String? error;

  TranscriptionJob copyWith({
    JobState? state,
    DateTime? startedAt,
    DateTime? finishedAt,
    String? error,
  }) =>
      TranscriptionJob(
        id: id,
        noteId: noteId,
        segmentIndex: segmentIndex,
        segmentsTotal: segmentsTotal,
        state: state ?? this.state,
        createdAt: createdAt,
        startedAt: startedAt ?? this.startedAt,
        finishedAt: finishedAt ?? this.finishedAt,
        error: error ?? this.error,
      );

  Map<String, dynamic> toRow() => <String, dynamic>{
        'id': id,
        'note_id': noteId,
        'segment_index': segmentIndex,
        'segments_total': segmentsTotal,
        'state': state.name,
        'created_at': createdAt.toIso8601String(),
        'started_at': startedAt?.toIso8601String(),
        'finished_at': finishedAt?.toIso8601String(),
        'error': error,
      };

  factory TranscriptionJob.fromRow(Map<String, Object?> row) =>
      TranscriptionJob(
        id: row['id'] as int,
        noteId: row['note_id'] as String,
        segmentIndex: row['segment_index'] as int,
        segmentsTotal: row['segments_total'] as int,
        state: JobState.values.byName(row['state'] as String),
        createdAt: DateTime.parse(row['created_at'] as String),
        startedAt: row['started_at'] == null
            ? null
            : DateTime.parse(row['started_at'] as String),
        finishedAt: row['finished_at'] == null
            ? null
            : DateTime.parse(row['finished_at'] as String),
        error: row['error'] as String?,
      );
}

/// One recorded benchmark run (spec 10.4). The benchmark log is the
/// evidence for the engine-lock decision; there is no other lock path.
class BenchmarkResult {
  const BenchmarkResult({
    required this.ranAt,
    required this.engine,
    required this.modelBuild,
    required this.sampleLabel,
    required this.audioSec,
    required this.wallClockSec,
    required this.substitutions,
    required this.deletions,
    required this.insertions,
    required this.spokenWords,
    required this.batteryDropPct,
    required this.warmthNote,
    required this.properNounNote,
  });

  final DateTime ranAt;

  /// TRANSCRIBER flag value used, e.g. 'parakeet'.
  final String engine;
  final String modelBuild;

  /// 'A (60s)' | 'B (180s)'
  final String sampleLabel;
  final int audioSec;
  final double wallClockSec;
  final int substitutions;
  final int deletions;
  final int insertions;
  final int spokenWords;
  final int batteryDropPct;
  final String warmthNote;
  final String properNounNote;

  double get realTimeFactor => wallClockSec / audioSec;
  double get wordErrorRate =>
      spokenWords == 0 ? 0 : (substitutions + deletions + insertions) / spokenWords;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'ran_at': ranAt.toIso8601String(),
        'engine': engine,
        'model_build': modelBuild,
        'sample': sampleLabel,
        'audio_sec': audioSec,
        'wall_clock_sec': wallClockSec,
        'rtf': realTimeFactor,
        'substitutions': substitutions,
        'deletions': deletions,
        'insertions': insertions,
        'spoken_words': spokenWords,
        'wer': wordErrorRate,
        'battery_drop_pct': batteryDropPct,
        'warmth_note': warmthNote,
        'proper_noun_note': properNounNote,
      };

  factory BenchmarkResult.fromJson(Map<String, dynamic> json) =>
      BenchmarkResult(
        ranAt: DateTime.parse(json['ran_at'] as String),
        engine: json['engine'] as String,
        modelBuild: json['model_build'] as String? ?? '',
        sampleLabel: json['sample'] as String,
        audioSec: (json['audio_sec'] as num).toInt(),
        wallClockSec: (json['wall_clock_sec'] as num).toDouble(),
        substitutions: (json['substitutions'] as num).toInt(),
        deletions: (json['deletions'] as num).toInt(),
        insertions: (json['insertions'] as num).toInt(),
        spokenWords: (json['spoken_words'] as num).toInt(),
        batteryDropPct: (json['battery_drop_pct'] as num).toInt(),
        warmthNote: json['warmth_note'] as String? ?? '',
        properNounNote: json['proper_noun_note'] as String? ?? '',
      );
}
