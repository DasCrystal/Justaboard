package com.justaboard.justaboard

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.usb.UsbAccessory
import android.hardware.usb.UsbManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.util.Log
import java.io.ByteArrayOutputStream
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.IOException
import java.util.concurrent.Executors

/**
 * Wired transport over Android Open Accessory, paired with the justaboard-usb daemon on the host
 * (see host/). The host switches this device into accessory mode and turns the reports back into
 * a HID device.
 *
 * Both directions carry frames of `u16 LE length, kind, body` where length counts kind and body:
 *  - HELLO      host → device, body: protocol version. Sent every second and answered with
 *               DESCRIPTOR, so either side can restart at any time; without it the host is
 *               considered gone.
 *  - DESCRIPTOR device → host, body: HID report descriptor.
 *  - INPUT      device → host, body: report ID and payload.
 *  - CONFIG     host → device, body: panel configuration as UTF-8 JSON (see layout.dart), sent
 *               after connecting and whenever it changes in the desktop app.
 *
 * Reports sent while handling one input event are written as a single transfer.
 */
class UsbHidTransport(
    private val context: Context,
    private val listener: Listener,
    private val descriptor: () -> ByteArray,
) {
    interface Listener {
        fun onStatusChanged()
        fun onIssue(level: String, title: String, detail: String)
        fun onConfig(json: String)
    }

    enum class State(val wire: String) { NONE("none"), WAITING("waiting"), CONNECTED("connected") }

    private val tag = "Justaboard"
    private val usb = context.getSystemService(Context.USB_SERVICE) as UsbManager?
    private val main = Handler(Looper.getMainLooper())
    private val writer = Executors.newSingleThreadExecutor()

    // Main thread only.
    private var accessory: UsbAccessory? = null
    private var pfd: ParcelFileDescriptor? = null
    private var output: FileOutputStream? = null
    private var permissionRequested = false
    private val batch = ByteArrayOutputStream(1024)
    private var flushPosted = false

    var state = State.NONE
        private set
    val connected get() = state == State.CONNECTED

    private var lastHello = 0L
    private val heartbeat = object : Runnable {
        override fun run() {
            if (SystemClock.uptimeMillis() - lastHello > HELLO_TIMEOUT_MS) setState(State.WAITING)
            else main.postDelayed(this, HELLO_TIMEOUT_MS)
        }
    }
    private val flush = Runnable {
        flushPosted = false
        if (batch.size() == 0) return@Runnable
        val bytes = batch.toByteArray()
        batch.reset()
        write(bytes)
    }

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(c: Context?, intent: Intent?) {
            when (intent?.action) {
                UsbManager.ACTION_USB_ACCESSORY_DETACHED -> close()
                ACTION_PERMISSION -> {
                    if (intent.getBooleanExtra(UsbManager.EXTRA_PERMISSION_GRANTED, false)) check()
                    else listener.onIssue("warn", "USB 未授權", "Permission for the USB accessory was denied.")
                }
            }
        }
    }

    init {
        val filter = IntentFilter().apply {
            addAction(UsbManager.ACTION_USB_ACCESSORY_DETACHED)
            addAction(ACTION_PERMISSION)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            context.registerReceiver(receiver, filter)
        }
    }

    /** Opens the host's accessory if one is attached. Safe to call any number of times. */
    fun check() {
        val manager = usb ?: return
        val a = manager.accessoryList?.firstOrNull(::isHost)
        if (a == null) {
            if (accessory != null) close()
            return
        }
        if (a == accessory) return
        if (!manager.hasPermission(a)) {
            if (!permissionRequested) {
                permissionRequested = true
                val intent = Intent(ACTION_PERMISSION).setPackage(context.packageName)
                manager.requestPermission(
                    a, PendingIntent.getBroadcast(context, 0, intent, PendingIntent.FLAG_MUTABLE),
                )
            }
            return
        }
        close()
        val fd = try {
            manager.openAccessory(a)
        } catch (e: Exception) {
            Log.w(tag, "openAccessory", e)
            null
        } ?: return listener.onIssue("error", "USB 無法開啟", "openAccessory returned null.")
        accessory = a
        pfd = fd
        output = FileOutputStream(fd.fileDescriptor)
        Thread({ read(fd) }, "usb-reader").start()
        setState(State.WAITING)
    }

    private fun isHost(a: UsbAccessory) = a.manufacturer == MANUFACTURER && a.model == MODEL

    private fun close() {
        val fd = pfd
        accessory = null
        pfd = null
        output = null
        permissionRequested = false
        batch.reset()
        main.removeCallbacks(heartbeat)
        if (fd != null) try { fd.close() } catch (_: IOException) {}
        setState(State.NONE)
    }

    fun dispose() {
        close()
        try { context.unregisterReceiver(receiver) } catch (_: Exception) {}
        writer.shutdown()
    }

    private fun read(fd: ParcelFileDescriptor) {
        val input = FileInputStream(fd.fileDescriptor)
        // Accessory reads must be at least as large as the host's transfers.
        val buf = ByteArray(16384)
        var pending = ByteArray(0)
        try {
            while (true) {
                val n = input.read(buf)
                if (n < 0) break
                pending += buf.copyOf(n)
                while (pending.size >= 2) {
                    val len = (pending[0].toInt() and 0xFF) or ((pending[1].toInt() and 0xFF) shl 8)
                    if (pending.size < 2 + len) break
                    if (len > 0 && pending[2] == KIND_HELLO) main.post { if (pfd === fd) onHello() }
                    if (len > 0 && pending[2] == KIND_CONFIG) {
                        val json = String(pending, 3, len - 1, Charsets.UTF_8)
                        main.post { if (pfd === fd) listener.onConfig(json) }
                    }
                    pending = pending.copyOfRange(2 + len, pending.size)
                }
            }
        } catch (e: IOException) {
            Log.d(tag, "usb read ended", e)
        }
        main.post { if (pfd === fd) close() }
    }

    private fun onHello() {
        lastHello = SystemClock.uptimeMillis()
        append(KIND_DESCRIPTOR, null, descriptor())
        if (!connected) {
            main.removeCallbacks(heartbeat)
            main.postDelayed(heartbeat, HELLO_TIMEOUT_MS)
        }
        setState(State.CONNECTED)
    }

    /** Sends the descriptor now instead of with the next HELLO. Main thread only. */
    fun descriptorChanged() {
        if (connected) append(KIND_DESCRIPTOR, null, descriptor())
    }

    /** Main thread only. */
    fun send(id: Int, payload: ByteArray) {
        if (connected) append(KIND_INPUT, id, payload)
    }

    private fun append(kind: Byte, id: Int?, body: ByteArray) {
        if (output == null) return
        val len = 1 + (if (id != null) 1 else 0) + body.size
        batch.write(len)
        batch.write(len shr 8)
        batch.write(kind.toInt())
        if (id != null) batch.write(id)
        batch.write(body, 0, body.size)
        // Runs right after the current input event, so its reports go out together.
        if (!flushPosted) {
            flushPosted = true
            main.postAtFrontOfQueue(flush)
        }
    }

    private fun write(bytes: ByteArray) {
        val out = output ?: return
        writer.execute {
            try {
                out.write(bytes)
            } catch (e: IOException) {
                Log.d(tag, "usb write failed", e)
                main.post { if (output === out) close() }
            }
        }
    }

    private fun setState(value: State) {
        if (state == value) return
        state = value
        listener.onStatusChanged()
    }

    companion object {
        /** Must match host/ and res/xml/accessory_filter.xml. */
        const val MANUFACTURER = "Justaboard"
        const val MODEL = "Justaboard Host"

        private const val ACTION_PERMISSION = "com.justaboard.USB_PERMISSION"
        private const val HELLO_TIMEOUT_MS = 3000L
        private const val KIND_HELLO: Byte = 1
        private const val KIND_DESCRIPTOR: Byte = 2
        private const val KIND_INPUT: Byte = 3
        private const val KIND_CONFIG: Byte = 4
    }
}
