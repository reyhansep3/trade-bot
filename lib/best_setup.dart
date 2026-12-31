import 'dart:math' as math;

import 'mobile_engine.dart';
import 'news_analysis.dart';
import 'price_action.dart';
import 'public_feed.dart';

/// "Setup Terbaik": the higher-timeframe picture, independent of the
/// Reguler/Scalping plans.
///
/// Where the entry plans wait at the nearest level, this looks for the area
/// where the most reasons to turn stack up: H1/H4 support and resistance,
/// Fibonacci retracement of the last H4 impulse leg, the H4 EMAs, the
/// previous day's high/low and round numbers. Direction comes from H4/H1
/// swing structure, EMA stack and momentum (news nudges it slightly).
///
/// Everything is computed on closed candles. The result is a description of
/// the chart, not a probability: it has not been backtested.
class BestSetupAnalyzer {
  const BestSetupAnalyzer({
    this.trendThreshold = 0.2,
    this.maxDistanceAtrH4 = 6,
    this.minConfluence = 2,
    this.stopBufferAtrH4 = 0.3,
    this.minRiskAtrH4 = 1.0,
    this.extension = 0.272,
  });

  /// |trend score| at or above this reads BULLISH/BEARISH, else SIDEWAYS.
  final double trendThreshold;

  /// Areas further than this from price are ignored.
  final double maxDistanceAtrH4;

  /// Smallest summed confluence weight that counts as an area.
  final double minConfluence;

  /// Stop distance beyond the area, and the smallest risk allowed.
  final double stopBufferAtrH4, minRiskAtrH4;

  /// Fibonacci extension of the H4 leg used for TP2 (0.272 = 127.2%).
  final double extension;

  // (retracement, weight). The 61.8–70.5% "golden pocket" counts most.
  static const _fibLevels = <(double, double)>[
    (0.382, 1.0),
    (0.5, 1.5),
    (0.618, 2.0),
    (0.705, 2.0),
    (0.786, 1.0),
  ];

