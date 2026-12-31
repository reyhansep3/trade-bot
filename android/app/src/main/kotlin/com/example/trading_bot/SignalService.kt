package com.example.trading_bot

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.widget.Toast
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

/**
 * Foreground service that runs the Dart analysis isolate and shows the
 * floating advice panel. It reads only this app's public feed; it does not
 * read or control any other app.
 */
class SignalService : Service() {
    companion object {
        @Volatile var running = false
            private set
        @Volatile var latestSignal = "Memuat analisis publik..."
            private set
        @Volatile var scalpingMode = false
            private set
        private const val notificationId = 4217
        private const val notificationChannel = "trading_bot_monitor"
    }

    private var flutterEngine: FlutterEngine? = null
    private var isolateStarted = false
    private var overlay: OverlayController? = null
    private var backgroundChannel: MethodChannel? = null
    private var botButton: BotButtonController? = null
    /** Latest public XAUUSD mid, the reference for reading broker prices. */
    private var xauMid = 0.0

    private fun toast(message: String) =
        Toast.makeText(this, message, Toast.LENGTH_LONG).show()

    /** The ▶/■ button on top of MT5. */
    private fun toggleBot() {
        if (AutoBot.running) {
            AutoBot.setRunning(false, "Bot dihentikan · posisi terbuka tetap dijaga SL/TP broker")
            return
        }
        val executor = AutoBot.executor
        if (executor == null) {
            toast("Aktifkan aksesibilitas \"Trading Bot Auto\" dulu (lihat menu Auto Bot di aplikasi).")
            return
        }
        if (!executor.mt5Visible()) {
            toast("Buka MT5 dulu, lalu tekan ▶ di atas MT5.")
            return
        }
        // Checked on every start, so a switch to a real account is caught.
        val demoProblem = executor.checkDemo()
        if (demoProblem != null) {
            AutoBot.status = demoProblem
            AutoBot.notifyChanged()
            toast(demoProblem)
            return
        }
        AutoBot.setRunning(true, "Bot aktif · akun demo terverifikasi · mencari setup")
        backgroundChannel?.invokeMethod("refresh", null)
    }

