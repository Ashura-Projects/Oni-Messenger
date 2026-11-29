package com.ashura.oni_messenger

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.media.AudioAttributes
import android.net.Uri
import android.os.Build

/// Canal des appels entrants : son canal porte la sonnerie de l'application (res/raw/sonnerie.mp3).
/// Il est créé ici, en Kotlin, pour deux raisons : la ressource est alors référencée et n'est pas
/// retirée de l'APK par l'optimisation Android, et le son est désigné par son identifiant (le nom
/// des fichiers de ressources peut être raccourci à la compilation).
object CallChannel {
    const val ID = "appels_v2"

    fun create(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (manager.getNotificationChannel(ID) != null) return
        val channel = NotificationChannel(ID, "Appels entrants", NotificationManager.IMPORTANCE_HIGH)
        channel.description = "Sonnerie des appels entrants"
        channel.enableVibration(true)
        channel.vibrationPattern = longArrayOf(0, 900, 700, 900, 700)
        channel.setShowBadge(false)
        channel.setSound(
            Uri.parse("android.resource://${context.packageName}/${R.raw.sonnerie}"),
            AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build(),
        )
        manager.createNotificationChannel(channel)
    }
}
