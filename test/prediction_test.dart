import 'package:flutter_test/flutter_test.dart';
import 'package:trading_bot/mobile_engine.dart';
import 'package:trading_bot/prediction.dart';
import 'package:trading_bot/public_feed.dart';
import 'package:trading_bot/news_analysis.dart';

void main() {
  const now = 20000000;
  List<Candle> bars(int seconds, {bool openLast = false}) {
    final last = (now ~/ seconds) * seconds - seconds;
    return [
      for (var i = 0; i < 60; i++)
        Candle(
          last - (59 - i) * seconds + (openLast && i == 59 ? seconds : 0),
          100 + i * 0.1,
          101 + i * 0.1,
          99 + i * 0.1,
          100.5 + i * 0.1,
          1,
        ),
    ];
  }

  test('prediction never uses an open H4 candle', () {
    final frames = {
      '15m': bars(900),
      '30m': bars(1800),
      '1h': bars(3600),
      '4h': bars(14400, openLast: true),
    };
    final result = PredictionAdvisor().evaluate(
      'XAUUSD',
      const PublicQuote('XAUUSD', 106.4, 106.5, now, true),
      frames,
      {'state': 'BUY'},
      now,
    );
    expect(result['state'], 'HOLD');
    expect(result['detail'], contains('belum tertutup'));
  });

  test('prediction respects the primary signal', () {
    final frames = {
      '15m': bars(900),
      '30m': bars(1800),
      '1h': bars(3600),
      '4h': bars(14400),
    };
    final result = PredictionAdvisor().evaluate(
      'XAUUSD',
      const PublicQuote('XAUUSD', 106.4, 106.5, now, true),
      frames,
      {'state': 'HOLD'},
      now,
    );
    expect(result['state'], 'HOLD');
    expect(result['detail'], contains('Sinyal entry utama'));
  });

  test('overlay derives primary direction from M15 M30 H1 H4 without M5', () {
    List<Candle> trend(int step, {bool resistance = false}) {
      final last = (now ~/ step) * step - step;
      return [
        for (var i = 0; i < 60; i++)
          Candle(
            last - (59 - i) * step,
            100 + i * 0.5,
            resistance && i == 42 ? 160 : 101 + i * 0.5,
            99 + i * 0.5,
            100 + i * 0.5,
            1,
          ),
      ];
    }

    final frames = {
      '15m': trend(900),
      '30m': trend(1800),
      '1h': trend(3600),
      '4h': trend(14400, resistance: true),
    };
    final result =
        const PredictionAdvisor(
          useSessionFilter: false,
          useMtfPrimary: true,
        ).evaluate(
          'XAUUSD',
          const PublicQuote('XAUUSD', 129.4, 129.5, now, true),
          frames,
          {'state': 'HOLD'},
          now,
        );
    expect(result['state'], 'BUY');
    expect(result['timeframes'], contains('15m'));
    expect(result['timeframes'], contains('30m'));
    expect(result['timeframes'], contains('1h'));
    expect(result['timeframes'], contains('4h'));
  });

  test('regular HOLD retains an entry plan when timeframes disagree', () {
    List<Candle> trend(int step, int side) {
      final last = (now ~/ step) * step - step;
      return [
        for (var i = 0; i < 60; i++)
          Candle(
            last - (59 - i) * step,
            130 + side * i * 0.3,
            131 + side * i * 0.3,
            129 + side * i * 0.3,
            130 + side * i * 0.3,
            1,
          ),
      ];
    }

    final plan =
        const PredictionAdvisor(
          useSessionFilter: false,
          useMtfPrimary: true,
          usePlannedEntry: true,
        ).evaluate(
          'XAUUSD',
          const PublicQuote('XAUUSD', 129.4, 129.5, now, true),
          {
            '15m': trend(900, 1),
            '30m': trend(1800, 1),
            '1h': trend(3600, -1),
            '4h': trend(14400, -1),
          },
          {'state': 'HOLD'},
          now,
        );
    expect(plan['state'], 'HOLD');
    expect(plan['direction'], anyOf('BUY', 'SELL'));
    expect(plan['entry'], isA<double>());
    expect(plan['sl'], isA<double>());
    expect(plan['tp'], isA<double>());
    // The always-on scenario carries a bounded quality score. An ATR
    // fallback against disagreeing timeframes cannot rate as a good plan.
    final scenario = plan['plan'] as Map;
    expect(scenario['plan_source'], 'ATR');
    expect(scenario['score'], inInclusiveRange(0, 100));
    expect(scenario['score'], lessThan(70));
  });

  test(
    'scalping mode plans from M15/M30 without M5 and uses a closer target',
    () {
      List<Candle> trend(int step) {
        final last = (now ~/ step) * step - step;
        return [
          for (var i = 0; i < 60; i++)
            Candle(
              last - (59 - i) * step,
              100 + i * 0.5 - (step == 900 && i == 59 ? 0.5 : 0),
              101 + i * 0.5,
              99 + i * 0.5,
              100 + i * 0.5,
              1,
            ),
        ];
      }

      final frames = {
        '15m': trend(900),
        '30m': trend(1800),
        '1h': trend(3600),
        '4h': trend(14400),
      };
      const quote = PublicQuote('XAUUSD', 129.4, 129.5, now, true);
      final scalp = const PredictionAdvisor(
        scalpMode: true,
        useMtfPrimary: true,
        usePlannedEntry: true,
        useSessionFilter: false,
      ).evaluate('XAUUSD', quote, frames, {'state': 'HOLD'}, now);
      final regular = const PredictionAdvisor(
        useMtfPrimary: true,
        usePlannedEntry: true,
        useSessionFilter: false,
      ).evaluate('XAUUSD', quote, frames, {'state': 'HOLD'}, now);
      expect(scalp['mode'], 'SCALPING');
      expect(scalp['direction'], 'BUY');
      expect(scalp['state'], 'BUY');
      expect(scalp['entry'], isA<double>());
      expect(
        (scalp['tp'] as double) - (scalp['entry'] as double),
        lessThan((regular['tp'] as double) - (regular['entry'] as double)),
      );
      expect(scalp['timeframes'], isNot(contains('5m')));
      final blackout = NewsAssessment(
        bias: 0,
        blackout: true,
        status: 'ok',
        articles: const [],
        event: 'CPI',
      );
      final blocked =
          const PredictionAdvisor(
            scalpMode: true,
            useMtfPrimary: true,
            usePlannedEntry: true,
            useSessionFilter: false,
          ).evaluate(
            'XAUUSD',
            quote,
            frames,
            {'state': 'HOLD'},
            now,
            news: blackout,
          );
      expect(blocked['state'], 'HOLD');
      expect(blocked['entry'], isA<double>());
    },
  );

  test('high impact USD blackout blocks a primary BUY', () {
    final frames = {
      '15m': bars(900),
      '30m': bars(1800),
      '1h': bars(3600),
      '4h': bars(14400),
    };
    final news = NewsAssessment(
      bias: 0,
      blackout: true,
      status: 'ok',
      articles: const [],
      event: 'CPI',
    );
    final result = PredictionAdvisor().evaluate(
      'BTCUSD',
      const PublicQuote('BTCUSD', 106.4, 106.5, now, true),
      frames,
      {'state': 'BUY'},
      now,
      news: news,
    );
    expect(result['state'], 'HOLD');
    expect(result['detail'], contains('CPI'));
  });

  test(
    'volatile market still shows planned entry, SL and TP; news widens levels',
    () {
      List<Candle> trend(int step, double wick) {
        final last = (now ~/ step) * step - step;
        return [
          for (var i = 0; i < 60; i++)
            Candle(
              last - (59 - i) * step,
              100 + i * 0.5,
              100 + i * 0.5 + wick,
              100 + i * 0.5 - wick,
              100 + i * 0.5,
              1,
            ),
        ];
      }

      final frames = {
        '15m': trend(900, 1),
        '30m': trend(1800, 1),
        '1h': trend(3600, 1),
        '4h': trend(14400, 8),
      };
      final advisor = PredictionAdvisor(
        useSessionFilter: false,
        usePlannedEntry: true,
      );
      const quote = PublicQuote('XAUUSD', 129.4, 129.5, now, true);
      final base = advisor.evaluate('XAUUSD', quote, frames, {
        'state': 'BUY',
      }, now);
      expect(base['regime'], 'volatile');
      expect(base['entry'], isA<double>());
      expect(base['sl'], lessThan(base['entry'] as double));
      expect(base['tp'], greaterThan(base['entry'] as double));
      expect(base['entry'], lessThanOrEqualTo(quote.ask));
      final news = NewsAssessment(
        bias: 0.6,
        blackout: false,
        status: 'ok',
        articles: [
          NewsItem(
            'Gold rallies',
            'bullish',
            'high',
            0.6,
            DateTime.fromMillisecondsSinceEpoch(now * 1000, isUtc: true),
          ),
        ],
      );
      final withNews = advisor.evaluate(
        'XAUUSD',
        quote,
        frames,
        {'state': 'BUY'},
        now,
        news: news,
      );
      expect(withNews['sl'], lessThan(base['sl'] as double));
      expect(withNews['tp'], greaterThan(base['tp'] as double));
    },
  );

  test('active setup has a bounded quality score; HOLD has none', () {
    List<Candle> trend(int step, {bool resistance = false}) {
      final last = (now ~/ step) * step - step;
      return [
        for (var i = 0; i < 60; i++)
          Candle(
            last - (59 - i) * step,
            100 + i * 0.5,
            resistance && i == 42 ? 160 : 101 + i * 0.5,
            99 + i * 0.5,
            100 + i * 0.5,
            1,
          ),
      ];
    }

    final frames = {
      '15m': trend(900),
      '30m': trend(1800),
      '1h': trend(3600),
      '4h': trend(14400, resistance: true),
    };
    const advisor = PredictionAdvisor(
      useSessionFilter: false,
      usePlannedEntry: true,
    );
    const quote = PublicQuote('XAUUSD', 129.4, 129.5, now, true);
    final active = advisor.evaluate('XAUUSD', quote, frames, {
      'state': 'BUY',
    }, now);
    expect(active['state'], 'BUY');
    expect(active['setup_score'], inInclusiveRange(0, 100));
    final hold = advisor.evaluate('XAUUSD', quote, frames, {
      'state': 'HOLD',
    }, now);
    expect(hold['state'], 'HOLD');
    expect(hold.containsKey('setup_score'), isFalse);
  });

  test('overlay waits for a closed M15 pullback confirmation', () {
    List<Candle> trend(int step, {bool resistance = false}) {
      final last = (now ~/ step) * step - step;
      return [
        for (var i = 0; i < 60; i++)
          Candle(
            last - (59 - i) * step,
            100 + i * 0.5,
            resistance && i == 42 ? 160 : 101 + i * 0.5,
            99 + i * 0.5,
            100 + i * 0.5,
            1,
          ),
      ];
    }

    final m15 = trend(900);
    final frames = {
      '15m': m15,
      '30m': trend(1800),
      '1h': trend(3600),
      '4h': trend(14400, resistance: true),
    };
    const advisor = PredictionAdvisor(
      useSessionFilter: false,
      usePlannedEntry: true,
      usePullbackConfirmation: true,
    );
    const quote = PublicQuote('XAUUSD', 129.4, 129.5, now, true);
    final waiting = advisor.evaluate('XAUUSD', quote, frames, {
      'state': 'BUY',
    }, now);
    expect(waiting['state'], 'HOLD');
    expect(waiting['detail'], contains('Pullback M15'));
    expect(waiting['entry'], isA<double>());
    final confirmedM15 = [...m15];
    final last = m15.last;
    confirmedM15[confirmedM15.length - 1] = Candle(
      last.time,
      129.0,
      130.5,
      128.5,
      129.8,
      1,
    );
    final active = advisor.evaluate(
      'XAUUSD',
      quote,
      {...frames, '15m': confirmedM15},
      {'state': 'BUY'},
      now,
    );
    expect(active['state'], 'BUY');
    expect(active['detail'], contains('pullback M15 terkonfirmasi'));
    expect(active['setup_score'], inInclusiveRange(0, 100));
    final stale = [...confirmedM15];
    stale[stale.length - 1] = Candle(
      last.time - 900,
      129.0,
      130.5,
      128.5,
      129.8,
      1,
    );
    final expired = advisor.evaluate(
      'XAUUSD',
      quote,
      {...frames, '15m': stale},
      {'state': 'BUY'},
      now,
    );
    expect(expired['state'], 'HOLD');
    expect(expired['detail'], contains('kedaluwarsa'));
  });

  test('sell pullback needs a bearish M15 rejection', () {
    List<Candle> downtrend(int step, {bool support = false}) {
      final last = (now ~/ step) * step - step;
      return [
        for (var i = 0; i < 60; i++)
          Candle(
            last - (59 - i) * step,
            160 - i * 0.5,
            161 - i * 0.5,
            support && i == 42 ? 95 : 159 - i * 0.5,
            160 - i * 0.5,
            1,
          ),
      ];
    }

    final m15 = downtrend(900);
    final frames = {
      '15m': m15,
      '30m': downtrend(1800),
      '1h': downtrend(3600),
      '4h': downtrend(14400, support: true),
    };
    const advisor = PredictionAdvisor(
      useSessionFilter: false,
      usePlannedEntry: true,
      usePullbackConfirmation: true,
    );
    const quote = PublicQuote('XAUUSD', 130.4, 130.5, now, true);
    final waiting = advisor.evaluate('XAUUSD', quote, frames, {
      'state': 'SELL',
    }, now);
    expect(waiting['state'], 'HOLD');
    final confirmedM15 = [...m15];
    final last = m15.last;
    confirmedM15[confirmedM15.length - 1] = Candle(
      last.time,
      131.1,
      131.5,
      129.5,
      130.1,
      1,
    );
    final active = advisor.evaluate(
      'XAUUSD',
      quote,
      {...frames, '15m': confirmedM15},
      {'state': 'SELL'},
      now,
    );
    expect(active['state'], 'SELL');
    expect(active['tp'], lessThan(active['entry'] as double));
  });

  test(
    'scalping fallback supplies prediction and near target when main signal holds',
    () {
      List<Candle> trend(int step, {bool resistance = false}) {
        final last = (now ~/ step) * step - step;
        return [
          for (var i = 0; i < 60; i++)
            Candle(
              last - (59 - i) * step,
              100 + i * 0.5 - (step == 300 && i == 59 ? 0.5 : 0),
              resistance && i == 42 ? 160 : 101 + i * 0.5,
              99 + i * 0.5,
              100 + i * 0.5,
              1,
            ),
        ];
      }

      final frames = {
        '5m': trend(300),
        '15m': trend(900),
        '30m': trend(1800),
        '1h': trend(3600),
        '4h': trend(14400),
      };
      const advisor = PredictionAdvisor(
        useSessionFilter: false,
        usePlannedEntry: true,
        usePullbackConfirmation: true,
        useScalpFallback: true,
      );
      const quote = PublicQuote('XAUUSD', 129.4, 129.5, now, true);
      final scalp = advisor.evaluate('XAUUSD', quote, frames, {
        'state': 'HOLD',
      }, now);
      expect(scalp['state'], 'BUY');
      expect(scalp['mode'], 'SCALPING');
      expect(scalp['entry_type'], 'MARKET');
      expect(scalp['sl'], lessThan(scalp['entry'] as double));
      expect(scalp['tp'], greaterThan(scalp['entry'] as double));
      expect(scalp['setup_score'], inInclusiveRange(0, 100));

      final noPullback = advisor.evaluate('XAUUSD', quote, frames, {
        'state': 'BUY',
      }, now);
      expect(noPullback['mode'], 'SCALPING');

      final wideSpread = advisor.evaluate(
        'XAUUSD',
        const PublicQuote('XAUUSD', 128.5, 129.5, now, true),
        frames,
        {'state': 'HOLD'},
        now,
      );
      expect(wideSpread['state'], 'HOLD');

      final stale = [...frames['5m']!];
      final last = stale.last;
      stale[stale.length - 1] = Candle(
        last.time - 600,
        last.open,
        last.high,
        last.low,
        last.close,
        1,
      );
      final waiting = advisor.evaluate(
        'XAUUSD',
        quote,
        {...frames, '5m': stale},
        {'state': 'HOLD'},
        now,
      );
      expect(waiting['state'], 'HOLD');
      expect(waiting.containsKey('setup_score'), isFalse);

      final news = NewsAssessment(
        bias: 0,
        blackout: true,
        status: 'ok',
        articles: const [],
        event: 'CPI',
      );
      final blocked = advisor.evaluate(
        'XAUUSD',
        quote,
        frames,
        {'state': 'HOLD'},
        now,
        news: news,
      );
      expect(blocked['state'], 'HOLD');
    },
  );
}
