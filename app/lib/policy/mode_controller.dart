import 'dart:async';

import 'package:flutter/foundation.dart';

import '../storage/app_database.dart';
import 'device_bridge.dart';

enum AppMode { work, maintenance }

/// Work Mode / Maintenance Mode state machine (spec 5.2).
///
/// Work Mode is the normal state: Termux (the user's own shell) is
/// suspended and unreachable. Maintenance Mode is the PIN-gated, time-boxed
/// exception: entering it unsuspends Termux and allowlists its UID in the
/// firewall; exit (manual or auto-relock at timeout) re-suspends it,
/// turns debugging off, restores Work Mode firewall rules, and logs the
/// session. Every entry and exit is written to the local mode log —
/// data for the user, not a behavioural score (spec 5.2).
class ModeController extends ChangeNotifier {
  ModeController(this.bridge, this.db, {required this.timeoutMinutes});

  final DeviceBridge bridge;
  final PacketDatabase db;
  final int timeoutMinutes;

  AppMode _mode = AppMode.work;
  AppMode get mode => _mode;
  bool get inMaintenance => _mode == AppMode.maintenance;

  DateTime? _enteredAt;
  Timer? _relockTimer;
  int? _logRowId;

  Future<void> restore() async {
    final native = await bridge.currentMode();
    _mode = native == 'maintenance' ? AppMode.maintenance : AppMode.work;
    if (inMaintenance) _armRelock();
    notifyListeners();
  }

  Future<bool> verifyPin(String pin) => bridge.verifyPin(pin);

  Future<bool> setPin(String pin) => bridge.setPin(pin);

  /// Enter Maintenance Mode. The caller must have verified the PIN first;
  /// the native side re-checks its own gate and refuses otherwise.
  Future<bool> enterMaintenance() async {
    final ok = await bridge.enterMaintenance();
    if (!ok) return false;
    _mode = AppMode.maintenance;
    _enteredAt = DateTime.now();
    _logRowId = await db.logModeEntry('maintenance');
    await bridge.applyPolicy('maintenance');
    _armRelock();
    notifyListeners();
    return true;
  }

  Future<void> exitMaintenance({String reason = 'manual'}) async {
    if (!inMaintenance) return;
    _relockTimer?.cancel();
    await bridge.exitMaintenance();
    await bridge.applyPolicy('work');
    _mode = AppMode.work;
    if (_logRowId != null) await db.logModeExit(_logRowId!);
    _logRowId = null;
    _enteredAt = null;
    await db.logSync('maintenance exit ($reason)');
    notifyListeners();
  }

  void _armRelock() {
    _relockTimer?.cancel();
    _relockTimer = Timer(Duration(minutes: timeoutMinutes), () {
      exitMaintenance(reason: 'auto-relock timeout');
    });
  }

  /// Remaining time in the current session, for the persistent banner
  /// (spec 5.2: there is no silent or indefinite maintenance state).
  Duration? get timeRemaining {
    if (!inMaintenance || _enteredAt == null) return null;
    final elapsed = DateTime.now().difference(_enteredAt!);
    final left = Duration(minutes: timeoutMinutes) - elapsed;
    return left.isNegative ? Duration.zero : left;
  }

  @override
  void dispose() {
    _relockTimer?.cancel();
    super.dispose();
  }
}
