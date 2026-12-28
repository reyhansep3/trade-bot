import 'dart:math' as math;

import 'mobile_engine.dart';

/// Classifies the latest closed-bar window using directional persistence.
class MarketRegime {
  const MarketRegime(this.efficiency, this.directionalStrength);

  final double efficiency, directionalStrength;

  bool get sideways => efficiency <= 0.25 && directionalStrength <= 25;

  static MarketRegime? evaluate(List<Candle> bars) {
    if (bars.length < 29) return null;
    var travel = 0.0;
    for (var i = bars.length - 20; i < bars.length; i++) {
      travel += (bars[i].close - bars[i - 1].close).abs();
    }
    final efficiency = travel == 0
        ? 0.0
        : (bars.last.close - bars[bars.length - 21].close).abs() / travel;
    // Wilder-style directional movement and ADX over a 28-bar window.
    var plus = 0.0, minus = 0.0, tr = 0.0, adx = 0.0;
    final start = bars.length - 28;
    for (var i = start; i < bars.length; i++) {
      final bar = bars[i], previous = bars[i - 1];
      final up = bar.high - previous.high, down = previous.low - bar.low;
      final p = up > down && up > 0 ? up : 0.0;
      final m = down > up && down > 0 ? down : 0.0;
      final range = math.max(
        bar.high - bar.low,
        math.max(
          (bar.high - previous.close).abs(),
          (bar.low - previous.close).abs(),
        ),
      );
      if (i < start + 14) {
        plus += p;
        minus += m;
        tr += range;
      } else {
        plus += p - plus / 14;
        minus += m - minus / 14;
        tr += range - tr / 14;
        final dx = tr == 0 || plus + minus == 0
            ? 0.0
            : 100 * (plus - minus).abs() / (plus + minus);
        adx += dx / 14;
      }
    }
    return MarketRegime(efficiency, adx);
  }
}
