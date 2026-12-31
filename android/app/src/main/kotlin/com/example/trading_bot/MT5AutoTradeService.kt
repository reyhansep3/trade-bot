package com.example.trading_bot

import android.accessibilityservice.AccessibilityService
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlin.math.abs

/**
 * The bot's hands: operates the MT5 Android app through accessibility
 * actions, only when the user enabled this service and pressed ▶.
 *
 * Every step checks that the screen is what it expects before acting, and
 * any surprise fails the step instead of guessing. Orders are only sent with
 * a stop loss and take profit already filled in and read back, so a position
 * is protected by the broker even if this service dies afterwards.
 *
 * The MT5 labels below were not mapped on a real device yet. Long-press the
 * ▶ button to run a dry test (fills the form, never presses Buy/Sell) and
 * save the screen layout; adjust the patterns from that dump.
 */
class MT5AutoTradeService : AccessibilityService() {
    companion object {
        const val MT5 = "net.metaquotes.metatrader5"
        private const val STEP_DELAY = 450L
        private const val RETRY_DELAY = 500L
        private const val MAX_RETRIES = 14
        private const val MAX_SPREAD = 0.8

        private val newOrderLabel = Regex("(?i)^(new order|order baru|order|\\+)$")
        private val buyButton = Regex("(?i)^(buy by market|buy)$")
        private val sellButton = Regex("(?i)^(sell by market|sell)$")
        private val marketType = Regex("(?i)(market execution|instant execution|eksekusi pasar|eksekusi instan)")
        private val pendingType = Regex("(?i)^(buy|sell) (limit|stop)( limit)?$")
        private val symbolLabel = Regex("(?i)^xauusd[a-z.]*\\b")
        private val success = Regex("(?i)(\\bdone\\b|order placed|\\bfilled\\b|executed|selesai|berhasil)")
        private val failure = Regex(
            "(?i)(error|invalid|rejected|not enough money|no money|market (is )?closed|" +
                "off quotes|requote|trade (is )?disabled|gagal|ditolak|timeout)",
        )
        private val okButton = Regex("(?i)^(ok|done|selesai|tutup)$")
        private val tradeTab = Regex("(?i)^(trade|trading|perdagangan|transaksi)$")
        private val tradeTabMarker = Regex("(?i)^(balance|equity|free margin|saldo|ekuitas|margin bebas):?$")
        private val closeMenu = Regex("(?i)^(close position|close order|tutup posisi|tutup order)$")
        private val closeButton = Regex("(?i)^close (with|#|position|order)|^tutup (dengan|posisi)")
        private val positionRow = Regex("(?i)xauusd[a-z.]*,?\\s*(buy|sell)\\s*0[.,]01\\b")
        private val demoMarker = Regex("(?i)(trial|demo)")
        private val realMarker = Regex("(?i)(\\breal\\b|mt5real|-real)")
        private val number = Regex("^\\d{2,6}([.,]\\d{1,5})?$")
    }

    private val handler = Handler(Looper.getMainLooper())

    /** Values gathered while one action runs. */
    private class Job(
        val id: String,
        val label: String,
        val steps: List<Pair<String, () -> Outcome>>,
        val dryRun: Boolean = false,
    ) {
        var index = 0
        var retries = 0
        var bid: Double? = null
        var ask: Double? = null
    }

    private sealed class Outcome {
        object Next : Outcome()
        object Retry : Outcome()
        data class Fail(val message: String, val skipped: Boolean = false) : Outcome()
    }

    private var job: Job? = null
    private var lastSync = 0L

    override fun onServiceConnected() {
        super.onServiceConnected()
        AutoBot.executor = this
        AutoBot.notifyChanged()
    }

