package com.justaboard.justaboard

import android.content.res.Configuration
import android.graphics.RectF
import android.os.Build
import android.view.InputDevice
import android.view.MotionEvent
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import kotlin.math.roundToInt

class MainActivity : FlutterActivity() {
    private var handler: HidChannelHandler? = null

    private var surfaceActive = false
    /** True while Flutter holds an in-progress finger gesture on the surface. */
    private var fingerStreamOpen = false
    /** True while the current finger gesture is being swallowed because of the pen. */
    private var droppingFingers = false
    private var lastFingerEvent: MotionEvent? = null
    /** The current finger gesture started on [touchExempt] and is kept even with the pen near. */
    private var exemptGesture = false

    /** Areas (window px) where fingers work while the pen is near, i.e. the key panel. */
    var touchExempt: List<RectF> = emptyList()
    private var performance = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        handler = HidChannelHandler(this, flutterEngine)
    }

    /** Also runs after USB_ACCESSORY_ATTACHED relaunches us, when the host daemon switches us to accessory mode. */
    override fun onResume() {
        super.onResume()
        handler?.usb?.check()
    }

    override fun onDestroy() {
        handler?.dispose()
        handler = null
        super.onDestroy()
    }

    override fun onStart() {
        super.onStart()
        updateSurfaceSize()
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        updateSurfaceSize()
    }

    /**
     * The pen descriptor advertises the physical screen size so hosts can compute resolution.
     * The screen follows gravity (fullSensor in the manifest), so this swaps between portrait and
     * landscape; a 180° turn keeps the size and needs nothing, as event coordinates already turn.
     */
    private fun updateSurfaceSize() {
        val m = resources.displayMetrics
        val bounds = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            windowManager.maximumWindowMetrics.bounds.let { it.width() to it.height() }
        } else {
            m.widthPixels to m.heightPixels
        }
        val w = (bounds.first / m.xdpi * 254).roundToInt()
        val h = (bounds.second / m.ydpi * 254).roundToInt()
        handler?.surfaceSizeTenthMm = w.coerceIn(100, 32767) to h.coerceIn(100, 32767)
    }

    fun setSurfaceActive(active: Boolean) {
        surfaceActive = active
        if (fingerStreamOpen) cancelFingerStream()
        droppingFingers = false
        exemptGesture = false
        applyMode()
        if (active) {
            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            handler?.pen?.leave()
        }
    }

    fun setPerformance(on: Boolean) {
        performance = on
        applyMode()
    }

    /**
     * Performance: input is delivered sample by sample instead of batched once per frame, and
     * the display runs at its highest refresh rate, which on many screens also raises the pen
     * sampling rate. Energy saving: batched input and the lowest refresh rate.
     */
    private fun applyMode() {
        val active = surfaceActive
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            window.decorView.requestUnbufferedDispatch(if (active && performance) InputDevice.SOURCE_CLASS_POINTER else 0)
        }
        window.attributes = window.attributes.apply {
            // The surface is black, so the backlight only costs power and heat.
            screenBrightness = if (active) WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_OFF
            else WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
            preferredDisplayModeId = if (active) displayModeId(highest = performance) else 0
        }
    }

    /** The mode with the current resolution and the highest or lowest refresh rate. */
    @Suppress("DEPRECATION")
    private fun displayModeId(highest: Boolean): Int {
        val d = (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) display else windowManager.defaultDisplay) ?: return 0
        val current = d.mode
        val modes = d.supportedModes.filter {
            it.physicalWidth == current.physicalWidth && it.physicalHeight == current.physicalHeight
        }
        val pick = if (highest) modes.maxByOrNull { it.refreshRate } else modes.minByOrNull { it.refreshRate }
        return pick?.modeId ?: 0
    }

    override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
        val h = handler
        if (!surfaceActive || h == null) return super.dispatchTouchEvent(ev)
        if (handlePen(ev, h)) return true
        return dispatchFinger(ev, h.pen.blocksTouch)
    }

    override fun dispatchGenericMotionEvent(ev: MotionEvent): Boolean {
        val h = handler
        if (surfaceActive && h != null && handlePen(ev, h)) return true
        return super.dispatchGenericMotionEvent(ev)
    }

    private fun handlePen(ev: MotionEvent, h: HidChannelHandler): Boolean {
        val decor = window.decorView
        if (!h.pen.handle(ev, decor.width, decor.height)) return false
        if (fingerStreamOpen && !exemptGesture) cancelFingerStream()
        if (performance && Build.VERSION.SDK_INT < Build.VERSION_CODES.R && ev.actionMasked == MotionEvent.ACTION_DOWN) {
            decor.requestUnbufferedDispatch(ev)
        }
        return true
    }

    /**
     * Pen and fingers are mutually exclusive: a finger gesture near pen activity is dropped whole,
     * unless it started on the key panel.
     */
    private fun dispatchFinger(ev: MotionEvent, penNear: Boolean): Boolean {
        val action = ev.actionMasked
        val ending = action == MotionEvent.ACTION_UP || action == MotionEvent.ACTION_CANCEL
        if (action == MotionEvent.ACTION_DOWN) {
            exemptGesture = touchExempt.any { it.contains(ev.x, ev.y) }
            droppingFingers = penNear && !exemptGesture
        }
        if (!exemptGesture && (droppingFingers || penNear)) {
            if (fingerStreamOpen) cancelFingerStream()
            droppingFingers = !ending
            return true
        }
        fingerStreamOpen = !ending
        lastFingerEvent?.recycle()
        lastFingerEvent = if (fingerStreamOpen) MotionEvent.obtain(ev) else null
        return super.dispatchTouchEvent(ev)
    }

    /** Cancels Flutter's open finger gesture, built from its last event so the pointers match. */
    private fun cancelFingerStream() {
        fingerStreamOpen = false
        droppingFingers = true
        val last = lastFingerEvent ?: return
        lastFingerEvent = null
        last.action = MotionEvent.ACTION_CANCEL
        super.dispatchTouchEvent(last)
        last.recycle()
    }
}
