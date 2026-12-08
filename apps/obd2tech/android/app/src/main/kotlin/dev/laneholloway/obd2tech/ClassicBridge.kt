package dev.laneholloway.obd2tech

import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothSocket
import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.util.UUID
import java.util.concurrent.Executors

/**
 * Bluetooth Classic serial port (RFCOMM / SPP) for the Dart side's
 * AndroidClassicLink. Lists paired devices, opens one socket at a time,
 * streams what it receives and writes what it is given. Permissions are
 * requested from Dart before any of this is called.
 */
class ClassicBridge(context: Context, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    private val adapter: BluetoothAdapter? =
        (context.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)?.adapter
    private val methods = MethodChannel(messenger, "obd2tech/classic")
    private val events = EventChannel(messenger, "obd2tech/classic_events")
    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()
    private var sink: EventChannel.EventSink? = null

    @Volatile private var socket: BluetoothSocket? = null
    @Volatile private var reader: Thread? = null

    init {
        methods.setMethodCallHandler(this)
        events.setStreamHandler(this)
    }

    fun dispose() {
        methods.setMethodCallHandler(null)
        events.setStreamHandler(null)
        closeSocket()
        io.shutdown()
    }

    override fun onListen(arguments: Any?, eventSink: EventChannel.EventSink?) {
        sink = eventSink
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    private fun emit(event: Map<String, Any?>) {
        main.post { sink?.success(event) }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        // Everything touches the radio, so nothing runs on the UI thread.
        io.execute {
            try {
                val value: Any? = when (call.method) {
                    "bonded" -> bonded()
                    "connect" -> connect(call.argument<String>("address")!!)
                    "write" -> write(call.argument<ByteArray>("data")!!)
                    "close" -> closeSocket()
                    else -> {
                        main.post { result.notImplemented() }
                        return@execute
                    }
                }
                main.post { result.success(if (value is Unit) null else value) }
            } catch (e: BridgeError) {
                main.post { result.error(e.code, e.message, null) }
            } catch (e: SecurityException) {
                main.post { result.error("permission", "Bluetooth permission was not granted", null) }
            } catch (e: Exception) {
                main.post { result.error("io", e.message ?: e.javaClass.simpleName, null) }
            }
        }
    }

    private class BridgeError(val code: String, message: String) : Exception(message)

    private fun radio(): BluetoothAdapter {
        val a = adapter ?: throw BridgeError("unavailable", "This device has no Bluetooth")
        if (!a.isEnabled) throw BridgeError("unavailable", "Bluetooth is turned off")
        return a
    }

    private fun bonded(): List<Map<String, Any?>> =
        radio().bondedDevices.map { mapOf("address" to it.address, "name" to it.name) }

    private fun connect(address: String) {
        closeSocket()
        val a = radio()
        // Discovery slows a connection attempt to a crawl.
        try { a.cancelDiscovery() } catch (_: SecurityException) {}
        val device = a.getRemoteDevice(address)
        var s: BluetoothSocket? = null
        try {
            s = device.createRfcommSocketToServiceRecord(SPP)
            s.connect()
        } catch (first: IOException) {
            try { s?.close() } catch (_: IOException) {}
            // Many clone adapters only accept an unauthenticated link.
            try {
                s = device.createInsecureRfcommSocketToServiceRecord(SPP)
                s.connect()
            } catch (second: IOException) {
                try { s?.close() } catch (_: IOException) {}
                throw BridgeError(
                    "io",
                    "Could not connect to ${device.name ?: address}. Is it plugged in, powered and not in use by another app?"
                )
            }
        }
        socket = s
        val t = Thread({ readLoop(s!!) }, "obd2tech-classic-reader")
        reader = t
        t.start()
    }

    private fun readLoop(s: BluetoothSocket) {
        val buf = ByteArray(1024)
        try {
            val input = s.inputStream
            while (true) {
                val n = input.read(buf)
                if (n < 0) break
                if (n > 0) emit(mapOf("event" to "data", "data" to buf.copyOf(n)))
            }
        } catch (_: IOException) {
            // falls through to the closed report below
        }
        // Only a socket that is still the current one died on its own.
        if (socket === s) {
            socket = null
            try { s.close() } catch (_: IOException) {}
            emit(mapOf("event" to "closed", "reason" to "Bluetooth connection lost"))
        }
    }

    private fun write(data: ByteArray) {
        val s = socket ?: throw BridgeError("notOpen", "not connected")
        try {
            s.outputStream.write(data)
            s.outputStream.flush()
        } catch (e: IOException) {
            throw BridgeError("disconnected", "Bluetooth connection lost")
        }
    }

    private fun closeSocket() {
        val s = socket
        socket = null
        reader = null
        try { s?.close() } catch (_: IOException) {}
    }

    companion object {
        /** The serial port profile's well-known UUID. */
        private val SPP: UUID = UUID.fromString("00001101-0000-1000-8000-00805F9B34FB")
    }
}
