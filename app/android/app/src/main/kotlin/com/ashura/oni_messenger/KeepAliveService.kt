package com.ashura.oni_messenger

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/// Service permanent : il garde le moteur Flutter (et donc la connexion temps réel) actif même
/// quand l'application est fermée, pour que les messages et les appels arrivent toujours.
class KeepAliveService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        // Le premier devoir d'un service de premier plan : afficher sa notification.
        startAsForeground()
        // Puis (re)démarrer l'application en arrière-plan : le moteur Flutter tourne sans écran et
        // garde la connexion temps réel ouverte (messages et appels).
        (application as? OniApplication)?.engine()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        (application as? OniApplication)?.engine()
        return START_STICKY
    }

    private fun startAsForeground() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (manager.getNotificationChannel(CHANNEL) == null) {
                val channel = NotificationChannel(CHANNEL, "Connexion", NotificationManager.IMPORTANCE_MIN)
                channel.description = "Maintient la réception des appels et des messages"
                channel.setShowBadge(false)
                manager.createNotificationChannel(channel)
            }
        }
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val notification: Notification = builder
            .setContentTitle("Oni-Messenger")
            .setContentText("Connecté : appels et messages arrivent")
            // Silhouette blanche : un PNG de lanceur s'affiche en carré blanc (Xiaomi/MIUI).
            .setSmallIcon(R.drawable.ic_notification)
            .setOngoing(true)
            .build()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(ID, notification)
        }
    }

    companion object {
        private const val CHANNEL = "oni_service"
        private const val ID = 7301

        fun start(context: Context) {
            try {
                val intent = Intent(context, KeepAliveService::class.java)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            } catch (_: Exception) {
                // Démarrage refusé par le système (Android 12+ depuis l'arrière-plan) : on réessaiera
                // à la prochaine ouverture de l'application.
            }
        }

        fun stop(context: Context) {
            try {
                context.stopService(Intent(context, KeepAliveService::class.java))
            } catch (_: Exception) {
            }
        }
    }
}
