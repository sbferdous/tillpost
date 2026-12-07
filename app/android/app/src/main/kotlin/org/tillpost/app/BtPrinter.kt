package org.tillpost.app

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothSocket
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.util.UUID
import java.util.concurrent.Executors

/**
 * Sticker printer over Bluetooth Classic (SPP), the phone's side of what the PC does with python3 + RFCOMM.
 * Dart sends one product's sticker bytes per "write" and counts what the printer accepted; the stickers themselves
 * are drawn by the shop server (label_bytes), so the phone prints exactly what the PC would.
 * Channel "tillpost/bt_print": paired -> [{name, address}], open {mac}, write {bytes}, close, settings.
 */
class BtPrinter(private val activity: Activity) : MethodChannel.MethodCallHandler {
    companion object {
        const val PERMISSION_REQUEST = 7701
        private val SPP: UUID = UUID.fromString("00001101-0000-1000-8000-00805F9B34FB")
    }

    private val io = Executors.newSingleThreadExecutor() // socket calls block: never on the UI thread
    private val main = Handler(Looper.getMainLooper())
    private var socket: BluetoothSocket? = null
    private var waiting: Pair<MethodCall, MethodChannel.Result>? = null // a call held until the permission answer

    private fun granted(): Boolean = Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
        activity.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED

    /** MainActivity forwards the answer to the "Nearby devices" question here. */
    fun onPermission(ok: Boolean) {
        val (call, result) = waiting ?: return
        waiting = null
        if (ok) onMethodCall(call, result) else result.error("permission", "Allow \"Nearby devices\" for Tillpost to use the printer.", null)
    }

    private fun reply(result: MethodChannel.Result, block: () -> Any?) = io.execute {
        try {
            val v = block()
            main.post { result.success(v) }
        } catch (e: Exception) {
            main.post { result.error("bt", e.message ?: e.toString(), null) }
        }
    }

    @SuppressLint("MissingPermission") // checked in granted()
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "settings") {
            activity.startActivity(Intent(Settings.ACTION_BLUETOOTH_SETTINGS))
            return result.success(null)
        }
        if (!granted()) {
            waiting = call to result
            activity.requestPermissions(arrayOf(Manifest.permission.BLUETOOTH_CONNECT), PERMISSION_REQUEST)
            return
        }
        val adapter = (activity.getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager).adapter
            ?: return result.error("bt", "This phone has no Bluetooth.", null)
        when (call.method) {
            "paired" -> {
                if (!adapter.isEnabled) return result.error("off", "Bluetooth is off: turn it on, then try again.", null)
                result.success(adapter.bondedDevices.map { mapOf("name" to (it.name ?: it.address), "address" to it.address) })
            }
            "open" -> reply(result) {
                if (!adapter.isEnabled) throw IOException("Bluetooth is off: turn it on, then try again.")
                socket?.runCatching { close() }
                // Android 12+ needs BLUETOOTH_SCAN for this; we never scan (paired printers only), so skip it when not allowed
                runCatching { adapter.cancelDiscovery() }
                val dev = adapter.getRemoteDevice(call.argument<String>("mac"))
                val s = try {
                    dev.createRfcommSocketToServiceRecord(SPP).also { it.connect() }
                } catch (e: IOException) {
                    // many small printers answer only on channel 1 without an SDP record (the PC script uses channel 1)
                    (dev.javaClass.getMethod("createRfcommSocket", Int::class.javaPrimitiveType).invoke(dev, 1) as BluetoothSocket)
                        .also { it.connect() }
                }
                socket = s
                null
            }
            "write" -> reply(result) {
                val out = (socket ?: throw IOException("Not connected to the printer.")).outputStream
                val data = call.argument<ByteArray>("bytes") ?: ByteArray(0)
                var i = 0
                while (i < data.size) { // the printer takes ~1 sticker a second and holds the rest back (flow control)
                    out.write(data, i, minOf(4096, data.size - i))
                    i += 4096
                }
                out.flush()
                null
            }
            "close" -> reply(result) {
                if (call.argument<Boolean>("drain") == true) Thread.sleep(3000) // let the last bytes leave the radio
                socket?.runCatching { close() }
                socket = null
                null
            }
            else -> result.notImplemented()
        }
    }

    /** Closing from another thread unblocks a write that hangs (paper out / printer off). */
    fun abort() {
        socket?.runCatching { close() }
    }
}
