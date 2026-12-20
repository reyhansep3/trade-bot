package com.example.trading_bot

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

class SignalService : Service() {
    companion object {
        @Volatile var running = false
            private set
        @Volatile var latestSignal = "Memuat data publik..."
            private set
        private const val notificationId = 4217
        private const val notificationChannel = "trading_bot_monitor"
    }

    private var flutterEngine: FlutterEngine? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(NotificationChannel(
                notificationChannel, "Trading Bot signal monitor",
                NotificationManager.IMPORTANCE_LOW
            ))
        }
        val notification = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, notificationChannel)
        } else {
            Notification.Builder(this)
        }.setContentTitle("Trading Bot aktif")
            .setContentText("Memantau data publik untuk overlay MT5")
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setOngoing(true)
            .build()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(notificationId, notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(notificationId, notification)
        }
        running = true
        latestSignal = "Memuat data publik..."
        OverlayAccessibilityService.setMonitoring(true)

        val loader = FlutterInjector.instance().flutterLoader()
        loader.startInitialization(applicationContext)
        loader.ensureInitializationComplete(applicationContext, null)
        val engine = FlutterEngine(this)
        flutterEngine = engine
        MethodChannel(engine.dartExecutor.binaryMessenger, "trading_bot/background")
            .setMethodCallHandler { call, result ->
                if (call.method != "signal") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val state = call.argument<String>("state") ?: "ERROR"
                val detail = call.argument<String>("detail") ?: ""
                val symbol = call.argument<String>("symbol") ?: "BTCUSD"
                val digits = (call.argument<Int>("digits") ?: 2).coerceIn(0, 8)
                val bid = call.argument<Double>("bid")
                val ask = call.argument<Double>("ask")
                val quoteLine = if (bid != null && ask != null)
                    "\nBid " + money(bid, digits) + "  Ask " + money(ask, digits) else ""
                val message = if (state == "BUY" || state == "SELL") {
                    val entry = call.argument<Double>("entry") ?: 0.0
                    val sl = call.argument<Double>("sl") ?: 0.0
                    val tp = call.argument<Double>("tp") ?: 0.0
                    symbol + " · " + state + " · feed publik" + quoteLine + "\nEntry " + money(entry, digits) +
                        "   SL " + money(sl, digits) + "\nTP " + money(tp, digits) + "\n" + detail
                } else if (state == "HOLD") {
                    symbol + " · HOLD" + quoteLine + "\n" + detail
                } else {
                    symbol + " · DATA TIDAK SIAP" + quoteLine + "\n" + detail
                }
                val scenario = call.argument<Map<String, Any?>>("prediction")
                val scenarioState = scenario?.get("state")?.toString() ?: "HOLD"
                val direction = scenario?.get("direction")?.toString() ?: "—"
                val bias = scenario?.get("bias")?.toString() ?: "neutral"
                val regime = scenario?.get("regime")?.toString() ?: "unknown"
                val alignment = (scenario?.get("alignment") as? Number)?.toDouble() ?: 0.0
                val reason = scenario?.get("detail")?.toString() ?: detail
                val setupScore = (scenario?.get("setup_score") as? Number)?.toInt()
                    ?.takeIf { scenarioState == "BUY" || scenarioState == "SELL" }
                val scoreLine = if (setupScore != null)
                    "\nSkor setup $setupScore/100 · bukan peluang TP" else
                    "\nSkor setup — · tunggu sinyal aktif"
                val predictionText = if (scenario == null) message + scoreLine else "$symbol · " +
                    (if (scenarioState == "HOLD") "TUNGGU" else scenarioState) +
                    "\nArah pantau $direction · MTF $bias " +
                    String.format(Locale.US, "%.0f", alignment * 100) + "%" +
                    scoreLine + "\nRegime $regime\n$reason"
                val predictedEntry = (scenario?.get("entry") as? Number)?.toDouble()
                val predictedSl = (scenario?.get("sl") as? Number)?.toDouble()
                val predictedTp = (scenario?.get("tp") as? Number)?.toDouble()
                val rr = (scenario?.get("rr") as? Number)?.toDouble()
                val zoneLow = (scenario?.get("entry_zone_low") as? Number)?.toDouble()
                val zoneHigh = (scenario?.get("entry_zone_high") as? Number)?.toDouble()
                val entryType = scenario?.get("entry_type")?.toString() ?: "MARKET"
                val newsEffect = scenario?.get("news_effect")?.toString()
                val entryText = if (predictedEntry != null && predictedSl != null &&
                    predictedTp != null && rr != null) {
                    "$symbol · $direction $entryType" +
                        scoreLine +
                        (if (zoneLow != null && zoneHigh != null)
                            "\nArea ${money(zoneLow, digits)}–${money(zoneHigh, digits)}" else "") +
                        "\nEntry ${money(predictedEntry, digits)}" +
                        "\nSL ${money(predictedSl, digits)}  TP ${money(predictedTp, digits)}" +
                        "\nRR 1:${String.format(Locale.US, "%.1f", rr)}" +
                        (if (newsEffect != null) "\n$newsEffect" else "") +
                        if (scenarioState == "HOLD") "\nRencana saja · tunggu validasi" else
                            "\nCocokkan harga MT5 sebelum entry"
                } else message + scoreLine
                val news = call.argument<Map<String, Any?>>("news")
                val newsStatus = news?.get("status")?.toString() ?: "disabled"
                val newsBias = (news?.get("bias") as? Number)?.toDouble() ?: 0.0
                val headlines = (news?.get("headlines") as? List<*>)
                    ?.mapNotNull { it as? Map<*, *> }?.take(2) ?: emptyList()
                val newsText = if (newsStatus == "ok") {
                    val event = news?.get("event")?.toString()
                    val header = "Bias ${String.format(Locale.US, "%+.2f", newsBias)}" +
                        (if (news?.get("blackout") == true) " · BLACKOUT" else "") +
                        (if (event != null) "\nEvent USD: $event" else "")
                    val items = if (headlines.isEmpty()) "\nBelum ada judul relevan 24 jam" else
                        headlines.joinToString("") { item ->
                            val title = item["title"]?.toString()?.take(85) ?: ""
                            val sentiment = item["sentiment"]?.toString() ?: "neutral"
                            val impact = item["impact"]?.toString() ?: "low"
                            val confidence = (item["confidence"] as? Number)?.toDouble() ?: 0.0
                            "\n• $title\n  $sentiment · $impact · " +
                                String.format(Locale.US, "%.0f%%", confidence * 100)
                        }
                    header + items
                } else if (newsStatus == "disabled") {
                    "Analisis berita dimatikan"
                } else {
                    "Sumber berita belum tersedia\nAnalisis teknikal tetap berjalan"
                }
                latestSignal = "$symbol · $scenarioState · $reason"
                val draft = if (scenarioState == "BUY" || scenarioState == "SELL") {
                    if (predictedEntry != null && predictedSl != null && predictedTp != null &&
                        entryType == "LIMIT" && predictedEntry.isFinite() &&
                        predictedSl.isFinite() && predictedTp.isFinite() &&
                        predictedEntry > 0 && predictedSl > 0 && predictedTp > 0 &&
                        (if (scenarioState == "BUY")
                            predictedSl < predictedEntry && predictedEntry < predictedTp
                         else predictedTp < predictedEntry && predictedEntry < predictedSl)) {
                        OverlayAccessibilityService.DraftPlan(
                            scenarioState, entryType, money(predictedEntry, digits),
                            money(predictedSl, digits), money(predictedTp, digits),
                            System.currentTimeMillis()
                        )
                    } else null
                } else null
                OverlayAccessibilityService.publishSignal(symbol,
                    predictionText, entryText, newsText, draft)
                result.success(null)
            }
        engine.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "backgroundMain")
        )
    }

    private fun money(value: Double, digits: Int) =
        String.format(Locale.US, "%.${digits}f", value)

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        running = false
        OverlayAccessibilityService.setMonitoring(false)
        flutterEngine?.destroy()
        flutterEngine = null
        super.onDestroy()
    }
}
