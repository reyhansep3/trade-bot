import 'package:flutter_test/flutter_test.dart';
import 'package:trading_bot/mobile_engine.dart';
import 'package:trading_bot/prediction.dart';
import 'package:trading_bot/price_action.dart';
import 'package:trading_bot/public_feed.dart';
import 'package:trading_bot/structure_plan.dart';

/// Candles along a zigzag. Each leg is (move, bars); the last candle of a
/// full leg gets a longer wick so the turn stands out from its neighbours.
List<Candle> zigzag(
  List<(double, int)> legs, {
  required int step,
  required int end,
  double start = 100,
}) {
  final rows = <(double, double, bool)>[];
  var price = start;
  for (final leg in legs) {
    for (var i = 0; i < leg.$2; i++) {
      final next = price + leg.$1 / leg.$2;
      rows.add((price, next, leg.$2 > 2 && i == leg.$2 - 1));
      price = next;
    }
  }
  return [
    for (var i = 0; i < rows.length; i++)
      () {
        final (open, close, turn) = rows[i];
        final up = close >= open;
        return Candle(
          end - (rows.length - i) * step,
          open,
          (up ? close : open) + (turn && up ? 1.3 : 0.3),
          (up ? open : close) - (turn && !up ? 1.3 : 0.3),
          close,
          1,
        );
      }(),
  ];
}

const _rising = [
  (10.0, 5),
  (-3.0, 5),
  (10.0, 5),
  (-3.0, 5),
  (10.0, 5),
  (-3.0, 5),
  (10.0, 5),
  (-3.0, 5),
  (10.0, 5),
  (-3.0, 5),
  (0.6, 2),
];
final _falling = [for (final leg in _rising) (-leg.$1, leg.$2)];

