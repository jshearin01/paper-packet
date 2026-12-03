import 'package:flutter/material.dart';

import '../app_services.dart';
import '../main.dart';
import '../profiles/profile.dart';

/// The profile picker, shared by Home and Settings (spec 3.5).
///
/// Offers Work and Personal. Personal is set up on first use with
/// defaults only (its own folder, local-only sync), then the app root
/// rebuilds on the chosen profile's own database, config, and packet
/// tree. The profile you leave is untouched.
///
/// v1.9.9: the dialog now says plainly which profile is open now,
/// what each one is for, and what tapping one does — the old
/// SimpleDialog just listed two names with a "— open now" suffix.
Future<void> showProfilePicker(BuildContext context, AppServices s) async {
  final personalExists =
      await AppProfile.exists(s.documentsDir, AppProfile.personal.id);
  final choice = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Switch profile'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final p in AppProfile.all)
            ListTile(
              leading:
                  Icon(p.id == AppProfile.work.id ? Icons.work : Icons.person),
              title: Text(p.displayName +
                  (s.profile.id == p.id ? ' — open now' : '')),
              subtitle: Text(p.id == AppProfile.work.id
                  ? 'Your job packets, synced with the work OneDrive.'
                  : 'Your own packets and reading, stored only on this '
                          'tablet — never OneDrive.' +
                      (personalExists
                          ? ''
                          : ' Not set up yet — tapping it sets it up.')),
              trailing: s.profile.id == p.id
                  ? const Icon(Icons.check, color: Colors.green)
                  : null,
              onTap: () => Navigator.pop(
                  context, s.profile.id == p.id ? null : p.id),
            ),
          const SizedBox(height: 8),
          const Text(
              'Switching closes this profile and opens the other. '
              'Nothing is deleted, and nothing is sent.',
              style: TextStyle(fontSize: 12, color: Colors.black54)),
        ],
      ),
    ),
  );
  if (choice == null || choice == s.profile.id) return;
  if (choice == AppProfile.personal.id && !personalExists) {
    await AppServices.setupPersonalProfile(s.documentsDir);
  }
  await PacketApp.of(context)?.switchProfile(choice);
}
