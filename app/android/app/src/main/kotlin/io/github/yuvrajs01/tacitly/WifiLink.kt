package io.github.yuvrajs01.tacitly

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.net.wifi.WifiManager
import android.net.wifi.p2p.WifiP2pConfig
import android.net.wifi.p2p.WifiP2pManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.security.SecureRandom

/**
 * A small Wi-Fi network between two phones, for files that are too large for
 * Bluetooth. One phone makes it, and tells the other its name and password in a
 * locked message, so nobody has to confirm anything. Both keep their own Wi-Fi.
 */
@SuppressLint("MissingPermission", "NewApi") // Checked in can().
class WifiLink(private val context: Context, messenger: BinaryMessenger) {
    private val main = Handler(Looper.getMainLooper())
    private val manager by lazy { context.getSystemService(WifiP2pManager::class.java) }
    private var channel: WifiP2pManager.Channel? = null

    init {
        MethodChannel(messenger, "tacitly/wifi").setMethodCallHandler { call, result ->
            when (call.method) {
                "can" -> result.success(can())
                "host" -> if (can()) host(result) else result.success(null)
                "join" -> if (can()) join(call.argument("name")!!, call.argument("pass")!!, result) else result.success(false)
                "leave" -> {
                    leave()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun can(): Boolean {
        if (Build.VERSION.SDK_INT < 29 || !context.packageManager.hasSystemFeature(PackageManager.FEATURE_WIFI_DIRECT)) return false
        val need = if (Build.VERSION.SDK_INT >= 33) Manifest.permission.NEARBY_WIFI_DEVICES else Manifest.permission.ACCESS_FINE_LOCATION
        return context.checkSelfPermission(need) == PackageManager.PERMISSION_GRANTED &&
            context.getSystemService(WifiManager::class.java)?.isWifiEnabled == true
    }

    private fun open(): WifiP2pManager.Channel? {
        channel?.let { return it }
        channel = manager?.initialize(context, Looper.getMainLooper()) { channel = null }
        return channel
    }

    private fun letters(n: Int): String {
        val from = "abcdefghjkmnpqrstuvwxyz23456789"
        val r = SecureRandom()
        return (1..n).map { from[r.nextInt(from.length)] }.joinToString("")
    }

    private fun config(name: String, pass: String) = WifiP2pConfig.Builder().setNetworkName(name).setPassphrase(pass).build()

    /** Runs [act] and then asks every half second until [ready] has an answer. */
    private fun <T> until(seconds: Int, failed: T, result: MethodChannel.Result, act: (WifiP2pManager.ActionListener) -> Unit, ready: (WifiP2pManager.Channel, (T?) -> Unit) -> Unit) {
        val c = open() ?: return result.success(failed)
        val end = SystemClock.elapsedRealtime() + seconds * 1000
        var answered = false
        fun answer(v: T) {
            if (answered) return
            answered = true
            if (v == failed) leave()
            result.success(v)
        }
        fun ask() {
            if (answered) return
            if (SystemClock.elapsedRealtime() > end) return answer(failed)
            try {
                ready(c) { v -> if (v != null) answer(v) }
            } catch (_: Exception) {
                return answer(failed)
            }
            main.postDelayed({ ask() }, 500)
        }
        try {
            act(object : WifiP2pManager.ActionListener {
                override fun onSuccess() = ask()
                override fun onFailure(reason: Int) = answer(failed)
            })
        } catch (_: Exception) {
            answer(failed)
        }
    }

    private fun host(result: MethodChannel.Result) {
        // Android wants names of these networks to start like this.
        val name = "DIRECT-${letters(2)}-${letters(8)}"
        val pass = letters(20)
        until<Map<String, String>?>(12, null, result, { l -> manager.createGroup(open()!!, config(name, pass), l) }) { c, found ->
            manager.requestConnectionInfo(c) { i ->
                val host = i?.groupOwnerAddress?.hostAddress
                found(if (i != null && i.groupFormed && i.isGroupOwner && host != null) mapOf("name" to name, "pass" to pass, "host" to host) else null)
            }
        }
    }

    private fun join(name: String, pass: String, result: MethodChannel.Result) {
        until(25, false, result, { l -> manager.connect(open()!!, config(name, pass), l) }) { c, found ->
            manager.requestConnectionInfo(c) { i -> found(if (i != null && i.groupFormed && !i.isGroupOwner) true else null) }
        }
    }

    fun leave() {
        val c = channel ?: return
        try {
            manager?.cancelConnect(c, null)
            manager?.removeGroup(c, null)
        } catch (_: Exception) {}
    }
}
