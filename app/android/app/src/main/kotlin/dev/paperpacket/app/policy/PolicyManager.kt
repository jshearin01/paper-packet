package dev.paperpacket.app.policy

import android.app.admin.DevicePolicyManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.os.UserManager
import dev.paperpacket.app.admin.PacketDeviceAdminReceiver

/**
 * Device Owner policy enforcement (spec 5.1, 5.4, Appendix A).
 *
 * If Packet is not Device Owner, every method here is a no-op that
 * reports the fact — the app must never pretend the whitelist is active
 * (spec 6.1). Provisioning (factory reset -> dpm set-device-owner ->
 * set PIN -> applyPolicy) was spec 12.6, withdrawn in v1.9 — retained
 * in provisioning/ for the record only.
 */
object PolicyManager {

    fun adminComponent(context: Context): ComponentName =
        ComponentName(context, PacketDeviceAdminReceiver::class.java)

    private fun dpm(context: Context): DevicePolicyManager =
        context.getSystemService(Context.DEVICE_POLICY_SERVICE) as DevicePolicyManager

    fun isDeviceOwner(context: Context): Boolean =
        dpm(context).isDeviceOwnerApp(context.packageName)

    /** Packages that must never be suspended, in any mode. Outlook and
     *  Teams are the load-bearing entries (spec 5.4: never suspended,
     *  never added to a suspend list). */
    private fun allowlist(context: Context, config: PolicyConfig): Set<String> {
        val allowed = mutableSetOf(context.packageName)
        for (role in listOf("packet", "onedrive", "outlook", "teams",
                            "file_manager", "pdf_annotator_external")) {
            allowed += config.packagesForRole(role)
        }
        // The current launcher stays usable — the home screen is part of
        // the lockdown surface (spec 5.4 minimal home screen).
        val homeIntent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
        context.packageManager.queryIntentActivities(homeIntent, 0)
            .mapNotNull { it.activityInfo?.packageName }
            .forEach(allowed::add)
        // System essentials that suspension would break the device with.
        allowed += setOf(
            "android", "com.android.systemui", "com.android.settings",
            "com.android.phone", "com.android.providers.settings",
        )
        return allowed
    }

    /**
     * Apply the policy for [mode] ("work" | "maintenance"). Returns a
     * report map for the Dart side and the provisioning log: what was
     * suspended, what was unsuspended, which restrictions were set, and
     * whether the always-on VPN is pointing at Packet.
     */
    fun applyPolicy(context: Context, mode: String): Map<String, Any?> {
        if (!isDeviceOwner(context)) {
            return mapOf(
                "applied" to false,
                "reason" to "Packet is not Device Owner — lockdown not enforced",
            )
        }
        val config = PolicyConfig.load(context)
        val dpm = dpm(context)
        val admin = adminComponent(context)
        val allowed = allowlist(context, config)

        // --- Suspension pass -------------------------------------------------
        val pm = context.packageManager
        val installed = pm.getInstalledApplications(0)
        val toSuspend = mutableSetOf<String>()
        // Named bloat (spec 12.2) and browsers/stores: suspended regardless
        // of the system-app flag.
        toSuspend += config.bloatPackages()
        toSuspend += config.packagesForRole("browser")
        toSuspend += config.packagesForRole("play_store")
        // Everything else non-system and not allowlisted (spec 5.4:
        // suspend-everything-except-allowlist is the backstop).
        for (info in installed) {
            val isSystem = info.flags and ApplicationInfo.FLAG_SYSTEM != 0
            if (!isSystem && info.packageName !in allowed) {
                toSuspend += info.packageName
            }
        }
        toSuspend -= allowed
        // Termux: suspended in Work Mode, unsuspended in Maintenance only.
        val termux = config.packageForRole("termux")
        if (mode == "maintenance") {
            if (termux != null) toSuspend -= termux
        } else {
            if (termux != null) toSuspend += termux
        }
        // Never suspend an allowlisted package, even if a policy edit
        // above tried to add one — Outlook/Teams above all (spec 5.4).
        toSuspend -= allowed

        val failed = mutableListOf<String>()
        if (toSuspend.isNotEmpty()) {
            failed += dpm.setPackagesSuspended(
                admin, toSuspend.toTypedArray(), true).toList()
        }
        // Repair pass: explicitly unsuspend the allowlist so no earlier
        // state can leave Outlook/Teams/Packet suspended.
        val repair = allowed.filter { it != context.packageName }
        if (repair.isNotEmpty()) {
            dpm.setPackagesSuspended(admin, repair.toTypedArray(), false)
        }
        if (termux != null && mode == "maintenance") {
            dpm.setPackagesSuspended(admin, arrayOf(termux), false)
        }

        // --- User restrictions ------------------------------------------------
        val wanted = config.restrictionsFor(mode).toSet()
        for (key in config.allManagedRestrictions()) {
            if (key in wanted) dpm.addUserRestriction(admin, key)
            else dpm.clearUserRestriction(admin, key)
        }

        // --- Lock-task + always-on VPN -----------------------------------------
        dpm.setLockTaskPackages(admin, arrayOf(context.packageName))
        var vpnState = "set"
        try {
            dpm.setAlwaysOnVpnPackage(admin, context.packageName, true)
        } catch (e: Exception) {
            // Typically: the user has not yet tapped the system VPN
            // consent dialog. Reported, never hidden (spec 12.6).
            vpnState = "needs_consent_or_failed: ${e.message}"
        }

        ModeManager.setProvisioned(context, true)
        return mapOf(
            "applied" to true,
            "mode" to mode,
            "suspended" to toSuspend.sorted(),
            "suspend_failed" to failed,
            "restrictions" to wanted.sorted(),
            "always_on_vpn" to vpnState,
            "outlook_allowlisted" to
                (config.packageForRole("outlook") in allowed),
            "teams_allowlisted" to
                (config.packageForRole("teams") in allowed),
        )
    }

    /** Restriction keys this build manages, for reference in tests. */
    val MANAGED_RESTRICTIONS = setOf(
        UserManager.DISALLOW_CHANGE_WIFI_STATE,
        UserManager.DISALLOW_CONFIG_WIFI,
        UserManager.DISALLOW_INSTALL_APPS,
        UserManager.DISALLOW_ADD_USER,
        UserManager.DISALLOW_DEBUGGING_FEATURES,
    )
}
