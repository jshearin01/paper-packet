import '../models/note_meta.dart';

/// The trigger-phrase rule (spec 7.2) — the ONLY extraction the system
/// performs. A sentence is copied to an item's Actions tab only when it
/// *begins* with one of the literal trigger phrases, matched
/// case-insensitively:
///
///   "Action item:" -> action      "Decision:" -> decision
///   "Question:"    -> question
///
/// No fuzzy matching, no intent detection, no inference. Mirrors
/// pc/packet_common.py's extract_triggers exactly.

const triggerPhrases = <String, String>{
  'action item': 'action',
  'decision': 'decision',
  'question': 'question',
};

final _annotationPrefix = RegExp(r'^\[[^\]]*\]\s*');
final _triggerPrefix = RegExp(r'^(action item|decision|question)\s*:\s*',
    caseSensitive: false);
final _sentenceSplit = RegExp(r'(?<=[.!?])\s+(?=[A-Z0-9"“])');

List<TriggerLine> extractTriggers(String transcriptBody) {
  final out = <TriggerLine>[];
  for (final rawLine in transcriptBody.split('\n')) {
    var line = rawLine.trim();
    // Strip navigation annotations: "[00:00 · p.7] ...", "[star 03:12]".
    while (_annotationPrefix.hasMatch(line)) {
      line = line.replaceFirst(_annotationPrefix, '');
    }
    if (line.isEmpty) continue;
    for (final sentence in line.split(_sentenceSplit)) {
      final s = sentence.trim();
      final m = _triggerPrefix.firstMatch(s);
      if (m != null) {
        final kind = triggerPhrases[m.group(1)!.toLowerCase()]!;
        out.add(TriggerLine(type: kind, text: s.substring(m.end).trim()));
      }
    }
  }
  return out;
}
