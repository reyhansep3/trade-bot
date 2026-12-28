import 'package:flutter_test/flutter_test.dart';
import 'package:trading_bot/market_regime.dart';
import 'package:trading_bot/mobile_engine.dart';
import 'package:trading_bot/public_feed.dart';
import 'package:trading_bot/prediction.dart';

void main() {
  List<Candle> bars(int count, int step, int now, bool trending) => [
    for (var i = 0; i < count; i++)
      Candle(
        now ~/ step * step - (count - i) * step,
        trending ? 100 + i * 0.1 : 100 + (i % 2) * 0.2,
        trending ? 101 + i * 0.1 : 101,
        trending ? 99 + i * 0.1 : 99,
        trending ? 100 + i * 0.1 : 100 + (i % 2) * 0.2,
        1,
      ),
  ];
  test('sideways oscillation and steady trend are distinguished', () {
    expect(
      MarketRegime.evaluate(bars(60, 300, 2000000, false))!.sideways,
      isTrue,
    );
    expect(
      MarketRegime.evaluate(bars(60, 300, 2000000, true))!.sideways,
      isFalse,
    );
    expect(MarketRegime.evaluate([]), isNull);
  });
  test('public advisor holds during sideways market', () {
    const now = 2000000;
    final result = PublicAdvisor().evaluate(
      'XAUUSD',
      const PublicQuote('XAUUSD', 100, 100.1, now, true),
      bars(60, 300, now, false),
      bars(40, 3600, now, true),
      now,
    );
    expect(result['state'], 'HOLD');
    expect(result['regime'], 'ranging');
  });
  test('prediction preserves the primary sideways regime', () {
    const now = 2000000;
    final result = PredictionAdvisor(useSessionFilter: false).evaluate(
      'XAUUSD',
      const PublicQuote('XAUUSD', 105.8, 105.9, now, true),
      {
        for (final item in {
          '15m': 900,
          '30m': 1800,
          '1h': 3600,
          '4h': 14400,
        }.entries)
          item.key: bars(60, item.value, now, true),
      },
      {'state': 'HOLD', 'regime': 'ranging'},
      now,
    );
    expect(result['state'], 'HOLD');
    expect(result['regime'], 'ranging');
    expect(result['detail'], contains('sideways'));
  });
  test('replay model exposes sideways timeframe and withholds BUY', () {
    final candles = bars(180, 60, 2000000, false);
    final model = LocalModel()..train(candles);
    final signal = model.evaluate(candles);
    expect(signal.views.first.sideways, isTrue);
    expect(signal.buy, isFalse);
  });
}
