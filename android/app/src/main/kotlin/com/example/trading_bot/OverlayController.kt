package com.example.trading_bot

import android.content.Context
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.widget.LinearLayout
import android.widget.TextView
import java.util.Locale
import kotlin.math.abs
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * A floating panel drawn with the ordinary "display over other apps" permission
 * (SYSTEM_ALERT_WINDOW / TYPE_APPLICATION_OVERLAY). It only shows advice this
 * app computed from the public feed; it never reads or touches another app, so
 * it does not need an accessibility service.
 *
 * The user picks the symbol (there is no way to know which chart another app
 * shows without reading its screen, and we deliberately do not).
 */
class OverlayController(
    private val context: Context,
    private val onToggleScalping: () -> Unit,
    private val onRefresh: () -> Unit,
    private val scalping: () -> Boolean,
) {
    private data class Panels(
        val digits: Int,
        val prediction: String,
        val plan: String,
        val confirmed: String,
        val best: String,
        val news: String,
    )

    private data class LiveQuote(
        val source: String,
        val bid: Double,
        val ask: Double,
        val tickTime: Long,
    )

    private val handler = Handler(Looper.getMainLooper())
    private val windowManager =
        context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
    private val prefs = context.getSharedPreferences("overlay", Context.MODE_PRIVATE)

    /** Index of the collapsed page; the pages before it carry content. */
    private val HIDDEN = 5

    private val symbols = listOf("BTCUSD", "XAUUSD")
    private val signals = mutableMapOf<String, Panels>()
    private val quotes = mutableMapOf<String, LiveQuote>()
    private var monitoring = false
    private var selected = prefs.getString("symbol", "BTCUSD") ?: "BTCUSD"
    private var page = prefs.getInt("page", 0).coerceIn(0, HIDDEN)

    private var overlay: LinearLayout? = null
    private var refreshView: TextView? = null
    /** Set while a user-requested refresh waits for fresh data. */
    private var refreshing = false
    private var lastRefreshAt = 0L
    private var titleView: TextView? = null
    private var modeView: TextView? = null
    private var bodyView: TextView? = null
    private var hintView: TextView? = null

    private var downX = 0f
    private var downY = 0f
    private var startParamX = 0
    private var startParamY = 0
    private var dragging = false

    /** Whether the user has granted "display over other apps". */
    fun canDraw(): Boolean = Settings.canDrawOverlays(context)

    fun setMonitoring(value: Boolean) = onMain {
        monitoring = value
        if (!value) {
            signals.clear()
            quotes.clear()
        }
        render()
    }

    fun publishQuote(
        symbol: String,
        source: String,
        bid: Double,
        ask: Double,
        tickTime: Long,
    ) = onMain {
        quotes[key(symbol)] = LiveQuote(source, bid, ask, tickTime)
        render()
    }

    fun publishSignal(
        symbol: String,
        digits: Int,
        prediction: String,
        plan: String,
        confirmed: String,
        best: String,
        news: String,
    ) = onMain {
        signals[key(symbol)] = Panels(digits, prediction, plan, confirmed, best, news)
        if (key(symbol) == selected) refreshing = false
        render()
    }

    fun clearSignals() = onMain {
        signals.clear()
        render()
    }

    fun destroy() = onMain {
        monitoring = false
        removeOverlay()
    }

    private fun onMain(block: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) block()
        else handler.post(block)
    }

    private fun key(symbol: String) = symbol.take(6).uppercase()

    private fun cycleSymbol() {
        selected = symbols[(symbols.indexOf(selected).coerceAtLeast(0) + 1) % symbols.size]
        prefs.edit().putString("symbol", selected).apply()
        render()
    }

    private fun requestRefresh() {
        val now = System.currentTimeMillis()
        // A short cooldown keeps repeated taps from hammering the public feed.
        if (refreshing || now - lastRefreshAt < 5_000) return
        lastRefreshAt = now
        refreshing = true
        render()
        onRefresh()
        // Never leave the button stuck if the feed does not answer.
        handler.postDelayed({
            if (refreshing) {
                refreshing = false
                render()
            }
        }, 20_000)
    }

    private fun changePage(delta: Int) {
        page = (page + delta + HIDDEN + 1) % (HIDDEN + 1)
        prefs.edit().putInt("page", page).apply()
        render()
    }

    private fun removeOverlay() {
        overlay?.let { runCatching { windowManager.removeView(it) } }
        overlay = null
        refreshView = null
        titleView = null
        modeView = null
        bodyView = null
        hintView = null
    }

    private fun render() {
        if (!monitoring || !canDraw()) {
            removeOverlay()
            return
        }
        if (overlay == null) createOverlay()

        val titles = arrayOf("Prediction", "Rencana Entry", "Entry Yakin", "Setup Terbaik", "Berita", "Saran tersembunyi")
        val data = signals[selected]
        val quote = quotes[selected]?.takeIf {
            System.currentTimeMillis() / 1000 - it.tickTime in 0..120
        }
        val digits = data?.digits ?: 2
        val quoteLine = if (data != null && page <= 3) {
            if (quote != null) {
                "Publik Bid ${money(quote.bid, digits)}  Ask ${money(quote.ask, digits)}\n"
            } else {
                "Bid/Ask menunggu data baru\n"
            }
        } else {
            ""
        }
        val content = when (page) {
            0 -> data?.prediction ?: "$selected · memuat prediksi..."
            1 -> data?.plan ?: "$selected · memuat rencana entry..."
            2 -> data?.confirmed ?: "$selected · memuat entry yakin..."
            3 -> data?.best ?: "$selected · memuat setup terbaik..."
            4 -> data?.news ?: "Memuat berita..."
            else -> ""
        }

        titleView?.text = "$selected · ${titles[page]}"
        refreshView?.text = if (refreshing) "⟳ Memuat ulang..." else "⟳ Refresh"
        refreshView?.alpha = if (refreshing) 0.55f else 1f
        refreshView?.visibility = if (page == HIDDEN) View.GONE else View.VISIBLE
        modeView?.text = if (scalping()) {
            "Mode: Scalping (riset) · ketuk untuk Reguler"
        } else {
            "Mode: Reguler · ketuk untuk Scalping"
        }
        modeView?.visibility = if (page == HIDDEN) View.GONE else View.VISIBLE
        bodyView?.text = quoteLine + content
        bodyView?.visibility = if (page == HIDDEN) View.GONE else View.VISIBLE
        hintView?.text = when (page) {
            HIDDEN -> "Ketuk judul: ganti simbol · geser: tampil"
            else -> "${page + 1}/$HIDDEN · geser kiri/kanan · ketuk judul: ganti simbol"
        }

        overlay?.let { view ->
            val params = view.layoutParams as WindowManager.LayoutParams
            val width = if (page == HIDDEN) dp(190) else cardWidth()
            if (params.width != width) {
                params.width = width
                runCatching { windowManager.updateViewLayout(view, params) }
            }
        }
    }

    private fun createOverlay() {
        val panelTouch = View.OnTouchListener { _, event ->
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    downX = event.rawX
                    downY = event.rawY
                    val params = overlay?.layoutParams as? WindowManager.LayoutParams
                    startParamX = params?.x ?: 0
                    startParamY = params?.y ?: 0
                    dragging = false
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = event.rawX - downX
                    val dy = event.rawY - downY
                    if (!dragging && abs(dy) > dp(16) && abs(dy) > abs(dx)) dragging = true
                    if (dragging) moveTo(startParamX + dx.roundToInt(), startParamY + dy.roundToInt())
                    true
                }
                MotionEvent.ACTION_UP -> {
                    val dx = event.rawX - downX
                    val dy = event.rawY - downY
                    if (!dragging && abs(dx) > dp(45) && abs(dx) > abs(dy)) {
                        changePage(if (dx < 0) 1 else -1)
                    }
                    true
                }
                else -> true
            }
        }
        val view = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(12), dp(10), dp(12), dp(9))
            background = panelBackground()
            isClickable = true
            setOnTouchListener(panelTouch)
        }
        val refresh = TextView(context).apply {
            setTextColor(Color.rgb(16, 25, 37))
            textSize = 11f
            setTypeface(null, Typeface.BOLD)
            setPadding(dp(10), dp(4), dp(10), dp(4))
            background = GradientDrawable().apply {
                setColor(Color.rgb(72, 213, 164))
                cornerRadius = dp(10).toFloat()
            }
            isClickable = true
            setOnClickListener { requestRefresh() }
        }
        val refreshRow = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.END
            setPadding(0, 0, 0, dp(6))
            addView(refresh)
        }
        val title = TextView(context).apply {
            setTextColor(Color.rgb(72, 213, 164))
            textSize = 15f
            setTypeface(null, Typeface.BOLD)
            isClickable = true
            setOnClickListener { cycleSymbol() }
        }
        val mode = TextView(context).apply {
            setTextColor(Color.rgb(172, 211, 233))
            textSize = 11f
            setPadding(0, dp(5), 0, 0)
            isClickable = true
            setOnClickListener { onToggleScalping() }
        }
        val body = TextView(context).apply {
            setTextColor(Color.WHITE)
            textSize = 12.5f
            maxLines = 20
            setPadding(0, dp(6), 0, dp(5))
            isClickable = true
            setOnTouchListener(panelTouch)
        }
        val hint = TextView(context).apply {
            setTextColor(Color.rgb(146, 160, 174))
            textSize = 10f
            gravity = Gravity.END
            isClickable = true
            setOnTouchListener(panelTouch)
        }
        view.addView(refreshRow)
        view.addView(title)
        view.addView(mode)
        view.addView(body)
        view.addView(hint)

        val params = WindowManager.LayoutParams(
            cardWidth(),
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT,
        )
        params.gravity = Gravity.TOP or Gravity.START
        val metrics = context.resources.displayMetrics
        params.x = (metrics.widthPixels - cardWidth() - dp(12)).coerceAtLeast(0)
        params.y = (metrics.heightPixels * 0.55f).roundToInt()
        runCatching { windowManager.addView(view, params) }

        overlay = view
        refreshView = refresh
        titleView = title
        modeView = mode
        bodyView = body
        hintView = hint
    }

    private fun moveTo(x: Int, y: Int) {
        val view = overlay ?: return
        val params = view.layoutParams as WindowManager.LayoutParams
        val metrics = context.resources.displayMetrics
        params.x = x.coerceIn(0, (metrics.widthPixels - params.width).coerceAtLeast(0))
        params.y = y.coerceIn(0, (metrics.heightPixels - dp(80)).coerceAtLeast(0))
        runCatching { windowManager.updateViewLayout(view, params) }
    }

    private fun money(value: Double, digits: Int) =
        String.format(Locale.US, "%.${digits}f", value)

    private fun cardWidth() =
        min(dp(320), context.resources.displayMetrics.widthPixels - dp(24))

    private fun panelBackground() = GradientDrawable().apply {
        setColor(Color.argb(237, 16, 25, 37))
        cornerRadius = dp(12).toFloat()
        setStroke(dp(1), Color.rgb(74, 106, 126))
    }

    private fun dp(value: Int): Int =
        (value * context.resources.displayMetrics.density).toInt()
}
