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
      '15m': bars(900), '30m': bars(1800),
      '1h': bars(3600), '4h': bars(14400, openLast: true),
    };
    final result = PredictionAdvisor().evaluate(
      'XAUUSD', const PublicQuote('XAUUSD', 106.4, 106.5, now, true),
      frames, {'state': 'BUY'}, now,
    );
    expect(result['state'], 'HOLD');
    expect(result['detail'], contains('belum tertutup'));
  });

  test('prediction respects the primary signal', () {
    final frames = {
      '15m': bars(900), '30m': bars(1800),
      '1h': bars(3600), '4h': bars(14400),
    };
    final result = PredictionAdvisor().evaluate(
      'XAUUSD', const PublicQuote('XAUUSD', 106.4, 106.5, now, true),
      frames, {'state': 'HOLD'}, now,
    );
    expect(result['state'], 'HOLD');
    expect(result['detail'], contains('Sinyal entry utama'));
  });

  test('high impact USD blackout blocks a primary BUY', () {
    final frames = {
      '15m': bars(900), '30m': bars(1800),
      '1h': bars(3600), '4h': bars(14400),
    };
    final news = NewsAssessment(bias: 0, blackout: true,
        status: 'ok', articles: const [], event: 'CPI');
    final result = PredictionAdvisor().evaluate(
      'BTCUSD', const PublicQuote('BTCUSD', 106.4, 106.5, now, true),
      frames, {'state': 'BUY'}, now, news: news,
    );
    expect(result['state'], 'HOLD');
    expect(result['detail'], contains('CPI'));
  });

  test('volatile market still shows planned entry, SL and TP; news widens levels', () {
    List<Candle> trend(int step, double wick) {
      final last = (now ~/ step) * step - step;
      return [
        for (var i = 0; i < 60; i++)
          Candle(last - (59 - i) * step, 100 + i * 0.5,
              100 + i * 0.5 + wick, 100 + i * 0.5 - wick,
              100 + i * 0.5, 1),
      ];
    }
    final frames = {'15m': trend(900, 1), '30m': trend(1800, 1),
      '1h': trend(3600, 1), '4h': trend(14400, 8)};
    final advisor = PredictionAdvisor(useSessionFilter: false,
        usePlannedEntry: true);
    const quote = PublicQuote('XAUUSD', 129.4, 129.5, now, true);
    final base = advisor.evaluate('XAUUSD', quote, frames,
        {'state': 'BUY'}, now);
    expect(base['regime'], 'volatile');
    expect(base['entry'], isA<double>());
    expect(base['sl'], lessThan(base['entry'] as double));
    expect(base['tp'], greaterThan(base['entry'] as double));
    expect(base['entry'], lessThanOrEqualTo(quote.ask));
    final news = NewsAssessment(bias: 0.6, blackout: false, status: 'ok',
        articles: [NewsItem('Gold rallies', 'bullish', 'high', 0.6,
            DateTime.fromMillisecondsSinceEpoch(now * 1000, isUtc: true))]);
    final withNews = advisor.evaluate('XAUUSD', quote, frames,
        {'state': 'BUY'}, now, news: news);
    expect(withNews['sl'], lessThan(base['sl'] as double));
    expect(withNews['tp'], greaterThan(base['tp'] as double));
  });

  test('active setup has a bounded quality score; HOLD has none', () {
    List<Candle> trend(int step, {bool resistance = false}) {
      final last = (now ~/ step) * step - step;
      return [
        for (var i = 0; i < 60; i++)
          Candle(last - (59 - i) * step, 100 + i * 0.5,
              resistance && i == 42 ? 160 : 101 + i * 0.5,
              99 + i * 0.5, 100 + i * 0.5, 1),
      ];
    }
    final frames = {
      '15m': trend(900), '30m': trend(1800),
      '1h': trend(3600), '4h': trend(14400, resistance: true),
    };
    const advisor = PredictionAdvisor(useSessionFilter: false,
        usePlannedEntry: true);
    const quote = PublicQuote('XAUUSD', 129.4, 129.5, now, true);
    final active = advisor.evaluate('XAUUSD', quote, frames,
        {'state': 'BUY'}, now);
    expect(active['state'], 'BUY');
    expect(active['setup_score'], inInclusiveRange(0, 100));
    final hold = advisor.evaluate('XAUUSD', quote, frames,
        {'state': 'HOLD'}, now);
    expect(hold['state'], 'HOLD');
    expect(hold.containsKey('setup_score'), isFalse);
  });
}
