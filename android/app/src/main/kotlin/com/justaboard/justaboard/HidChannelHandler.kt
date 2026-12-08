package com.justaboard.justaboard

import android.content.Context
import android.graphics.RectF
import android.view.InputDevice
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.BasicMessageChannel
import io.flutter.plugin.common.BinaryCodec
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Bridges Flutter and the native side.
 *  - com.justaboard/hid        methods: status, setSurface, setPerformance, setTouchExempt,
 *                              loadSettings, saveSettings
 *  - com.justaboard/events     stream of {type: status|issue, ...}
 *  - com.justaboard/report     binary: [reportId, payload...]
 */
class HidChannelHandler(private val activity: MainActivity, engine: FlutterEngine) :
    MethodChannel.MethodCallHandler, EventChannel.StreamHandler, UsbHidTransport.Listener {

    private val messenger = engine.dartExecutor.binaryMessenger
    private var sink: EventChannel.EventSink? = null
    private val pendingIssues = ArrayList<Map<String, Any?>>()
    private var penSeen = false
    private val prefs = activity.getSharedPreferences("justaboard", Context.MODE_PRIVATE)

    /** Physical surface size in 0.1 mm, advertised in the pen descriptor. */
    var surfaceSizeTenthMm: Pair<Int, Int> = 2100 to 1570
        set(value) {
            if (field == value) return
            field = value
            // The host replaces its device for the new descriptor; don't leave a stroke open.
            pen.leave()
            usb.descriptorChanged()
        }

    val usb = UsbHidTransport(activity.applicationContext, this) {
        val (w, h) = surfaceSizeTenthMm
        HidReportDescriptor.build(w, h)
    }
    val pen = PenInput(usb::send)

    init {
        MethodChannel(messenger, "com.justaboard/hid").setMethodCallHandler(this)
        EventChannel(messenger, "com.justaboard/events").setStreamHandler(this)
        BasicMessageChannel(messenger, "com.justaboard/report", BinaryCodec.INSTANCE_DIRECT)
            .setMessageHandler { message, reply ->
                if (message != null && message.remaining() > 1) {
                    val id = message.get().toInt()
                    val payload = ByteArray(message.remaining())
                    message.get(payload)
                    usb.send(id, payload)
                }
                reply.reply(null)
            }
        pen.onPenSeen = {
            if (!penSeen) {
                penSeen = true
                onStatusChanged()
            }
        }
    }

    private fun stylusAvailable(): Boolean = penSeen || InputDevice.getDeviceIds().any { id ->
        val d = InputDevice.getDevice(id)
        d != null && (d.sources and InputDevice.SOURCE_STYLUS) == InputDevice.SOURCE_STYLUS
    }

    private fun status(): Map<String, Any?> = mapOf(
        "type" to "status",
        "stylus" to stylusAvailable(),
        "usb" to usb.state.wire,
        "dpi" to activity.resources.displayMetrics.xdpi.toDouble(),
    )

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "status" -> result.success(status())
            "setSurface" -> {
                activity.setSurfaceActive(call.argument<Boolean>("active") == true)
                result.success(null)
            }
            "setPerformance" -> {
                activity.setPerformance(call.argument<Boolean>("on") == true)
                result.success(null)
            }
            "setTouchExempt" -> {
                val v = call.argument<List<Double>>("rects").orEmpty()
                activity.touchExempt = v.chunked(4).filter { it.size == 4 }.map {
                    RectF(it[0].toFloat(), it[1].toFloat(), it[2].toFloat(), it[3].toFloat())
                }
                result.success(null)
            }
            "setPenEnabled" -> {
                pen.enabled = call.argument<Boolean>("on") != false
                result.success(null)
            }
            "loadConfig" -> result.success(prefs.getString(PREF_CONFIG, null))
            "loadSettings" -> result.success(prefs.getString(PREF_SETTINGS, null))
            "saveSettings" -> {
                prefs.edit().putString(PREF_SETTINGS, call.argument<String>("json")).apply()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
        events?.success(status())
        pendingIssues.forEach { events?.success(it) }
        pendingIssues.clear()
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    override fun onStatusChanged() {
        if (!usb.connected) pen.leave()
        sink?.success(status())
    }

    override fun onIssue(level: String, title: String, detail: String) {
        val issue = mapOf(
            "type" to "issue",
            "level" to level,
            "title" to title,
            "detail" to detail,
            "time" to System.currentTimeMillis(),
        )
        sink?.success(issue) ?: pendingIssues.add(issue)
    }

    /** Stored first, so the panel has it even if Flutter isn't listening yet. */
    override fun onConfig(json: String) {
        prefs.edit().putString(PREF_CONFIG, json).apply()
        sink?.success(mapOf("type" to "config", "json" to json))
    }

    fun dispose() {
        pen.leave()
        usb.dispose()
    }

    companion object {
        private const val PREF_SETTINGS = "settings"
        private const val PREF_CONFIG = "hostConfig"
    }
}
