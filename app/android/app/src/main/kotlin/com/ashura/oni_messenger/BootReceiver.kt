package com.ashura.oni_messenger

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/// Après un redémarrage du téléphone ou une mise à jour, on relance le service pour retrouver la
/// réception des appels et des messages sans avoir à ouvrir l'application.
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED -> KeepAliveService.start(context)
        }
    }
}
