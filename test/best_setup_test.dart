import 'package:flutter_test/flutter_test.dart';
import 'package:trading_bot/best_setup.dart';
import 'package:trading_bot/mobile_engine.dart';
import 'package:trading_bot/public_feed.dart';

/// Zig-zag path through [points] (index, price), one candle per step, with a
/// small wick so ATR is not zero.
List<Candle> path(List<(int, double)> points, int seconds, {double wick = 4}) {
  final bars = <Candle>[];
  for (var p = 0; p < points.length - 1; p++) {
    final (i0, v0) = points[p];
    final (i1, v1) = points[p + 1];
    for (var i = i0; i < i1; i++) {
      final open = v0 + (v1 - v0) * (i - i0) / (i1 - i0);
      final close = v0 + (v1 - v0) * (i + 1 - i0) / (i1 - i0);
      // Turning candles poke out like real swing highs/lows.
      final turn = i == i1 - 1 ? wick * 3 : 0.0;
      bars.add(
        Candle(
          i * seconds,
          open,
          (open > close ? open : close) + wick + (v1 > v0 ? turn : 0),
          (open < close ? open : close) - wick - (v1 < v0 ? turn : 0),
          close,
          1,
        ),
      );
    }
  }
  return bars;
}

List<Candle> mirror(List<Candle> bars, double around) => [
  for (final bar in bars)
    Candle(
      bar.time,
      2 * around - bar.open,
      2 * around - bar.low,
      2 * around - bar.high,
      2 * around - bar.close,
      bar.volume,
    ),
];

void main() {
  // Higher highs and higher lows, ending in a pullback from the last high.
  final upPoints = <(int, double)>[
    (0, 1000),
    (20, 1200),
    (35, 1100),
    (55, 1350),
    (70, 1230),
    (95, 1600),
    (110, 1450),
    (130, 1800),
    (150, 1650),
  ];
  final h4 = path(upPoints, 14400, wick: 40);
  final h1 = path(
    [for (final (i, v) in upPoints) (i * 4, v)],
    3600,
    wick: 15,
  ).sublist(600 - 180);

  test('uptrend picks a buy area under price with stop below it', () {
    final price = h4.last.close;
    final result = const BestSetupAnalyzer().analyze(
      'BTCUSD',
      PublicQuote('BTCUSD', price, price + 1, h4.last.time, true),
      {'1h': h1, '4h': h4},
    )!;
    // A deep pullback weakens EMAs and momentum, so the label may read
    // sideways, but H4 structure still points up and the area is a buy.
    expect(result['trend'], isNot('BEARISH'));
    expect(result['direction'], 'BUY');
    final low = result['zone_low'] as double;
    final high = result['zone_high'] as double;
    final entry = result['entry'] as double;
    final sl = result['sl'] as double;
    final tp1 = result['tp1'] as double;
    final tp2 = result['tp2'] as double;
    expect(high, lessThanOrEqualTo(price + 1));
    expect(entry, inInclusiveRange(low, high));
    expect(sl, lessThan(low));
    expect(tp1, greaterThan(entry));
    expect(tp2, greaterThan(tp1));
    expect(result['confluence'], isNotEmpty);
    expect(
      (result['confluence'] as List).any((r) => r.toString().startsWith('Fib')),
      isTrue,
    );
    expect(result['score'], inInclusiveRange(0, 100));
  });

  test('mirrored downtrend gives the mirrored sell', () {
    const around = 1500.0;
    final down4 = mirror(h4, around);
    final down1 = mirror(h1, around);
    final price = down4.last.close;
    final result = const BestSetupAnalyzer().analyze(
      'BTCUSD',
      PublicQuote('BTCUSD', price - 1, price, down4.last.time, true),
      {'1h': down1, '4h': down4},
    )!;
    expect(result['trend'], isNot('BULLISH'));
    expect(result['direction'], 'SELL');
    final low = result['zone_low'] as double;
    final sl = result['sl'] as double;
    final tp1 = result['tp1'] as double;
    final tp2 = result['tp2'] as double;
    final entry = result['entry'] as double;
    expect(low, greaterThanOrEqualTo(price - 1));
    expect(sl, greaterThan(result['zone_high'] as double));
    expect(tp1, lessThan(entry));
    expect(tp2, lessThan(tp1));
    expect(
      (result['confluence'] as List).any(
        (r) => r.toString().startsWith('Support'),
      ),
      isFalse,
    );
  });

  test('too little history gives no setup', () {
    final result = const BestSetupAnalyzer().analyze(
      'BTCUSD',
      const PublicQuote('BTCUSD', 100, 101, 0, true),
      {'1h': h1.sublist(0, 30), '4h': h4.sublist(0, 30)},
    );
    expect(result, isNull);
  });
}
