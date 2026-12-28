import 'package:flutter_test/flutter_test.dart';
import 'package:trading_bot/mobile_engine.dart';
import 'package:trading_bot/public_feed.dart';
import 'package:trading_bot/prediction.dart';
import 'package:trading_bot/structure_plan.dart';

void main() {
  List<Candle> chart({
    double resistance = 112,
    int firstHigh = 14,
    int lastHigh = 26,
  }) => [
    for (var i = 0; i < 40; i++)
      Candle(
        i * 900,
        100,
        i == firstHigh || i == lastHigh ? resistance : 100,
        i == 8 || i == 20 || i == 32 ? 96 : 98,
        100,
        1,
      ),
  ];

  test('buy draft uses confirmed support and next resistance', () {
    final result = const StructurePlanner().plan(
      side: 'BUY',
      scalping: true,
      quote: const PublicQuote('BTCUSD', 98.5, 98.6, 39000, true),
      frames: {'15m': chart(), '30m': chart()},
      atr: 8,
    );
    final levels = result.levels!;
    final entry = levels['entry'] as double;
    final sl = levels['sl'] as double;
    final tp = levels['tp'] as double;
    expect(entry, lessThan(98.6));
    expect(sl, lessThan(96));
    expect(tp, lessThan(112));
    expect(tp, greaterThan(entry));
    expect(levels['entry_basis'], contains('support'));
    expect(levels['tp_basis'], contains('resistance'));
  });

  test('setup is withheld when nearest resistance cannot pay for risk', () {
    final result = const StructurePlanner().plan(
      side: 'BUY',
      scalping: false,
      quote: const PublicQuote('BTCUSD', 98.5, 98.6, 39000, true),
      frames: {
        '30m': chart(resistance: 102),
        '1h': chart(resistance: 102),
        '4h': chart(resistance: 102),
      },
      atr: 8,
    );
    expect(result.levels, isNull);
    expect(result.reason, contains('RR'));
  });

  test('sell draft uses resistance stop and support target', () {
    final result = const StructurePlanner().plan(
      side: 'SELL',
      scalping: true,
      quote: const PublicQuote('BTCUSD', 109.4, 109.5, 39000, true),
      frames: {'15m': chart(), '30m': chart()},
      atr: 8,
    );
    final levels = result.levels!;
    final entry = levels['entry'] as double;
    expect(entry, greaterThan(109.4));
    expect(levels['sl'], greaterThan(112));
    expect(levels['tp'], greaterThan(96));
    expect(levels['tp'], lessThan(entry));
    expect(levels['sl_basis'], contains('swing'));
  });

  test('last unconfirmed pivot is not used as target', () {
    final result = const StructurePlanner().plan(
      side: 'BUY',
      scalping: true,
      quote: const PublicQuote('BTCUSD', 98.5, 98.6, 39000, true),
      frames: {
        '15m': chart(firstHigh: 39, lastHigh: 39),
        '30m': chart(firstHigh: 39, lastHigh: 39),
      },
      atr: 8,
    );
    expect(result.levels, isNull);
    expect(result.reason, contains('tujuan terkonfirmasi'));
  });

  StructurePlan scalpBuy(StructurePlanner planner, [List<Candle>? bars]) =>
      planner.plan(
        side: 'BUY',
        scalping: true,
        quote: const PublicQuote('BTCUSD', 98.5, 98.6, 39000, true),
        frames: {'15m': bars ?? chart(), '30m': bars ?? chart()},
        atr: 8,
      );

  test('stop is widened to the minimum ATR distance', () {
    final levels = scalpBuy(const StructurePlanner()).levels!;
    expect(
      (levels['entry'] as double) - (levels['sl'] as double),
      closeTo(8, 0.01),
    );
    expect(levels['sl_basis'], contains('dilebarkan'));
  });

  test('a stop wider than the limit withholds the setup', () {
    final result = scalpBuy(
      const StructurePlanner(minRiskAtr: 0.2, maxRiskAtr: 0.3),
    );
    expect(result.levels, isNull);
    expect(result.reason, contains('SL struktur terlalu lebar'));
  });

  test('target is capped at the maximum reward', () {
    final levels = scalpBuy(const StructurePlanner(maxRewardRisk: 1.6)).levels!;
    expect(levels['rr'] as double, closeTo(1.6, 0.01));
    expect(levels['tp'] as double, lessThan(111));
    expect(levels['tp_basis'], contains('RR 1:1.6'));
  });

  test('an untested pivot in the way does not cancel the trade', () {
    final bars = [
      for (final bar in chart())
        bar.time == 17 * 900
            ? Candle(bar.time, bar.open, 104, bar.low, bar.close, 1)
            : bar,
    ];
    final levels = scalpBuy(const StructurePlanner(), bars).levels!;
    expect(levels['tp'] as double, greaterThan(104));
  });

  test('overlay advisor does not publish a draft without chart structure', () {
    const now = 20000000;
    List<Candle> trend(int seconds) {
      final last = (now ~/ seconds) * seconds - seconds;
      return [
        for (var i = 0; i < 60; i++)
          Candle(
            last - (59 - i) * seconds,
            100 + i * 0.2,
            101 + i * 0.2,
            99 + i * 0.2,
            100 + i * 0.2,
            1,
          ),
      ];
    }

    final result =
        const PredictionAdvisor(
          useSessionFilter: false,
          useMtfPrimary: true,
          usePlannedEntry: true,
          useStructurePlan: true,
        ).evaluate(
          'XAUUSD',
          const PublicQuote('XAUUSD', 111.8, 111.9, now, true),
          {
            '15m': trend(900),
            '30m': trend(1800),
            '1h': trend(3600),
            '4h': trend(14400),
          },
          const {'state': 'HOLD'},
          now,
        );
    expect(result['entry'], isNull);
    expect(result['plan_reason'], contains('swing'));

    // The always-on plan still offers levels; only the strict one is held.
    final plan = result['plan'] as Map<String, Object?>;
    expect(result['state'], 'HOLD');
    expect(plan['plan_source'], 'ATR');
    expect(plan['plan_note'], result['plan_reason']);
    expect(plan['direction'], 'BUY');
    expect(plan['sl'] as double, lessThan(plan['entry'] as double));
    expect(plan['tp'] as double, greaterThan(plan['entry'] as double));
  });

  test('always-on plan has levels in a volatile, directionless market', () {
    const now = 20000000;
    List<Candle> flat(int seconds, double range) {
      final last = (now ~/ seconds) * seconds - seconds;
      return [
        for (var i = 0; i < 60; i++)
          Candle(
            last - (59 - i) * seconds,
            100,
            100 + range,
            100 - range,
            100,
            1,
          ),
      ];
    }

    final result =
        const PredictionAdvisor(
          useSessionFilter: false,
          useMtfPrimary: true,
          usePlannedEntry: true,
          useStructurePlan: true,
          usePullbackConfirmation: true,
        ).evaluate(
          'XAUUSD',
          const PublicQuote('XAUUSD', 100.0, 100.1, now, true),
          {
            '15m': flat(900, 1),
            '30m': flat(1800, 1),
            '1h': flat(3600, 1),
            '4h': flat(14400, 10),
          },
          const {'state': 'HOLD'},
          now,
        );
    expect(result['state'], 'HOLD');
    expect(result['regime'], 'volatile');
    final plan = result['plan'] as Map<String, Object?>;
    final entry = plan['entry'] as double;
    final buy = plan['direction'] == 'BUY';
    expect((plan['sl'] as double) < entry, buy);
    expect((plan['tp'] as double) > entry, buy);
    expect(plan['rr'] as double, greaterThan(1));
  });
}
