import 'package:flutter_test/flutter_test.dart';
import 'package:trading_bot/live_candle_sync.dart';
import 'package:trading_bot/mobile_engine.dart';

void main() {
  test('tracks four partial candles from Bid without changing history', () {
    final history = {
      '15m': [const Candle(13500, 100, 102, 99, 101, 1)],
      '30m': [const Candle(12600, 100, 102, 99, 101, 1)],
      '1h': [const Candle(10800, 100, 102, 99, 101, 1)],
      '4h': [const Candle(0, 100, 102, 99, 101, 1)],
    };
    final sync = LiveCandleSync(history);
    sync.update(105, 14405);
    sync.update(107, 14410);
    sync.update(108, 14410, tickTimeMs: 14410500);
    sync.update(104, 14415);
    expect(sync.current.keys, containsAll(['15m', '30m', '1h', '4h']));
    final m15 = sync.current['15m']!;
    expect(m15.candle.time, 14400);
    expect(m15.candle.open, 105);
    expect(m15.candle.high, 108);
    expect(m15.candle.low, 104);
    expect(m15.candle.close, 104);
    expect(m15.startedAtOpen, isTrue);
    expect(history['15m']!.last.close, 101);
    expect(sync.current.containsKey('5m'), isFalse);

    sync.update(110, 15301);
    expect(sync.current['15m']!.candle.time, 15300);
    expect(sync.current['15m']!.candle.open, 110);
    expect(sync.current['30m']!.candle.time, 14400);
    sync.update(99, 15299);
    expect(sync.current['15m']!.candle.close, 110);
  });

  test('marks late start as partial and respects historical H4 offset', () {
    final sync = LiveCandleSync({
      '4h': [const Candle(7200, 100, 101, 99, 100, 1)],
    });
    sync.update(102, 22000);
    expect(sync.current['4h']!.candle.time, 21600);
    expect(sync.current['4h']!.startedAtOpen, isFalse);
  });
}
