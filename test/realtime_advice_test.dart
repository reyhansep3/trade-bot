import 'package:flutter_test/flutter_test.dart';
import 'package:trading_bot/broker_advice.dart';
import 'package:trading_bot/realtime_advice.dart';

class SetupAdvisor extends BrokerAdvisor {
  @override
  EntryAdvice evaluate(BrokerSnapshot snapshot, int now) => EntryAdvice(
    state: 'BUY',
    detail: 'Test setup',
    symbol: snapshot.symbol,
    score: 0.6,
    sampleCount: 50,
    entry: snapshot.ask,
    sl: snapshot.ask - 10,
    tp: snapshot.ask + 20,
  );
}

void main() {
  const now = 1800000000;
  BrokerSnapshot market() => BrokerSnapshot.fromJson({
    'symbol': 'BTCUSDm',
    'bid': 100.0,
    'ask': 101.0,
    'tick_time': now,
    'tick_time_msc': now * 1000,
    'digits': 2,
    'point': 0.01,
    'stops_level': 10,
    'candles': <Map<String, Object>>[],
  });

  test('tick changes live quote but keeps active entry and stops fixed', () {
    final tracker = RealtimeAdvice(SetupAdvisor());
    expect(tracker.updateMarket(market(), now)['entry'], 101.0);
    final latest = tracker.updateQuote(
      BrokerQuote(
        'BTCUSDm',
        100.4,
        101.4,
        now + 1,
        tickTimeMs: (now + 1) * 1000,
      ),
      now + 1,
    );
    expect(latest['state'], 'BUY');
    expect(latest['ask'], 101.4);
    expect(latest['entry'], 101.0);
    expect(latest['sl'], 91.0);
    expect(latest['tp'], 121.0);
  });

  test('stale quote and expired setup suppress entry levels', () {
    final tracker = RealtimeAdvice(SetupAdvisor());
    tracker.updateMarket(market(), now);
    final stale = tracker.current(now + 16);
    expect(stale['state'], 'HOLD');
    expect(stale['entry'], isNull);
    final fresh = tracker.updateQuote(
      BrokerQuote(
        'BTCUSDm',
        100,
        101,
        now + 301,
        tickTimeMs: (now + 301) * 1000,
      ),
      now + 301,
    );
    expect(fresh['state'], 'HOLD');
    expect(fresh['detail'], contains('kedaluwarsa'));
  });

  test('setup does not reappear after price moves away and returns', () {
    final tracker = RealtimeAdvice(SetupAdvisor());
    tracker.updateMarket(market(), now);
    final moved = tracker.updateQuote(
      BrokerQuote('BTCUSDm', 104, 105, now + 1, tickTimeMs: (now + 1) * 1000),
      now + 1,
    );
    expect(moved['state'], 'HOLD');
    final returned = tracker.updateQuote(
      BrokerQuote('BTCUSDm', 100, 101, now + 2, tickTimeMs: (now + 2) * 1000),
      now + 2,
    );
    expect(returned['state'], 'HOLD');
    expect(returned['entry'], isNull);
  });
}
