import 'package:flutter/material.dart';

import '../app_services.dart';
import '../widgets/common.dart';

/// Maintenance Mode screen (spec 5.2, 6.1): PIN entry, session countdown,
/// Exit button, and the mode log. Entry requires the maintenance PIN —
/// no PIN, no maintenance session, no settings change. While active, the app
/// shows the persistent banner (in main.dart) with time remaining; exit
/// is manual or by auto-relock at the timeout, and every entry/exit is
/// in the log below.
class MaintenanceScreen extends StatefulWidget {
  const MaintenanceScreen({super.key, required this.services});

  final AppServices services;

  @override
  State<MaintenanceScreen> createState() => _MaintenanceScreenState();
}

class _MaintenanceScreenState extends State<MaintenanceScreen> {
  final _pin = TextEditingController();
  String? _error;
  List<Map<String, Object?>> _log = const [];
  bool _hasPin = true;

  AppServices get s => widget.services;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final log = await s.db.modeLog();
    if (mounted) setState(() => _log = log);
  }

  Future<void> _enter() async {
    final pin = _pin.text.trim();
    if (pin.isEmpty) return;
    // No PIN set yet — this entry sets it.
    final verified = await s.mode.verifyPin(pin);
    if (!verified) {
      final set = await s.mode.setPin(pin);
      if (!set) {
        setState(() => _error = 'Wrong PIN.');
        return;
      }
      _hasPin = true;
    }
    final ok = await s.mode.enterMaintenance();
    setState(() => _error = ok ? null : 'Could not enter Maintenance Mode.');
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final inMaint = s.mode.inMaintenance;
    return Scaffold(
      appBar: AppBar(title: const Text('Maintenance Mode')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (inMaint) ...[
            Text(
              'ACTIVE — time remaining: '
              '${s.mode.timeRemaining?.inMinutes ?? 0} minutes. '
              'Termux is unsuspended and has network. '
              'Browsers and everything else stay denied.',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.black,
                  foregroundColor: Colors.white),
              onPressed: () async {
                await s.mode.exitMaintenance();
                await _load();
                setState(() {});
              },
              child: const Text('Exit Maintenance Mode now'),
            ),
          ] else ...[
            const Text('Enter the maintenance PIN. The session is '
                'time-boxed and auto-relocks; entry and exit are logged.'),
            const SizedBox(height: 12),
            TextField(
              controller: _pin,
              obscureText: true,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'Maintenance PIN',
                errorText: _error,
                helperText: _hasPin
                    ? null
                    : 'No PIN set yet — this sets it.',
              ),
            ),
            const SizedBox(height: 12),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.black,
                  foregroundColor: Colors.white),
              onPressed: _enter,
              child: const Text('Enter Maintenance Mode'),
            ),
          ],
          const SectionHeading('Mode log'),
          if (_log.isEmpty) const Text('No sessions recorded yet.'),
          for (final row in _log)
            ListTile(
              title: Text('${row['mode']} — entered ${row['entered_at']}'),
              subtitle: Text(row['exited_at'] == null
                  ? 'still open'
                  : 'exited ${row['exited_at']} · ${row['duration_sec']}s'),
            ),
        ],
      ),
    );
  }
}