  Map<String, Object?>? analyze(
    String symbol,
    PublicQuote quote,
    Map<String, List<Candle>> frames, {
    NewsAssessment? news,
  }) {
    final h1 = frames['1h'];
    final h4 = frames['4h'];
    if (h1 == null || h4 == null || h1.length < 60 || h4.length < 60) {
      return null;
    }
    if (quote.ask <= quote.bid || quote.bid <= 0) return null;
    final atrH1 = PriceAction.atr(h1);
    final atrH4 = PriceAction.atr(h4);
    if (atrH1 <= 0 || atrH4 <= 0) return null;

    final trend = _trend(h1, h4, atrH1, atrH4, news);
    final score = trend.score;
    final label = score >= trendThreshold
        ? 'BULLISH'
        : score <= -trendThreshold
        ? 'BEARISH'
        : 'SIDEWAYS';

    // Analyse a sell as a buy on the mirrored chart; that way one code path
    // serves both sides and they cannot drift apart.
    _Side? side(bool buy) {
      final sign = buy ? 1.0 : -1.0;
      final mh1 = buy ? h1 : _mirror(h1);
      final mh4 = buy ? h4 : _mirror(h4);
      final price = buy ? quote.ask : -quote.bid;
      final result = _bestBuy(symbol, price, mh1, mh4, atrH1, atrH4, buy);
      if (result == null) return null;
      return result..sign = sign;
    }

    _Side? chosen;
    if (label == 'BULLISH') {
      chosen = side(true);
    } else if (label == 'BEARISH') {
      chosen = side(false);
    } else {
      final buy = side(true);
      final sell = side(false);
      chosen = (buy?.confluence ?? -1) >= (sell?.confluence ?? -1) ? buy : sell;
    }
    if (chosen == null) {
      return {
        'trend': label,
        'trend_score': score,
        'trend_reasons': trend.reasons,
        'status': 'NONE',
        'status_text': 'Belum ada area dengan konfluensi cukup',
      };
    }

    final s = chosen.sign;
    final buy = s > 0;
    double out(double value) =>
        double.parse((value * s).toStringAsFixed(quote.digits));
    final zoneA = out(chosen.zoneLow);
    final zoneB = out(chosen.zoneHigh);
    final entry = out(chosen.entry);
    final sl = out(chosen.sl);
    final tp1 = out(chosen.tp1);
    final tp2 = out(chosen.tp2);
    final risk = (chosen.entry - chosen.sl).abs();
    final rr = risk > 0 ? (chosen.tp2 - chosen.entry) / risk : 0.0;
    final rr1 = risk > 0 ? (chosen.tp1 - chosen.entry) / risk : 0.0;

    // Against the trend (sideways pick) the area is weaker by definition.
    final withTrend = score * s;
    final trendQuality = (0.5 + withTrend / 2).clamp(0.0, 1.0);
    final confluenceQuality = (chosen.confluence / 7).clamp(0.0, 1.0);
    final rrQuality = (rr / 3).clamp(0.0, 1.0);
    final quality =
        0.45 * confluenceQuality + 0.35 * trendQuality + 0.20 * rrQuality;
    final blackout = news?.blackout == true;

    return {
      'trend': label,
      'trend_score': score,
      'trend_reasons': trend.reasons,
      'direction': buy ? 'BUY' : 'SELL',
      'zone_low': math.min(zoneA, zoneB),
      'zone_high': math.max(zoneA, zoneB),
      'entry': entry,
      'sl': sl,
      'tp1': tp1,
      'tp2': tp2,
      'rr': double.parse(rr.toStringAsFixed(2)),
      'rr1': double.parse(rr1.toStringAsFixed(2)),
      'confluence': chosen.reasons,
      'tp1_basis': chosen.tp1Basis,
      'tp2_basis': chosen.tp2Basis,
      'distance_atr': double.parse(chosen.distanceAtr.toStringAsFixed(1)),
      if (chosen.fibLow != null) 'fib_from': out(chosen.fibLow!),
      if (chosen.fibHigh != null) 'fib_to': out(chosen.fibHigh!),
      'status': chosen.status,
      'status_text': chosen.statusText,
      'score': (100 * quality * (blackout ? 0.5 : 1.0)).round().clamp(0, 100),
      if (blackout) 'news_effect': 'Blackout berita USD · tahan entry',
    };
  }

  // ---------------------------------------------------------------- trend

  _Trend _trend(
    List<Candle> h1,
    List<Candle> h4,
    double atrH1,
    double atrH4,
    NewsAssessment? news,
  ) {
    final reasons = <String>[];
    int structureOf(List<Candle> bars, String frame, double atr) =>
        PriceAction.structure(
          PriceAction.significant(
            PriceAction.pivots(bars, frame, atr * 0.2, window: bars.length),
            atr,
          ),
        );
    int stackOf(List<Candle> bars) {
      final fast = _ema(bars, 21);
      final slow = _ema(bars, 50);
      final close = bars.last.close;
      if (fast > slow && close > fast) return 1;
      if (fast < slow && close < fast) return -1;
      return 0;
    }

    String word(int value, String up, String down) => value > 0
        ? up
        : value < 0
        ? down
        : 'netral';

    final structH4 = structureOf(h4, '4h', atrH4);
    final structH1 = structureOf(h1, '1h', atrH1);
    final stackH4 = stackOf(h4);
    final stackH1 = stackOf(h1);
    final momentum = ((h4.last.close - h4[h4.length - 21].close) / (atrH4 * 4))
        .clamp(-1.0, 1.0);
    final newsBias = news?.status == 'ok' ? news!.bias.clamp(-1.0, 1.0) : 0.0;

    reasons.add('Struktur H4 ${word(structH4, 'HH/HL', 'LH/LL')}');
    reasons.add('Struktur H1 ${word(structH1, 'HH/HL', 'LH/LL')}');
    reasons.add('EMA21/50 H4 ${word(stackH4, 'naik', 'turun')}');
    reasons.add('EMA21/50 H1 ${word(stackH1, 'naik', 'turun')}');
    reasons.add(
      'Momentum H4 ${momentum >= 0 ? '+' : ''}${(momentum * 100).round()}%',
    );
    if (newsBias != 0) {
      reasons.add(
        'Berita ${newsBias >= 0 ? '+' : ''}${newsBias.toStringAsFixed(2)}',
      );
    }
    final score =
        (3 * structH4 +
            2 * stackH4 +
            1.5 * structH1 +
            1 * stackH1 +
            1 * momentum +
            0.5 * newsBias) /
        9;
    return _Trend(score.clamp(-1.0, 1.0), reasons);
  }

