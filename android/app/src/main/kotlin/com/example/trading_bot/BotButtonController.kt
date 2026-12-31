package com.example.trading_bot

import android.content.Context
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.widget.LinearLayout
import android.widget.TextView
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * The floating ▶/■ button the user presses on top of MT5 to start or stop
 * the auto bot, with the bot's status under it. Tap = start/stop, long
 * press = dry test of the order form (nothing is sent). Drag to move.
 */
class BotButtonController(
    private val context: Context,
    private val onToggle: () -> Unit,
    private val onLongPress: () -> Unit,
) {
    private val handler = Handler(Looper.getMainLooper())
    private val windowManager = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
    private val prefs = context.getSharedPreferences("bot_button", Context.MODE_PRIVATE)
    private var root: LinearLayout? = null
    private var button: TextView? = null
    private var statusView: TextView? = null
    private var params: WindowManager.LayoutParams? = null

    private fun dp(value: Int) = (value * context.resources.displayMetrics.density).roundToInt()

    fun show() = handler.post {
        if (root != null) return@post
        val layout = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
        }
        val circle = TextView(context).apply {
            gravity = Gravity.CENTER
            textSize = 26f
            setTextColor(Color.WHITE)
            typeface = Typeface.DEFAULT_BOLD
        }
        val status = TextView(context).apply {
            textSize = 10.5f
            setTextColor(Color.WHITE)
            maxLines = 4
            maxWidth = dp(190)
            setPadding(dp(8), dp(4), dp(8), dp(4))
            background = GradientDrawable().apply {
                setColor(Color.argb(215, 12, 20, 28))
                cornerRadius = dp(8).toFloat()
            }
        }
        layout.addView(circle, LinearLayout.LayoutParams(dp(58), dp(58)))
        layout.addView(status, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.WRAP_CONTENT,
            LinearLayout.LayoutParams.WRAP_CONTENT,
        ).apply { topMargin = dp(4) })

        val lp = WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = prefs.getInt("x", dp(12))
            y = prefs.getInt("y", dp(160))
        }
        attachTouch(circle, lp)
        windowManager.addView(layout, lp)
        root = layout
        button = circle
        statusView = status
        params = lp
        render()
    }

    private fun attachTouch(view: View, lp: WindowManager.LayoutParams) {
        var downX = 0f
        var downY = 0f
        var startX = 0
        var startY = 0
        var moved = false
        var longFired = false
        val longPress = Runnable {
            longFired = true
            onLongPress()
        }
        view.setOnTouchListener { _, event ->
            when (event.action) {
                MotionEvent.ACTION_DOWN -> {
                    downX = event.rawX
                    downY = event.rawY
                    startX = lp.x
                    startY = lp.y
                    moved = false
                    longFired = false
                    handler.postDelayed(longPress, 900)
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = event.rawX - downX
                    val dy = event.rawY - downY
                    if (abs(dx) > dp(8) || abs(dy) > dp(8)) {
                        moved = true
                        handler.removeCallbacks(longPress)
                        lp.x = startX + dx.roundToInt()
                        lp.y = startY + dy.roundToInt()
                        root?.let { windowManager.updateViewLayout(it, lp) }
                    }
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    handler.removeCallbacks(longPress)
                    if (moved) {
                        prefs.edit().putInt("x", lp.x).putInt("y", lp.y).apply()
                    } else if (!longFired && event.action == MotionEvent.ACTION_UP) {
                        onToggle()
                    }
                }
            }
            true
        }
    }

    fun render() = handler.post {
        val circle = button ?: return@post
        val running = AutoBot.running
        circle.text = if (running) "■" else "▶"
        circle.background = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(if (running) Color.rgb(200, 55, 55) else Color.rgb(28, 160, 96))
            setStroke(dp(2), Color.WHITE)
        }
        val summary = AutoBot.summary
        val today = summary["today_line"]?.toString()
        statusView?.text = listOfNotNull(
            if (running) "BOT AKTIF · XAUUSD demo" else "BOT BERHENTI",
            AutoBot.status,
            today,
        ).joinToString("\n")
    }

    fun destroy() = handler.post {
        root?.let { windowManager.removeView(it) }
        root = null
        button = null
        statusView = null
    }
}
