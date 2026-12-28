import 'dart:math' as math;

import 'mobile_engine.dart';

/// Price-action building blocks used by the structure plan: confirmed swing
/// points, HH/HL trend structure, support/resistance zones and failed
/// breakouts.
///
/// The ideas follow the rule-based analyzer in
/// https://github.com/enhk2728-ui/gold-analysis-v4 (Al Brooks style market
/// structure), rewritten for closed candles on several timeframes and with
/// every threshold measured in ATR instead of a percentage of price, so the
/// same rules hold for gold and for BTC.

class PricePivot {
  const PricePivot(this.time, this.price, this.isHigh, this.frame);
  final int time;
  final double price;
  final bool isHigh;
  final String frame;
}

/// A band of price that turned the market more than once.
class PriceZone {
  PriceZone(this.lower, this.upper, this.touches, this.pivots);
  final double lower, upper;

  /// Separate visits. The same turn seen on two timeframes counts once.
  final int touches;
  final List<PricePivot> pivots;

  bool get hasHigh => pivots.any((pivot) => pivot.isHigh);
  bool get hasLow => pivots.any((pivot) => !pivot.isHigh);
  bool get strong => touches >= 2;

  /// The highest timeframe that printed a pivot here.
  String get frame {
    const order = ['4h', '1h', '30m', '15m'];
    for (final name in order) {
      if (pivots.any((pivot) => pivot.frame == name)) return name;
    }
    return pivots.first.frame;
  }
}

class PriceAction {
  const PriceAction._();

  static double atr(List<Candle> bars, [int period = 14]) {
    if (bars.length <= period) return 0;
    var sum = 0.0;
    for (var i = bars.length - period; i < bars.length; i++) {
      final previous = bars[i - 1].close;
      sum += math.max(
        bars[i].high - bars[i].low,
        math.max(
          (bars[i].high - previous).abs(),
          (bars[i].low - previous).abs(),
        ),
      );
    }
    return sum / period;
  }

  /// Turning points confirmed by [span] closed candles on each side that also
  /// stand out from those neighbours by [prominence]. The newest [span]
  /// candles can never be pivots, so nothing here repaints.
  static List<PricePivot> pivots(
    List<Candle> bars,
    String frame,
    double prominence, {
    int span = 2,
    int window = 60,
  }) {
    final result = <PricePivot>[];
    final first = math.max(span, bars.length - span - window);
    for (var i = first; i < bars.length - span; i++) {
      var nearHigh = double.negativeInfinity;
      var nearLow = double.infinity;
      for (var j = i - span; j <= i + span; j++) {
        if (j == i) continue;
        nearHigh = math.max(nearHigh, bars[j].high);
        nearLow = math.min(nearLow, bars[j].low);
      }
      final bar = bars[i];
      if (bar.high - nearHigh >= prominence) {
        result.add(PricePivot(bar.time, bar.high, true, frame));
      }
      if (nearLow - bar.low >= prominence) {
        result.add(PricePivot(bar.time, bar.low, false, frame));
      }
    }
    return result;
  }

  /// Keeps the swings that alternate high/low and travel at least [minLeg]
  /// from the previous one. Between two turns of the same kind the more
  /// extreme one survives.
  static List<PricePivot> significant(List<PricePivot> pivots, double minLeg) {
    final result = <PricePivot>[];
    for (final pivot in pivots) {
      if (result.isEmpty) {
        result.add(pivot);
        continue;
      }
      final last = result.last;
      if (pivot.isHigh != last.isHigh) {
        if ((pivot.price - last.price).abs() >= minLeg) result.add(pivot);
      } else if (pivot.isHigh
          ? pivot.price > last.price
          : pivot.price < last.price) {
        result[result.length - 1] = pivot;
      }
    }
    return result;
  }

  /// 1 for higher highs with higher lows, -1 for lower lows with lower highs,
  /// 0 for anything else, including too few swings to tell.
  static int structure(List<PricePivot> swings) {
    final highs = swings.where((swing) => swing.isHigh).toList();
    final lows = swings.where((swing) => !swing.isHigh).toList();
    if (highs.length < 2 || lows.length < 2) return 0;
    final higherHigh = highs.last.price > highs[highs.length - 2].price;
    final higherLow = lows.last.price > lows[lows.length - 2].price;
    final lowerHigh = highs.last.price < highs[highs.length - 2].price;
    final lowerLow = lows.last.price < lows[lows.length - 2].price;
    if (higherHigh && higherLow) return 1;
    if (lowerHigh && lowerLow) return -1;
    return 0;
  }

  /// Groups pivots that sit within [tolerance] of each other. Visits closer
  /// together than [sameVisitSeconds] are one touch.
  static List<PriceZone> zones(
    List<PricePivot> pivots,
    double tolerance,
    int sameVisitSeconds,
  ) {
    final sorted = [...pivots]..sort((a, b) => a.price.compareTo(b.price));
    final result = <PriceZone>[];
    for (var i = 0; i < sorted.length;) {
      final group = <PricePivot>[sorted[i]];
      var j = i + 1;
      while (j < sorted.length &&
          sorted[j].price - group.first.price <= tolerance) {
        group.add(sorted[j]);
        j++;
      }
      i = j;
      final byTime = [...group]..sort((a, b) => a.time.compareTo(b.time));
      var touches = 0;
      int? lastVisit;
      for (final pivot in byTime) {
        if (lastVisit == null || pivot.time - lastVisit > sameVisitSeconds) {
          touches++;
        }
        lastVisit = pivot.time;
      }
      result.add(
        PriceZone(group.first.price, group.last.price, touches, byTime),
      );
    }
    return result;
  }

  /// A breakout of a tested zone that closed back inside it within the last
  /// [recent] candles. Returns 1 when sellers were trapped under support
  /// (bullish), -1 when buyers were trapped above resistance (bearish).
  static int failedBreakout(
    List<Candle> bars,
    List<PriceZone> zones,
    double margin, {
    int recent = 3,
  }) {
    for (
      var i = bars.length - 1;
      i >= math.max(1, bars.length - recent);
      i--
    ) {
      final bar = bars[i];
      // Price has to arrive from the near side: a candle falling through a
      // level from above is not a failed breakout of it.
      final before = bars[i - 1].close;
      for (final zone in zones) {
        if (!zone.strong) continue;
        if (zone.hasHigh &&
            before <= zone.upper &&
            bar.high > zone.upper + margin &&
            bar.close < zone.upper) {
          return -1;
        }
        if (zone.hasLow &&
            before >= zone.lower &&
            bar.low < zone.lower - margin &&
            bar.close > zone.lower) {
          return 1;
        }
      }
    }
    return 0;
  }
}
