package dev.laneholloway.obd2tech

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager

/**
 * Keeps a recording alive when the screen is off or another app is in
 * front. Being a foreground service stops Android from suspending the
 * process (and with it the Bluetooth socket and the Dart code that polls
 * the car); the partial wake lock keeps the CPU running. It does no work of
 * its own: the session lives in the Flutter engine.
 */
class RecordingService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL, "Recording", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "Shown while a session is being recorded"
                }
            )
        }
        val open = PendingIntent.getActivity(
            this, 0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val notification = builder
            .setContentTitle("Hangar 18 is recording")
            .setContentText("Tap to return to the session")
            .setSmallIcon(android.R.drawable.stat_notify_sync)
            .setContentIntent(open)
            .setOngoing(true)
            .build()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val device = ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE
            // The location type keeps GPS fixes coming with the screen off.
            // Android refuses it without the permission, so it is asked for
            // only when the session records GPS, and dropped if refused.
            val wantsLocation = intent?.getBooleanExtra(EXTRA_LOCATION, false) == true
            try {
                startForeground(
                    ID, notification,
                    if (wantsLocation) device or ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION else device
                )
            } catch (e: SecurityException) {
                startForeground(ID, notification, device)
            }
        } else {
            startForeground(ID, notification)
        }
        if (wakeLock == null) {
            val power = getSystemService(Context.POWER_SERVICE) as PowerManager
            // Bounded, so a session someone forgot cannot drain the battery
            // for days: twelve hours is longer than any drive.
            wakeLock = power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "hangar18:recording").apply {
                acquire(12 * 60 * 60 * 1000L)
            }
        }
        // If Android kills the process the session is gone anyway; do not
        // come back as an empty service.
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
        super.onDestroy()
    }

    companion object {
        const val EXTRA_LOCATION = "location"
        private const val CHANNEL = "recording"
        private const val ID = 18
    }
}
