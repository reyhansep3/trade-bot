package com.example.trading_bot

import android.accessibilityservice.AccessibilityService
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import java.util.Locale
import kotlin.math.abs
import kotlin.math.min

class OverlayAccessibilityService : AccessibilityService() {
    data class DraftPlan(val side: String, val type: String, val entry: String,
                         val sl: String, val tp: String, val createdAt: Long)
    private data class Panels(val brokerSymbol: String, val source: String, val digits: Int,
                              val prediction: String, val entry: String, val news: String,
                              val draft: DraftPlan?)
    private data class LiveQuote(val brokerSymbol: String, val source: String, val bid: Double,
                                 val ask: Double, val tickTime: Long)

    companion object {
        private var instance: OverlayAccessibilityService? = null
        private var monitoring = false
        private val signals = mutableMapOf<String, Panels>()
        private val quotes = mutableMapOf<String, LiveQuote>()

        fun setMonitoring(value: Boolean) {
            monitoring = value
            if (!value) {
                quotes.clear()
                signals.clear()
                instance?.pendingDraft = null
                instance?.selectedPosition = null
                instance?.clickedPositionSymbol = null
                instance?.clickedPositionSide = null
            }
            instance?.render()
        }

        fun publishSignal(symbol: String, brokerSymbol: String, source: String, digits: Int,
                          prediction: String, entry: String, news: String,
                          draft: DraftPlan?) {
            signals[symbol.take(6).uppercase()] = Panels(brokerSymbol, source, digits, prediction, entry, news, draft)
            instance?.render()
        }

        fun publishQuote(symbol: String, brokerSymbol: String, source: String, bid: Double,
                         ask: Double, tickTime: Long) {
            quotes[symbol.take(6).uppercase()] = LiveQuote(brokerSymbol, source, bid, ask, tickTime)
            instance?.render()
        }

        fun clearSignals() {
            signals.clear()
            instance?.render()
        }
    }

    private var chartVisible = false
    private var chartSymbol = ""
    private var brokerSymbol = ""
    private var pendingDraft: DraftPlan? = null
    private var pendingBrokerSymbol = ""
    private var clickedPositionSymbol: String? = null
    private var clickedPositionSide: String? = null
    private var positionRequestAt = 0L
    private var selectedPosition: PositionTpEstimate? = null
    private val handler = Handler(Looper.getMainLooper())
    private var overlay: LinearLayout? = null
    private var titleView: TextView? = null
    private var modeView: TextView? = null
    private var bodyView: TextView? = null
    private var hintView: TextView? = null
    private var windowManager: WindowManager? = null
    private var page = 0 // Prediction, Rencana Entry, Berita, Tersembunyi
    private var touchStartX = 0f
    private var touchStartY = 0f
    private val symbolPattern = Regex(
        "(?i)((?:BTCUSD|XAUUSD)[A-Z0-9._-]*)\\s*[▾▼]?\\s*(M1|M5|M15|M30|H1|H4|D1|W1|MN1)"
    )
    private val positionSymbolPattern = Regex("(?i)\\b(?:BTCUSD|XAUUSD)[A-Z0-9._-]*\\b")
    private val positionSidePattern = Regex("(?i)\\b(buy|sell)\\b")

    override fun onServiceConnected() {
        super.onServiceConnected()
        instance = this
        windowManager = getSystemService(WINDOW_SERVICE) as WindowManager
        page = getSharedPreferences("overlay", MODE_PRIVATE).getInt("page", 0).coerceIn(0, 3)
        inspectWindow()
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (event?.packageName?.toString() == packageName) return
        if (pendingDraft != null) fillDraftIfReady()
        if (monitoring && event?.packageName?.toString() == "net.metaquotes.metatrader5") {
            if (event.eventType == AccessibilityEvent.TYPE_VIEW_CLICKED) rememberPositionTap(event)
            if (clickedPositionSymbol != null) inspectSelectedPosition()
        }
        inspectWindow()
    }

