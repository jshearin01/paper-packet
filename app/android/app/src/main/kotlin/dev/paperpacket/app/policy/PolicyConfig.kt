package dev.paperpacket.app.policy

import android.content.Context
import org.json.JSONObject

/**
 * Loads the bundled policy.json asset — a copy of provisioning/policy.json,
 * which is the source of truth (spec 6.1, Appendix C.4). provisioning/
 * sync_policy_to_app.sh refreshes the asset; Packet's running policy must
 * be diffed against the provisioning copy, never edited independently.
 */
class PolicyConfig private constructor(val json: JSONObject) {

    /** package names for a role ("outlook", "teams", ...), incl. candidates. */
    fun packagesForRole(role: String): List<String> {
        val out = mutableListOf<String>()
        val apps = json.optJSONArray("apps") ?: return out
        for (i in 0 until apps.length()) {
            val app = apps.optJSONObject(i) ?: continue
            if (app.optString("role") != role) continue
            app.optString("package").takeIf { it.isNotEmpty() && it != "null" }
                ?.let(out::add)
            val candidates = app.optJSONArray("package_candidates")
            if (candidates != null) {
                for (j in 0 until candidates.length()) {
                    candidates.optString(j).takeIf { it.isNotEmpty() }?.let(out::add)
                }
            }
        }
        return out
    }

    fun packageForRole(role: String): String? = packagesForRole(role).firstOrNull()

    /** Named bloat packages from provisioning policy (spec 12.2, L5). */
    fun bloatPackages(): List<String> {
        val out = mutableListOf<String>()
        val list = json.optJSONArray("bloat_suspend_list") ?: return out
        for (i in 0 until list.length()) {
            val entry = list.optJSONObject(i) ?: continue
            entry.optString("package").takeIf { it.isNotEmpty() && it != "null" }
                ?.let(out::add)
            val candidates = entry.optJSONArray("package_candidates")
            if (candidates != null) {
                for (j in 0 until candidates.length()) {
                    candidates.optString(j).takeIf { it.isNotEmpty() }?.let(out::add)
                }
            }
        }
        return out
    }

    fun restrictionsFor(mode: String): List<String> {
        val restrictions = json.optJSONObject("user_restrictions") ?: return emptyList()
        val key = if (mode == "maintenance") "maintenance_mode" else "work_mode"
        val arr = restrictions.optJSONArray(key) ?: return emptyList()
        return (0 until arr.length()).map { arr.optString(it) }
    }

    fun allManagedRestrictions(): Set<String> =
        (restrictionsFor("work") + restrictionsFor("maintenance")).toSet()

    val maintenanceTimeoutMin: Int
        get() = json.optJSONObject("maintenance")?.optInt("default_timeout_min", 60) ?: 60

    companion object {
        @Volatile
        private var cached: PolicyConfig? = null

        fun load(context: Context): PolicyConfig {
            cached?.let { return it }
            val text = context.assets.open("policy.json").bufferedReader().use { it.readText() }
            return PolicyConfig(JSONObject(text)).also { cached = it }
        }
    }
}
