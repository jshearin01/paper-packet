package dev.paperpacket.app.policy

import android.content.Context
import android.content.SharedPreferences
import java.security.MessageDigest

/**
 * Work / Maintenance mode state on the native side (spec 5.2).
 *
 * The maintenance PIN is stored ONLY as a salted SHA-256 hash in private
 * prefs — never in cleartext, never in packet.cfg, never in the repo
 * (spec Appendix B.2 / C.4). Mode expiry is lazy: any check after the
 * deadline finds Work Mode and re-applies Work policy once, so a dead
 * process cannot leave the tablet in Maintenance.
 */
object ModeManager {
    private const val PREFS = "packet_mode"
    private const val KEY_MODE = "mode"
    private const val KEY_ENTERED_AT = "entered_at_ms"
    private const val KEY_PIN_SALT = "pin_salt"
    private const val KEY_PIN_HASH = "pin_hash"
    private const val KEY_PROVISIONED = "provisioned"
    private const val KEY_SYNC_WINDOW = "sync_window_open"
    private const val KEY_MEETING_ALERTS_ONLY = "meeting_alerts_only"

    private fun prefs(context: Context): SharedPreferences =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun hasPin(context: Context): Boolean = prefs(context).contains(KEY_PIN_HASH)

    private fun hash(salt: String, pin: String): String {
        val digest = MessageDigest.getInstance("SHA-256")
            .digest("$salt:$pin".toByteArray(Charsets.UTF_8))
        return digest.joinToString("") { "%02x".format(it) }
    }

    /** Set the PIN. Allowed when no PIN exists yet (provisioning) or
     *  while a Maintenance session is active. */
    fun setPin(context: Context, pin: String): Boolean {
        if (hasPin(context) && !isMaintenanceActive(context)) return false
        val salt = java.util.UUID.randomUUID().toString()
        prefs(context).edit()
            .putString(KEY_PIN_SALT, salt)
            .putString(KEY_PIN_HASH, hash(salt, pin))
            .apply()
        return true
    }

    fun verifyPin(context: Context, pin: String): Boolean {
        val p = prefs(context)
        val salt = p.getString(KEY_PIN_SALT, null) ?: return false
        val expected = p.getString(KEY_PIN_HASH, null) ?: return false
        return hash(salt, pin) == expected
    }

    fun enterMaintenance(context: Context): Boolean {
        if (!hasPin(context)) return false
        prefs(context).edit()
            .putString(KEY_MODE, "maintenance")
            .putLong(KEY_ENTERED_AT, System.currentTimeMillis())
            .apply()
        return true
    }

    fun exitMaintenance(context: Context) {
        prefs(context).edit().putString(KEY_MODE, "work").remove(KEY_ENTERED_AT).apply()
    }

    fun isMaintenanceActive(context: Context): Boolean {
        val p = prefs(context)
        if (p.getString(KEY_MODE, "work") != "maintenance") return false
        val enteredAt = p.getLong(KEY_ENTERED_AT, 0L)
        val timeoutMs = PolicyConfig.load(context).maintenanceTimeoutMin * 60_000L
        if (System.currentTimeMillis() - enteredAt > timeoutMs) {
            // Auto-relock (spec 5.2): the session ends itself, and Work
            // policy is re-applied once, here, at the transition.
            exitMaintenance(context)
            PolicyManager.applyPolicy(context, "work")
            return false
        }
        return true
    }

    fun currentMode(context: Context): String =
        if (isMaintenanceActive(context)) "maintenance" else "work"

    fun maintenanceSecondsLeft(context: Context): Int {
        if (!isMaintenanceActive(context)) return 0
        val enteredAt = prefs(context).getLong(KEY_ENTERED_AT, 0L)
        val timeoutMs = PolicyConfig.load(context).maintenanceTimeoutMin * 60_000L
        val left = enteredAt + timeoutMs - System.currentTimeMillis()
        return (left / 1000).toInt().coerceAtLeast(0)
    }

    fun setProvisioned(context: Context, value: Boolean) =
        prefs(context).edit().putBoolean(KEY_PROVISIONED, value).apply()

    fun isProvisioned(context: Context): Boolean =
        prefs(context).getBoolean(KEY_PROVISIONED, false)

    fun setSyncWindow(context: Context, open: Boolean) =
        prefs(context).edit().putBoolean(KEY_SYNC_WINDOW, open).apply()

    fun isSyncWindowOpen(context: Context): Boolean =
        prefs(context).getBoolean(KEY_SYNC_WINDOW, false)

    fun setMeetingAlertsOnly(context: Context, on: Boolean) =
        prefs(context).edit().putBoolean(KEY_MEETING_ALERTS_ONLY, on).apply()

    /** Spec 5.4 default: on (only Teams meeting alerts surface). */
    fun meetingAlertsOnly(context: Context): Boolean =
        prefs(context).getBoolean(KEY_MEETING_ALERTS_ONLY, true)
}
