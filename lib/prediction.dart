import 'dart:math' as math;

import 'advice_config.dart';
import 'mobile_engine.dart';
import 'public_feed.dart';
import 'news_analysis.dart';
import 'market_regime.dart';

/// Closed-candle technical scenario. It does not estimate calibrated win odds.
class PredictionAdvisor {
  const PredictionAdvisor({
    this.useMtfFilter = AdviceConfig.useMtfFilter,
    this.useRegimeFilter = AdviceConfig.useRegimeFilter,
    this.useAtrSltp = AdviceConfig.useAtrSltp,
    this.useSessionFilter = AdviceConfig.useSessionFilter,
    this.usePlannedEntry = false,
  });
  final bool useMtfFilter, useRegimeFilter, useAtrSltp, useSessionFilter,
      usePlannedEntry;

  Map<String, Object?> evaluate(
    String symbol,
    PublicQuote quote,
    Map<String, List<Candle>> frames,
    Map<String, Object?> oldSignal,
    int now, {NewsAssessment? news}
  ) {
    final mtfViews = <String, Object?>{};
    final levels = <String, Object?>{};
    Map<String, Object?> hold(String reason, {String bias = 'neutral'}) => {
      'state': 'HOLD', 'bias': bias, 'detail': reason,
      'alignment': 0.0, 'regime': 'unknown',
      'news_bias': news?.bias ?? 0.0,
      'news_status': news?.status ?? 'disabled',
      'timeframes': mtfViews,
      ...levels,
    };
    if (!AdviceConfig.usePrediction) return hold('Prediksi dimatikan');
    if (!quote.open || now - quote.time > 30 || quote.time > now + 10 ||
        quote.ask <= quote.bid || quote.bid <= 0) {
      return hold('Kutipan tidak valid atau terlambat');
    }
    const seconds = {'15m': 900, '30m': 1800, '1h': 3600, '4h': 14400};
    for (final item in seconds.entries) {
      final bars = frames[item.key];
      if (bars == null || bars.length < 40) {
        return hold('Candle ${item.key} belum cukup');
      }
      if (bars.last.time + item.value > now ||
          now - (bars.last.time + item.value) > item.value * 2) {
        return hold('Candle ${item.key} belum tertutup atau terlambat');
      }
    }
    final h1 = frames['1h']!;
    final h4 = frames['4h']!;
    final atr1 = _atr(h1);
    final atr4 = _atr(h4);
    if (atr1 <= 0 || atr4 <= 0) return hold('ATR tidak valid');
    final directions = <String, int>{};
    var score = 0.0;
    var total = 0.0;
    for (final item in AdviceConfig.mtfWeights.entries) {
      final bars = frames[item.key]!;
      final fast = _ema(bars, AdviceConfig.emaFast);
      final slow = _ema(bars, AdviceConfig.emaSlow);
      final localAtr = _atr(bars);
      final slope = fast - slow;
      final direction = MarketRegime.evaluate(bars)?.sideways == true ||
          slope.abs() < localAtr * AdviceConfig.minTrendAtr
          ? 0 : (slope > 0 ? 1 : -1);
      directions[item.key] = direction;
      mtfViews[item.key] = {
        'trend': direction > 0 ? 'up' : direction < 0 ? 'down' : 'sideways',
        'momentum_atr': localAtr <= 0 ? 0 :
            (bars.last.close - bars[bars.length - 4].close) / localAtr,
        'support': _low(bars),
        'resistance': _high(bars),
      };
      score += direction * item.value;
      total += item.value;
    }
    final bias = score > 0 ? 'bullish' : score < 0 ? 'bearish' : 'neutral';
    final alignment = score.abs() / total;
    final spread = quote.ask - quote.bid;
    final regime = oldSignal['regime'] == 'ranging'
        ? 'ranging'
        : atr1 > 0 && atr4 / atr1 > AdviceConfig.maxAtrRatioH1
        ? 'volatile' : directions['1h'] == 0 || directions['4h'] == 0
        ? 'ranging' : 'trending';
    final oldState = oldSignal['state'];
    final primaryDirection = oldState == 'BUY' || oldState == 'SELL'
        ? oldState as String : null;
    final mtfDirection = alignment >= AdviceConfig.minAlignment &&
            directions['1h'] != 0 && directions['1h'] == directions['4h']
        ? (directions['1h'] == 1 ? 'BUY' : 'SELL') : null;
    final direction = primaryDirection ?? mtfDirection;
    final minSl = AdviceConfig.minSlDistance[symbol];
    final minTp = AdviceConfig.minTpDistance[symbol];
    if (direction != null && minSl != null && minTp != null) {
      final buy = direction == 'BUY';
      final side = buy ? 1 : -1;
      final quoteEntry = buy ? quote.ask : quote.bid;
      final opposingNews = news?.status == 'ok' &&
          news!.bias * side < -AdviceConfig.newsOppositionThreshold;
      final pullback = regime == 'volatile' || opposingNews
          ? AdviceConfig.volatileEntryPullbackAtr
          : AdviceConfig.entryPullbackAtr;
      final ema21 = _ema(h1, AdviceConfig.emaSlow);
      final entry = usePlannedEntry
          ? (buy
              ? math.min(quoteEntry, math.max(ema21, quoteEntry - atr1 * pullback))
              : math.max(quoteEntry, math.min(ema21, quoteEntry + atr1 * pullback)))
          : quoteEntry;
      final swing = buy ? _low(h1) : _high(h1);
      final structureDistance = buy
          ? entry - swing + atr1 * AdviceConfig.structureBufferAtr
          : swing - entry + atr1 * AdviceConfig.structureBufferAtr;
      final baseRisk = useAtrSltp
          ? [minSl, atr1 * AdviceConfig.slAtrH1,
             atr4 * AdviceConfig.slAtrH4, structureDistance,
             spread / AdviceConfig.spreadRiskLimit].reduce(math.max)
          : oldSignal['sl'] is num
              ? (entry - (oldSignal['sl'] as num).toDouble()).abs()
              : math.max(minSl, atr1 * AdviceConfig.slAtrH1);
      final newsImpact = news?.status == 'ok' &&
          (news!.blackout || news.articles.any((item) => item.impact == 'high'));
      final risk = baseRisk * (regime == 'volatile'
              ? AdviceConfig.volatileStopMultiplier : 1.0) +
          (newsImpact ? atr1 * AdviceConfig.newsStopBufferAtr : 0.0);
      final reward = math.max(minTp, risk * AdviceConfig.minRewardRisk);
      if (risk.isFinite && risk > 0 && entry - side * risk > 0) {
        double round(double value) => double.parse(value.toStringAsFixed(2));
        final sl = round(entry - side * risk);
        final tp = round(entry + side * reward);
        final zoneHalf = atr1 * AdviceConfig.entryZoneAtr / 2;
        levels.addAll({
          'direction': direction,
          'entry': round(entry), 'sl': sl, 'tp': tp,
          'entry_zone_low': round(entry - zoneHalf),
          'entry_zone_high': round(entry + zoneHalf),
          'rr': (tp - entry).abs() / (entry - sl).abs(),
          'entry_type': usePlannedEntry ? 'LIMIT' : 'MARKET',
          'news_effect': newsImpact ? 'Buffer berita pada SL/TP' : 'Berita netral pada level',
          'risk_scale': news?.status == 'ok' &&
                  news!.bias.abs() < AdviceConfig.newsOppositionThreshold
              ? AdviceConfig.singleConfirmationRiskMultiplier : 1.0,
        });
      }
    }
    Map<String, Object?> wait(String reason) => {
      ...hold(reason, bias: bias), 'alignment': alignment, 'regime': regime,
    };
    if (news?.blackout == true) {
      return wait('Blackout event USD: ${news!.event}; level hanya rencana');
    }
    if (useRegimeFilter && regime == 'ranging') {
      return wait('Pasar sideways / ranging; level hanya rencana');
    }
    if (primaryDirection == null) {
      return wait('Sinyal entry utama HOLD; level hanya rencana');
    }
    final utcHour = DateTime.fromMillisecondsSinceEpoch(now * 1000, isUtc: true).hour;
    if (useSessionFilter && symbol == 'XAUUSD' &&
        (utcHour < AdviceConfig.goldSessionStartUtcHour ||
         utcHour >= AdviceConfig.goldSessionEndUtcHour)) {
      return wait('Di luar sesi London/New York; level hanya rencana');
    }
    if (AdviceConfig.useBtcQuietHours && symbol == 'BTCUSD' &&
        utcHour >= AdviceConfig.btcQuietStartUtcHour &&
        utcHour < AdviceConfig.btcQuietEndUtcHour) {
      return wait('Jam likuiditas BTC rendah; level hanya rencana');
    }
    final side = primaryDirection == 'BUY' ? 1 : -1;
    if (news != null && news.status == 'ok' &&
        news.bias * side < -AdviceConfig.newsOppositionThreshold) {
      return wait('Berita kuat berlawanan dengan entry; level hanya rencana');
    }
    if (useMtfFilter &&
        (directions['1h'] != side || directions['4h'] != side ||
         alignment < AdviceConfig.minAlignment)) {
      return wait('Arah MTF tidak sejalan dengan entry utama; level hanya rencana');
    }
    if (spread > (AdviceConfig.maxSpread[symbol] ?? 0)) {
      return wait('Spread melebihi batas instrumen; level hanya rencana');
    }
    if (levels.isEmpty) return wait('Level belum valid');
    final entry = (levels['entry'] as num).toDouble();
    final reward = ((levels['tp'] as num).toDouble() - entry).abs();
    final buy = primaryDirection == 'BUY';
    final opposing = buy ? math.max(_high(h1), _high(h4))
        : math.min(_low(h1), _low(h4));
    final room = buy ? opposing - entry : entry - opposing;
    if (room > 0 && room < reward + spread) {
      return wait('Ruang ke struktur berikutnya kurang dari 1:2; level hanya rencana');
    }
    // A descriptive setup score. This is deliberately not a TP probability:
    // the broker-specific prospective sample is too small for calibration.
    final spreadLimit = AdviceConfig.maxSpread[symbol]!;
    final spreadQuality = (1 - spread / spreadLimit).clamp(0.0, 1.0);
    final regimeQuality = regime == 'trending' ? 1.0 : 0.6;
    final directionalNews = news?.status == 'ok'
        ? (0.5 + news!.bias * side * 0.5).clamp(0.0, 1.0) : 0.5;
    final rr = (levels['rr'] as num).toDouble();
    final rrQuality = (rr / 3).clamp(0.0, 1.0);
    final setupScore = (100 * (0.45 * alignment +
        0.15 * spreadQuality + 0.15 * regimeQuality +
        0.15 * directionalNews + 0.10 * rrQuality)).round().clamp(0, 100);
    return {
      'state': oldState, 'bias': bias, 'alignment': alignment,
      'regime': regime, ...levels, 'setup_score': setupScore,
      'news_bias': news?.bias ?? 0.0,
      'news_status': news?.status ?? 'disabled',
      'timeframes': mtfViews,
      'detail': regime == 'volatile'
          ? 'Volatile: SL/TP diperlebar; tunggu area entry dan cocokkan MT5'
          : 'Skenario teknikal · candle tertutup · cocokkan harga MT5',
    };
  }

  double _ema(List<Candle> bars, int period) {
    var value = bars.first.close;
    final alpha = 2 / (period + 1);
    for (final bar in bars.skip(1)) {
      value += alpha * (bar.close - value);
    }
    return value;
  }

  double _atr(List<Candle> bars) {
    var sum = 0.0;
    for (var i = bars.length - AdviceConfig.atrPeriod; i < bars.length; i++) {
      final previous = bars[i - 1].close;
      sum += math.max(bars[i].high - bars[i].low,
          math.max((bars[i].high - previous).abs(),
              (bars[i].low - previous).abs()));
    }
    return sum / AdviceConfig.atrPeriod;
  }

  double _low(List<Candle> bars) => bars
      .skip(bars.length - AdviceConfig.swingLookback)
      .map((bar) => bar.low).reduce(math.min);
  double _high(List<Candle> bars) => bars
      .skip(bars.length - AdviceConfig.swingLookback)
      .map((bar) => bar.high).reduce(math.max);
}