    private var lastGuard = 0L

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (event?.packageName?.toString() != MT5 || !AutoBot.enabled) return
        val now = System.currentTimeMillis()
        if (AutoBot.running && now - lastGuard >= 2_000) {
            lastGuard = now
            // A real account showing up anywhere (e.g. after switching
            // accounts) stops the bot at once.
            val root = mt5Root()
            if (root != null && collectNodes(root).any { realMarker.containsMatchIn(label(it)) }) {
                AutoBot.setRunning(false, "Akun REAL terlihat di MT5 · bot berhenti")
                return
            }
        }
        if (job != null) return
        if (now - lastSync < 10_000) return
        lastSync = now
        val root = mt5Root() ?: return
        val nodes = collectNodes(root)
        // Positions can only be counted while the Trade tab is on screen.
        if (nodes.none { tradeTabMarker.matches(label(it)) }) return
        AutoBot.onPositions?.invoke(positionRows(nodes, null).size)
    }

    override fun onInterrupt() {}

    override fun onDestroy() {
        if (AutoBot.executor === this) AutoBot.executor = null
        job?.let { finish(it, false, "Aksesibilitas dimatikan") }
        AutoBot.notifyChanged()
        super.onDestroy()
    }

    // ---------------------------------------------------------------- checks

    fun mt5Visible(): Boolean = mt5Root() != null

    val busy: Boolean get() = job != null

    /**
     * Looks for the account's server name on the current MT5 screen (side
     * menu or Accounts page). Exness demo servers are named "...Trial...",
     * real ones "...Real...". Anything ambiguous is refused.
     */
    fun checkDemo(): String? {
        val root = mt5Root() ?: return "Buka MT5 dulu"
        val texts = collectNodes(root).map(::label).filter { it.isNotEmpty() }
        val joined = texts.joinToString("\n")
        val demo = demoMarker.containsMatchIn(joined)
        val real = realMarker.containsMatchIn(joined)
        return when {
            demo && !real -> {
                AutoBot.demoVerifiedAt = System.currentTimeMillis()
                null
            }
            real -> "Akun REAL terlihat di layar. Bot hanya boleh di akun demo."
            else -> "Buka menu ☰ MT5 (nama server akun terlihat, mis. Exness-MT5Trial), lalu tekan ▶ lagi."
        }
    }

    // --------------------------------------------------------------- actions

    /** Entry point for one Dart decision. */
    fun execute(action: Map<String, Any?>) {
        val id = action["id"]?.toString() ?: return
        if (job != null) {
            AutoBot.result(id, false, "Aksi lain masih berjalan", skipped = true)
            return
        }
        if (mt5Root() == null) {
            AutoBot.result(id, false, "MT5 tidak tampil di layar", skipped = true)
            return
        }
        val side = action["side"]?.toString() ?: return
        when (action["type"]) {
            "open" -> {
                val sl = (action["slDistance"] as? Number)?.toDouble() ?: return
                val tp = (action["tpDistance"] as? Number)?.toDouble() ?: return
                val lot = (action["lot"] as? Number)?.toDouble() ?: return
                val ref = (action["refPrice"] as? Number)?.toDouble() ?: return
                start(openJob(id, side, lot, sl, tp, ref, dryRun = false))
            }
            "close" -> start(closeJob(id, side))
        }
    }

    /** Fills a BUY form with tiny levels and backs out without sending. */
    fun dryRun(refPrice: Double) {
        if (job != null) return
        start(openJob("dry-run", "BUY", 0.01, 2.0, 2.0, refPrice, dryRun = true))
    }

    private fun openJob(
        id: String,
        side: String,
        lot: Double,
        slDistance: Double,
        tpDistance: Double,
        refPrice: Double,
        dryRun: Boolean,
    ): Job {
        lateinit var self: Job
        val buy = side == "BUY"
        val steps = mutableListOf<Pair<String, () -> Outcome>>()
        steps += "buka formulir order" to {
            val nodes = nodesOrNull()
            when {
                nodes == null -> Outcome.Fail("MT5 tidak tampil di layar", skipped = true)
                nodes.any { buyButton.matches(label(it)) } && nodes.any { sellButton.matches(label(it)) } ->
                    Outcome.Next
                self.retries == 0 -> {
                    val target = nodes.firstOrNull { newOrderLabel.matches(label(it)) }
                    if (target == null) {
                        Outcome.Fail("Tombol New order tidak ditemukan. Buka chart XAUUSD di MT5.", skipped = true)
                    } else {
                        clickAncestor(target)
                        Outcome.Retry
                    }
                }
                else -> Outcome.Retry
            }
        }
        steps += "cek simbol & tipe" to check@{
            val nodes = nodesOrNull() ?: return@check Outcome.Fail("Formulir order hilang")
            val labels = nodes.map(::label)
            if (labels.none { symbolLabel.containsMatchIn(it) }) {
                return@check Outcome.Fail("Simbol formulir bukan XAUUSD. Buka chart XAUUSD dulu.", skipped = true)
            }
            if (labels.any { pendingType.matches(it) } && labels.none { marketType.containsMatchIn(it) }) {
                return@check Outcome.Fail("Tipe order bukan Market Execution", skipped = true)
            }
            if (labels.none { marketType.containsMatchIn(it) }) return@check Outcome.Retry
            Outcome.Next
        }
        steps += "baca bid/ask broker" to read@{
            val nodes = nodesOrNull() ?: return@read Outcome.Fail("Formulir order hilang")
            val prices = readPrices(nodes, refPrice) ?: return@read Outcome.Retry
            self.bid = prices.first
            self.ask = prices.second
            Outcome.Next
        }
        steps += "isi lot" to lot@{
            val nodes = nodesOrNull() ?: return@lot Outcome.Fail("Formulir order hilang")
            val field = nodes.filter { it.isEditable }.singleOrNull { fieldName(it) == "volume" }
                ?: return@lot Outcome.Fail("Kolom volume tidak ditemukan")
            if (setAndVerify(field, format(lot))) Outcome.Next else Outcome.Fail("Volume tidak bisa diisi")
        }
        steps += "isi SL & TP" to levels@{
            val nodes = nodesOrNull() ?: return@levels Outcome.Fail("Formulir order hilang")
            val edits = nodes.filter { it.isEditable }
            val slField = edits.singleOrNull { fieldName(it) == "sl" }
            val tpField = edits.singleOrNull { fieldName(it) == "tp" }
            if (slField == null || tpField == null) {
                return@levels Outcome.Fail("Kolom SL/TP tidak ditemukan; order tidak dikirim")
            }
            val fill = if (buy) self.ask!! else self.bid!!
            val sl = if (buy) fill - slDistance else fill + slDistance
            val tp = if (buy) fill + tpDistance else fill - tpDistance
            if (!setAndVerify(slField, format(sl)) || !setAndVerify(tpField, format(tp))) {
                return@levels Outcome.Fail("SL/TP tidak terbaca kembali; order tidak dikirim")
            }
            Outcome.Next
        }
        if (dryRun) {
            steps += "selesai uji (tidak dikirim)" to {
                dump("dry-run")
                performGlobalAction(GLOBAL_ACTION_BACK)
                Outcome.Next
            }
        } else {
            steps += "kirim ${side.lowercase()}" to send@{
                val nodes = nodesOrNull() ?: return@send Outcome.Fail("Formulir order hilang")
                // Last look before the irreversible tap.
                if (nodes.none { symbolLabel.containsMatchIn(label(it)) }) {
                    return@send Outcome.Fail("Simbol berubah; order dibatalkan")
                }
                val button = nodes.firstOrNull { (if (buy) buyButton else sellButton).matches(label(it)) }
                    ?: return@send Outcome.Fail("Tombol ${side.lowercase()} tidak ditemukan")
                if (!clickAncestor(button)) return@send Outcome.Fail("Tombol ${side.lowercase()} tidak bisa ditekan")
                Outcome.Next
            }
            steps += "tunggu hasil" to result@{
                val nodes = nodesOrNull() ?: return@result Outcome.Retry
                val labels = nodes.map(::label)
                labels.firstOrNull { failure.containsMatchIn(it) }?.let {
                    dump("order-error")
                    return@result Outcome.Fail("MT5: $it")
                }
                if (labels.none { success.containsMatchIn(it) }) return@result Outcome.Retry
                nodes.firstOrNull { okButton.matches(label(it)) }?.let { clickAncestor(it) }
                Outcome.Next
            }
        }
        self = Job(id, if (dryRun) "Uji formulir" else "Buka $side", steps, dryRun)
        return self
    }

    private fun closeJob(id: String, side: String): Job {
        lateinit var self: Job
        val steps = mutableListOf<Pair<String, () -> Outcome>>()
        steps += "buka tab Trade" to {
            val nodes = nodesOrNull()
            when {
                nodes == null -> Outcome.Fail("MT5 tidak tampil di layar", skipped = true)
                nodes.any { tradeTabMarker.matches(label(it)) } -> Outcome.Next
                self.retries == 0 -> {
                    val tab = nodes.firstOrNull { tradeTab.matches(label(it)) }
                    if (tab == null) Outcome.Fail("Tab Trade MT5 tidak ditemukan", skipped = true)
                    else {
                        clickAncestor(tab)
                        Outcome.Retry
                    }
                }
                else -> Outcome.Retry
            }
        }
        steps += "pilih posisi bot" to pick@{
            val nodes = nodesOrNull() ?: return@pick Outcome.Fail("Tab Trade hilang")
            val rows = positionRows(nodes, side)
            when (rows.size) {
                0 -> Outcome.Fail("Posisi XAUUSD $side 0.01 tidak ada (mungkin sudah kena SL/TP)")
                1 -> if (rows[0].performAction(AccessibilityNodeInfo.ACTION_LONG_CLICK)) Outcome.Next
                    else Outcome.Fail("Posisi tidak bisa ditekan lama")
                else -> Outcome.Fail("Ada ${rows.size} posisi XAUUSD $side 0.01; bot tidak menebak mana miliknya")
            }
        }
        steps += "menu tutup posisi" to menu@{
            val nodes = nodesOrNull() ?: return@menu Outcome.Retry
            val item = nodes.firstOrNull { closeMenu.matches(label(it)) } ?: return@menu Outcome.Retry
            if (clickAncestor(item)) Outcome.Next else Outcome.Fail("Menu tutup tidak bisa ditekan")
        }
        steps += "konfirmasi tutup" to confirm@{
            val nodes = nodesOrNull() ?: return@confirm Outcome.Retry
            val button = nodes.firstOrNull { closeButton.containsMatchIn(label(it)) } ?: return@confirm Outcome.Retry
            if (clickAncestor(button)) Outcome.Next else Outcome.Fail("Tombol Close tidak bisa ditekan")
        }
        steps += "tunggu hasil" to result@{
            val nodes = nodesOrNull() ?: return@result Outcome.Retry
            val labels = nodes.map(::label)
            labels.firstOrNull { failure.containsMatchIn(it) }?.let {
                dump("close-error")
                return@result Outcome.Fail("MT5: $it")
            }
            val done = labels.any { success.containsMatchIn(it) } ||
                (nodes.any { tradeTabMarker.matches(label(it)) } && positionRows(nodes, side).isEmpty())
            if (!done) return@result Outcome.Retry
            nodes.firstOrNull { okButton.matches(label(it)) }?.let { clickAncestor(it) }
            Outcome.Next
        }
        self = Job(id, "Tutup $side", steps)
        return self
    }

    // ---------------------------------------------------------------- runner

    private fun start(next: Job) {
        job = next
        AutoBot.status = "${next.label}: ${next.steps[0].first}..."
        AutoBot.notifyChanged()
        handler.post { step(next) }
    }

    private fun step(current: Job) {
        if (job !== current) return
        val (name, run) = current.steps[current.index]
        val outcome = try {
            run()
        } catch (error: Exception) {
            Outcome.Fail("$name: ${error.message}")
        }
        when (outcome) {
            Outcome.Next -> {
                current.index++
                current.retries = 0
                if (current.index >= current.steps.size) {
                    val price = if (current.label.startsWith("Buka BUY")) current.ask else current.bid
                    finish(current, true, null, price)
                } else {
                    AutoBot.status = "${current.label}: ${current.steps[current.index].first}..."
                    AutoBot.notifyChanged()
                    handler.postDelayed({ step(current) }, STEP_DELAY)
                }
            }
            Outcome.Retry -> {
                current.retries++
                if (current.retries > MAX_RETRIES) {
                    dump("timeout")
                    finish(current, false, "Waktu habis di langkah '$name'")
                } else {
                    handler.postDelayed({ step(current) }, RETRY_DELAY)
                }
            }
            is Outcome.Fail -> finish(current, false, outcome.message, skipped = outcome.skipped)
        }
    }

    private fun finish(done: Job, ok: Boolean, error: String?, price: Double? = null, skipped: Boolean = false) {
        if (job !== done) return
        job = null
        if (done.dryRun) {
            AutoBot.status = if (ok) {
                "Uji OK: formulir terisi (bid ${done.bid}, ask ${done.ask}), tidak dikirim"
            } else {
                "Uji gagal: $error"
            }
            AutoBot.notifyChanged()
            return
        }
        AutoBot.result(done.id, ok, error, price, skipped)
    }

    // ----------------------------------------------------------- screen work

    private fun mt5Root(): AccessibilityNodeInfo? {
        rootInActiveWindow?.takeIf { it.packageName?.toString() == MT5 }?.let { return it }
        return windows.firstNotNullOfOrNull { window ->
            window.root?.takeIf { it.packageName?.toString() == MT5 }
        }
    }

    private fun nodesOrNull(): List<AccessibilityNodeInfo>? = mt5Root()?.let(::collectNodes)

    private fun collectNodes(root: AccessibilityNodeInfo): List<AccessibilityNodeInfo> {
        val result = mutableListOf<AccessibilityNodeInfo>()
        fun visit(node: AccessibilityNodeInfo, depth: Int) {
            if (depth > 35 || result.size > 600) return
            result.add(node)
            for (i in 0 until node.childCount) node.getChild(i)?.let { visit(it, depth + 1) }
        }
        visit(root, 0)
        return result
    }

    private fun label(node: AccessibilityNodeInfo): String =
        (node.text ?: node.contentDescription)?.toString()?.trim() ?: ""

    private fun fieldName(node: AccessibilityNodeInfo): String? {
        fun classify(value: String): String? = when {
            Regex("(?i)\\b(stop.?loss|sl)\\b").containsMatchIn(value) -> "sl"
            Regex("(?i)\\b(take.?profit|tp)\\b").containsMatchIn(value) -> "tp"
            Regex("(?i)\\b(volume|lot|lots|vol)\\b").containsMatchIn(value) -> "volume"
            else -> null
        }
        val own = listOfNotNull(
            node.viewIdResourceName?.substringAfterLast('/')?.replace('_', ' '),
            node.hintText?.toString(),
            node.contentDescription?.toString(),
        ).joinToString(" ")
        classify(own)?.let { return it }
        // A label just before the field in the same row.
        val parent = node.parent ?: return null
        val siblings = (0 until parent.childCount).mapNotNull { parent.getChild(it) }
        val index = siblings.indexOfFirst { it == node }
        if (index > 0) classify(label(siblings[index - 1]))?.let { return it }
        return classify(label(parent))
    }

    /**
     * Broker bid/ask from the order form. Prices may be drawn in pieces
     * (big digits + small digits), so each node's children are also joined.
     * Only a pair near the public price with a sane spread is accepted.
     */
    private fun readPrices(nodes: List<AccessibilityNodeInfo>, ref: Double): Pair<Double, Double>? {
        val values = mutableSetOf<Double>()
        fun consider(text: String) {
            val clean = text.replace(" ", "").replace(',', '.')
            if (!number.matches(clean)) return
            val value = clean.toDoubleOrNull() ?: return
            if (abs(value - ref) / ref <= 0.02) values.add(value)
        }
        for (node in nodes) {
            if (node.isEditable) continue
            consider(label(node))
            if (node.childCount in 2..4) {
                consider((0 until node.childCount).joinToString("") { i ->
                    node.getChild(i)?.let(::label) ?: ""
                })
            }
        }
        val sorted = values.sorted()
        if (sorted.size != 2) return null
        val (bid, ask) = sorted[0] to sorted[1]
        return if (ask - bid in 0.0..MAX_SPREAD) bid to ask else null
    }

    private fun positionRows(nodes: List<AccessibilityNodeInfo>, side: String?): List<AccessibilityNodeInfo> {
        val rows = linkedSetOf<AccessibilityNodeInfo>()
        for (node in nodes) {
            if (!label(node).contains("XAUUSD", ignoreCase = true)) continue
            var current: AccessibilityNodeInfo? = node
            repeat(4) {
                val candidate = current ?: return@repeat
                val text = collectNodes(candidate).joinToString(" ") { label(it) }
                val match = positionRow.find(text)
                if (match != null && (candidate.isClickable || candidate.isLongClickable)) {
                    if (side == null || match.groupValues[1].equals(side, true)) rows.add(candidate)
                    return@repeat
                }
                current = candidate.parent
            }
        }
        return rows.toList()
    }

    private fun setAndVerify(node: AccessibilityNodeInfo, value: String): Boolean {
        val args = Bundle().apply {
            putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, value)
        }
        if (!node.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)) return false
        node.refresh()
        val read = node.text?.toString()?.replace(',', '.')?.toDoubleOrNull() ?: return false
        return abs(read - value.toDouble()) < 1e-6
    }

    private fun clickAncestor(node: AccessibilityNodeInfo): Boolean {
        var current: AccessibilityNodeInfo? = node
        repeat(4) {
            if (current?.isClickable == true) return current!!.performAction(AccessibilityNodeInfo.ACTION_CLICK)
            current = current?.parent
        }
        return false
    }

    private fun format(value: Double) = String.format(Locale.US, "%.2f", value)

    /**
     * Writes the current MT5 screen layout to a text file the app can show,
     * so the label patterns above can be fixed from a real device.
     */
    fun dump(tag: String = "manual"): String? {
        val root = mt5Root() ?: return null
        val builder = StringBuilder()
        fun visit(node: AccessibilityNodeInfo, depth: Int) {
            if (depth > 35) return
            builder.append("  ".repeat(depth))
                .append(node.className?.toString()?.substringAfterLast('.') ?: "?")
            node.viewIdResourceName?.let { builder.append(" id=").append(it.substringAfterLast('/')) }
            node.text?.let { builder.append(" text=\"").append(it).append('"') }
            node.contentDescription?.let { builder.append(" desc=\"").append(it).append('"') }
            node.hintText?.let { builder.append(" hint=\"").append(it).append('"') }
            if (node.isEditable) builder.append(" [edit]")
            if (node.isClickable) builder.append(" [click]")
            if (node.isLongClickable) builder.append(" [long]")
            builder.append('\n')
            for (i in 0 until node.childCount) node.getChild(i)?.let { visit(it, depth + 1) }
        }
        visit(root, 0)
        val folder = File(filesDir, "mt5_screens").apply { mkdirs() }
        // Keep the newest 20 dumps.
        folder.listFiles()?.sortedBy { it.name }?.dropLast(19)?.forEach { it.delete() }
        val stamp = SimpleDateFormat("yyyyMMdd-HHmmss", Locale.US).format(Date())
        val file = File(folder, "$stamp-$tag.txt")
        file.writeText(builder.toString())
        return file.absolutePath
    }
}
