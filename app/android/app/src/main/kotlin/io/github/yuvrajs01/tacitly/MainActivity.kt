package io.github.yuvrajs01.tacitly

import android.annotation.SuppressLint
import android.app.Activity
import android.app.ActivityManager
import android.app.KeyguardManager
import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.BroadcastReceiver
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.drawable.Icon
import android.hardware.display.DisplayManager
import android.view.Display
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.os.BatteryManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import android.os.SystemClock
import android.util.Rational
import android.view.WindowManager
import androidx.annotation.RequiresApi
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var mesh: BleMesh? = null
    private var wifi: WifiLink? = null
    private var voice: VoicePlayer? = null
    private var unlocking: MethodChannel.Result? = null
    private var system: MethodChannel? = null

    private var ringing = false // over the lock screen, asking for an answer
    private var overLock = false // answered there, and the phone is still locked
    private var awake = false // a video call is on screen

    // The small window that a video call shrinks to.
    private var pipOn = false
    private var pipOnLeave = false // also where Android does not do it by itself
    private var pipMuted = false
    private var pipShape = Rational(9, 16)
    private val canPip by lazy {
        Build.VERSION.SDK_INT >= 26 && packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
    }

    /// Android starts us with the link or notification from last time when it
    /// brings us back. That was dealt with then, and what is new comes after.
    override fun onCreate(savedInstanceState: Bundle?) {
        if (savedInstanceState != null || intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) {
            intent = Intent(Intent.ACTION_MAIN).setClass(this, MainActivity::class.java)
        }
        super.onCreate(savedInstanceState)
    }

    private val events = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            when (intent.action) {
                Intent.ACTION_USER_PRESENT -> unlocked()
                PIP_ACTION -> system?.invokeMethod("pipAction", intent.getStringExtra("do"))
            }
        }
    }

    // The sounds of a call, such as the one while it rings on the other side.
    private var tone: AudioTrack? = null

    private fun quiet() {
        val t = tone ?: return
        tone = null
        try {
            t.pause()
            t.flush()
        } catch (_: Exception) {}
        t.release()
    }

    /// Follows the call: to the ear, the loudspeaker or the headphones.
    /// One that is only tried out sounds as it would when somebody calls.
    private fun play(pcm: ByteArray, rate: Int, loop: Boolean, aloud: Boolean) {
        quiet()
        try {
            val t = AudioTrack(
                AudioAttributes.Builder()
                    .setUsage(if (aloud) AudioAttributes.USAGE_NOTIFICATION_RINGTONE else AudioAttributes.USAGE_VOICE_COMMUNICATION_SIGNALLING)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build(),
                AudioFormat.Builder().setSampleRate(rate)
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build(),
                pcm.size, AudioTrack.MODE_STATIC, 0, // no session of its own
            )
            tone = t
            t.write(pcm, 0, pcm.size)
            if (loop) t.setLoopPoints(0, pcm.size / 2, -1)
            else {
                // Android counts it as playing until told otherwise, and so
                // believes that a call is still going on.
                t.notificationMarkerPosition = pcm.size / 2 - 1
                t.setPlaybackPositionUpdateListener(object : AudioTrack.OnPlaybackPositionUpdateListener {
                    override fun onMarkerReached(done: AudioTrack) {
                        if (done === tone) quiet()
                    }

                    override fun onPeriodicNotification(at: AudioTrack) {}
                }, Handler(Looper.getMainLooper()))
            }
            t.play()
        } catch (_: Exception) {
            quiet() // A call without its sounds is still a call.
        }
    }

    // While the screen is shared, Android makes a display for it. When sharing is
    // stopped from the status bar or by locking the phone, that display is
    // switched off, and on some versions taken away.
    private var shared = -1
    private val displays = object : DisplayManager.DisplayListener {
        private fun display(id: Int) = getSystemService(DisplayManager::class.java).getDisplay(id)

        override fun onDisplayAdded(id: Int) {
            if (display(id)?.name == "WebRTC_ScreenCapture") shared = id
        }

        override fun onDisplayChanged(id: Int) {
            if (id == shared && display(id)?.state == Display.STATE_OFF) ended()
        }

        override fun onDisplayRemoved(id: Int) {
            if (id == shared) ended()
        }

        private fun ended() {
            shared = -1
            system?.invokeMethod("screenEnded", null)
        }
    }

    /// The best place known within 25 seconds. Asked straight from the phone, so
    /// no other company's service is involved.
    @SuppressLint("MissingPermission") // Asked for before.
    private fun where(found: (Location?) -> Unit) {
        val m = getSystemService(LocationManager::class.java)
        val from = m.getProviders(true).filter { it != LocationManager.PASSIVE_PROVIDER }
        val old = from.mapNotNull { try { m.getLastKnownLocation(it) } catch (_: SecurityException) { null } }
            .filter { SystemClock.elapsedRealtimeNanos() - it.elapsedRealtimeNanos < 600_000_000_000 }.minByOrNull { it.accuracy }
        val main = Handler(Looper.getMainLooper())
        var best: Location? = old
        var done = false
        lateinit var listen: LocationListener
        fun end() {
            if (done) return
            done = true
            m.removeUpdates(listen)
            found(best)
        }
        listen = object : LocationListener {
            override fun onLocationChanged(l: Location) {
                if (best == null || l.accuracy <= best!!.accuracy || best === old) best = l
                if (l.accuracy < 50) end()
            }
            override fun onProviderDisabled(p: String) {}
            override fun onProviderEnabled(p: String) {}
            @Deprecated("Needed before Android 11") override fun onStatusChanged(p: String?, s: Int, e: Bundle?) {}
        }
        try {
            if (from.isEmpty()) return end()
            for (p in from) m.requestLocationUpdates(p, 500, 0f, listen, Looper.getMainLooper())
            main.postDelayed({ end() }, 25_000)
        } catch (_: SecurityException) {
            end()
        }
    }

    private fun screen(on: Boolean, result: MethodChannel.Result) {
        val manager = getSystemService(DisplayManager::class.java)
        manager.unregisterDisplayListener(displays)
        shared = -1
        if (on) manager.registerDisplayListener(displays, Handler(Looper.getMainLooper()))
        KeepAliveService.share(this, on) { result.success(it) }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        mesh = BleMesh(applicationContext, messenger)
        wifi = WifiLink(applicationContext, messenger)
        voice = VoicePlayer(messenger)
        // Only the system can send the first. The second must come from ourselves.
        val inside = IntentFilter(PIP_ACTION)
        val present = IntentFilter(Intent.ACTION_USER_PRESENT)
        if (Build.VERSION.SDK_INT >= 33) {
            registerReceiver(events, present, Context.RECEIVER_EXPORTED)
            registerReceiver(events, inside, Context.RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(events, present)
            registerReceiver(events, inside, "$packageName.INSIDE", null)
        }
        val channel = MethodChannel(messenger, "tacitly/system")
        system = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "keepAlive" -> {
                    KeepAliveService.update(this, call.argument("mesh") ?: false, call.argument("call") ?: false)
                    result.success(null)
                }
                // Everything the app ever kept goes at once, and the app closes.
                "erase" -> result.success(getSystemService(ActivityManager::class.java).clearApplicationUserData())
                "locked" -> result.success(locked())
                "where" -> where { l -> result.success(l?.let { listOf(it.latitude, it.longitude, it.accuracy.toDouble()) }) }
                "battery" -> result.success(getSystemService(BatteryManager::class.java).getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY).takeIf { it in 0..100 })
                "apk" -> result.success(applicationInfo.sourceDir.takeIf { applicationInfo.splitSourceDirs.isNullOrEmpty() })
                "abis" -> result.success(Build.SUPPORTED_ABIS.toList())
                "install" -> {
                    val file = call.argument<String>("file")!!
                    val sha256 = call.argument<String>("sha256")!!
                    val update = Update(this)
                    Thread {
                        val fine = update.fine(file, sha256)
                        runOnUiThread { result.success(fine && update.open(file)) }
                    }.start()
                }
                // Lets an incoming call show over the lock screen, only while it rings.
                "overLockScreen" -> {
                    ringing = call.arguments as Boolean
                    overLock = false
                    showOverLock(ringing)
                    keepScreen()
                    result.success(ringing && locked())
                }
                // Answered there. The call stays in front until the phone is unlocked.
                "answeredOverLock" -> {
                    overLock = ringing && locked()
                    ringing = false
                    showOverLock(overLock)
                    keepScreen()
                    result.success(overLock)
                }
                "stayAwake" -> {
                    awake = call.arguments as Boolean
                    keepScreen()
                    result.success(null)
                }
                "pip" -> {
                    pipOn = call.argument("on") ?: false
                    pipOnLeave = call.argument("leave") ?: false
                    pipMuted = call.argument("muted") ?: false
                    pipShape = Rational(call.argument("w") ?: 9, call.argument("h") ?: 16)
                    if (canPip && Build.VERSION.SDK_INT >= 26) {
                        try {
                            setPictureInPictureParams(pipParams())
                        } catch (_: Exception) {}
                    }
                    result.success(null)
                }
                // The call is over, so its small window goes away.
                "closePip" -> {
                    if (Build.VERSION.SDK_INT >= 26 && isInPictureInPictureMode) moveTaskToBack(true)
                    result.success(null)
                }
                "callSoundOver" -> {
                    com.cloudwebrtc.webrtc.audio.AudioSwitchManager.instance?.stop()
                    result.success(null)
                }
                "tone" -> {
                    play(call.argument("pcm")!!, call.argument("rate")!!, call.argument("loop") ?: false, call.argument("aloud") ?: false)
                    result.success(null)
                }
                "quiet" -> {
                    quiet()
                    result.success(null)
                }
                "screen" -> screen(call.arguments as Boolean, result)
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

    private fun locked() = getSystemService(KeyguardManager::class.java).isKeyguardLocked

    private fun showOverLock(on: Boolean) {
        if (Build.VERSION.SDK_INT < 27) return
        setShowWhenLocked(on)
        setTurnScreenOn(on && ringing)
    }

    private fun keepScreen() {
        if (ringing || awake) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    /// From here on the lock screen covers the app again, as it always should.
    private fun unlocked() {
        // Still ringing: more of it may show now.
        if (ringing) system?.invokeMethod("unlocked", null)
        if (!overLock) return
        overLock = false
        showOverLock(false)
        system?.invokeMethod("unlocked", null)
    }

    override fun onResume() {
        super.onResume()
        if (overLock && !locked()) unlocked()
    }

    @RequiresApi(26)
    private fun pipParams(): PictureInPictureParams {
        val b = PictureInPictureParams.Builder().setAspectRatio(pipShape).setActions(
            listOf(
                if (pipMuted) pipButton(1, "mic", "Unmute", R.drawable.ic_call_mic_off) else pipButton(1, "mic", "Mute", R.drawable.ic_call_mic),
                pipButton(2, "end", "End call", R.drawable.ic_call_end),
            ),
        )
        if (Build.VERSION.SDK_INT >= 31) b.setAutoEnterEnabled(pipOn).setSeamlessResizeEnabled(false)
        return b.build()
    }

    @RequiresApi(26)
    private fun pipButton(id: Int, what: String, label: String, icon: Int): RemoteAction {
        val tap = Intent(PIP_ACTION).setPackage(packageName).putExtra("do", what)
        return RemoteAction(
            Icon.createWithResource(this, icon), label, label,
            PendingIntent.getBroadcast(this, id, tap, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE),
        )
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        // Newer versions do this by themselves, and more smoothly.
        if (canPip && pipOn && pipOnLeave && Build.VERSION.SDK_INT in 26..30) {
            try {
                enterPictureInPictureMode(pipParams())
            } catch (_: Exception) {}
        }
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        system?.invokeMethod("pip", isInPictureInPictureMode)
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
        const val PIP_ACTION = "io.github.yuvrajs01.tacitly.PIP"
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
        voice?.stop()
        voice = null
        quiet()
        getSystemService(DisplayManager::class.java).unregisterDisplayListener(displays)
        system = null
        try {
            unregisterReceiver(events)
        } catch (_: Exception) {}
        KeepAliveService.update(this, mesh = false, call = false)
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
