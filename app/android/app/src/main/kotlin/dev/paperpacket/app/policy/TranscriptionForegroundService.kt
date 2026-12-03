package dev.paperpacket.app.policy

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import dev.paperpacket.app.MainActivity
import android.app.PendingIntent

/**
 * Keeps the transcription queue's process alive with a persistent
 * low-key notification while it runs (spec 10.3), so the user can keep
 * reading/recording while transcription proceeds in the background —
 * and so TCL Smart Manager has a foreground service to reckon with
 * instead of a killable background process (spec 2.7 L10; Packet is also
 * battery-exempted at provisioning, spec 12.2, and AT-31 verifies the
 * queue survives overnight).
 *
 * The service does no transcription itself: the queue lives in Dart and
 * drives this service through the packet/policy channel
 * (startTranscriptionService / stopTranscriptionService).
 */
class TranscriptionForegroundService : Service() {

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val manager = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ID, "Transcription", NotificationManager.IMPORTANCE_LOW,
                ).apply { description = "On-device transcription progress" },
            )
        }
        val openApp = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val notification: Notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("Packet — transcribing")
            .setContentText("Transcription runs on this tablet only.")
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentIntent(openApp)
            .setOngoing(true)
            .build()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(NOTIFICATION_ID, notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
        return START_STICKY
    }

    companion object {
        private const val CHANNEL_ID = "packet_transcription"
        private const val NOTIFICATION_ID = 42

        fun start(context: Context) {
            ContextCompat.startForegroundService(
                context, Intent(context, TranscriptionForegroundService::class.java))
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, TranscriptionForegroundService::class.java))
        }
    }
}
