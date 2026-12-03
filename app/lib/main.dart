import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'app_services.dart';
import 'core/debug_log.dart';
import 'profiles/profile.dart';
import 'screens/first_run_screen.dart';
import 'screens/home_screen.dart';

/// Packet — offline PM work system (Build Spec v1.5).
///
/// Design constraints that shape everything below (spec 6.1, 2.7):
///  * high-contrast black on white, optimised for Ink Paper mode;
///  * no colour-dependent meaning — status is always also a text label
///    (the panel's measured colour accuracy is poor, Delta E 4.59);
///  * no animations longer than a fade; lists paginated, no infinite
///    scroll;
///  * performance budget: cold start to interactive Home <= 3 s, page
///    turn <= 300 ms from cached page images, item open <= 1 s (AT-30).
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final documentsDir = await getApplicationDocumentsDirectory();
  final profileId = await AppProfile.readCurrent(documentsDir);
  final services = await AppServices.create(profileId: profileId);
  runApp(PacketApp(services: services));
}

class PacketApp extends StatefulWidget {
  const PacketApp({super.key, required this.services});

  final AppServices services;

  static ThemeData get theme {
    const black = Color(0xFF000000);
    const white = Color(0xFFFFFFFF);
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      scaffoldBackgroundColor: white,
      colorScheme: const ColorScheme.light(
        primary: black,
        onPrimary: white,
        secondary: black,
        onSecondary: white,
        surface: white,
        onSurface: black,
        error: black,
        onError: white,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: white,
        foregroundColor: black,
        elevation: 0,
      ),
      // Animations off/minimal throughout (spec 6.1): a plain fade.
      pageTransitionsTheme: const PageTransitionsTheme(builders: {
        TargetPlatform.android: FadeUpwardsPageTransitionsBuilder(),
      }),
      textTheme: const TextTheme(
        bodyMedium: TextStyle(fontSize: 15, color: black),
        bodyLarge: TextStyle(fontSize: 17, color: black),
        titleLarge: TextStyle(
            fontSize: 22, fontWeight: FontWeight.bold, color: black),
        titleMedium: TextStyle(
            fontSize: 17, fontWeight: FontWeight.bold, color: black),
      ),
    );
  }

  static _PacketAppState? of(BuildContext context) =>
      context.findAncestorStateOfType<_PacketAppState>();

  @override
  State<PacketApp> createState() => _PacketAppState();
}

class _PacketAppState extends State<PacketApp> {
  late AppServices _services = widget.services;
  bool _switching = false;

  /// Switches to another profile (spec 3.5): closes this profile's
  /// services, records the choice so the next launch opens on it, and
  /// rebuilds on the new profile's own database, config, and packet
  /// tree. The old profile's data is untouched.
  Future<void> switchProfile(String profileId) async {
    final next = AppProfile.byId(profileId);
    if (next.id == _services.profile.id || _switching) return;
    DebugLog.instance.log('profile',
        'switch ${_services.profile.id} -> ${next.id}');
    setState(() => _switching = true);
    try {
      await _services.dispose();
      await AppProfile.writeCurrent(_services.documentsDir, next.id);
      _services = await AppServices.create(profileId: next.id);
    } finally {
      if (mounted) setState(() => _switching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Packet',
      theme: PacketApp.theme,
      home: AnimatedBuilder(
        animation: _services.mode,
        builder: (context, _) => Column(
          children: [
            if (_services.mode.inMaintenance)
              Material(
                color: Colors.black,
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Row(
                      children: [
                        const Icon(Icons.build, color: Colors.white, size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'MAINTENANCE MODE — time remaining: '
                            '${_services.mode.timeRemaining?.inMinutes ?? 0} min',
                            style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold),
                          ),
                        ),
                        TextButton(
                          onPressed: () => _services.mode.exitMaintenance(),
                          child: const Text('EXIT',
                              style: TextStyle(color: Colors.white)),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            Expanded(
              child: _switching
                  ? const Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircularProgressIndicator(),
                          SizedBox(height: 12),
                          Text('Switching profile…'),
                        ],
                      ),
                    )
                  : _services.firstRunDone
                      ? HomeScreen(services: _services)
                      : FirstRunScreen(services: _services),
            ),
          ],
        ),
      ),
    );
  }
}
