import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'advice_config.dart';
import 'best_setup.dart';
import 'live_candle_sync.dart';
import 'mobile_engine.dart';
import 'news_analysis.dart';
import 'prediction.dart';
import 'public_feed.dart';
import 'signal_tracker.dart';

/// Read-only public analysis for the Android MT5 overlay.
@pragma('vm:entry-point')
void backgroundMain() {
  WidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('trading_bot/background');
  final feed = PublicFeed();
  final predictor = const PredictionAdvisor(
    usePlannedEntry: true,
    useStructurePlan: true,
    usePullbackConfirmation: true,
    useMtfPrimary: true,
  );
  final scalpPredictor = const PredictionAdvisor(
    usePlannedEntry: true,
    useStructurePlan: true,
    useMtfPrimary: true,
    scalpMode: true,
  );
  const bestSetup = BestSetupAnalyzer();
  final newsFeed = NewsFeed();
  final frameCache = <String, Map<String, List<Candle>>>{};
  final frameCacheTime = <String, int>{};
  final liveCandles = <String, LiveCandleSync>{};
  final tracker = SignalTracker();
  final store = SignalStore();
  var trackerReady = !AdviceConfig.useSignalTracking;
  var trackerSaved = 0;
  var busy = false;
  var refreshQueued = false;

  Future<void> refresh() async {
    if (busy) return;
    busy = true;
    try {
      if (!trackerReady) {
        // A history that cannot be read is not overwritten: tracking stays
        // off for this run and the file is left for inspection.
        try {
          final saved = await store.load();
          if (saved != null) tracker.restore(saved);
          trackerReady = true;
        } catch (error) {
          developer.log('$error', name: 'TradingBotTracker');
        }
      }
      final scalping =
          await channel.invokeMethod<bool>('scalpingMode') ?? false;
      for (final symbol in ['BTCUSD', 'XAUUSD']) {
        try {
          final quote = await feed.quote(symbol);
          final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
          var frames = frameCache[symbol];
          if (frames == null || now - (frameCacheTime[symbol] ?? 0) >= 300) {
            final fetched = await Future.wait([
              feed.candles(symbol, '15m'),
              feed.candles(symbol, '30m'),
              feed.candles(symbol, '1h'),
              feed.candles(symbol, '4h'),
            ]);
            frames = {
              '15m': fetched[0],
              '30m': fetched[1],
              '1h': fetched[2],
              '4h': fetched[3],
            };
            frameCache[symbol] = frames;
            frameCacheTime[symbol] = now;
          }
          final existing = liveCandles[symbol];
          if (existing == null || !existing.matches(frames)) {
            liveCandles[symbol] = LiveCandleSync(frames);
          }
          liveCandles[symbol]!.update(quote.bid, quote.time);
          await channel.invokeMethod<void>('quote', {
            'symbol': symbol,
            'brokerSymbol': symbol,
            'source': 'public',
            'bid': quote.bid,
            'ask': quote.ask,
            'tickTime': quote.time,
          });

          NewsAssessment? news;
          Map<String, Object?> prediction;
          try {
            news = AdviceConfig.useNewsAnalysis
                ? await newsFeed.latest(
                    symbol,
                    DateTime.fromMillisecondsSinceEpoch(
                      now * 1000,
                      isUtc: true,
                    ),
                  )
                : null;
            prediction = (scalping ? scalpPredictor : predictor).evaluate(
              symbol,
              quote,
              frames,
              const {'state': 'HOLD'},
              now,
              news: news,
            );
          } catch (error) {
            prediction = {
              'state': 'HOLD',
              'detail': 'Data prediksi tidak tersedia: $error',
            };
          }
          Map<String, Object?>? best;
          try {
            best = bestSetup.analyze(symbol, quote, frames, news: news);
          } catch (error) {
            developer.log('$error', name: 'TradingBotBestSetup');
          }
          Map<String, String>? track;
          if (trackerReady && AdviceConfig.useSignalTracking) {
            try {
              final fresh = quote.open && (now - quote.time).abs() <= 30;
              if (fresh) {
                tracker.update(
                  symbol,
                  quote.bid,
                  quote.ask,
                  now,
                  m15: frames['15m']!,
                );
                tracker.observe(prediction, symbol, quote.bid, quote.ask, now);
              }
              final mode = scalping ? 'SCALPING' : 'REGULER';
              final plan = prediction['plan'];
              track = {
                'signal': tracker.summary(symbol, mode, 'SIGNAL'),
                'plan': tracker.summary(
                  symbol,
                  mode,
                  plan is Map && plan['plan_source'] == 'STRUCTURE'
                      ? 'PLAN_STRUCTURE'
                      : 'PLAN_ATR',
                ),
              };
              if (tracker.dirty && now - trackerSaved >= 15) {
                trackerSaved = now;
                await store.save(tracker);
              }
            } catch (error) {
              developer.log('$error', name: 'TradingBotTracker');
            }
          }
          final payload = <String, Object?>{
            'symbol': symbol,
            'state': prediction['state'] ?? 'HOLD',
            'detail': prediction['detail'] ?? 'Prediksi belum tersedia',
            'bid': quote.bid,
            'ask': quote.ask,
            'tickTime': quote.time,
            'digits': 2,
            'brokerSymbol': symbol,
            'source': 'public',
            'analysisMode': scalping ? 'SCALPING' : 'REGULER',
            if (prediction['entry'] != null) 'entry': prediction['entry'],
            if (prediction['sl'] != null) 'sl': prediction['sl'],
            if (prediction['tp'] != null) 'tp': prediction['tp'],
          };
          await channel.invokeMethod<void>('signal', {
            ...payload,
            'prediction': prediction,
            'track': ?track,
            'best': ?best,
            if (news != null)
              'news': {
                'status': news.status,
                'bias': news.bias,
                'blackout': news.blackout,
                'event': news.event,
                'headlines': [
                  for (final item in news.articles.take(2))
                    {
                      'title': item.title,
                      'sentiment': item.sentiment,
                      'impact': item.impact,
                      'confidence': item.confidence,
                    },
                ],
              },
          });
          developer.log(
            jsonEncode({
              'symbol': symbol,
              'time': now,
              'source': 'public',
              'mode': scalping ? 'SCALPING' : 'REGULER',
              'timeframes': prediction['timeframes'],
              'prediction_state': prediction['state'],
              'entry': prediction['entry'],
              'sl': prediction['sl'],
              'tp': prediction['tp'],
              'reason': prediction['detail'],
            }),
            name: 'TradingBotDecision',
          );
        } catch (error) {
          await channel.invokeMethod<void>('signal', {
            'symbol': symbol,
            'state': 'ERROR',
            'detail': 'Feed publik tidak tersedia: $error',
            'source': 'public',
            'analysisMode': scalping ? 'SCALPING' : 'REGULER',
          });
        }
      }
    } finally {
      busy = false;
    }
    if (refreshQueued) {
      refreshQueued = false;
      unawaited(refresh());
    }
  }

  // The overlay's Refresh button: drop cached candles and news, then run a
  // cycle now (or right after the one in progress).
  channel.setMethodCallHandler((call) async {
    if (call.method != 'refresh') return null;
    frameCacheTime.clear();
    newsFeed.invalidate();
    if (busy) {
      refreshQueued = true;
    } else {
      unawaited(refresh());
    }
    return null;
  });

  unawaited(refresh());
  Timer.periodic(const Duration(seconds: 5), (_) => unawaited(refresh()));
}
