package com.example.trading_bot

import android.os.Handler
import android.os.Looper

/**
 * Shared state of the auto-scalping bot between the foreground service
 * (Dart decisions, floating ▶/■ button) and the accessibility service
 * (the hands that operate MT5).
 */
object AutoBot {
    /** The service was started from the "Auto Bot" menu. */
    @Volatile var enabled = false

    /** The ▶/■ switch on the MT5 screen. */
    @Volatile var running = false
        private set

    @Volatile var status = "Bot berhenti"
    @Volatile var summary: Map<String, Any?> = emptyMap()

    /** When a demo account was last seen on the MT5 screen (ms). */
    @Volatile var demoVerifiedAt = 0L

    /** Connected while the user has the accessibility service enabled. */
    @Volatile var executor: MT5AutoTradeService? = null

    /** Called by the service on every change, to redraw the button. */
    var listener: (() -> Unit)? = null

    /** Results back to Dart: (id, ok, error, brokerPrice, skipped). */
    var onResult: ((String, Boolean, String?, Double?, Boolean) -> Unit)? = null

    /** MT5 Trade tab count of bot-like XAUUSD positions, when visible. */
    var onPositions: ((Int) -> Unit)? = null

    private val main = Handler(Looper.getMainLooper())

    /** A demo check lasts this long; pressing ▶ again re-checks. */
    const val DEMO_VALID_MS = 12 * 60 * 60 * 1000L

    fun setRunning(value: Boolean, reason: String? = null) {
        running = value
        if (reason != null) status = reason
        notifyChanged()
    }

    fun notifyChanged() = main.post { listener?.invoke() }

    fun demoVerified(): Boolean =
        System.currentTimeMillis() - demoVerifiedAt < DEMO_VALID_MS

    fun result(id: String, ok: Boolean, error: String? = null, price: Double? = null, skipped: Boolean = false) =
        main.post { onResult?.invoke(id, ok, error, price, skipped) }
}
