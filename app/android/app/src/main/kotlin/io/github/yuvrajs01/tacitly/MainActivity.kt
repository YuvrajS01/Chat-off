package io.github.yuvrajs01.tacitly

import android.app.Activity
import android.app.KeyguardManager
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import android.os.SystemClock
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var mesh: BleMesh? = null
    private var unlocking: MethodChannel.Result? = null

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
                "secureScreen" -> {
                    if (call.arguments as Boolean) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    else window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    result.success(null)
                }
                "uptime" -> result.success(SystemClock.elapsedRealtime())
                "screenLock" -> screenLock(result)
                "copySecret" -> {
                    copySecret(call.arguments as String)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    /// The system's own screen, which takes a fingerprint, face, PIN or pattern.
    @Suppress("DEPRECATION")
    private fun screenLock(result: MethodChannel.Result) {
        val ask = getSystemService(KeyguardManager::class.java).createConfirmDeviceCredentialIntent("Tacitly is locked", null)
        if (ask == null) return result.success(null) // The phone has no screen lock.
        unlocking?.success(false)
        unlocking = result
        startActivityForResult(ask, UNLOCK)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == UNLOCK) {
            unlocking?.success(resultCode == Activity.RESULT_OK)
            unlocking = null
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    private companion object {
        const val UNLOCK = 7301
    }

    private fun copySecret(text: String) {
        val board = getSystemService(ClipboardManager::class.java)
        val clip = ClipData.newPlainText("", text)
        // Android 13 and later then hide it from the preview and from keyboards.
        clip.description.extras = PersistableBundle().apply { putBoolean("android.content.extra.IS_SENSITIVE", true) }
        board.setPrimaryClip(clip)
        if (Build.VERSION.SDK_INT >= 28) {
            Handler(Looper.getMainLooper()).postDelayed({
                try {
                    // Only if it is still ours, and only readable while we are on screen.
                    val now = board.primaryClip
                    if (now == null || now.getItemAt(0).text?.toString() == text) board.clearPrimaryClip()
                } catch (_: Exception) {}
            }, 60_000)
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        mesh?.stop()
        mesh = null
        KeepAliveService.update(this, mesh = false, call = false)
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
