import 'package:flutter/services.dart';

/// Bridges to the native (Kotlin) platform layer.
///
/// Channels:
///  * `packet/policy` — Device Owner policy + Maintenance Mode
///    (PolicyManager / ModeManager on the Kotlin side).
///  * `packet/device` — battery, radio state, free space (used by the
///    sync screen hints in spec 6.2/11 and the storage gates in 6.10).
///  * `packet/pdf` — one-shot page rendering via Android's PdfRenderer,
///    the first-open fallback when a packet ships without pre-rendered
///    page images (spec 6.3). Steady-state page turns never call this:
///    rendered pages are disk-cached by PageImageCache.
///
/// If Packet is not Device Owner (pre-provisioning builds), policy calls
/// report `provisioned: false` and the UI must say so plainly — never
/// pretend the whitelist is active (spec 6.1).
class DeviceBridge {
  static const _policy = MethodChannel('packet/policy');
  static const _device = MethodChannel('packet/device');
  static const _pdf = MethodChannel('packet/pdf');

  // --- policy ---------------------------------------------------------------
  Future<bool> isDeviceOwner() async =>
      await _policy.invokeMethod<bool>('isDeviceOwner') ?? false;

  Future<bool> isProvisioned() async =>
      await _policy.invokeMethod<bool>('isProvisioned') ?? false;

  /// Apply the bundled policy.json for [mode] ('work' | 'maintenance'):
  /// suspend/unsuspend packages, user restrictions, always-on VPN.
  /// Returns a per-action report from the native side.
  Future<Map<String, dynamic>> applyPolicy(String mode) async {
    final result = await _policy
        .invokeMapMethod<String, dynamic>('applyPolicy', {'mode': mode});
    return result ?? const {};
  }

  Future<bool> verifyPin(String pin) async =>
      await _policy.invokeMethod<bool>('verifyPin', {'pin': pin}) ?? false;

  Future<bool> setPin(String pin) async =>
      await _policy.invokeMethod<bool>('setPin', {'pin': pin}) ?? false;

  Future<bool> enterMaintenance() async =>
      await _policy.invokeMethod<bool>('enterMaintenance') ?? false;

  Future<bool> exitMaintenance() async =>
      await _policy.invokeMethod<bool>('exitMaintenance') ?? false;

  /// Seconds left in the current Maintenance session; 0 in Work Mode.
  Future<int> maintenanceSecondsLeft() async =>
      await _policy.invokeMethod<int>('maintenanceSecondsLeft') ?? 0;

  Future<String> currentMode() async =>
      await _policy.invokeMethod<String>('currentMode') ?? 'work';

  Future<void> setSyncWindow(bool open) =>
      _policy.invokeMethod('setSyncWindow', {'open': open});

  Future<void> setMeetingAlertsOnly(bool on) =>
      _policy.invokeMethod('setMeetingAlertsOnly', {'on': on});

  /// Transcription foreground service (spec 10.3): a persistent low-key
  /// notification while the queue runs, and a process the OS (and TCL
  /// Smart Manager) treats as foreground work.
  Future<void> startTranscriptionService() async {
    try {
      await _policy.invokeMethod('startTranscriptionService');
    } on MissingPluginException {
      // Non-Android host (tests): the queue still runs in-process.
    }
  }

  Future<void> stopTranscriptionService() async {
    try {
      await _policy.invokeMethod('stopTranscriptionService');
    } on MissingPluginException {
      // See startTranscriptionService.
    }
  }

  /// Native share sheet for one file (Adapter 3 email returns, spec
  /// 4.3). The subject carries the [TABLET RETURN] tag.
  Future<bool> shareFile(String path, String subject) async =>
      await _policy.invokeMethod<bool>(
          'shareFile', {'path': path, 'subject': subject}) ??
      false;

  /// Launch an allowlisted app (e.g. Teams for a meeting join, spec 6.7).
  /// Packet never joins anything itself; it only opens the client.
  Future<bool> launchApp(String packageName) async =>
      await _policy.invokeMethod<bool>(
          'launchApp', {'package': packageName}) ??
      false;

  // --- device state -----------------------------------------------------------
  Future<int> batteryPct() async =>
      await _device.invokeMethod<int>('batteryPct') ?? -1;

  Future<bool> isCharging() async =>
      await _device.invokeMethod<bool>('isCharging') ?? false;

  Future<bool> isAirplaneModeOn() async =>
      await _device.invokeMethod<bool>('isAirplaneModeOn') ?? false;

  Future<bool> isWifiOn() async =>
      await _device.invokeMethod<bool>('isWifiOn') ?? false;

  /// Connected Wi-Fi frequency in MHz (0 when unknown). >= 4900 means the
  /// 5 GHz band the runbook prefers for syncs (spec 11).
  Future<int> wifiFrequencyMhz() async =>
      await _device.invokeMethod<int>('wifiFrequencyMhz') ?? 0;

  Future<int> freeSpaceBytes(String path) async =>
      await _device.invokeMethod<int>('freeSpaceBytes', {'path': path}) ?? 0;

  // --- pdf fallback rendering ---------------------------------------------------
  /// Render one page of [pdfPath] to a PNG at [outPath]. First-open
  /// fallback only (spec 6.3).
  Future<bool> renderPdfPage({
    required String pdfPath,
    required int page,
    required String outPath,
    int targetWidth = 1920,
  }) async =>
      await _pdf.invokeMethod<bool>('renderPage', {
        'pdfPath': pdfPath,
        'page': page,
        'outPath': outPath,
        'targetWidth': targetWidth,
      }) ??
      false;
}
