package io.github.yuvrajs01.tacitly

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

/** Keeps the process running while nearby mode or a call is active. */
class KeepAliveService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val mesh = intent?.getBooleanExtra("mesh", false) ?: false
        val call = intent?.getBooleanExtra("call", false) ?: false
        val manager = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL, "Running in the background", NotificationManager.IMPORTANCE_LOW),
            )
        }
        @Suppress("DEPRECATION")
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CHANNEL) else Notification.Builder(this)
        val open = PendingIntent.getActivity(
            this, 0, packageManager.getLaunchIntentForPackage(packageName), PendingIntent.FLAG_IMMUTABLE,
        )
        val note = builder
            .setSmallIcon(R.drawable.ic_stat_tacitly)
            .setContentTitle(if (call) "On a call" else "Nearby mode is on")
            .setContentIntent(open)
            .setOngoing(true)
            .build()
        try {
            if (Build.VERSION.SDK_INT >= 29) {
                var type = 0
                if (mesh) type = type or ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE
                if (call && Build.VERSION.SDK_INT >= 30) type = type or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
                startForeground(NOTE, note, type)
            } else {
                startForeground(NOTE, note)
            }
        } catch (e: Exception) {
            // Without the matching permission the system refuses; carry on in the foreground only.
            stopSelf()
        }
        return START_NOT_STICKY
    }

    companion object {
        private const val CHANNEL = "background"
        private const val NOTE = 7001

        fun update(context: Context, mesh: Boolean, call: Boolean) {
            val i = Intent(context, KeepAliveService::class.java)
            if (!mesh && !call) {
                context.stopService(i)
                return
            }
            i.putExtra("mesh", mesh).putExtra("call", call)
            try {
                if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(i) else context.startService(i)
            } catch (e: Exception) {
                // Started from the background on a recent Android version: not allowed.
            }
        }
    }
}
