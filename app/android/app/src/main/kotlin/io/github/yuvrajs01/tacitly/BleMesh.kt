package io.github.yuvrajs01.tacitly

import android.annotation.SuppressLint
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothGattServer
import android.bluetooth.BluetoothGattServerCallback
import android.bluetooth.BluetoothGattService
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.BluetoothStatusCodes
import android.bluetooth.le.AdvertiseCallback
import android.bluetooth.le.AdvertiseData
import android.bluetooth.le.AdvertiseSettings
import android.bluetooth.le.BluetoothLeAdvertiser
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.BatteryManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelUuid
import android.os.PowerManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.security.SecureRandom
import java.util.UUID

/**
 * Bluetooth LE links between nearby phones.
 *
 * Every phone advertises and scans. The advertisement holds a random number that
 * changes every 15 minutes, so it cannot be used to follow someone around; the phone
 * with the smaller number makes the connection, which avoids duplicate links.
 * Routing, relaying and fragmentation live in Dart (lib/core/mesh.dart).
 */
@SuppressLint("MissingPermission") // Dart requests permissions before calling start.
class BleMesh(private val context: Context, messenger: BinaryMessenger) {
    private val main = Handler(Looper.getMainLooper())
    private val manager = context.getSystemService(BluetoothManager::class.java)
    private var events: EventChannel.EventSink? = null
    private var running = false
    private var nonce = ByteArray(4)
    private var advertising: AdvertiseCallback? = null
    private var server: BluetoothGattServer? = null
    private var tx: BluetoothGattCharacteristic? = null

    private class Link(val address: String, val device: BluetoothDevice) {
        var id: String? = null
        var gatt: BluetoothGatt? = null // set when we made the connection
        var mtu = 20
        var up = false
        var pending: MethodChannel.Result? = null
        var token = 0
    }

    // Keyed by address and role. Touched only on the main thread.
    private val clients = HashMap<String, Link>()
    private val servers = HashMap<String, Link>()
    private val firstSeen = HashMap<String, Long>()

