/// item_state.json / day_state.json (spec 8.6). State files are data about
/// the work — there is no streak, score, or productivity metric in either
/// file, and none may be added.

class ItemState {
  const ItemState({
    required this.itemId,
    required this.status,
    required this.lastPage,
    this.decidedAt,
    this.decisionNoteId,
    this.noteIds = const [],
    this.handwrittenPages = 0,
    this.bookmarks = const [],
  });

  final String itemId;

  /// not_started | reading | decided | parked
  final String status;
  final int lastPage;
  final DateTime? decidedAt;
  final String? decisionNoteId;
  final List<String> noteIds;
  final int handwrittenPages;
  final List<int> bookmarks;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'item_id': itemId,
        'status': status,
        'last_page': lastPage,
        'decided_at': decidedAt?.toIso8601String(),
        'decision_note_id': decisionNoteId,
        'note_ids': noteIds,
        'handwritten_pages': handwrittenPages,
        'bookmarks': bookmarks,
      };

  factory ItemState.fromJson(Map<String, dynamic> json) => ItemState(
        itemId: json['item_id'] as String,
        status: json['status'] as String,
        lastPage: (json['last_page'] as num?)?.toInt() ?? 1,
        decidedAt: json['decided_at'] == null
            ? null
            : DateTime.parse(json['decided_at'] as String),
        decisionNoteId: json['decision_note_id'] as String?,
        noteIds: ((json['note_ids'] as List?) ?? const [])
            .map((e) => e as String)
            .toList(),
        handwrittenPages: (json['handwritten_pages'] as num?)?.toInt() ?? 0,
        bookmarks: ((json['bookmarks'] as List?) ?? const [])
            .map((e) => (e as num).toInt())
            .toList(),
      );
}

class ItemStateFile {
  const ItemStateFile({required this.packetId, required this.items});
  final String packetId;
  final List<ItemState> items;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'packet_id': packetId,
        'items': items.map((i) => i.toJson()).toList(),
      };

  factory ItemStateFile.fromJson(Map<String, dynamic> json) => ItemStateFile(
        packetId: json['packet_id'] as String,
        items: ((json['items'] as List?) ?? const [])
            .map((e) => ItemState.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );
}

class DayState {
  const DayState({
    required this.date,
    required this.packetsImported,
    required this.packetsReturned,
    required this.noteCountsByKind,
    required this.untriagedCount,
    required this.appVersion,
  });

  final String date;
  final List<String> packetsImported;
  final List<String> packetsReturned;
  final Map<String, int> noteCountsByKind;
  final int untriagedCount;
  final String appVersion;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'date': date,
        'packets_imported': packetsImported,
        'packets_returned': packetsReturned,
        'note_counts_by_kind': noteCountsByKind,
        'untriaged_count': untriagedCount,
        'app_version': appVersion,
      };

  factory DayState.fromJson(Map<String, dynamic> json) => DayState(
        date: json['date'] as String,
        packetsImported: ((json['packets_imported'] as List?) ?? const [])
            .map((e) => e as String)
            .toList(),
        packetsReturned: ((json['packets_returned'] as List?) ?? const [])
            .map((e) => e as String)
            .toList(),
        noteCountsByKind:
            ((json['note_counts_by_kind'] as Map?) ?? const {}).map(
                (k, v) => MapEntry(k as String, (v as num).toInt())),
        untriagedCount: (json['untriaged_count'] as num?)?.toInt() ?? 0,
        appVersion: json['app_version'] as String? ?? '',
      );
}
