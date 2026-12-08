package com.justaboard.justaboard

import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.MotionEvent
import kotlin.math.atan
import kotlin.math.cos
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.tan

/**
 * Translates stylus MotionEvents into pen reports. Handled natively because Flutter drops
 * hover enter/exit, which the host needs for proximity, and to avoid a channel hop per sample.
 *
 * The host expects: enter range (hover) → tip down → tip up, still in range → leave range.
 * Android sends HOVER_EXIT right before every DOWN, and nothing after UP when the pen leaves
 * range as it lifts or the screen can't sense hover. So HOVER_EXIT and UP only schedule leaving
 * range, and a DOWN or hover that follows cancels it.
 *
 * Main thread only.
 */
class PenInput(private val send: (Int, ByteArray) -> Unit) {
    /** Touches are ignored while the pen is near the screen and briefly after it leaves. */
    private val palmGraceMs = 300L
    /** How long HOVER_EXIT or UP waits for an event that keeps the pen in range. */
    private val leaveDelayMs = 80L

    private val main = Handler(Looper.getMainLooper())
    private val pendingLeave = Runnable { leave() }

    private var inRange = false
    private var touching = false
    private var eraser = false
    private var buttons = 0
    private var lastPenTime = 0L
    // Last sample, repeated by reports that only change state.
    private var lastX = 0
    private var lastY = 0
    private var lastTiltX = 0
    private var lastTiltY = 0

    var onPenSeen: (() -> Unit)? = null

    /** Off in the host's settings: pen events are swallowed without reports or palm blocking. */
    var enabled = true
        set(value) {
            if (!value) leave()
            field = value
        }

    val blocksTouch: Boolean
        get() = inRange || SystemClock.uptimeMillis() - lastPenTime < palmGraceMs

    private fun isPen(event: MotionEvent): Boolean {
        val tool = event.getToolType(0)
        return tool == MotionEvent.TOOL_TYPE_STYLUS || tool == MotionEvent.TOOL_TYPE_ERASER
    }

    /** Returns true when the event was consumed. [width]/[height] are the surface size in px. */
    fun handle(event: MotionEvent, width: Int, height: Int): Boolean {
        if (!isPen(event) || width <= 0 || height <= 0) return false
        onPenSeen?.invoke()
        onPenSeen = null
        if (!enabled) return true
        lastPenTime = SystemClock.uptimeMillis()
        buttons = event.buttonState

        when (event.actionMasked) {
            MotionEvent.ACTION_HOVER_ENTER, MotionEvent.ACTION_HOVER_MOVE -> {
                enter(event)
                touching = false
                emitAll(event, width, height)
            }
            MotionEvent.ACTION_DOWN, MotionEvent.ACTION_MOVE -> {
                enter(event)
                touching = true
                emitAll(event, width, height)
            }
            MotionEvent.ACTION_UP -> {
                touching = false
                if (inRange) emitState()
                main.postDelayed(pendingLeave, leaveDelayMs)
            }
            MotionEvent.ACTION_HOVER_EXIT -> main.postDelayed(pendingLeave, leaveDelayMs)
            MotionEvent.ACTION_CANCEL -> leave()
            // Pressing a button doesn't move the pen, so it needs its own report.
            MotionEvent.ACTION_BUTTON_PRESS, MotionEvent.ACTION_BUTTON_RELEASE -> if (inRange) emitState()
        }
        return true
    }

    /** Lifts the tip and leaves range if the pen was in range, e.g. when the surface closes. */
    fun leave() {
        main.removeCallbacks(pendingLeave)
        touching = false
        if (!inRange) return
        inRange = false
        lastPenTime = SystemClock.uptimeMillis()
        send(HidReportDescriptor.ID_PEN, report(0, lastX, lastY, 0, 0, 0))
    }

    private fun enter(event: MotionEvent) {
        main.removeCallbacks(pendingLeave)
        val isEraser = event.getToolType(0) == MotionEvent.TOOL_TYPE_ERASER
        // Hosts pick the tool as the pen enters range, so switching ends takes a fresh entry.
        if (inRange && isEraser != eraser) leave()
        eraser = isEraser
        inRange = true
    }

    private fun emitAll(e: MotionEvent, w: Int, h: Int) {
        for (i in 0 until e.historySize) {
            sample(
                e.getHistoricalX(i), e.getHistoricalY(i), e.getHistoricalPressure(i),
                e.getHistoricalAxisValue(MotionEvent.AXIS_TILT, i),
                e.getHistoricalAxisValue(MotionEvent.AXIS_ORIENTATION, i), w, h,
            )
        }
        sample(e.x, e.y, e.pressure, e.getAxisValue(MotionEvent.AXIS_TILT), e.getAxisValue(MotionEvent.AXIS_ORIENTATION), w, h)
    }

    private fun sample(x: Float, y: Float, pressure: Float, tilt: Float, orientation: Float, w: Int, h: Int) {
        lastX = scale(x, w)
        lastY = scale(y, h)
        // Android gives tilt from vertical plus azimuth (0 = toward screen top, +pi/2 = right);
        // HID wants per-axis tilt, positive toward +X and +Y (down).
        val t = tan(tilt.coerceIn(0f, 1.55f).toDouble())
        lastTiltX = Math.toDegrees(atan(t * sin(orientation.toDouble()))).roundToInt()
        lastTiltY = Math.toDegrees(atan(-t * cos(orientation.toDouble()))).roundToInt()
        val p = if (touching) (pressure.coerceIn(0f, 1f) * HidReportDescriptor.PEN_MAX_PRESSURE).roundToInt() else 0
        send(HidReportDescriptor.ID_PEN, report(bits(), lastX, lastY, p, lastTiltX, lastTiltY))
    }

    private fun emitState() =
        send(HidReportDescriptor.ID_PEN, report(bits(), lastX, lastY, 0, lastTiltX, lastTiltY))

    private fun bits(): Int {
        var bits = 0x20                                                           // in range
        if (touching && !eraser) bits = bits or 0x01                              // tip
        if (buttons and MotionEvent.BUTTON_STYLUS_PRIMARY != 0) bits = bits or 0x02  // barrel
        if (eraser) bits = bits or 0x04                                           // invert
        if (touching && eraser) bits = bits or 0x08                               // eraser
        if (buttons and MotionEvent.BUTTON_STYLUS_SECONDARY != 0) bits = bits or 0x10 // barrel 2
        return bits
    }

    private fun scale(v: Float, size: Int): Int =
        (v / size * HidReportDescriptor.PEN_MAX_XY).roundToInt().coerceIn(0, HidReportDescriptor.PEN_MAX_XY)

    private fun report(bits: Int, x: Int, y: Int, p: Int, tx: Int, ty: Int) = byteArrayOf(
        bits.toByte(),
        x.toByte(), (x shr 8).toByte(),
        y.toByte(), (y shr 8).toByte(),
        p.toByte(), (p shr 8).toByte(),
        tx.coerceIn(-90, 90).toByte(), ty.coerceIn(-90, 90).toByte(),
    )
}
