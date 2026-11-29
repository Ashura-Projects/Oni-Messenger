package com.ashura.oni_messenger

import android.content.Context
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

/// L'écran se raccroche au moteur Flutter permanent : le fermer ne coupe pas les appels et les
/// messages, et le rouvrir retrouve l'application exactement où elle était.
class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        CallChannel.create(this)
        (application as? OniApplication)?.attachActivity(this)
    }

    override fun provideFlutterEngine(context: Context): FlutterEngine =
        (application as OniApplication).engine()

    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun onDestroy() {
        (application as? OniApplication)?.attachActivity(null)
        super.onDestroy()
    }
}
