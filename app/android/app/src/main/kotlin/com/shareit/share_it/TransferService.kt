package com.shareit.share_it

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat

/**
 * Garde le transfert en vie quand on quitte l'application : service au premier
 * plan, avec une notification qui montre le fichier en cours et l'avancement.
 * Le transfert lui-même continue en Dart, dans le même processus.
 */
class TransferService : Service() {
    private var wake: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val n = Notifs.progress(this, Notifs.lastTitle, Notifs.lastText, Notifs.lastProgress)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(Notifs.PROGRESS_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
            } else {
                startForeground(Notifs.PROGRESS_ID, n)
            }
        } catch (_: Exception) {
            stopSelf()
            return START_NOT_STICKY
        }
        running = true
        if (wake == null) {
            try {
                val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                // L'écran peut s'éteindre : le processeur, lui, continue le transfert.
                wake = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "shareit:transfer").apply {
                    setReferenceCounted(false)
                    acquire(6 * 3600_000L)
                }
            } catch (_: Exception) {}
        }
        return START_NOT_STICKY
    }

    // Android 15 : durée maximale atteinte pour ce type de service.
    override fun onTimeout(startId: Int, fgsType: Int) {
        stopSelf()
    }

    override fun onDestroy() {
        running = false
        try { wake?.release() } catch (_: Exception) {}
        wake = null
        super.onDestroy()
    }

    companion object {
        @Volatile var running = false

        fun start(ctx: Context) {
            if (running) return
            ContextCompat.startForegroundService(ctx, Intent(ctx, TransferService::class.java))
        }

        fun stop(ctx: Context) {
            ctx.stopService(Intent(ctx, TransferService::class.java))
            running = false
        }
    }
}

/** Notifications des transferts : progression (permanente) et fin de transfert. */
object Notifs {
    const val PROGRESS_ID = 4100
    private const val CH_PROGRESS = "transfers"
    private const val CH_DONE = "transfers_done"
    private var nextDoneId = 4200

    var lastTitle = "Share it"
    var lastText = "Transfert en cours"
    var lastProgress = -1

    private fun manager(ctx: Context) = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    private fun allowed(ctx: Context) = Build.VERSION.SDK_INT < 33 ||
        ContextCompat.checkSelfPermission(ctx, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED

    private fun channels(ctx: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val m = manager(ctx)
        if (m.getNotificationChannel(CH_PROGRESS) == null) {
            m.createNotificationChannel(
                NotificationChannel(CH_PROGRESS, "Transferts en cours", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "Fichier en cours et avancement"
                    setShowBadge(false)
                }
            )
        }
        if (m.getNotificationChannel(CH_DONE) == null) {
            m.createNotificationChannel(
                NotificationChannel(CH_DONE, "Transferts terminés", NotificationManager.IMPORTANCE_DEFAULT).apply {
                    description = "Prévient quand un transfert est fini"
                }
            )
        }
    }

    private fun openApp(ctx: Context): PendingIntent {
        val i = Intent(ctx, MainActivity::class.java).apply {
            action = Intent.ACTION_MAIN
            addCategory(Intent.CATEGORY_LAUNCHER)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        }
        return PendingIntent.getActivity(ctx, 0, i, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }

    /** [progress] : 0 à 1000, ou -1 pour une barre sans fin. */
    fun progress(ctx: Context, title: String, text: String, progress: Int): Notification {
        channels(ctx)
        val first = text.substringBefore('\n')
        return NotificationCompat.Builder(ctx, CH_PROGRESS)
            .setSmallIcon(R.drawable.ic_stat_shareit)
            .setContentTitle(title)
            .setContentText(first)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setProgress(1000, progress.coerceIn(0, 1000), progress < 0)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .setContentIntent(openApp(ctx))
            .build()
    }

    /** Met à jour la notification de progression, et démarre le service s'il ne tourne pas. */
    fun update(ctx: Context, title: String, text: String, progress: Int) {
        lastTitle = title
        lastText = text
        lastProgress = progress
        if (!TransferService.running) {
            try { TransferService.start(ctx) } catch (_: Exception) {}
            return
        }
        if (!allowed(ctx)) return
        try { manager(ctx).notify(PROGRESS_ID, progress(ctx, title, text, progress)) } catch (_: Exception) {}
    }

    /** Fin du transfert : arrête le service et prévient l'utilisateur. */
    fun done(ctx: Context, title: String?, text: String?) {
        TransferService.stop(ctx)
        try { manager(ctx).cancel(PROGRESS_ID) } catch (_: Exception) {}
        if (title != null) alert(ctx, title, text)
    }

    /** Notification « terminé » (sans arrêter les autres transferts en cours). */
    fun alert(ctx: Context, title: String, text: String?) {
        if (!allowed(ctx)) return
        channels(ctx)
        val n = NotificationCompat.Builder(ctx, CH_DONE)
            .setSmallIcon(R.drawable.ic_stat_shareit)
            .setContentTitle(title)
            .setContentText(text ?: "")
            .setStyle(NotificationCompat.BigTextStyle().bigText(text ?: ""))
            .setAutoCancel(true)
            .setCategory(NotificationCompat.CATEGORY_STATUS)
            .setContentIntent(openApp(ctx))
            .build()
        try { manager(ctx).notify(nextDoneId++, n) } catch (_: Exception) {}
    }
}