  // ---------------------------------------------------- buy-side analysis

  _Side? _bestBuy(
    String symbol,
    double price,
    List<Candle> h1,
    List<Candle> h4,
    double atrH1,
    double atrH4,
    bool buy,
  ) {
    final levels = <_Level>[];
    // Labels for the real chart; the maths below always reads as a buy.
    final support = buy ? 'Support' : 'Resistance';
    final resistance = buy ? 'resistance' : 'support';
    final flipName = buy ? 'Flip R→S' : 'Flip S→R';
    final dayLow = buy ? 'Low kemarin' : 'High kemarin';
    final dayHigh = buy ? 'High kemarin (retest)' : 'Low kemarin (retest)';
    final legEnd = buy ? 'high' : 'low';

    // Support/resistance from H1 and H4 turning points.
    final pivots = [
      ...PriceAction.pivots(h1, '1h', atrH1 * 0.3, window: h1.length),
      ...PriceAction.pivots(h4, '4h', atrH4 * 0.2, window: h4.length),
    ];
    final zones = PriceAction.zones(pivots, atrH1 * 0.5, 3600 * 8);
    for (final zone in zones) {
      final mid = (zone.lower + zone.upper) / 2;
      if (mid >= price) continue;
      var weight = zone.touches >= 3
          ? 2.5
          : zone.touches == 2
          ? 2.0
          : 1.0;
      if (zone.frame == '4h') weight += 0.5;
      // A level that used to cap price and now sits under it is a flip.
      final flip = zone.hasHigh && zone.hasLow;
      if (flip) weight += 0.5;
      final name =
          '${flip ? flipName : support} ${zone.frame.toUpperCase()} '
          '${zone.touches}×';
      levels.add(_Level(zone.lower, zone.upper, weight, name, 'sr'));
    }

    // Fibonacci on the last H4 impulse up: the most recent significant swing
    // high and the swing low that started it. The high is extended to the
    // highest price printed since, because a swing needs candles after it to
    // be confirmed.
    final swings = PriceAction.significant(
      PriceAction.pivots(h4, '4h', atrH4 * 0.2, window: h4.length),
      atrH4 * 1.5,
    );
    double? fibLow, fibHigh;
    final lastHigh = swings.lastIndexWhere((swing) => swing.isHigh);
    if (lastHigh > 0) {
      final startIndex = swings
          .sublist(0, lastHigh)
          .lastIndexWhere((swing) => !swing.isHigh);
      if (startIndex >= 0) {
        final low = swings[startIndex].price;
        var high = swings[lastHigh].price;
        for (final bar in h4) {
          if (bar.time >= swings[lastHigh].time)
            high = math.max(high, bar.high);
        }
        if (high - low >= atrH4 * 2 && price > low) {
          fibLow = low;
          fibHigh = high;
          for (final (ratio, weight) in _fibLevels) {
            final level = high - (high - low) * ratio;
            if (level >= price) continue;
            levels.add(
              _Level(
                level,
                level,
                weight,
                'Fib ${(ratio * 100).toStringAsFixed(1)}%',
                'fib',
              ),
            );
          }
        }
      }
    }

    // Dynamic support: H4 EMAs.
    final ema50 = _ema(h4, 50);
    final ema21 = _ema(h4, 21);
    if (ema50 < price)
      levels.add(_Level(ema50, ema50, 1.0, 'EMA50 H4', 'ema50'));
    if (ema21 < price)
      levels.add(_Level(ema21, ema21, 0.5, 'EMA21 H4', 'ema21'));

    // Previous UTC day's low from H1 candles.
    final today = h1.last.time ~/ 86400;
    final yesterday = h1.where((bar) => bar.time ~/ 86400 == today - 1);
    if (yesterday.isNotEmpty) {
      final low = yesterday.map((bar) => bar.low).reduce(math.min);
      final high = yesterday.map((bar) => bar.high).reduce(math.max);
      if (low < price) levels.add(_Level(low, low, 1.0, dayLow, 'pdl'));
      if (high < price) {
        levels.add(_Level(high, high, 1.0, dayHigh, 'pdh'));
      }
    }

    // Round numbers (on a mirrored chart the negative values still round).
    final step = _roundStep(symbol, price.abs());
    if (step > 0) {
      final below = (price / step).floor() * step;
      for (var k = 0; k < 6; k++) {
        final level = below - k * step;
        if (price - level > atrH4 * maxDistanceAtrH4) break;
        if (level < price) {
          levels.add(_Level(level, level, 0.5, 'Angka bulat', 'round'));
        }
      }
    }

    if (levels.isEmpty) return null;

    // Cluster: every level seeds a window; the window's score adds the best
    // weight of each kind of reason inside it, so three fib levels in one
    // place do not count three times.
    final window = math.max(atrH1 * 0.6, atrH4 * 0.25);
    _Cluster? best;
    for (final seed in levels) {
      final centre = (seed.low + seed.high) / 2;
      final members = levels
          .where(
            (level) =>
                level.high >= centre - window && level.low <= centre + window,
          )
          .toList();
      final byKind = <String, _Level>{};
      for (final level in members) {
        final kept = byKind[level.kind];
        if (kept == null || level.weight > kept.weight)
          byKind[level.kind] = level;
      }
      final score = byKind.values.fold(0.0, (sum, level) => sum + level.weight);
      final low = members.map((level) => level.low).reduce(math.min);
      final high = members.map((level) => level.high).reduce(math.max);
      final distance = (price - high) / atrH4;
      if (distance > maxDistanceAtrH4)
        continue; // Too far to be "the market now".
      if (fibLow != null && low < fibLow) continue; // Below the leg's origin.
      // Prefer the stronger area; among equals, the one closer to price.
      final ranked = score - math.max(0, distance - 2) * 0.25;
      if (best == null || ranked > best.ranked) {
        final reasons = byKind.values.toList()
          ..sort((a, b) => b.weight.compareTo(a.weight));
        best = _Cluster(low, high, score, ranked, [
          for (final level in reasons) level.name,
        ]);
      }
    }
    if (best == null || best.score < minConfluence) return null;

    var zoneLow = best.low;
    var zoneHigh = best.high;
    if (zoneHigh - zoneLow < atrH1 * 0.3) {
      final mid = (zoneLow + zoneHigh) / 2;
      zoneLow = mid - atrH1 * 0.15;
      zoneHigh = mid + atrH1 * 0.15;
    }
    zoneHigh = math.min(zoneHigh, price);
    final entry = (zoneLow + zoneHigh) / 2;

    // Stop under the area on the H4 scale; if a turning point sits just
    // below, go under it too.
    var sl = zoneLow - atrH4 * stopBufferAtrH4;
    for (final pivot in pivots) {
      if (!pivot.isHigh &&
          pivot.price < zoneLow &&
          pivot.price > zoneLow - atrH4 * 0.6) {
        sl = math.min(sl, pivot.price - atrH4 * 0.1);
      }
    }
    if (entry - sl < atrH4 * minRiskAtrH4) sl = entry - atrH4 * minRiskAtrH4;

    // Targets: the high of the leg (or nearest resistance above price), then
    // the 127.2% extension or the next resistance zone beyond it.
    final resistances = <double>[
      for (final zone in zones)
        if (zone.hasHigh && zone.lower > price) zone.lower,
    ]..sort();
    double tp1;
    String tp1Basis;
    if (fibHigh != null && fibHigh > price) {
      tp1 = fibHigh;
      tp1Basis = '$legEnd leg H4 (retest)';
    } else if (resistances.isNotEmpty) {
      tp1 = resistances.first;
      tp1Basis = '$resistance terdekat';
    } else {
      tp1 = entry + (entry - sl) * 1.5;
      tp1Basis = 'RR 1:1,5';
    }
    double tp2;
    String tp2Basis;
    final beyond = resistances.where((level) => level > tp1 + atrH1 * 0.5);
    if (fibHigh != null && fibLow != null) {
      tp2 = fibHigh + (fibHigh - fibLow) * extension;
      tp2Basis = 'Fib ekstensi 127,2%';
      if (beyond.isNotEmpty && beyond.first < tp2) {
        tp2 = beyond.first;
        tp2Basis = '$resistance sebelum ekstensi';
      }
    } else if (beyond.isNotEmpty) {
      tp2 = beyond.first;
      tp2Basis = '$resistance berikutnya';
    } else {
      tp2 = entry + (entry - sl) * 2.5;
      tp2Basis = 'RR 1:2,5';
    }
    if (tp2 <= tp1) {
      tp2 = tp1 + (entry - sl);
      tp2Basis = 'TP1 + 1R';
    }

    // Where price is relative to the area right now.
    final lastH1 = h1.last;
    final distanceAtr = math.max(0.0, price - zoneHigh) / atrH1;
    String status;
    String statusText;
    if (h1.last.close < sl) {
      status = 'INVALID';
      statusText =
          'Candle H1 tutup ${buy ? 'di bawah' : 'di atas'} SL · area gagal';
    } else if (price <= zoneHigh + atrH1 * 0.1) {
      final bounced =
          lastH1.low <= zoneHigh &&
          lastH1.close > lastH1.open &&
          lastH1.close >= zoneLow;
      status = bounced ? 'CONFIRMED' : 'IN_ZONE';
      statusText = bounced
          ? 'Harga di area & candle H1 memantul'
          : 'Harga di area · tunggu candle H1 memantul';
    } else {
      status = 'WAITING';
      statusText =
          'Menunggu harga ${buy ? 'turun' : 'naik'} ${distanceAtr.toStringAsFixed(1)} ATR H1 ke area';
    }

    return _Side(
      zoneLow: zoneLow,
      zoneHigh: zoneHigh,
      entry: entry,
      sl: sl,
      tp1: tp1,
      tp2: tp2,
      tp1Basis: tp1Basis,
      tp2Basis: tp2Basis,
      confluence: best.score,
      reasons: best.reasons,
      fibLow: fibLow,
      fibHigh: fibHigh,
      distanceAtr: distanceAtr,
      status: status,
      statusText: statusText,
    );
  }

