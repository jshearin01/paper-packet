package dev.paperpacket.app.policy

import android.app.Notification
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification

/**
 * Work Mode notification discipline (spec 5.4), enforced by cancelling
 * notifications as they post:
 *
 *  - Outlook: ALL notifications cancelled in Work Mode (no new-mail
 *    alerts). The app itself is untouched — mail is fully current when
 *    the user opens Outlook deliberately.
 *  - Teams: everything cancelled EXCEPT meeting reminders / starting
 *    (join) alerts — the one Outlook/Teams notification class allowed
 *    in Work Mode.
 *  - Maintenance Mode changes nothing here: it widens Termux (the
 *    user's own shell) only, never notifications (spec 5.2).
 *
 * The defaults are user-configurable (Settings toggle ->
 * ModeManager.meetingAlertsOnly); the change is recorded, not blocked.
 *
 * TODO(device): calibrate the Teams meeting heuristic on the real
 * device — Teams' notification channel ids for calls/meetings vary by
 * version. The channel-id check runs first; the title/text heuristics
 * are the fallback. If Teams posts meeting alerts on an unexpected
 * channel, AT-37 on the tablet is where that is caught and fixed.
 */
class PacketNotificationListener : NotificationListenerService() {

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        if (!ModeManager.meetingAlertsOnly(this)) return
        if (ModeManager.isMaintenanceActive(this)) return
        val config = PolicyConfig.load(this)
        val outlook = config.packageForRole("outlook")
        val teams = config.packageForRole("teams")
        when (sbn.packageName) {
            outlook -> cancelNotification(sbn.key)
            teams -> if (!isMeetingAlert(sbn)) cancelNotification(sbn.key)
        }
    }

    private fun isMeetingAlert(sbn: StatusBarNotification): Boolean {
        val channel = sbn.notification.channelId?.lowercase().orEmpty()
        if (channel.contains("call") || channel.contains("meeting")) return true
        val extras = sbn.notification.extras
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString().orEmpty()
        val text = extras.getCharSequence(Notification.EXTRA_TEXT)?.toString().orEmpty()
        val haystack = "$title $text".lowercase()
        return haystack.contains("meeting") &&
            (haystack.contains("starting") ||
                haystack.contains("started") ||
                haystack.contains("reminder") ||
                haystack.contains("join"))
    }
}