    private fun inspectWindow() {
        val root = rootInActiveWindow
        brokerSymbol = if (root?.packageName?.toString() == "net.metaquotes.metatrader5")
            findChartSymbol(root, 0) ?: "" else ""
        chartSymbol = brokerSymbol.take(6).uppercase()
        chartVisible = chartSymbol.isNotEmpty()
        if (chartVisible || root?.packageName?.toString() != "net.metaquotes.metatrader5") {
            selectedPosition = null
            clickedPositionSymbol = null
        }
        render()
    }

    private fun rememberPositionTap(event: AccessibilityEvent) {
        var node = event.source
        val eventText = event.text.mapNotNull { it?.toString() }
        repeat(5) {
            val text = (eventText + (node?.let { collectTexts(it) } ?: emptyList()))
                .joinToString(" ")
            val symbols = positionSymbolPattern.findAll(text)
                .map { it.value.uppercase() }.toSet()
            val sides = positionSidePattern.findAll(text)
                .map { it.value.uppercase() }.toSet()
            if (symbols.size == 1 && sides.size == 1) {
                clickedPositionSymbol = symbols.single()
                clickedPositionSide = sides.single()
                positionRequestAt = System.currentTimeMillis()
                val requestAt = positionRequestAt
                selectedPosition = null
                handler.postDelayed({ inspectSelectedPosition() }, 350)
                handler.postDelayed({
                    if (clickedPositionSymbol != null && positionRequestAt == requestAt) {
                        clickedPositionSymbol = null
                        clickedPositionSide = null
                        toast("Detail posisi MT5 belum terbaca; buka baris posisi di tab Trade.")
                    }
                }, 5_000)
                return
            }
            node = node?.parent
        }
    }

    private fun inspectSelectedPosition() {
        val symbol = clickedPositionSymbol ?: return
        val side = clickedPositionSide ?: return
        val root = rootInActiveWindow ?: return
        if (root.packageName?.toString() != "net.metaquotes.metatrader5") return
        val candidates = mutableListOf<Pair<Int, PositionTpEstimate>>()
        for (node in collectNodes(root)) {
            if (!positionSymbolPattern.containsMatchIn(label(node))) continue
            var parent: AccessibilityNodeInfo? = node
            repeat(5) {
                if (parent == null) return@repeat
                val texts = collectTexts(parent!!)
                val estimate = PositionTpEstimator.parse(texts, symbol)
                if (estimate?.side == side) candidates.add(texts.size to estimate)
                parent = parent?.parent
            }
        }
        val best = candidates.minByOrNull { it.first }?.second ?: return
        selectedPosition = best
        clickedPositionSymbol = null
        clickedPositionSide = null
        render()
        handler.postDelayed({
            if (selectedPosition === best) {
                selectedPosition = null
                render()
            }
        }, 20_000)
    }

    private fun collectTexts(root: AccessibilityNodeInfo): List<String> =
        collectNodes(root).mapNotNull { it.text?.toString()?.trim()?.takeIf(String::isNotEmpty) }

    private fun findChartSymbol(node: AccessibilityNodeInfo?, depth: Int): String? {
        if (node == null || depth > 25) return null
        val match = symbolPattern.find(node.text?.toString() ?: "")
        if (match != null) return match.groupValues[1]
        for (index in 0 until node.childCount) {
            val found = findChartSymbol(node.getChild(index), depth + 1)
            if (found != null) return found
        }
        return null
    }

    private fun changePage(delta: Int) {
        page = (page + delta + 4) % 4
        getSharedPreferences("overlay", MODE_PRIVATE).edit().putInt("page", page).apply()
        render()
    }