void main() {
  const end = 20001600; // A multiple of four hours.

  test('swings and structure follow higher highs and higher lows', () {
    for (final (legs, expected) in [(_rising, 1), (_falling, -1)]) {
      final bars = zigzag(legs, step: 3600, end: end);
      final atr = PriceAction.atr(bars);
      final swings = PriceAction.significant(
        PriceAction.pivots(bars, '1h', atr * 0.2),
        atr,
      );
      expect(swings.length, greaterThanOrEqualTo(6));
      for (var i = 1; i < swings.length; i++) {
        expect(swings[i].isHigh, isNot(swings[i - 1].isHigh));
      }
      expect(PriceAction.structure(swings), expected);
    }
  });

  test('the newest candles are never pivots', () {
    final bars = zigzag(_rising, step: 3600, end: end);
    final pivots = PriceAction.pivots(bars, '1h', 0.1);
    expect(
      pivots.every((pivot) => pivot.time < bars[bars.length - 2].time),
      isTrue,
    );
  });

  test('one turn seen on two timeframes is a single touch', () {
    final zones = PriceAction.zones(
      const [
        PricePivot(1000, 100.0, false, '30m'),
        PricePivot(1900, 100.2, false, '1h'),
        PricePivot(90000, 100.1, true, '1h'),
        PricePivot(5000, 120.0, true, '1h'),
      ],
      0.5,
      7200,
    );
    expect(zones.length, 2);
    expect(zones.first.touches, 2);
    expect(zones.first.strong, isTrue);
    expect(zones.first.hasHigh && zones.first.hasLow, isTrue);
    expect(zones.last.strong, isFalse);
  });

  test('a breakout that closes back inside is reported as a trap', () {
    final zone = PriceZone(110, 110.4, 2, const [
      PricePivot(1, 110, true, '1h'),
      PricePivot(90000, 110.4, true, '1h'),
    ]);
    const calm = Candle(0, 108, 109, 107, 108.5, 1);
    expect(
      PriceAction.failedBreakout(
        const [calm, calm, Candle(3600, 109, 112, 108.8, 109.5, 1)],
        [zone],
        0.2,
      ),
      -1,
    );
    expect(
      PriceAction.failedBreakout(const [calm, calm, calm], [zone], 0.2),
      0,
    );
  });

  test('buying against a falling structure is withheld', () {
    final frames = {
      for (final item in {'15m': 900, '30m': 1800}.entries)
        item.key: zigzag(_falling, step: item.value, end: end),
    };
    final last = frames['15m']!.last.close;
    final quote = PublicQuote('XAUUSD', last, last + 0.1, end, true);
    final atr = PriceAction.atr(frames['15m']!);
    final buy = const StructurePlanner().plan(
      side: 'BUY',
      scalping: true,
      quote: quote,
      frames: frames,
      atr: atr,
    );
    expect(buy.levels, isNull);
    expect(buy.reason, contains('Struktur 15m'));
    final sell = const StructurePlanner().plan(
      side: 'SELL',
      scalping: true,
      quote: quote,
      frames: frames,
      atr: atr,
    );
    expect(sell.levels, isNotNull, reason: sell.reason);
    final levels = sell.levels!;
    final risk = (levels['sl'] as double) - (levels['entry'] as double);
    expect(risk, greaterThanOrEqualTo(atr * 0.99));
    expect(risk, lessThanOrEqualTo(atr * 2.5));
    expect(levels['rr'] as double, inInclusiveRange(1.49, 2.51));
  });

  group('overlay advisor on a bounce', () {
    // Support sits at the last swing low, about 133.7; the next resistance
    // is the swing high near 139.3.
    Map<String, List<Candle>> frames(double open, double close) {
      final m15 = zigzag(_rising, step: 900, end: end);
      final n = m15.length;
      // One candle dips into the zone, the next one decides the outcome.
      m15[n - 2] = Candle(m15[n - 2].time, 135.0, 135.1, 133.8, 133.9, 1);
      m15[n - 1] = Candle(
        m15[n - 1].time,
        open,
        (open > close ? open : close) + 0.1,
        133.85,
        close,
        1,
      );
      return {
        '15m': m15,
        for (final item in {'30m': 1800, '1h': 3600, '4h': 14400}.entries)
          item.key: zigzag(_rising, step: item.value, end: end),
      };
    }

    const advisor = PredictionAdvisor(
      useSessionFilter: false,
      useMtfPrimary: true,
      usePlannedEntry: true,
      useStructurePlan: true,
      usePullbackConfirmation: true,
    );

    test('enters at the quoted price with a stop behind the zone', () {
      final data = frames(133.9, 134.2);
      final atr = PriceAction.atr(data['1h']!);
      final result = advisor.evaluate(
        'XAUUSD',
        const PublicQuote('XAUUSD', 134.2, 134.3, end, true),
        data,
        const {'state': 'HOLD'},
        end,
      );
      expect(
        result['state'],
        'BUY',
        reason: '${result['detail']} / ${result['plan_reason']}',
      );
      expect(result['entry_type'], 'MARKET');
      expect(result['entry'], 134.3);
      final risk = 134.3 - (result['sl'] as double);
      expect(risk, greaterThanOrEqualTo(atr * 0.99));
      expect(risk, lessThanOrEqualTo(atr * 2.5));
      expect(result['rr'] as double, inInclusiveRange(1.5, 3.01));
      expect(result['sl_basis'], contains('zona swing'));
      expect(result['tp'] as double, lessThan(139.3));
    });

    test('waits when price has already left the zone', () {
      final result = advisor.evaluate(
        'XAUUSD',
        const PublicQuote('XAUUSD', 137.0, 137.1, end, true),
        frames(133.9, 137.0),
        const {'state': 'HOLD'},
        end,
      );
      expect(result['state'], 'HOLD');
      expect(result['detail'], contains('menjauh'));
    });

    test('a plan without a bounce stays a plan', () {
      final result = advisor.evaluate(
        'XAUUSD',
        const PublicQuote('XAUUSD', 134.1, 134.2, end, true),
        frames(134.4, 134.1),
        const {'state': 'HOLD'},
        end,
      );
      expect(result['state'], 'HOLD');
      expect(
        result['entry_type'],
        'LIMIT',
        reason: '${result['detail']} / ${result['plan_reason']}',
      );
      expect(result['detail'], contains('memantul'));
    });
  });
}
