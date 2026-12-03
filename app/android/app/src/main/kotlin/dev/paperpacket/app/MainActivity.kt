package dev.paperpacket.app

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.net.wifi.WifiManager
import android.os.BatteryManager
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.StatFs
import android.provider.Settings
import androidx.core.content.FileProvider
import dev.paperpacket.app.policy.ModeManager
import dev.paperpacket.app.policy.PolicyManager
import dev.paperpacket.app.policy.TranscriptionForegroundService
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors

/**
 * Channel bridge between Dart and the native layer (see
 * lib/policy/device_bridge.dart for the Dart side):
 *
 *  - "packet/policy": Device Owner policy, Maintenance Mode, PIN,
 *    sync window, notification default, app launching, share sheet,
 *    transcription foreground service.
 *  - "packet/device": battery %, charging, airplane mode, Wi-Fi state
 *    and band, free space (sync-screen hints, spec 6.2/11; storage
 *    gates, spec 6.10).
 *  - "packet/pdf": one-shot page rendering via Android PdfRenderer —
 *    the first-open fallback when a packet has no pre-rendered page
 *    images (spec 6.3). Results are disk-cached by the Dart side; page
 *    turns never call this in steady state.
 */
class MainActivity : FlutterActivity() {

    private val io = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    /// SAF bridge (channel "packet/saf") — OneDrive import/export via a
    /// persisted tree grant; see SafBridge.kt. It owns its own activity
    /// result (the folder pick), so onActivityResult delegates to it.
    private val safBridge = SafBridge(this)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        safBridge.register(flutterEngine.dartExecutor.binaryMessenger)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "packet/policy")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isDeviceOwner" ->
                        result.success(PolicyManager.isDeviceOwner(this))
                    "isProvisioned" -> result.success(
                        ModeManager.isProvisioned(this) &&
                            PolicyManager.isDeviceOwner(this))
                    "applyPolicy" -> {
                        val mode = call.argument<String>("mode") ?: "work"
                        io.execute {
                            val report = PolicyManager.applyPolicy(this, mode)
                            mainHandler.post { result.success(report) }
                        }
                    }
                    "verifyPin" -> result.success(
                        ModeManager.verifyPin(this, call.argument<String>("pin") ?: ""))
                    "setPin" -> result.success(
                        ModeManager.setPin(this, call.argument<String>("pin") ?: ""))
                    "enterMaintenance" -> {
                        val ok = ModeManager.enterMaintenance(this)
                        if (ok) PolicyManager.applyPolicy(this, "maintenance")
                        result.success(ok)
                    }
                    "exitMaintenance" -> {
                        ModeManager.exitMaintenance(this)
                        PolicyManager.applyPolicy(this, "work")
                        result.success(true)
                    }
                    "maintenanceSecondsLeft" ->
                        result.success(ModeManager.maintenanceSecondsLeft(this))
                    "currentMode" -> result.success(ModeManager.currentMode(this))
                    "setSyncWindow" -> {
                        ModeManager.setSyncWindow(
                            this, call.argument<Boolean>("open") ?: false)
                        result.success(true)
                    }
                    "setMeetingAlertsOnly" -> {
                        ModeManager.setMeetingAlertsOnly(
                            this, call.argument<Boolean>("on") ?: true)
                        result.success(true)
                    }
                    "launchApp" -> {
                        val pkg = call.argument<String>("package")
                        val intent = pkg?.let {
                            packageManager.getLaunchIntentForPackage(it)
                        }
                        if (intent != null) {
                            startActivity(intent)
                            result.success(true)
                        } else {
                            result.success(false)
                        }
                    }
                    "shareFile" -> {
                        val path = call.argument<String>("path")
                        val subject = call.argument<String>("subject") ?: ""
                        result.success(path?.let { shareFile(it, subject) } ?: false)
                    }
                    "startTranscriptionService" -> {
                        TranscriptionForegroundService.start(this)
                        result.success(true)
                    }
                    "stopTranscriptionService" -> {
                        TranscriptionForegroundService.stop(this)
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "packet/device")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "batteryPct" -> result.success(batteryPct())
                    "isCharging" -> result.success(isCharging())
                    "isAirplaneModeOn" -> result.success(
                        Settings.Global.getInt(
                            contentResolver, Settings.Global.AIRPLANE_MODE_ON, 0) == 1)
                    "isWifiOn" -> result.success(wifiManager()?.isWifiEnabled == true)
                    "wifiFrequencyMhz" -> result.success(wifiFrequencyMhz())
                    "freeSpaceBytes" -> {
                        val path = call.argument<String>("path") ?: filesDir.path
                        result.success(StatFs(path).availableBytes)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "packet/pdf")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "renderPage" -> {
                        val pdfPath = call.argument<String>("pdfPath")
                        val page = call.argument<Int>("page") ?: 0
                        val outPath = call.argument<String>("outPath")
                        val width = call.argument<Int>("targetWidth") ?: 1920
                        io.execute {
                            val ok = pdfPath != null && outPath != null &&
                                renderPdfPage(File(pdfPath), page, File(outPath), width)
                            mainHandler.post { result.success(ok) }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (safBridge.onActivityResult(requestCode, resultCode, data)) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    // --- device helpers ----------------------------------------------------

    private fun batteryIntent(): Intent? =
        registerReceiver(null, android.content.IntentFilter(Intent.ACTION_BATTERY_CHANGED))

    private fun batteryPct(): Int {
        val intent = batteryIntent() ?: return -1
        val level = intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
        val scale = intent.getIntExtra(BatteryManager.EXTRA_SCALE, -1)
        return if (level >= 0 && scale > 0) level * 100 / scale else -1
    }

    private fun isCharging(): Boolean {
        val status = batteryIntent()?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
        return status == BatteryManager.BATTERY_STATUS_CHARGING ||
            status == BatteryManager.BATTERY_STATUS_FULL
    }

    private fun wifiManager(): WifiManager? =
        applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager

    @Suppress("DEPRECATION")
    private fun wifiFrequencyMhz(): Int =
        try {
            wifiManager()?.connectionInfo?.frequency ?: 0
        } catch (e: SecurityException) {
            0
        }

    // --- share (Adapter 3, spec 4.3) ----------------------------------------

    private fun shareFile(path: String, subject: String): Boolean {
        val file = File(path)
        if (!file.exists()) return false
        val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
        val intent = Intent(Intent.ACTION_SEND).apply {
            type = if (file.extension == "zip") "application/zip" else "*/*"
            putExtra(Intent.EXTRA_STREAM, uri)
            putExtra(Intent.EXTRA_SUBJECT, subject)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        startActivity(Intent.createChooser(intent, subject))
        return true
    }

    // --- PdfRenderer fallback (spec 6.3) --------------------------------------

    private fun renderPdfPage(pdf: File, pageIndex: Int, outFile: File, targetWidth: Int): Boolean {
        if (!pdf.exists() || pageIndex < 0) return false
        return try {
            ParcelFileDescriptor.open(pdf, ParcelFileDescriptor.MODE_READ_ONLY).use { fd ->
                PdfRenderer(fd).use { renderer ->
                    if (pageIndex >= renderer.pageCount) return false
                    renderer.openPage(pageIndex).use { page ->
                        val scale = targetWidth.toFloat() / page.width
                        val height = (page.height * scale).toInt().coerceAtLeast(1)
                        val bitmap = Bitmap.createBitmap(
                            targetWidth, height, Bitmap.Config.ARGB_8888)
                        Canvas(bitmap).drawColor(Color.WHITE)
                        page.render(bitmap, null, null,
                            PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                        outFile.parentFile?.mkdirs()
                        FileOutputStream(outFile).use { stream ->
                            bitmap.compress(Bitmap.CompressFormat.PNG, 90, stream)
                        }
                        bitmap.recycle()
                        true
                    }
                }
            }
        } catch (e: Exception) {
            false
        }
    }
}
