package dev.paperpacket.app.admin

import android.app.admin.DeviceAdminReceiver
import android.content.Context
import android.content.Intent
import android.util.Log

/**
 * Device Admin receiver so Packet can be set as Device Owner (spec 5.1):
 *
 *   adb shell dpm set-device-owner \
 *     dev.paperpacket.app/.admin.PacketDeviceAdminReceiver
 *
 * on a freshly factory-reset tablet with no accounts present (spec
 * 12.6). The receiver itself holds no policy — PolicyManager applies it.
 */
class PacketDeviceAdminReceiver : DeviceAdminReceiver() {

    override fun onEnabled(context: Context, intent: Intent) {
        Log.i(TAG, "Device Admin enabled")
    }

    override fun onDisabled(context: Context, intent: Intent) {
        // A Device Owner normally cannot be removed without a factory
        // reset — that friction is wanted (spec 5.1). If this fires, the
        // tablet is being reprovisioned or wiped.
        Log.w(TAG, "Device Admin disabled")
    }

    companion object {
        const val TAG = "PacketDeviceAdmin"
    }
}