    private fun beginDraft() {
        if (signals[chartSymbol]?.source != "mt5") {
            toast("Harga masih dari feed publik; draft MT5 tidak tersedia.")
            return
        }
        val draft = signals[chartSymbol]?.draft
        if (draft == null || System.currentTimeMillis() - draft.createdAt > 45_000L) {
            toast("Sinyal aktif belum tersedia. Tunggu pembaruan prediksi.")
            return
        }
        val root = rootInActiveWindow
        if (root?.packageName?.toString() != "net.metaquotes.metatrader5" ||
            brokerSymbol.isBlank()) {
            toast("Buka chart simbol yang sesuai di MT5.")
            return
        }
        if (!signals[chartSymbol]?.brokerSymbol.equals(brokerSymbol, true)) {
            toast("Simbol feed broker berbeda dari chart MT5.")
            return
        }
        val quote = quotes[chartSymbol]
        if (quote == null || !quote.brokerSymbol.equals(brokerSymbol, true) ||
            System.currentTimeMillis() / 1000 - quote.tickTime > 10) {
            toast("Bid/Ask broker belum segar; tunggu pembaruan MT5.")
            return
        }
        pendingDraft = draft
        pendingBrokerSymbol = brokerSymbol
        val nodes = collectNodes(root)
        val newOrder = nodes.firstOrNull {
            label(it).equals("New order", true) || label(it).equals("Order baru", true)
        }
        if (newOrder != null && clickAncestor(newOrder)) {
            toast("Membuka draft MT5. Periksa sebelum mengirim.")
        } else {
            toast("Buka New order di MT5; draft akan diisi saat formulir muncul.")
        }
        handler.postDelayed({ fillDraftIfReady() }, 400)
        handler.postDelayed({
            if (pendingDraft === draft) {
                pendingDraft = null
                toast("Draft tidak terisi. Periksa formulir MT5 secara manual.")
            }
        }, 20_000)
    }

    private fun fillDraftIfReady() {
        val draft = pendingDraft ?: return
        val root = rootInActiveWindow ?: return
        if (root.packageName?.toString() != "net.metaquotes.metatrader5") return
        val nodes = collectNodes(root)
        // Never fill a form for a different broker symbol or a different order type.
        if (nodes.none { label(it).equals(pendingBrokerSymbol, true) }) return
        val wantedType = "${draft.side.lowercase().replaceFirstChar { it.uppercase() }} Limit"
        if (nodes.none { label(it).equals(wantedType, true) }) {
            val selector = nodes.firstOrNull {
                label(it).matches(Regex("(?i)(Market Execution|Buy Limit|Sell Limit|Buy Stop|Sell Stop)"))
            }
            if (selector != null && clickAncestor(selector)) {
                handler.postDelayed({
                    val choices = rootInActiveWindow?.let { collectNodes(it) } ?: emptyList()
                    choices.firstOrNull { label(it).equals(wantedType, true) }?.let {
                        if (clickAncestor(it)) handler.postDelayed({ fillDraftIfReady() }, 350)
                    }
                }, 250)
            }
            return
        }
        val edits = nodes.filter { it.isEditable }
        val price = edits.singleOrNull { fieldName(it) == "price" }
        val sl = edits.singleOrNull { fieldName(it) == "sl" }
        val tp = edits.singleOrNull { fieldName(it) == "tp" }
        if (price == null || sl == null || tp == null) return
        if (!setText(price, draft.entry) || !setText(sl, draft.sl) ||
            !setText(tp, draft.tp)) return
        pendingDraft = null
        toast("Entry, SL, TP terisi. Periksa simbol, lot, dan harga sebelum menyetujui.")
    }

    private fun collectNodes(root: AccessibilityNodeInfo): List<AccessibilityNodeInfo> {
        val result = mutableListOf<AccessibilityNodeInfo>()
        fun visit(node: AccessibilityNodeInfo, depth: Int) {
            if (depth > 30 || result.size > 400) return
            result.add(node)
            for (i in 0 until node.childCount) node.getChild(i)?.let { visit(it, depth + 1) }
        }
        visit(root, 0)
        return result
    }

    private fun label(node: AccessibilityNodeInfo): String =
        (node.text ?: node.contentDescription ?: node.hintText)?.toString()?.trim() ?: ""

