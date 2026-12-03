package dev.paperpacket.app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log
import dev.paperpacket.app.policy.ModeManager
import dev.paperpacket.app.policy.PacketVpnService
import dev.paperpacket.app.policy.PolicyManager

/**
 * After a reboot (including the flat-battery case, spec 8.6 / AT-34):
 *  - Maintenance Mode never survives a reboot: the session ends and
 *    Work Mode policy is re-applied (Termux re-suspended).
 *  - The always-on VPN is normally restarted by the system itself;
 *    this also nudges the service if Packet is provisioned.
 * All durable work state lives on disk (SQLite + files) and is restored
 * by the app itself — nothing about notes or the queue depends on this
 * receiver.
 */
class BootReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED &&
            intent.action != "android.intent.action.QUICKBOOT_POWERON"
        ) {
            return
        }
        if (!ModeManager.isProvisioned(context)) return
        Log.i(TAG, "boot: re-applying Work Mode policy")
        ModeManager.exitMaintenance(context)
        PolicyManager.applyPolicy(context, "work")
        runCatching {
            context.startService(Intent(context, PacketVpnService::class.java))
        }
    }

    companion object {
        const val TAG = "PacketBoot"
    }
}
