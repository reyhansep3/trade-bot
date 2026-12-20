package com.example.trading_bot

import kotlin.math.roundToInt

/** A distance-only first-hit baseline, not a calibrated trading forecast. */
internal data class PositionTpEstimate(
    val symbol: String,
    val side: String,
    val entry: Double,
    val current: Double,
    val sl: Double,
    val tp: Double,
    val tpFirstPercent: Int,
)

internal object PositionTpEstimator {
    private val number = "[0-9][0-9,]*(?:\\.[0-9]+)?"
    private val symbolPattern = Regex("(?i)\\b(?:BTCUSD|XAUUSD)[A-Z0-9._-]*\\b")
    private val sidePattern = Regex("(?i)\\b(buy|sell)\\b")
    private val slPattern = Regex("(?i)(?:\\bS/L\\b|\\bSL\\b|Stop Loss)\\s*[:=]?\\s*($number)")
    private val tpPattern = Regex("(?i)(?:\\bT/P\\b|\\bTP\\b|Take Profit)\\s*[:=]?\\s*($number)")
    private val pricePattern = Regex("(?i)\\bPrice\\s*[:=]?\\s*($number)")
    private val entryPattern = Regex("(?i)(?:Entry|Open Price|Harga Buka)\\s*[:=]?\\s*($number)")
    private val currentPattern = Regex("(?i)(?:Current Price|Harga Saat Ini)\\s*[:=]?\\s*($number)")
    private val arrowPattern = Regex("($number)\\s*(?:→|->)\\s*($number)")

    fun parse(texts: List<String>, expectedSymbol: String? = null): PositionTpEstimate? {
        val text = texts.joinToString(" ") { it.trim() }
        val symbols = symbolPattern.findAll(text).map { it.value.uppercase() }.toList()
        if (symbols.size != 1) return null
        val symbol = symbols.single()
        if (expectedSymbol != null && symbol != expectedSymbol.uppercase()) return null
        val sides = sidePattern.findAll(text).map { it.groupValues[1].uppercase() }.toSet()
        if (sides.size != 1) return null
        val side = sides.single()
        fun value(raw: String?) = raw?.replace(",", "")?.toDoubleOrNull()
        val sl = value(slPattern.find(text)?.groupValues?.get(1)) ?: return null
        val tp = value(tpPattern.find(text)?.groupValues?.get(1)) ?: return null
        val prices = pricePattern.findAll(text).mapNotNull { value(it.groupValues[1]) }.toList()
        val arrow = arrowPattern.find(text)
        val entry = value(entryPattern.find(text)?.groupValues?.get(1))
            ?: value(arrow?.groupValues?.get(1))
            ?: prices.firstOrNull()
            ?: return null
        val current = value(currentPattern.find(text)?.groupValues?.get(1))
            ?: value(arrow?.groupValues?.get(2))
            ?: prices.takeIf { it.size >= 2 }?.last()
            ?: return null
        if (listOf(entry, current, sl, tp).any { !it.isFinite() || it <= 0 }) return null
        val valid = if (side == "BUY") sl < current && current < tp && sl < entry && entry < tp
            else tp < current && current < sl && tp < entry && entry < sl
        if (!valid) return null
        // P(upper first) for zero-drift Brownian motion between two fixed barriers.
        val fraction = if (side == "BUY") (current - sl) / (tp - sl)
            else (sl - current) / (sl - tp)
        return PositionTpEstimate(symbol, side, entry, current, sl, tp,
            (fraction * 100).roundToInt().coerceIn(0, 100))
    }
}
