import 'package:flutter_test/flutter_test.dart';
import 'package:trading_bot/mobile_engine.dart';
import 'package:trading_bot/public_feed.dart';

void main() {
  test('public advice uses fresh aligned candles and holds stale quotes', () {
    const now = 2000000;
    final m5Start = (now ~/ 300) * 300 - 300;
    final h1Start = (now ~/ 3600) * 3600 - 3600;
    List<Candle> bars(int count, int step, int last, double increment) => [
      for (var i = 0; i < count; i++)
        Candle(
          last - (count - 1 - i) * step,
          100 + i * increment,
          101 + i * increment,
          99 + i * increment,
          100.5 + i * increment,
          100,
        ),
    ];
    final m5 = bars(60, 300, m5Start, 0.1);
    final h1 = bars(40, 3600, h1Start, 0.12);
    final advisor = PublicAdvisor();
    final fresh = PublicQuote('XAUUSD', 106.4, 106.5, now, true);
    final recommendation = advisor.evaluate('XAUUSD', fresh, m5, h1, now);
    expect(recommendation['state'], 'BUY');
    expect(recommendation['entry'], 106.5);
    expect(recommendation['sl'], lessThan(106.5));
    expect(recommendation['tp'], greaterThan(106.5));

    final stale = PublicQuote('XAUUSD', 106.4, 106.5, now - 60, true);
    expect(advisor.evaluate('XAUUSD', stale, m5, h1, now)['state'], 'HOLD');
  });
}
