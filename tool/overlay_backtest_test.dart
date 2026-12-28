import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:trading_bot/mobile_engine.dart';
import 'package:trading_bot/prediction.dart';
import 'package:trading_bot/public_feed.dart';
import 'package:trading_bot/advice_config.dart';

// Run explicitly: flutter test tool/overlay_backtest_test.dart --reporter expanded
// BTCUSDT spot is a proxy for BTCUSD public/Exness prices, not broker validation.
void main() {
  test(
    'chronological 70/30 overlay comparison on BTCUSDT proxy',
    () {
      final lines = File(
        'backend/data/btcusdt_2026-10_to_11_1m.csv',
      ).readAsLinesSync().skip(1);
      final minutes = <Candle>[];
      for (final line in lines) {
        final row = line.split(',');
        minutes.add(
          Candle(
            int.parse(row[0]),
            double.parse(row[1]),
            double.parse(row[2]),
            double.parse(row[3]),
            double.parse(row[4]),
            double.parse(row[5]),
          ),
        );
      }
      final frames = {
        5: aggregate(minutes, 5),
        15: aggregate(minutes, 15),
        30: aggregate(minutes, 30),
        60: aggregate(minutes, 60),
        240: aggregate(minutes, 240),
      };
      final cursors = {for (final period in frames.keys) period: 0};
      final baseline = _Account();
      final predicted = _Account();
      final pullback = _Account();
      final scalpOnly = _Account();
      final withScalping = _Account();
      final fourFrame = _Account();
      final m15Scalp = _Account();
      final oldAdvisor = PublicAdvisor();
      final predictor = const PredictionAdvisor(usePlannedEntry: true);
      final pullbackAdvisor = const PredictionAdvisor(
        usePlannedEntry: true,
        usePullbackConfirmation: true,
      );
      final scalpAdvisor = const PredictionAdvisor(
        usePlannedEntry: true,
        usePullbackConfirmation: true,
        useScalpFallback: true,
      );
      final fourFrameAdvisor = const PredictionAdvisor(
        usePlannedEntry: true,
        usePullbackConfirmation: true,
        useMtfPrimary: true,
      );
      final m15ScalpAdvisor = const PredictionAdvisor(
        usePlannedEntry: true,
        useMtfPrimary: true,
        scalpMode: true,
      );
      final ablations = <String, PredictionAdvisor>{
        'no_mtf': const PredictionAdvisor(
          useMtfFilter: false,
          usePlannedEntry: true,
        ),
        'no_regime': const PredictionAdvisor(
          useRegimeFilter: false,
          usePlannedEntry: true,
        ),
        'old_sltp': const PredictionAdvisor(
          useAtrSltp: false,
          usePlannedEntry: true,
        ),
      };
      final ablationAccounts = {
        for (final key in ablations.keys) key: _Account(),
      };
      final ablationSetups = {for (final key in ablations.keys) key: 0};
      final start = minutes.length * 7 ~/ 10;
      var oldSetups = 0;
      var predictedSetups = 0;
      var pullbackSetups = 0;
      var scalpSetups = 0;
      var combinedSetups = 0;
      var fourFrameSetups = 0;
      var m15ScalpSetups = 0;
      final reasons = <String, int>{};
      for (var i = 0; i < minutes.length; i++) {
        final bar = minutes[i];
        baseline.mark(bar);
        predicted.mark(bar);
        pullback.mark(bar);
        scalpOnly.mark(bar);
        withScalping.mark(bar);
        fourFrame.mark(bar);
        m15Scalp.mark(bar);
        for (final account in ablationAccounts.values) {
          account.mark(bar);
        }
        for (final period in frames.keys) {
          final source = frames[period]!;
          while (cursors[period]! < source.length &&
              source[cursors[period]!].time + period * 60 <= bar.time) {
            cursors[period] = cursors[period]! + 1;
          }
        }
        if (i < start || bar.time % 300 != 0) continue;
        List<Candle> recent(int period) {
          final source = frames[period]!;
          final end = cursors[period]!;
          return source.sublist(math.max(0, end - 180), end);
        }

        final spread = bar.open * 0.0002;
        final quote = PublicQuote(
          'BTCUSD',
          bar.open - spread / 2,
          bar.open + spread / 2,
          bar.time,
          true,
        );
        final old = oldAdvisor.evaluate(
          'BTCUSD',
          quote,
          recent(5),
          recent(60),
          bar.time,
        );
        final frameMap = {
          '5m': recent(5),
          '15m': recent(15),
          '30m': recent(30),
          '1h': recent(60),
          '4h': recent(240),
        };
        final next = predictor.evaluate(
          'BTCUSD',
          quote,
          frameMap,
          old,
          bar.time,
        );
        final pullbackSignal = pullbackAdvisor.evaluate(
          'BTCUSD',
          quote,
          frameMap,
          old,
          bar.time,
        );
        final scalpSignal = scalpAdvisor.evaluate(
          'BTCUSD',
          quote,
          frameMap,
          old,
          bar.time,
        );
        final fourFrameSignal = fourFrameAdvisor.evaluate(
          'BTCUSD',
          quote,
          {
            for (final key in ['15m', '30m', '1h', '4h']) key: frameMap[key]!,
          },
          const {'state': 'HOLD'},
          bar.time,
        );
        final m15ScalpSignal = m15ScalpAdvisor.evaluate(
          'BTCUSD',
          quote,
          {
            for (final key in ['15m', '30m', '1h', '4h']) key: frameMap[key]!,
          },
          const {'state': 'HOLD'},
          bar.time,
        );
        if (old['state'] == 'BUY' || old['state'] == 'SELL') {
          final reason = next['detail']?.toString() ?? '';
          reasons[reason] = (reasons[reason] ?? 0) + 1;
        }
        if (old['state'] == 'BUY' || old['state'] == 'SELL') {
          oldSetups++;
          baseline.enter(old, bar);
        }
        if (next['state'] == 'BUY' || next['state'] == 'SELL') {
          predictedSetups++;
          final entry = (next['entry'] as num).toDouble();
          final sl = (next['sl'] as num).toDouble();
          final tp = (next['tp'] as num).toDouble();
          expect((entry - sl).abs(), greaterThanOrEqualTo(250));
          expect((tp - entry).abs(), greaterThanOrEqualTo(500));
          expect(
            (tp - entry).abs() / (entry - sl).abs(),
            greaterThanOrEqualTo(1.99),
          );
          predicted.enter(next, bar, limit: true);
        }
        if (pullbackSignal['state'] == 'BUY' ||
            pullbackSignal['state'] == 'SELL') {
          pullbackSetups++;
          pullback.enter(pullbackSignal, bar, limit: true);
        }
        if (scalpSignal['state'] == 'BUY' || scalpSignal['state'] == 'SELL') {
          combinedSetups++;
          final isScalp = scalpSignal['mode'] == 'SCALPING';
          withScalping.enter(scalpSignal, bar, limit: !isScalp);
          if (isScalp) {
            scalpSetups++;
            scalpOnly.enter(scalpSignal, bar);
          }
        }
        if (fourFrameSignal['state'] == 'BUY' ||
            fourFrameSignal['state'] == 'SELL') {
          fourFrameSetups++;
          fourFrame.enter(fourFrameSignal, bar, limit: true);
        }
        if (m15ScalpSignal['state'] == 'BUY' ||
            m15ScalpSignal['state'] == 'SELL') {
          m15ScalpSetups++;
          m15Scalp.enter(m15ScalpSignal, bar, limit: true);
        }
        for (final entry in ablations.entries) {
          final variant = entry.value.evaluate(
            'BTCUSD',
            quote,
            frameMap,
            old,
            bar.time,
          );
          if (variant['state'] == 'BUY' || variant['state'] == 'SELL') {
            ablationSetups[entry.key] = ablationSetups[entry.key]! + 1;
            ablationAccounts[entry.key]!.enter(variant, bar, limit: true);
          }
        }
      }
      baseline.finish(minutes.last);
      predicted.finish(minutes.last);
      pullback.finish(minutes.last);
      scalpOnly.finish(minutes.last);
      withScalping.finish(minutes.last);
      fourFrame.finish(minutes.last);
      m15Scalp.finish(minutes.last);
      for (final account in ablationAccounts.values) {
        account.finish(minutes.last);
      }
      print(
        'BTCUSDT proxy OOS 30%; spread=0.02%, slippage=0.01%/side, fee=0.1%/side',
      );
      print(
        'old setups=$oldSetups trades=${baseline.trades} winRate=${baseline.winRate.toStringAsFixed(3)} '
        'PF=${baseline.profitFactor?.toStringAsFixed(3) ?? 'n/a'} maxDD=${baseline.maxDrawdown.toStringAsFixed(3)} '
        'avgRR=${baseline.averageRr.toStringAsFixed(2)} avgMinutes=${baseline.averageMinutes.toStringAsFixed(1)} '
        'forced=${baseline.forcedCloses}',
      );
      print(
        'prediction setups=$predictedSetups trades=${predicted.trades} winRate=${predicted.winRate.toStringAsFixed(3)} '
        'PF=${predicted.profitFactor?.toStringAsFixed(3) ?? 'n/a'} maxDD=${predicted.maxDrawdown.toStringAsFixed(3)} '
        'avgRR=${predicted.averageRr.toStringAsFixed(2)} avgMinutes=${predicted.averageMinutes.toStringAsFixed(1)} '
        'forced=${predicted.forcedCloses}',
      );
      print(
        'trend_pullback setups=$pullbackSetups trades=${pullback.trades} return=${pullback.returnPct.toStringAsFixed(2)}% winRate=${pullback.winRate.toStringAsFixed(3)} '
        'PF=${pullback.profitFactor?.toStringAsFixed(3) ?? 'n/a'} maxDD=${pullback.maxDrawdown.toStringAsFixed(3)} '
        'avgRR=${pullback.averageRr.toStringAsFixed(2)} avgMinutes=${pullback.averageMinutes.toStringAsFixed(1)} '
        'forced=${pullback.forcedCloses}',
      );
      print(
        'scalp_only setups=$scalpSetups trades=${scalpOnly.trades} '
        'return=${scalpOnly.returnPct.toStringAsFixed(2)}% '
        'winRate=${scalpOnly.winRate.toStringAsFixed(3)} '
        'PF=${scalpOnly.profitFactor?.toStringAsFixed(3) ?? 'n/a'} '
        'maxDD=${scalpOnly.maxDrawdown.toStringAsFixed(3)} '
        'avgMinutes=${scalpOnly.averageMinutes.toStringAsFixed(1)} '
        'forced=${scalpOnly.forcedCloses}',
      );
      print(
        'trend_plus_scalp setups=$combinedSetups trades=${withScalping.trades} '
        'return=${withScalping.returnPct.toStringAsFixed(2)}% '
        'winRate=${withScalping.winRate.toStringAsFixed(3)} '
        'PF=${withScalping.profitFactor?.toStringAsFixed(3) ?? 'n/a'} '
        'maxDD=${withScalping.maxDrawdown.toStringAsFixed(3)} '
        'avgMinutes=${withScalping.averageMinutes.toStringAsFixed(1)} '
        'forced=${withScalping.forcedCloses}',
      );
      print(
        'four_frame_no_m5 setups=$fourFrameSetups trades=${fourFrame.trades} '
        'return=${fourFrame.returnPct.toStringAsFixed(2)}% '
        'winRate=${fourFrame.winRate.toStringAsFixed(3)} '
        'PF=${fourFrame.profitFactor?.toStringAsFixed(3) ?? 'n/a'} '
        'maxDD=${fourFrame.maxDrawdown.toStringAsFixed(3)} '
        'forced=${fourFrame.forcedCloses}',
      );
      print(
        'm15_m30_scalp setups=$m15ScalpSetups trades=${m15Scalp.trades} '
        'return=${m15Scalp.returnPct.toStringAsFixed(2)}% '
        'winRate=${m15Scalp.winRate.toStringAsFixed(3)} '
        'PF=${m15Scalp.profitFactor?.toStringAsFixed(3) ?? 'n/a'} '
        'maxDD=${m15Scalp.maxDrawdown.toStringAsFixed(3)} '
        'forced=${m15Scalp.forcedCloses}',
      );
      print('prediction reasons=$reasons');
      for (final entry in ablationAccounts.entries) {
        final account = entry.value;
        print(
          '${entry.key} setups=${ablationSetups[entry.key]} trades=${account.trades} '
          'winRate=${account.winRate.toStringAsFixed(3)} PF=${account.profitFactor?.toStringAsFixed(3) ?? 'n/a'} '
          'maxDD=${account.maxDrawdown.toStringAsFixed(3)} avgRR=${account.averageRr.toStringAsFixed(2)} '
          'avgMinutes=${account.averageMinutes.toStringAsFixed(1)} forced=${account.forcedCloses}',
        );
      }
      expect(oldSetups, greaterThanOrEqualTo(0));
      expect(scalpSetups, greaterThan(0));
      expect(scalpOnly.trades, greaterThan(0));
      expect(combinedSetups, pullbackSetups + scalpSetups);
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}

class _Account {
  double equity = 10000, peak = 10000, maxDrawdown = 0;
  double wins = 0, losses = 0, rrSum = 0, durationSum = 0;
  int trades = 0, winCount = 0, forcedCloses = 0;
  _Position? position;
  _Pending? pending;

  void enter(Map<String, Object?> setup, Candle bar, {bool limit = false}) {
    if (position != null) return;
    if (limit) {
      pending = _Pending(setup, bar.time);
      return;
    }
    _activate(setup, bar.time);
  }

  void _activate(Map<String, Object?> setup, int time) {
    final entry = (setup['entry'] as num).toDouble();
    final sl = (setup['sl'] as num).toDouble();
    final tp = (setup['tp'] as num).toDouble();
    final buy = setup['state'] == 'BUY';
    final distance = (entry - sl).abs();
    if (distance <= 0) return;
    final quantity = math.min(
      equity * 0.01 / (distance + entry * 0.0012),
      equity / entry,
    );
    if (quantity <= 0) return;
    position = _Position(time, entry, sl, tp, buy, quantity);
    rrSum += (tp - entry).abs() / distance;
  }

  void mark(Candle bar) {
    final plan = pending;
    var justFilled = false;
    if (position == null && plan != null) {
      final age = bar.time - plan.time;
      if (age > AdviceConfig.entryPlanValidityMinutes * 60) {
        pending = null;
      } else if (age > 0) {
        final entry = (plan.setup['entry'] as num).toDouble();
        final buy = plan.setup['state'] == 'BUY';
        if ((buy && bar.low <= entry) || (!buy && bar.high >= entry)) {
          _activate(plan.setup, bar.time);
          pending = null;
          justFilled = true;
        }
      }
    }
    final p = position;
    if (p == null || (bar.time <= p.time && !justFilled)) return;
    final exit = p.buy
        ? (bar.low <= p.sl
              ? p.sl
              : bar.high >= p.tp
              ? p.tp
              : null)
        : (bar.high >= p.sl
              ? p.sl
              : bar.low <= p.tp
              ? p.tp
              : null);
    if (exit != null) _exit(exit, bar.time);
  }

  void finish(Candle bar) {
    if (position != null) {
      forcedCloses++;
      _exit(bar.close, bar.time);
    }
  }

  void _exit(double price, int time) {
    final p = position!;
    final adjusted = price * (p.buy ? 0.9999 : 1.0001);
    final entryAdjusted = p.entry * (p.buy ? 1.0001 : 0.9999);
    final gross = (adjusted - entryAdjusted) * p.quantity * (p.buy ? 1 : -1);
    final pnl = gross - (entryAdjusted + adjusted) * p.quantity * 0.001;
    equity += pnl;
    peak = math.max(peak, equity);
    maxDrawdown = math.max(maxDrawdown, (peak - equity) / peak);
    if (pnl > 0) {
      wins += pnl;
      winCount++;
    } else {
      losses -= pnl;
    }
    trades++;
    durationSum += (time - p.time) / 60;
    position = null;
  }

  double get winRate => trades == 0 ? 0 : winCount / trades;
  double get returnPct => (equity / 10000 - 1) * 100;
  double? get profitFactor => losses == 0 ? null : wins / losses;
  double get averageRr => trades == 0 ? 0 : rrSum / trades;
  double get averageMinutes => trades == 0 ? 0 : durationSum / trades;
}

class _Position {
  const _Position(
    this.time,
    this.entry,
    this.sl,
    this.tp,
    this.buy,
    this.quantity,
  );
  final int time;
  final double entry, sl, tp, quantity;
  final bool buy;
}

class _Pending {
  const _Pending(this.setup, this.time);
  final Map<String, Object?> setup;
  final int time;
}
