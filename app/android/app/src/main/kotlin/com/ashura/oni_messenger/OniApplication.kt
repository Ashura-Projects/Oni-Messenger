package com.ashura.oni_messenger

import android.app.Activity
import android.app.Application
import android.app.NotificationManager
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.GeneratedPluginRegistrant
import java.lang.ref.WeakReference

/// Un seul moteur Flutter pour tout le processus : il tourne dans le service d'arrière-plan et
/// l'écran s'y raccroche quand on ouvre l'application. Sans cela, fermer l'application coupe la
/// connexion temps réel, et plus aucun message ni appel n'arrive.
class OniApplication : Application() {
    private var engine: FlutterEngine? = null
    private var activity: WeakReference<Activity>? = null

    fun attachActivity(a: Activity?) {
        activity = if (a == null) null else WeakReference(a)
    }

    @Synchronized
    fun engine(): FlutterEngine {
        engine?.let { return it }
        val created = FlutterEngine(this)
        GeneratedPluginRegistrant.registerWith(created)
        registerDeviceChannel(created)
        created.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        engine = created
        return created
    }

    /// Canal « oni/device » : service d'arrière-plan et autorisation des appels en plein écran.
    private fun registerDeviceChannel(e: FlutterEngine) {
        MethodChannel(e.dartExecutor.binaryMessenger, "oni/device").setMethodCallHandler { call, result ->
            when (call.method) {
                "keepAlive" -> {
                    if (call.argument<Boolean>("on") != false) {
                        KeepAliveService.start(this)
                    } else {
                        KeepAliveService.stop(this)
                    }
                    result.success(true)
                }
                // Android 14+ : les appels en plein écran doivent être autorisés par l'utilisateur.
                "canFullScreen" -> {
                    val allowed = if (Build.VERSION.SDK_INT >= 34) {
                        (getSystemService(NOTIFICATION_SERVICE) as NotificationManager).canUseFullScreenIntent()
                    } else {
                        true
                    }
                    result.success(allowed)
                }
                "askFullScreen" -> {
                    val host = activity?.get()
                    if (Build.VERSION.SDK_INT >= 34 && host != null) {
                        try {
                            host.startActivity(
                                Intent(
                                    Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT,
                                    Uri.parse("package:$packageName"),
                                ),
                            )
                        } catch (_: Exception) {
                        }
                    }
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }
}
