import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'public_feed.dart';
import 'advice_config.dart';
import 'prediction.dart';
import 'mobile_engine.dart';
import 'news_analysis.dart';

/// Runs the read-only public advice feed in Android's foreground service.
@pragma('vm:entry-point')
void backgroundMain() {
  WidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('trading_bot/background');
  final feed = PublicFeed();
  final advisors = {
    'BTCUSD': PublicAdvisor(),
    'XAUUSD': PublicAdvisor(),
  };
  final predictor = const PredictionAdvisor(usePlannedEntry: true);
  final newsFeed = NewsFeed();
  final frameCache = <String, Map<String, List<Candle>>>{};
  final frameCacheTime = <String, int>{};
  var busy = false;
  Future<void> refresh() async {
    if (busy) return;
    busy = true;
    try {
      for (final symbol in advisors.keys) {
        try {
          final quote = await feed.quote(symbol);
          final m5 = await feed.candles(symbol, '5m');
          final h1 = await feed.candles(symbol, '1h');
          final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
          final payload = advisors[symbol]!.evaluate(
            symbol,
            quote,
            m5,
            h1,
            now,
          );
          Map<String, Object?>? prediction;
          NewsAssessment? news;
          if (AdviceConfig.usePrediction) {
            try {
              var frames = frameCache[symbol];
              if (frames == null || now - (frameCacheTime[symbol] ?? 0) >= 300) {
                final fetched = await Future.wait([
                  feed.candles(symbol, '15m'),
                  feed.candles(symbol, '30m'),
                  feed.candles(symbol, '4h'),
                ]);
                frames = {'15m': fetched[0], '30m': fetched[1],
                  '1h': h1, '4h': fetched[2]};
                frameCache[symbol] = frames;
                frameCacheTime[symbol] = now;
              } else {
                frames = {...frames, '1h': h1};
              }
              news = AdviceConfig.useNewsAnalysis
                  ? await newsFeed.latest(symbol, DateTime.fromMillisecondsSinceEpoch(now * 1000, isUtc: true))
                  : null;
              prediction = predictor.evaluate(symbol, quote, frames, payload, now, news: news);
              if (news != null) {
                developer.log(jsonEncode({
                  'symbol': symbol,
                  'time': now,
                  'news_status': news.status,
                  'news_bias': news.bias,
                  'blackout': news.blackout,
                  'event': news.event,
                  'articles': [for (final item in news.articles) {
                    'title': item.title,
                    'sentiment': item.sentiment,
                    'impact': item.impact,
                    'confidence': item.confidence,
                    'published_at': item.publishedAt.toIso8601String(),
                  }],
                }), name: 'TradingBotNews');
              }
            } catch (error) {
              prediction = {'state': 'HOLD', 'detail': 'Data prediksi tidak tersedia: $error'};
            }
          }
          final shownPayload = prediction?['state'] == 'HOLD' &&
                  payload['state'] != 'HOLD' &&
                  !(prediction?['detail']?.toString().startsWith('Data prediksi tidak tersedia') ?? false)
              ? <String, Object?>{
                  ...payload,
                  'state': 'HOLD',
                  'detail': 'Filter prediksi: ${prediction?['detail']}',
                }
              : payload;
          await channel.invokeMethod<void>('signal', {
            ...shownPayload,
            if (prediction != null) 'prediction': prediction,
            if (news != null) 'news': {
              'status': news.status,
              'bias': news.bias,
              'blackout': news.blackout,
              'event': news.event,
              'headlines': [for (final item in news.articles.take(2)) {
                'title': item.title,
                'sentiment': item.sentiment,
                'impact': item.impact,
                'confidence': item.confidence,
              }],
            },
          });
          developer.log(jsonEncode({
            'symbol': symbol,
            'time': now,
            'old_signal': payload['state'],
            'old_entry': payload['entry'],
            'old_sl': payload['sl'],
            'old_tp': payload['tp'],
            'mtf_bias': prediction?['bias'] ?? 'unavailable',
            'news_bias': prediction?['news_bias'] ?? 'unavailable',
            'regime': prediction?['regime'] ?? 'unavailable',
            'timeframes': prediction?['timeframes'],
            'prediction_state': prediction?['state'] ?? 'unavailable',
            'final_state': shownPayload['state'],
            'prediction_entry': prediction?['entry'],
            'prediction_sl': prediction?['sl'],
            'prediction_tp': prediction?['tp'],
            'rr': prediction?['rr'],
            'reason': prediction?['detail'] ?? payload['detail'],
          }), name: 'TradingBotDecision');
        } catch (error) {
          await channel.invokeMethod<void>('signal', {
            'symbol': symbol,
            'state': 'ERROR',
            'detail': 'Feed publik tidak tersedia: $error',
            'source': 'biquote',
          });
        }
      }
    } finally {
      busy = false;
    }
  }
  unawaited(refresh());
  Timer.periodic(const Duration(seconds: 20), (_) => unawaited(refresh()));
}
