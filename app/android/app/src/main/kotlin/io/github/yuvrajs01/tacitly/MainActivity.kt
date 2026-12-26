package io.github.yuvrajs01.tacitly

import android.os.Build
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var mesh: BleMesh? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        mesh = BleMesh(applicationContext, messenger)
        MethodChannel(messenger, "tacitly/system").setMethodCallHandler { call, result ->
            when (call.method) {
                "keepAlive" -> {
                    KeepAliveService.update(this, call.argument("mesh") ?: false, call.argument("call") ?: false)
                    result.success(null)
                }
                // Lets an incoming call show over the lock screen, only while it rings.
                "overLockScreen" -> {
                    val on = call.arguments as Boolean
                    if (Build.VERSION.SDK_INT >= 27) {
                        setShowWhenLocked(on)
                        setTurnScreenOn(on)
                    }
                    if (on) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        mesh?.stop()
        mesh = null
        KeepAliveService.update(this, mesh = false, call = false)
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