    private fun dryRunBot() {
        val executor = AutoBot.executor
        when {
            executor == null -> toast("Aktifkan aksesibilitas \"Trading Bot Auto\" dulu.")
            AutoBot.running -> toast("Hentikan bot (■) sebelum uji formulir.")
            xauMid <= 0 -> toast("Harga XAUUSD publik belum ada; tunggu sebentar.")
            !executor.mt5Visible() -> toast("Buka chart XAUUSD di MT5 dulu.")
            else -> {
                toast("Uji formulir: mengisi order BUY tanpa mengirim...")
                executor.dryRun(xauMid)
            }
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun toggleScalping() {
        scalpingMode = !scalpingMode
        latestSignal = if (scalpingMode) "Memuat rencana scalping..."
        else "Memuat rencana reguler..."
        overlay?.clearSignals()
    }

    override fun onCreate() {
        super.onCreate()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(
                NotificationChannel(
                    notificationChannel,
                    "Trading Bot signal monitor",
                    NotificationManager.IMPORTANCE_LOW,
                ),
            )
        }
        val notification = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, notificationChannel)
        } else {
            Notification.Builder(this)
        }.setContentTitle("Trading Bot aktif")
            .setContentText("Analisis publik untuk panel saran mengambang")
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setOngoing(true)
            .build()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(
                notificationId,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
            )
        } else {
            startForeground(notificationId, notification)
        }
        running = true
        // The bot trades the scalping analysis; the advice panel is replaced
        // by the small ▶/■ button so MT5 stays visible.
        scalpingMode = AutoBot.enabled
        latestSignal = "Memuat analisis publik..."
        if (AutoBot.enabled) {
            AutoBot.setRunning(false, "Bot berhenti · tekan ▶ di atas MT5 untuk mulai")
            botButton = BotButtonController(this, ::toggleBot, ::dryRunBot).also { it.show() }
            AutoBot.listener = { botButton?.render() }
        } else {
            overlay = OverlayController(
                this,
                onToggleScalping = ::toggleScalping,
                onRefresh = { backgroundChannel?.invokeMethod("refresh", null) },
                scalping = { scalpingMode },
            ).also { it.setMonitoring(true) }
        }

        val loader = FlutterInjector.instance().flutterLoader()
        loader.startInitialization(applicationContext)
        loader.ensureInitializationComplete(applicationContext, null)
        val engine = FlutterEngine(this)
        flutterEngine = engine
        val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "trading_bot/background")
        backgroundChannel = channel
        channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "quote" -> {
                        val symbol = call.argument<String>("symbol") ?: ""
                        val bid = call.argument<Double>("bid")
                        val ask = call.argument<Double>("ask")
                        val tickTime = (call.argument<Number>("tickTime"))?.toLong() ?: 0L
                        val source = call.argument<String>("source") ?: "public"
                        if (bid != null && ask != null && bid > 0 && ask > bid) {
                            overlay?.publishQuote(symbol, source, bid, ask, tickTime)
                            if (symbol == "XAUUSD") xauMid = (bid + ask) / 2
                        }
                        result.success(null)
                    }
                    "scalpingMode" -> result.success(scalpingMode)
                    "botState" -> result.success(
                        mapOf("enabled" to AutoBot.enabled, "running" to AutoBot.running),
                    )
                    "botAction" -> {
                        val action = call.arguments as? Map<String, Any?> ?: emptyMap()
                        val executor = AutoBot.executor
                        if (executor == null) {
                            AutoBot.result(action["id"]?.toString() ?: "", false, "Aksesibilitas mati")
                        } else {
                            executor.execute(action)
                        }
                        result.success(null)
                    }
                    "botStatus" -> {
                        @Suppress("UNCHECKED_CAST")
                        val summary = call.arguments as? Map<String, Any?> ?: emptyMap()
                        AutoBot.summary = summary
                        if (AutoBot.executor?.busy != true) {
                            AutoBot.status = summary["status"]?.toString() ?: AutoBot.status
                        }
                        AutoBot.notifyChanged()
                        result.success(null)
                    }
                    "botHalt" -> {
                        val reason = call.argument<String>("reason") ?: "Bot dihentikan"
                        AutoBot.setRunning(false, "⛔ $reason")
                        toast("Bot berhenti: $reason")
                        result.success(null)
                    }
                    "signal" -> {
                        handleSignal(call)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        AutoBot.onResult = { id, ok, error, price, skipped ->
            channel.invokeMethod(
                "botResult",
                mapOf("id" to id, "ok" to ok, "error" to error, "price" to price, "skipped" to skipped),
            )
        }
        AutoBot.onPositions = { count -> channel.invokeMethod("botPositions", count) }
    }

    private fun handleSignal(call: io.flutter.plugin.common.MethodCall) {
        val requestedMode = call.argument<String>("analysisMode")
        if (requestedMode != null && (requestedMode == "SCALPING") != scalpingMode) return

        val state = call.argument<String>("state") ?: "ERROR"
        val detail = call.argument<String>("detail") ?: ""
        val symbol = call.argument<String>("symbol") ?: "BTCUSD"
        val digits = (call.argument<Int>("digits") ?: 2).coerceIn(0, 8)
        val bid = call.argument<Double>("bid")
        val ask = call.argument<Double>("ask")
        val quoteLine = if (bid != null && ask != null) {
            "\nPublik Bid " + money(bid, digits) + "  Ask " + money(ask, digits)
        } else {
            ""
        }
        val message = when (state) {
            "BUY", "SELL" -> {
                val entry = call.argument<Double>("entry") ?: 0.0
                val sl = call.argument<Double>("sl") ?: 0.0
                val tp = call.argument<Double>("tp") ?: 0.0
                symbol + " · " + state + " · feed publik" + quoteLine +
                    "\nEntry " + money(entry, digits) +
                    "   SL " + money(sl, digits) + "\nTP " + money(tp, digits) +
                    "\n" + detail
            }
            "HOLD" -> symbol + " · HOLD" + quoteLine + "\n" + detail
            else -> symbol + " · DATA TIDAK SIAP" + quoteLine + "\n" + detail
        }

        val scenario = call.argument<Map<String, Any?>>("prediction")
        // Measured results of earlier advice, as one ready-made line each.
        val track = call.argument<Map<String, Any?>>("track")
        val signalTrack = track?.get("signal")?.toString()?.let { "\n$it" } ?: ""
        val planTrack = track?.get("plan")?.toString()?.let { "\n$it" } ?: ""
        val scenarioState = scenario?.get("state")?.toString() ?: "HOLD"
        val scalp = (scenario?.get("mode") ?: requestedMode) == "SCALPING"
        val modeLabel = if (scalp) "Scalping" else "Reguler"
        val direction = scenario?.get("direction")?.toString() ?: "—"
        val bias = scenario?.get("bias")?.toString() ?: "neutral"
        val regime = scenario?.get("regime")?.toString() ?: "unknown"
        val sidewaysWarning = if (regime == "ranging") {
            "⚠ SIDEWAYS · tren H1/H4 lemah; periksa setup\n"
        } else {
            ""
        }
        val alignment = (scenario?.get("alignment") as? Number)?.toDouble() ?: 0.0
        val reason = scenario?.get("detail")?.toString() ?: detail
        val setupScore = (scenario?.get("setup_score") as? Number)?.toInt()
            ?.takeIf { scenarioState == "BUY" || scenarioState == "SELL" }
        val scoreLine = if (setupScore != null) {
            "\nSkor setup $setupScore/100 · bukan peluang TP"
        } else {
            "\nSkor setup — · tunggu sinyal aktif"
        }
        val predictionText = if (scenario == null) {
            message + scoreLine
        } else {
            sidewaysWarning + "$symbol · " +
                (if (scalp) "SCALPING " else "REGULER ") +
                (if (scenarioState == "HOLD") "PANTAU" else scenarioState) +
                "\nArah pantau $direction · ${if (scalp) "M15/M30" else "MTF"} $bias " +
                String.format(Locale.US, "%.0f", alignment * 100) + "%" +
                scoreLine + "\nRegime $regime\n$reason" +
                (if (scalp) "\nBacktest proxy negatif · mode riset" else "")
        }

        val predictedEntry = (scenario?.get("entry") as? Number)?.toDouble()
        val predictedSl = (scenario?.get("sl") as? Number)?.toDouble()
        val predictedTp = (scenario?.get("tp") as? Number)?.toDouble()
        val rr = (scenario?.get("rr") as? Number)?.toDouble()
        val zoneLow = (scenario?.get("entry_zone_low") as? Number)?.toDouble()
        val zoneHigh = (scenario?.get("entry_zone_high") as? Number)?.toDouble()
        val entryType = scenario?.get("entry_type")?.toString() ?: "MARKET"
        val newsEffect = scenario?.get("news_effect")?.toString()
        val entryBasis = scenario?.get("entry_basis")?.toString()
        val slBasis = scenario?.get("sl_basis")?.toString()
        val tpBasis = scenario?.get("tp_basis")?.toString()
        val planReason = scenario?.get("plan_reason")?.toString()
        val active = scenarioState == "BUY" || scenarioState == "SELL"
        val entryText = if (predictedEntry != null && predictedSl != null &&
            predictedTp != null && rr != null
        ) {
            sidewaysWarning + "$symbol · $modeLabel" +
                (if (setupScore != null) " $setupScore%" else "") +
                " · $direction $entryType\n" +
                (if (active) "✅ AKTIF · syarat terpenuhi" else "⏳ BELUM YAKIN · tunggu konfirmasi") +
                (
                    if (zoneLow != null && zoneHigh != null) {
                        "\nArea ${money(zoneLow, digits)}–${money(zoneHigh, digits)}"
                    } else {
                        ""
                    }
                    ) +
                "\nEntry ${money(predictedEntry, digits)}" +
                "\nSL ${money(predictedSl, digits)}  TP ${money(predictedTp, digits)}" +
                "\nRR 1:${String.format(Locale.US, "%.1f", rr)}" +
                (if (entryBasis != null) "\nEntry: $entryBasis" else "") +
                (if (slBasis != null) "\nSL: $slBasis" else "") +
                (if (tpBasis != null) "\nTP: $tpBasis" else "") +
                (if (newsEffect != null) "\n$newsEffect" else "") +
                (if (!active) "\n$reason" else "") +
                signalTrack +
                "\nHarga publik · ketik SL/TP sendiri di MT5"
        } else {
            sidewaysWarning + "$symbol · $modeLabel\n⏳ BELUM ADA ENTRY YAKIN\n" +
                (planReason ?: reason.ifEmpty { "Data harga/candle belum siap" }) +
                signalTrack +
                "\nSkenario muncul saat data valid"
        }

        // Always-on scenario: structure levels when the chart offers them,
        // otherwise an ATR/EMA pullback plan. Never presented as a signal.
        val plan = scenario?.get("plan") as? Map<*, *>
        fun planNumber(name: String) = (plan?.get(name) as? Number)?.toDouble()
        val planEntry = planNumber("entry")
        val planSl = planNumber("sl")
        val planTp = planNumber("tp")
        val planRr = planNumber("rr")
        val planText = if (planEntry != null && planSl != null &&
            planTp != null && planRr != null
        ) {
            val low = planNumber("entry_zone_low")
            val high = planNumber("entry_zone_high")
            val fromStructure = plan?.get("plan_source") == "STRUCTURE"
            val note = plan?.get("plan_note")?.toString()
            val planScore = (plan?.get("score") as? Number)?.toInt()
            (if (regime == "volatile") "⚠ VOLATILE · SL lebar; kecilkan lot\n" else sidewaysWarning) +
                "$symbol · Rencana $modeLabel" +
                (if (planScore != null) " $planScore%" else "") + " · " +
                "${plan?.get("direction") ?: direction} ${plan?.get("entry_type") ?: "LIMIT"}" +
                (if (low != null && high != null) {
                    "\nArea ${money(low, digits)}–${money(high, digits)}"
                } else {
                    ""
                }) +
                "\nEntry ${money(planEntry, digits)}" +
                "\nSL ${money(planSl, digits)}  TP ${money(planTp, digits)}" +
                "\nRR 1:${String.format(Locale.US, "%.1f", planRr)}" +
                (if (fromStructure) {
                    "\nDasar: zona swing (struktur)"
                } else {
                    "\nDasar: pullback ATR/EMA (cadangan)" +
                        (if (note != null) "\nStruktur: $note" else "")
                }) +
                (plan?.get("news_effect")?.let { "\n$it" } ?: "") +
                "\n⏳ SKENARIO · belum yakin, bukan sinyal" +
                "\nSyarat yakin: " + (planReason ?: reason).ifEmpty { "tunggu konfirmasi" } +
                (if (planScore != null) "\n$planScore% = skor kualitas rencana, bukan peluang TP" else "") +
                planTrack + signalTrack +
                "\nHarga publik · ketik SL/TP sendiri di MT5"
        } else {
            "$symbol · Rencana $modeLabel\n" +
                reason.ifEmpty { "Data harga/candle belum siap" } +
                "\nLevel muncul setelah data valid"
        }

        val bestText = bestSetupText(symbol, digits, call.argument<Map<String, Any?>>("best"))

        val news = call.argument<Map<String, Any?>>("news")
        val newsStatus = news?.get("status")?.toString() ?: "disabled"
        val newsBias = (news?.get("bias") as? Number)?.toDouble() ?: 0.0
        val headlines = (news?.get("headlines") as? List<*>)
            ?.mapNotNull { it as? Map<*, *> }?.take(2) ?: emptyList()
        val newsText = when (newsStatus) {
            "ok" -> {
                val event = news?.get("event")?.toString()
                val header = "Bias ${String.format(Locale.US, "%+.2f", newsBias)}" +
                    (if (news?.get("blackout") == true) " · BLACKOUT" else "") +
                    (if (event != null) "\nEvent USD: $event" else "")
                val items = if (headlines.isEmpty()) {
                    "\nBelum ada judul relevan 24 jam"
                } else {
                    headlines.joinToString("") { item ->
                        val title = item["title"]?.toString()?.take(85) ?: ""
                        val sentiment = item["sentiment"]?.toString() ?: "neutral"
                        val impact = item["impact"]?.toString() ?: "low"
                        val confidence = (item["confidence"] as? Number)?.toDouble() ?: 0.0
                        "\n• $title\n  $sentiment · $impact · " +
                            String.format(Locale.US, "%.0f%%", confidence * 100)
                    }
                }
                header + items
            }
            "disabled" -> "Analisis berita dimatikan"
            else -> "Sumber berita belum tersedia\nAnalisis teknikal tetap berjalan"
        }

        latestSignal = "$symbol · $scenarioState · $reason"
        // One Entry page: the confirmed signal once every strict condition holds,
        // otherwise the always-on scenario with what is still missing.
        val entryPage = if (active && predictedEntry != null) entryText else planText
        overlay?.publishSignal(symbol, digits, predictionText, entryPage, bestText, newsText)
    }

    /** Higher-timeframe confluence area (H1/H4), the same in both modes. */
    private fun bestSetupText(symbol: String, digits: Int, best: Map<String, Any?>?): String {
        if (best == null) return "$symbol · Setup Terbaik\nMenunggu candle H1/H4 cukup"
        fun number(name: String) = (best[name] as? Number)?.toDouble()
        val trend = best["trend"]?.toString() ?: "SIDEWAYS"
        val trendScore = number("trend_score") ?: 0.0
        val trendLine = "Arah besar $trend " +
            String.format(Locale.US, "%+.0f%%", trendScore * 100)
        val trendReasons = (best["trend_reasons"] as? List<*>)
            ?.joinToString(" · ") { it.toString() } ?: ""
        val entry = number("entry")
        val sl = number("sl")
        val tp1 = number("tp1")
        val tp2 = number("tp2")
        val low = number("zone_low")
        val high = number("zone_high")
        if (entry == null || sl == null || tp1 == null || tp2 == null || low == null || high == null) {
            return "$symbol · Setup Terbaik\n$trendLine\n$trendReasons\n" +
                (best["status_text"]?.toString() ?: "Belum ada area")
        }
        val status = best["status"]?.toString() ?: "WAITING"
        val icon = when (status) {
            "CONFIRMED" -> "✅"
            "IN_ZONE" -> "🎯"
            "INVALID" -> "❌"
            else -> "⏳"
        }
        val score = (best["score"] as? Number)?.toInt()
        val confluence = (best["confluence"] as? List<*>)
            ?.joinToString(" + ") { it.toString() } ?: ""
        val rr = number("rr") ?: 0.0
        val rr1 = number("rr1") ?: 0.0
        return "$symbol · Setup Terbaik" + (if (score != null) " $score%" else "") +
            " · ${best["direction"]} LIMIT\n" +
            "$trendLine\n" +
            "Area ${money(low, digits)}–${money(high, digits)}\n" +
            "Konfluensi: $confluence\n" +
            "Entry ${money(entry, digits)}  SL ${money(sl, digits)}\n" +
            "TP1 ${money(tp1, digits)} (1:${String.format(Locale.US, "%.1f", rr1)}) · ${best["tp1_basis"]}\n" +
            "TP2 ${money(tp2, digits)} (1:${String.format(Locale.US, "%.1f", rr)}) · ${best["tp2_basis"]}\n" +
            "$icon ${best["status_text"]}\n" +
            (best["news_effect"]?.let { "$it\n" } ?: "") +
            "Tren: $trendReasons\n" +
            "H1/H4 · skor konfluensi, bukan peluang\nBacktest 2,5 th: belum ada keunggulan"
    }

    private fun money(value: Double, digits: Int) =
        String.format(Locale.US, "%.${digits}f", value)

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (!isolateStarted) {
            isolateStarted = true
            val loader = FlutterInjector.instance().flutterLoader()
            flutterEngine?.dartExecutor?.executeDartEntrypoint(
                DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "backgroundMain"),
            )
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        running = false
        AutoBot.setRunning(false, "Bot berhenti")
        AutoBot.enabled = false
        AutoBot.listener = null
        AutoBot.onResult = null
        AutoBot.onPositions = null
        botButton?.destroy()
        botButton = null
        overlay?.destroy()
        overlay = null
        flutterEngine?.destroy()
        flutterEngine = null
        super.onDestroy()
    }
}