    private fun fieldName(node: AccessibilityNodeInfo): String? {
        val name = listOfNotNull(node.viewIdResourceName, node.hintText?.toString(),
            node.contentDescription?.toString()).joinToString(" ").lowercase()
        fun classify(value: String): String? = when {
            Regex("\\b(stop.?loss|sl)\\b").containsMatchIn(value) -> "sl"
            Regex("\\b(take.?profit|tp)\\b").containsMatchIn(value) -> "tp"
            Regex("\\b(price|entry)\\b").containsMatchIn(value) -> "price"
            else -> null
        }
        classify(name)?.let { return it }
        val parent = node.parent ?: return null
        val siblings = (0 until parent.childCount).mapNotNull { parent.getChild(it) }
        val index = siblings.indexOfFirst { it == node }
        if (index > 0) return classify(label(siblings[index - 1]).lowercase())
        return null
    }

    private fun setText(node: AccessibilityNodeInfo, value: String): Boolean {
        val args = Bundle().apply {
            putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, value)
        }
        return node.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)
    }

    private fun clickAncestor(node: AccessibilityNodeInfo): Boolean {
        var current: AccessibilityNodeInfo? = node
        repeat(4) {
            if (current?.isClickable == true) return current!!.performAction(AccessibilityNodeInfo.ACTION_CLICK)
            current = current?.parent
        }
        return false
    }

    private fun toast(message: String) = Toast.makeText(this, message, Toast.LENGTH_LONG).show()

    private fun render() {
        val manager = windowManager ?: return
        if (!monitoring || (!chartVisible && selectedPosition == null)) {
            overlay?.let { manager.removeView(it) }
            overlay = null
            titleView = null
            modeView = null
            bodyView = null
            hintView = null
            return
        }
        if (overlay == null) {
            val view = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(dp(12), dp(10), dp(12), dp(9))
                background = panelBackground()
                isClickable = true
                setOnTouchListener { _, event ->
                    when (event.actionMasked) {
                        MotionEvent.ACTION_DOWN -> {
                            touchStartX = event.rawX
                            touchStartY = event.rawY
                            true
                        }
                        MotionEvent.ACTION_UP -> {
                            val dx = event.rawX - touchStartX
                            val dy = event.rawY - touchStartY
                            if (selectedPosition != null) {
                                selectedPosition = null
                                render()
                            } else if (abs(dx) > dp(45) && abs(dx) > abs(dy)) {
                                changePage(if (dx < 0) 1 else -1)
                            } else if (abs(dx) < dp(12) && abs(dy) < dp(12) && page <= 1) {
                                beginDraft()
                            }
                            true
                        }
                        else -> true
                    }
                }
            }
            val title = TextView(this).apply {
                setTextColor(Color.rgb(72, 213, 164))
                textSize = 15f
                setTypeface(null, android.graphics.Typeface.BOLD)
            }
            val mode = TextView(this).apply {
                setTextColor(Color.rgb(172, 211, 233))
                textSize = 11f
                setPadding(0, dp(5), 0, 0)
                isClickable = true
                setOnClickListener {
                    SignalService.setScalpingMode(!SignalService.scalpingMode)
                    render()
                }
            }
            val body = TextView(this).apply {
                setTextColor(Color.WHITE)
                textSize = 12.5f
                maxLines = 12
                setPadding(0, dp(6), 0, dp(5))
            }
            val hint = TextView(this).apply {
                setTextColor(Color.rgb(146, 160, 174))
                textSize = 10f
                gravity = Gravity.END
            }
            view.addView(title)
            view.addView(mode)
            view.addView(body)
            view.addView(hint)
            val params = WindowManager.LayoutParams(
                cardWidth(), WindowManager.LayoutParams.WRAP_CONTENT,
                WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                    WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
                PixelFormat.TRANSLUCENT
            )
            params.gravity = Gravity.BOTTOM or Gravity.END
            params.x = dp(12)
            params.y = dp(86)
            manager.addView(view, params)
            overlay = view
            titleView = title
            modeView = mode
            bodyView = body
            hintView = hint
        }
        val received = signals[chartSymbol]
        val symbolMismatch = received?.source == "mt5" && received.brokerSymbol.isNotBlank() &&
            !received.brokerSymbol.equals(brokerSymbol, true)
        val current = if (symbolMismatch) null else received
        val liveQuote = quotes[chartSymbol]?.takeIf {
            (it.source == "public" || it.brokerSymbol.equals(brokerSymbol, true)) &&
                System.currentTimeMillis() / 1000 - it.tickTime in 0..30
        }
        val quoteLine = if (current != null && page <= 1) {
            if (liveQuote != null)
                "${if (liveQuote.source == "public") "Publik" else "MT5"} Bid ${String.format(Locale.US, "%.${current.digits}f", liveQuote.bid)}  " +
                    "Ask ${String.format(Locale.US, "%.${current.digits}f", liveQuote.ask)}\n"
            else "Bid/Ask menunggu data baru\n"
        } else ""
        val position = selectedPosition
        val titles = arrayOf("Prediction", "Rencana Entry", "Berita", "Saran tersembunyi")
        val content = if (position != null) {
            val price = { value: Double -> String.format(Locale.US, "%.2f", value) }
            "${position.side} · Entry ${price(position.entry)} · Sekarang ${price(position.current)}" +
                "\nSL ${price(position.sl)} · TP ${price(position.tp)}" +
                "\nEstimasi dasar TP sebelum SL: ${position.tpFirstPercent}%" +
                "\nModel jarak tanpa tren/waktu; bukan peluang terkalibrasi."
        } else if (symbolMismatch) {
            "Simbol feed ${received?.brokerSymbol} berbeda dari chart $brokerSymbol. Periksa akun dan simbol MT5."
        } else when (page) {
            0 -> current?.prediction ?: "$chartSymbol · memuat prediksi..."
            1 -> current?.entry ?: "$chartSymbol · memuat area entry..."
            2 -> current?.news ?: "Memuat berita..."
            else -> ""
        }
        titleView?.text = if (position != null) "Posisi ${position.symbol}" else titles[page]
        modeView?.text = if (SignalService.scalpingMode)
            "Mode: Scalping (riset) · ketuk untuk Reguler" else
            "Mode: Reguler · ketuk untuk Scalping"
        modeView?.visibility = if (position != null || page == 3) View.GONE else View.VISIBLE
        bodyView?.text = quoteLine + content
        bodyView?.visibility = if (position == null && page == 3) View.GONE else View.VISIBLE
        hintView?.text = if (position != null) "Ketuk untuk tutup · periksa di MT5" else if (page == 3) "Geser untuk tampil" else if (page <= 1)
            (if (current?.source == "mt5") "${page + 1}/3 · ketuk untuk draft MT5 · geser" else "${page + 1}/3 · rencana publik · geser") else "${page + 1}/3 · geser kiri/kanan"
        overlay?.let { view ->
            val params = view.layoutParams as WindowManager.LayoutParams
            val width = if (position == null && page == 3) dp(170) else cardWidth()
            if (params.width != width) {
                params.width = width
                manager.updateViewLayout(view, params)
            }
        }
    }

    private fun cardWidth() = min(dp(320), resources.displayMetrics.widthPixels - dp(24))

    private fun panelBackground() = GradientDrawable().apply {
        setColor(Color.argb(237, 16, 25, 37))
        cornerRadius = dp(12).toFloat()
        setStroke(dp(1), Color.rgb(74, 106, 126))
    }

    private fun dp(value: Int): Int = (value * resources.displayMetrics.density).toInt()

    override fun onInterrupt() {
        chartVisible = false
        render()
    }

    override fun onDestroy() {
        chartVisible = false
        pendingDraft = null
        selectedPosition = null
        render()
        instance = null
        super.onDestroy()
    }
}