  static double _roundStep(String symbol, double price) {
    if (symbol.startsWith('BTC')) return 1000;
    if (symbol.startsWith('XAU')) return 25;
    if (price <= 0) return 0;
    return math.pow(10, (math.log(price) / math.ln10).floor() - 1).toDouble();
  }

  static List<Candle> _mirror(List<Candle> bars) => [
    for (final bar in bars)
      Candle(bar.time, -bar.open, -bar.low, -bar.high, -bar.close, bar.volume),
  ];

  static double _ema(List<Candle> bars, int period) {
    final k = 2 / (period + 1);
    var value = bars.first.close;
    for (final bar in bars.skip(1)) {
      value = bar.close * k + value * (1 - k);
    }
    return value;
  }
}

class _Trend {
  const _Trend(this.score, this.reasons);
  final double score;
  final List<String> reasons;
}

class _Level {
  const _Level(this.low, this.high, this.weight, this.name, this.kind);
  final double low, high, weight;
  final String name, kind;
}

class _Cluster {
  const _Cluster(this.low, this.high, this.score, this.ranked, this.reasons);
  final double low, high, score, ranked;
  final List<String> reasons;
}

class _Side {
  _Side({
    required this.zoneLow,
    required this.zoneHigh,
    required this.entry,
    required this.sl,
    required this.tp1,
    required this.tp2,
    required this.tp1Basis,
    required this.tp2Basis,
    required this.confluence,
    required this.reasons,
    required this.fibLow,
    required this.fibHigh,
    required this.distanceAtr,
    required this.status,
    required this.statusText,
  });
  final double zoneLow, zoneHigh, entry, sl, tp1, tp2, confluence;
  final String tp1Basis, tp2Basis, status, statusText;
  final List<String> reasons;
  final double? fibLow, fibHigh;
  final double distanceAtr;
  double sign = 1;
}