    init {
        MethodChannel(messenger, "tacitly/mesh").setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> result.success(start())
                "stop" -> { stop(); result.success(null) }
                "pace" -> { pace(call.argument("scan")!!, call.argument("links")!!, call.argument("saving")!!); result.success(null) }
                "send" -> send(call.argument("link")!!, call.argument("data")!!, result)
                else -> result.notImplemented()
            }
        }
        EventChannel(messenger, "tacitly/mesh/events").setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, sink: EventChannel.EventSink?) { events = sink }
            override fun onCancel(arguments: Any?) { events = null }
        })
    }

    private fun emit(vararg pairs: Pair<String, Any?>) { events?.success(mapOf(*pairs)) }

    /** Returns null when started, or the reason it could not. */
    private fun start(): String? {
        if (running) return null
        val adapter = manager?.adapter ?: return "unsupported"
        if (!adapter.isEnabled) return "off"
        val advertiser = adapter.bluetoothLeAdvertiser ?: return "unsupported"
        SecureRandom().nextBytes(nonce)
        try {
            val s = manager.openGattServer(context, serverCallback) ?: return "off"
            val service = BluetoothGattService(SERVICE, BluetoothGattService.SERVICE_TYPE_PRIMARY)
            service.addCharacteristic(
                BluetoothGattCharacteristic(RX, BluetoothGattCharacteristic.PROPERTY_WRITE, BluetoothGattCharacteristic.PERMISSION_WRITE),
            )
            val notify = BluetoothGattCharacteristic(TX, BluetoothGattCharacteristic.PROPERTY_NOTIFY, 0)
            notify.addDescriptor(
                BluetoothGattDescriptor(CCCD, BluetoothGattDescriptor.PERMISSION_READ or BluetoothGattDescriptor.PERMISSION_WRITE),
            )
            service.addCharacteristic(notify)
            s.addService(service)
            server = s
            tx = notify
            advertise(advertiser)
            running = true
            main.postDelayed(rename, RENAME)
            scan(scanning)
            // How hard to look from here on is decided in Dart (Pace in mesh.dart).
            val power = IntentFilter(Intent.ACTION_BATTERY_CHANGED)
            power.addAction(PowerManager.ACTION_POWER_SAVE_MODE_CHANGED)
            context.registerReceiver(battery, power) // Only the system can send these.
            listening = true
        } catch (e: SecurityException) {
            stop()
            return "permission"
        }
        return null
    }

    private fun advertise(advertiser: BluetoothLeAdvertiser) {
        val callback = object : AdvertiseCallback() {
            override fun onStartFailure(errorCode: Int) { main.post { emit("t" to "error", "e" to "advertise $errorCode") } }
        }
        advertising = callback
        advertiser.startAdvertising(
            AdvertiseSettings.Builder()
                .setAdvertiseMode(if (saving) AdvertiseSettings.ADVERTISE_MODE_LOW_POWER else AdvertiseSettings.ADVERTISE_MODE_BALANCED)
                .setTxPowerLevel(AdvertiseSettings.ADVERTISE_TX_POWER_HIGH)
                .setConnectable(true).build(),
            AdvertiseData.Builder().addServiceData(ParcelUuid(SERVICE), nonce).build(),
            callback,
        )
    }

    private fun stopAdvertising() {
        val a = advertising ?: return
        advertising = null
        try { manager?.adapter?.bluetoothLeAdvertiser?.stopAdvertising(a) } catch (_: Exception) {}
    }

    /** A new number and new links: an old link would tie the two numbers together. */
    private val rename = object : Runnable {
        override fun run() {
            if (!running) return
            stopAdvertising()
            for (l in clients.values.toList()) drop(l)
            for (l in servers.values.toList()) drop(l)
            firstSeen.clear()
            SecureRandom().nextBytes(nonce)
            try { manager?.adapter?.bluetoothLeAdvertiser?.let { advertise(it) } } catch (_: Exception) {}
            main.postDelayed(this, RENAME)
        }
    }

    private var scanning = ScanSettings.SCAN_MODE_LOW_LATENCY
    private var maxLinks = MAX_LINKS
    private var saving = false
    private var listening = false
    private var power = ""

    private val battery = object : BroadcastReceiver() {
        private var level = 100
        private var charging = false
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action == Intent.ACTION_BATTERY_CHANGED) {
                val of = intent.getIntExtra(BatteryManager.EXTRA_SCALE, 100)
                if (of > 0) level = intent.getIntExtra(BatteryManager.EXTRA_LEVEL, 100) * 100 / of
                charging = intent.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) != 0
            }
            val saver = context.getSystemService(PowerManager::class.java).isPowerSaveMode
            val now = "$level $charging $saver"
            if (now == power) return
            power = now
            emit("t" to "power", "level" to level, "charging" to charging, "saver" to saver)
        }
    }

    /** [mode] is one of Android's, or -1 to leave finding to others. */
    private fun pace(mode: Int, links: Int, save: Boolean) {
        maxLinks = links
        if (mode != scanning) {
            scanning = mode
            if (running) {
                stopScan()
                scan(mode)
            }
        }
        if (save != saving) {
            saving = save
            if (running) {
                stopAdvertising()
                try { manager?.adapter?.bluetoothLeAdvertiser?.let { advertise(it) } } catch (_: Exception) {}
            }
        }
    }

    private fun scan(mode: Int) {
        if (mode < 0) return
        manager?.adapter?.bluetoothLeScanner?.startScan(
            listOf(ScanFilter.Builder().setServiceData(ParcelUuid(SERVICE), ByteArray(0)).build()),
            ScanSettings.Builder().setScanMode(mode).build(),
            scanCallback,
        )
    }

    private fun stopScan() {
        try { manager?.adapter?.bluetoothLeScanner?.stopScan(scanCallback) } catch (_: Exception) {}
    }

    fun stop() {
        if (listening) try { context.unregisterReceiver(battery) } catch (_: Exception) {}
        listening = false
        power = ""
        main.removeCallbacks(rename)
        running = false
        stopScan()
        stopAdvertising()
        for (l in clients.values.toList()) drop(l)
        for (l in servers.values.toList()) drop(l)
        clients.clear()
        servers.clear()
        firstSeen.clear()
        try { server?.close() } catch (_: Exception) {}
        server = null
    }

    private val scanCallback = object : ScanCallback() {
        override fun onScanResult(callbackType: Int, result: ScanResult) {
            val theirs = result.scanRecord?.getServiceData(ParcelUuid(SERVICE)) ?: return
            if (theirs.size == 4) main.post { found(result.device, theirs) }
        }
    }

    private fun linked(id: String) = clients.values.any { it.id == id } || servers.values.any { it.id == id }

    private fun found(device: BluetoothDevice, theirs: ByteArray) {
        val id = hex(theirs)
        if (!running || id == hex(nonce) || linked(id) || clients.containsKey(device.address) || clients.size >= maxLinks) return
        val now = System.currentTimeMillis()
        if (firstSeen.size > 200) firstSeen.clear()
        val since = now - firstSeen.getOrPut(id) { now }
        // The larger number waits, then tries anyway in case the other side cannot.
        if (hex(nonce) > id && since < 20_000) return
        val link = Link(device.address, device)
        link.id = id
        clients[device.address] = link
        link.gatt = device.connectGatt(context, false, ClientCallback(link), BluetoothDevice.TRANSPORT_LE)
        main.postDelayed({ if (!link.up && clients[link.address] === link) drop(link) }, 20_000)
    }

    private fun up(link: Link) {
        if (link.up) return
        link.up = true
        emit("t" to "up", "link" to key(link), "mtu" to link.mtu)
    }

    private fun key(l: Link) = (if (l.gatt != null) "c" else "s") + l.address

    private fun drop(link: Link) {
        val k = key(link)
        val client = link.gatt != null
        if (client) {
            clients.remove(link.address, link)
            try { link.gatt?.disconnect(); link.gatt?.close() } catch (_: Exception) {}
        } else {
            servers.remove(link.address, link)
            try { server?.cancelConnection(link.device) } catch (_: Exception) {}
        }
        finish(link, false)
        if (link.up) {
            link.up = false
            emit("t" to "down", "link" to k)
        }
    }

    private fun finish(link: Link, ok: Boolean) {
        val r = link.pending ?: return
        link.pending = null
        if (ok) r.success(null) else r.error("link", "send failed", null)
    }

    @Suppress("DEPRECATION")
    private fun send(k: String, data: ByteArray, result: MethodChannel.Result) {
        val link = (if (k[0] == 'c') clients else servers)[k.substring(1)]
        if (link == null || !link.up || link.pending != null) return result.error("link", "not connected", null)
        link.pending = result
        val token = ++link.token
        val gatt = link.gatt
        val started = try {
            if (gatt != null) {
                write(gatt, data)
            } else if (Build.VERSION.SDK_INT >= 33) {
                server?.notifyCharacteristicChanged(link.device, tx!!, false, data) == BluetoothStatusCodes.SUCCESS
            } else {
                tx!!.value = data
                server?.notifyCharacteristicChanged(link.device, tx, false) == true
            }
        } catch (_: Exception) {
            false
        }
        if (!started) return drop(link)
        main.postDelayed({ if (link.pending != null && link.token == token) drop(link) }, 10_000)
    }

    @Suppress("DEPRECATION")
    private fun write(gatt: BluetoothGatt, data: ByteArray): Boolean {
        val c = gatt.getService(SERVICE)?.getCharacteristic(RX) ?: return false
        if (Build.VERSION.SDK_INT >= 33) {
            return gatt.writeCharacteristic(c, data, BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT) == BluetoothStatusCodes.SUCCESS
        }
        c.writeType = BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT
        c.value = data
        return gatt.writeCharacteristic(c)
    }

    /** Our side of a connection we made: size, services, introduce ourselves, subscribe. */
    private inner class ClientCallback(val link: Link) : BluetoothGattCallback() {
        override fun onConnectionStateChange(gatt: BluetoothGatt, status: Int, state: Int) {
            main.post {
                if (status == BluetoothGatt.GATT_SUCCESS && state == BluetoothProfile.STATE_CONNECTED) {
                    if (!gatt.requestMtu(MTU)) drop(link)
                } else {
                    drop(link)
                }
            }
        }

        override fun onMtuChanged(gatt: BluetoothGatt, mtu: Int, status: Int) {
            main.post {
                link.mtu = payload(mtu)
                if (!gatt.discoverServices()) drop(link)
            }
        }

        override fun onServicesDiscovered(gatt: BluetoothGatt, status: Int) {
            main.post { if (!write(gatt, byteArrayOf(HELLO) + nonce)) drop(link) }
        }

        @Suppress("DEPRECATION")
        override fun onCharacteristicWrite(gatt: BluetoothGatt, c: BluetoothGattCharacteristic, status: Int) {
            main.post {
                if (status != BluetoothGatt.GATT_SUCCESS) return@post drop(link)
                if (link.up) return@post finish(link, true)
                val t = gatt.getService(SERVICE)?.getCharacteristic(TX)
                val d = t?.getDescriptor(CCCD) ?: return@post drop(link)
                gatt.setCharacteristicNotification(t, true)
                val ok = if (Build.VERSION.SDK_INT >= 33) {
                    gatt.writeDescriptor(d, BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE) == BluetoothStatusCodes.SUCCESS
                } else {
                    d.value = BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
                    gatt.writeDescriptor(d)
                }
                if (!ok) drop(link)
            }
        }

        override fun onDescriptorWrite(gatt: BluetoothGatt, d: BluetoothGattDescriptor, status: Int) {
            main.post { if (status == BluetoothGatt.GATT_SUCCESS) up(link) else drop(link) }
        }

        @Deprecated("Used before Android 13")
        @Suppress("DEPRECATION")
        override fun onCharacteristicChanged(gatt: BluetoothGatt, c: BluetoothGattCharacteristic) {
            if (Build.VERSION.SDK_INT < 33) received(link, c.value.copyOf())
        }

        override fun onCharacteristicChanged(gatt: BluetoothGatt, c: BluetoothGattCharacteristic, value: ByteArray) {
            received(link, value)
        }
    }

    private fun received(link: Link, data: ByteArray) {
        main.post { if (link.up) emit("t" to "data", "link" to key(link), "data" to data) }
    }

    private val serverCallback = object : BluetoothGattServerCallback() {
        override fun onConnectionStateChange(device: BluetoothDevice, status: Int, state: Int) {
            main.post {
                if (state == BluetoothProfile.STATE_CONNECTED) {
                    // Also reported for connections we made; those never introduce themselves here.
                    if (servers.size < MAX_LINKS * 2) servers.getOrPut(device.address) {
                        Link(device.address, device).also { link ->
                            // Whoever stays silent would keep others out. One that we connected to is let be.
                            main.postDelayed({
                                if (link.up || servers[link.address] !== link) return@postDelayed
                                if (clients.containsKey(link.address)) servers.remove(link.address) else drop(link)
                            }, 20_000)
                        }
                    }
                } else {
                    servers[device.address]?.let { drop(it) }
                }
            }
        }

        override fun onMtuChanged(device: BluetoothDevice, mtu: Int) {
            main.post { servers[device.address]?.mtu = payload(mtu) }
        }

        override fun onCharacteristicWriteRequest(
            device: BluetoothDevice, requestId: Int, c: BluetoothGattCharacteristic,
            preparedWrite: Boolean, responseNeeded: Boolean, offset: Int, value: ByteArray?,
        ) {
            val data = value?.copyOf() ?: ByteArray(0)
            main.post {
                val link = servers[device.address]
                val first = link != null && link.id == null
                val hello = first && data.size == 5 && data[0] == HELLO
                val id = if (hello) hex(data.copyOfRange(1, 5)) else null
                val ok = link != null && !preparedWrite && (!first || hello) && (id == null || !linked(id))
                if (responseNeeded) {
                    server?.sendResponse(device, requestId, if (ok) BluetoothGatt.GATT_SUCCESS else BluetoothGatt.GATT_FAILURE, 0, null)
                }
                if (!ok) return@post
                if (id != null) link!!.id = id else received(link!!, data)
            }
        }

        override fun onDescriptorWriteRequest(
            device: BluetoothDevice, requestId: Int, d: BluetoothGattDescriptor,
            preparedWrite: Boolean, responseNeeded: Boolean, offset: Int, value: ByteArray?,
        ) {
            main.post {
                if (responseNeeded) server?.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, 0, null)
                servers[device.address]?.let { if (it.id != null) up(it) }
            }
        }

        override fun onNotificationSent(device: BluetoothDevice, status: Int) {
            main.post { servers[device.address]?.let { finish(it, status == BluetoothGatt.GATT_SUCCESS) } }
        }
    }

    companion object {
        private val SERVICE = UUID.fromString("7a1c0de5-0001-4c1e-9a5e-7ac171ee0001")
        private val RX = UUID.fromString("7a1c0de5-0002-4c1e-9a5e-7ac171ee0001")
        private val TX = UUID.fromString("7a1c0de5-0003-4c1e-9a5e-7ac171ee0001")
        private val CCCD = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")
        private const val HELLO: Byte = 0x7f
        private const val MTU = 517
        private const val MAX_LINKS = 5
        private const val RENAME = 15 * 60_000L

        // Three bytes of overhead; characteristics hold at most 512 bytes.
        private fun payload(mtu: Int) = (mtu - 3).coerceIn(20, 512)
        private fun hex(b: ByteArray) = b.joinToString("") { "%02x".format(it) }
    }
}
