import 'package:flutter_test/flutter_test.dart';
import 'package:trading_bot/broker_advice.dart';

void main() {
  BrokerSnapshot snapshot(int now, {int tickLag = 0, double spread = 0.1}) {
    final start = (now ~/ 300 - 320) * 300;
    final candles = <Map<String, Object>>[];
    for (var i = 0; i < 320 * 5; i++) {
      final base = 2300 + i * 0.001 + (i % 19) * 0.015;
      candles.add({
        'time': start + i * 60,
        'open': base,
        'high': base + 0.08,
        'low': base - 0.08,
        'close': base + 0.01,
        'volume': 1.0,
      });
    }
    return BrokerSnapshot.fromJson({
      'symbol': 'XAUUSDm',
      'bid': 2302.0,
      'ask': 2302.0 + spread,
      'tick_time': now - tickLag,
      'digits': 2,
      'point': 0.01,
      'stops_level': 10,
      'candles': candles,
    });
  }

  test('stale broker quote never publishes entry levels', () {
    const now = 1800000000;
    final advice = BrokerAdvisor().evaluate(snapshot(now, tickLag: 200), now);
    expect(advice.state, 'HOLD');
    expect(advice.entry, isNull);
    expect(advice.sl, isNull);
    expect(advice.tp, isNull);
  });

  test('excessive spread blocks entry even with broker candles', () {
    const now = 1800000000;
    final advice = BrokerAdvisor().evaluate(snapshot(now, spread: 20), now);
    expect(advice.state, 'HOLD');
    expect(advice.detail, contains('Spread'));
  });
}
