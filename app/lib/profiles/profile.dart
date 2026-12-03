import 'dart:io';

import 'package:path/path.dart' as p;

/// Profiles (spec 3.5, v1.9.8): Work and Personal are fully separate
/// data sets — each has its own database, its own config file, and its
/// own TabletPacket tree. A packet, note, or return in one profile is
/// invisible to the other, and the two never share a sync source.
///
/// Work keeps the existing file names (`app.db`, `packet.cfg`,
/// `TabletPacket`), so the current install's data IS the Work profile,
/// untouched. Personal is local-only by design: it never offers
/// OneDrive, so personal packets can never land in the work OneDrive
/// (or vice versa).
class AppProfile {
  const AppProfile({
    required this.id,
    required this.displayName,
    required this.dbFileName,
    required this.cfgFileName,
    required this.rootFolderName,
    required this.allowOneDrive,
  });

  final String id;
  final String displayName;
  final String dbFileName;
  final String cfgFileName;
  final String rootFolderName;
  final bool allowOneDrive;

  static const work = AppProfile(
    id: 'work',
    displayName: 'Work',
    dbFileName: 'app.db',
    cfgFileName: 'packet.cfg',
    rootFolderName: 'TabletPacket',
    allowOneDrive: true,
  );

  static const personal = AppProfile(
    id: 'personal',
    displayName: 'Personal',
    dbFileName: 'app_personal.db',
    cfgFileName: 'packet_personal.cfg',
    rootFolderName: 'TabletPacket-Personal',
    allowOneDrive: false,
  );

  static const all = [work, personal];

  static AppProfile byId(String id) =>
      all.firstWhere((p) => p.id == id, orElse: () => work);

  /// The current profile, kept in a one-line file in the app documents
  /// folder — outside both profiles' databases, so it survives either
  /// profile being fresh or deleted.
  static Future<String> readCurrent(Directory documentsDir) async {
    try {
      final text = (await File(p.join(documentsDir.path, 'current_profile'))
              .readAsString())
          .trim();
      return byId(text).id;
    } catch (_) {
      return work.id;
    }
  }

  static Future<void> writeCurrent(
      Directory documentsDir, String profileId) async {
    await File(p.join(documentsDir.path, 'current_profile'))
        .writeAsString(byId(profileId).id);
  }

  /// True once the profile has been set up (its config file exists).
  /// Work is set up by first run; Personal by the setup action, which
  /// writes its config with defaults first.
  static Future<bool> exists(Directory documentsDir, String id) async {
    final profile = byId(id);
    return File(p.join(documentsDir.path, profile.cfgFileName)).exists();
  }
}
