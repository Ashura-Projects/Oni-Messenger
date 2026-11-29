package com.ashura.oni_messenger

import android.app.NotificationManager
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        CallChannel.create(this)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "oni/device").setMethodCallHandler { call, result ->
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
                    if (Build.VERSION.SDK_INT >= 34) {
                        try {
                            startActivity(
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
