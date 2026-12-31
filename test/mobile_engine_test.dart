import 'package:flutter_test/flutter_test.dart';
import 'package:trading_bot/mobile_engine.dart';

void main() {
  test('model and replay run entirely on the phone', () async {
    final engine = MobileEngine();
    await engine.start('replay', 'BTCUSD');
    expect(engine.mode, 'replay');
    expect(engine.chart, isNotEmpty);
    expect(engine.source, contains('SIMULASI'));
    engine.stop();
    engine.dispose();
  });

  test('paper risk gate and stop work', () {
    final broker = PaperBroker();
    const candle = Candle(1700000000, 100, 100, 100, 100, 1);
    broker.open('BTCUSD', candle);
    expect(broker.position, isNotNull);
    final stop = broker.position!.stop;
    broker.onCandle(Candle(1700000060, 100, 101, stop - 1, 100, 1));
    expect(broker.position, isNull);
    expect(broker.trades.single.reason, 'STOP');
    broker.killSwitch = true;
    expect(broker.canOpen(1700000120), isFalse);
  });

  test('aggregation excludes incomplete timeframe bars', () {
    final candles = List.generate(
      16,
      (i) => Candle(i * 60, 100, 101, 99, 100, 1),
    );
    expect(aggregate(candles, 15).length, 1);
    expect(aggregate(candles.skip(1).toList(), 15), isEmpty);
  });
}
