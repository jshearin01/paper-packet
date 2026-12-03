import 'dart:io';

/// Local app configuration (spec Appendix B.2 shape), stored as a
/// plain key=value file `packet.cfg` in the app documents folder:
///
///   PACKET_ROOT=/storage/emulated/0/TabletPacket
///   TRANSCRIBER=parakeet
///   SEGMENT_MAX_SEC=180
///   LOW_BATTERY_TRANSCRIBE_PCT=20
///   MODE=work
///   MAINTENANCE_TIMEOUT_MIN=60
///
/// The maintenance PIN is NEVER stored here (Appendix B.2): it lives
/// on-device as a salted hash (see policy/mode_controller.dart).
class AppConfig {
  AppConfig(this.values, this.file);

  final Map<String, String> values;
  final File file;

  static const knownTranscribers = [
    'parakeet',
    'whisper-small',
    'whisper-base',
    'moonshine',
    'zipformer-small',
  ];

  String get packetRoot => values['PACKET_ROOT'] ?? '';

  /// Sync source (spec 4.1): 'local' (the TabletPacket folder is the
  /// transport drop point; files move by hand/USB) or 'saf_onedrive'
  /// (the app imports/exports through the OneDrive app's storage
  /// provider using a persisted SAF tree grant).
  String get syncSource => values['SYNC_SOURCE'] ?? 'local';

  /// The persisted SAF tree URI for the TabletPacket folder inside
  /// OneDrive. Empty unless SYNC_SOURCE=saf_onedrive was set up.
  String get safTreeUri => values['SAF_TREE_URI'] ?? '';

  bool get safConfigured => syncSource == 'saf_onedrive' && safTreeUri.isNotEmpty;

  /// The section 10.6 fallback ladder is a flag, not a code change:
  /// switching rungs changes only this value plus a model download.
  String get transcriber => values['TRANSCRIBER'] ?? 'parakeet';

  int get segmentMaxSec =>
      int.tryParse(values['SEGMENT_MAX_SEC'] ?? '') ?? 180;

  int get lowBatteryTranscribePct =>
      int.tryParse(values['LOW_BATTERY_TRANSCRIBE_PCT'] ?? '') ?? 20;

  int get maintenanceTimeoutMin =>
      int.tryParse(values['MAINTENANCE_TIMEOUT_MIN'] ?? '') ?? 60;

  bool get notificationsMeetingAlertsOnly =>
      values['NOTIFY_TEAMS_MEETING_ALERTS_ONLY'] != 'false';

  Future<void> set(String key, String value) async {
    values[key] = value;
    await save();
  }

  Future<void> save() async {
    final buf = StringBuffer();
    values.forEach((k, v) => buf.writeln('$k=$v'));
    await file.writeAsString(buf.toString());
  }

  static Future<AppConfig> load(File file) async {
    final values = <String, String>{
      'TRANSCRIBER': 'parakeet',
      'SEGMENT_MAX_SEC': '180',
      'LOW_BATTERY_TRANSCRIBE_PCT': '20',
      'MAINTENANCE_TIMEOUT_MIN': '60',
      'MODE': 'work',
      'SYNC_SOURCE': 'local',
    };
    if (await file.exists()) {
      for (final line in await file.readAsLines()) {
        final idx = line.indexOf('=');
        if (idx > 0 && !line.trimLeft().startsWith('#')) {
          values[line.substring(0, idx).trim()] = line.substring(idx + 1).trim();
        }
      }
    }
    return AppConfig(values, file);
  }
}
