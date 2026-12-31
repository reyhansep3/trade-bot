import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:trading_bot/advice_config.dart';
import 'package:trading_bot/mobile_engine.dart';
import 'package:trading_bot/prediction.dart';
import 'package:trading_bot/public_feed.dart';

// Run explicitly:
//   flutter test tool/atr_fallback_backtest_test.dart --reporter expanded
//
// Replays the always-on scenario of the Rencana Entry page (`plan` in the
// advisor result), exactly as displayed: no session, news, regime or
// confirmation gate decides whether it is taken. Plans are split by source:
// ATR is the EMA/ATR pullback fallback shown when the structure planner
// rejects the chart, STRUCTURE is the planner's own level, for comparison.
//
// Every 5 minutes the current plan replaces the resting limit order, the way
// a user would retype what the panel shows. An order is dropped after
// AdviceConfig.entryPlanValidityMinutes. One position at a time per source.
//
// Data, costs and fill rules are the same as structure_backtest_test.dart:
// proxy prices treated as bid, a buy fills on ask and closes on bid, and the
// stop wins when a base candle contains both the stop and the target.

class _Market {
  const _Market(
    this.label,
    this.symbol,
    this.path,
    this.baseSeconds,
    this.spread,
    this.slippage,
  );
  final String label, symbol, path;
  final int baseSeconds;
  final double spread, slippage;
}

const _markets = [
  _Market(
    'XAUUSD proxy (GC=F 5m, 15 Oct-24 Dec 2026)',
    'XAUUSD',
    'backend/data/gcf_gold_2026-10_to_12_5m.csv',
    300,
    0.30,
    0.05,
  ),
  _Market(
    'BTCUSD proxy (BTCUSDT 1m, Oct-Nov 2026)',
    'BTCUSD',
    'backend/data/btcusdt_2026-10_to_11_1m.csv',
    60,
    20,
    3,
  ),
];

List<Candle> _load(String path) {
  final bars = <Candle>[];
  for (final line in File(path).readAsLinesSync().skip(1)) {
    final row = line.split(',');
    if (row.length < 6) continue;
    bars.add(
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
  return bars;
}

/// Time-bucketed bars. A bucket is kept when at least 60% of its base candles
/// exist, so session breaks do not delete the higher timeframes.
List<Candle> _bucket(List<Candle> base, int baseSeconds, int seconds) {
  final result = <Candle>[];
  final needed = (seconds / baseSeconds * 0.6).ceil();
  for (var i = 0; i < base.length;) {
    final bucket = base[i].time ~/ seconds;
    final start = i;
    var high = base[i].high, low = base[i].low, volume = 0.0;
    while (i < base.length && base[i].time ~/ seconds == bucket) {
      high = math.max(high, base[i].high);
      low = math.min(low, base[i].low);
      volume += base[i].volume;
      i++;
    }
    if (i - start >= needed) {
      result.add(
        Candle(
          bucket * seconds,
          base[start].open,
          high,
          low,
          base[i - 1].close,
          volume,
        ),
      );
    }
  }
  return result;
}

double _atr(List<Candle> bars, int end) {
  const period = 14;
  if (end <= period) return 0;
  var sum = 0.0;
  for (var i = end - period; i < end; i++) {
    final previous = bars[i - 1].close;
    sum += math.max(
      bars[i].high - bars[i].low,
      math.max((bars[i].high - previous).abs(), (bars[i].low - previous).abs()),
    );
  }
  return sum / period;
}

void main() {
  for (final market in _markets) {
    test(
      'plan page replay: ${market.label}',
      () {
        final base = _load(market.path);
        const periods = {'15m': 900, '30m': 1800, '1h': 3600, '4h': 14400};
        final frames = {
          for (final item in periods.entries)
            item.key: _bucket(base, market.baseSeconds, item.value),
        };
        final split = base.length * 7 ~/ 10;
        const advisors = <String, PredictionAdvisor>{
          'reguler': PredictionAdvisor(
            usePlannedEntry: true,
            useStructurePlan: true,
            usePullbackConfirmation: true,
            useMtfPrimary: true,
          ),
          'scalping': PredictionAdvisor(
            usePlannedEntry: true,
            useStructurePlan: true,
            useMtfPrimary: true,
            scalpMode: true,
          ),
        };
        print('\n=== ${market.label} ===');
        print(
          'spread=${market.spread} slippage=${market.slippage}/side, '
          'no commission, risk 1% of equity per trade',
        );
        const segments = {
          'first 70%': [0, 7],
          'last 30%': [7, 10],
          'all data': [0, 10],
        };
        for (final segment in segments.entries) {
          final from = segment.value[0] == 0 ? 600 : split;
          final to = segment.value[1] == 7 ? split : base.length;
          for (final entry in advisors.entries) {
            final scalp = entry.key == 'scalping';
            final accounts = {
              'ATR': _Account(market.spread, market.slippage),
              'STRUCTURE': _Account(market.spread, market.slippage),
            };
            final cursors = {for (final key in periods.keys) key: 0};
            var checks = 0;
            for (var i = 0; i < to; i++) {
              final bar = base[i];
              if (i >= from) {
                for (final account in accounts.values) {
                  account.mark(bar);
                }
              }
              for (final item in periods.entries) {
                final source = frames[item.key]!;
                var cursor = cursors[item.key]!;
                while (cursor < source.length &&
                    source[cursor].time + item.value <= bar.time) {
                  cursor++;
                }
                cursors[item.key] = cursor;
              }
              if (i < from || bar.time % 300 != 0) continue;
              final result = entry.value.evaluate(
                market.symbol,
                PublicQuote(
                  market.symbol,
                  bar.open,
                  bar.open + market.spread,
                  bar.time,
                  true,
                ),
                {
                  for (final key in periods.keys)
                    key: frames[key]!.sublist(
                      math.max(0, cursors[key]! - 180),
                      cursors[key]!,
                    ),
                },
                const {'state': 'HOLD'},
                bar.time,
              );
              checks++;
              final plan = result['plan'];
              if (plan is! Map) continue;
              final key = scalp ? '15m' : '1h';
              accounts[plan['plan_source'] == 'STRUCTURE'
                      ? 'STRUCTURE'
                      : 'ATR']!
                  .place(
                    plan,
                    bar,
                    _atr(frames[key]!, cursors[key]!),
                    (result['regime'] ?? 'unknown').toString(),
                  );
            }
            for (final item in accounts.entries) {
              final account = item.value..finish(base[to - 1]);
              final breakEven = account.trades == 0
                  ? 0.0
                  : 1 / (1 + account.averageRr);
              print(
                '[${segment.key}] ${entry.key.padRight(8)} '
                '${item.key.padRight(9)} checks=$checks '
                'shown=${account.shown} trades=${account.trades} '
                '(tp=${account.targets} sl=${account.stops} '
                'open=${account.forced}) '
                'win=${(account.winRate * 100).toStringAsFixed(1)}% '
                '(needs ${(breakEven * 100).toStringAsFixed(1)}%) '
                'PF=${account.profitFactor?.toStringAsFixed(2) ?? 'n/a'} '
                'net=${account.netR.toStringAsFixed(1)}R '
                'avg=${account.averageR.toStringAsFixed(3)}R '
                'return=${account.returnPct.toStringAsFixed(1)}% '
                'maxDD=${(account.maxDrawdown * 100).toStringAsFixed(1)}% '
                'avgRR=1:${account.averageRr.toStringAsFixed(2)} '
                'avgSL=${account.averageRiskAtr.toStringAsFixed(2)}ATR '
                'avgHours=${(account.averageMinutes / 60).toStringAsFixed(1)}',
              );
              if (item.key == 'ATR' && segment.key == 'all data') {
                for (final tag in account.byTag.entries) {
                  final t = tag.value;
                  print(
                    '    ${tag.key.padRight(22)} trades=${t.trades} '
                    'win=${(t.wins / t.trades * 100).toStringAsFixed(1)}% '
                    'net=${t.netR.toStringAsFixed(1)}R '
                    'avg=${(t.netR / t.trades).toStringAsFixed(3)}R',
                  );
                }
              }
            }
          }
        }
      },
      timeout: const Timeout(Duration(minutes: 20)),
    );
  }
}

class _Tally {
  int trades = 0, wins = 0;
  double netR = 0;
}

class _Account {
  _Account(this.spread, this.slippage);
  final double spread, slippage;
  double equity = 10000, peak = 10000, maxDrawdown = 0;
  double wins = 0, losses = 0, netR = 0;
  double rrSum = 0, riskAtrSum = 0, minutes = 0;
  int shown = 0, trades = 0, winCount = 0;
  int targets = 0, stops = 0, forced = 0;
  final byTag = <String, _Tally>{};
  _Position? position;
  _Pending? pending;

  /// The plan computed at this candle's open becomes the resting order; the
  /// rest of the candle can already fill it.
  void place(
    Map<dynamic, dynamic> plan,
    Candle bar,
    double atr,
    String regime,
  ) {
    shown++;
    if (position != null) return;
    final entry = (plan['entry'] as num).toDouble();
    final sl = (plan['sl'] as num).toDouble();
    final tp = (plan['tp'] as num).toDouble();
    final buy = plan['direction'] == 'BUY';
    if ((entry - sl) * (buy ? 1 : -1) <= 0) return;
    pending = _Pending(entry, sl, tp, buy, bar.time, atr, [
      'regime $regime',
      buy ? 'side BUY' : 'side SELL',
    ]);
    mark(bar);
  }

  void mark(Candle bar) {
    final plan = pending;
    if (position == null && plan != null) {
      final age = bar.time - plan.time;
      if (age > AdviceConfig.entryPlanValidityMinutes * 60) {
        pending = null;
      } else if (age >= 0 &&
          (plan.buy
              ? bar.low + spread <= plan.entry
              : bar.high >= plan.entry)) {
        final risk = (plan.entry - plan.sl).abs();
        position = _Position(plan, bar.time, equity * 0.01 / risk, risk);
        rrSum += (plan.tp - plan.entry).abs() / risk;
        if (plan.atr > 0) riskAtrSum += risk / plan.atr;
        pending = null;
      }
    }
    final p = position;
    if (p == null) return;
    // Buys close on bid, sells close on ask.
    final stopped = p.plan.buy
        ? bar.low <= p.plan.sl
        : bar.high + spread >= p.plan.sl;
    final reached = p.plan.buy
        ? bar.high >= p.plan.tp
        : bar.low + spread <= p.plan.tp;
    if (stopped) {
      stops++;
      _close(p.plan.sl, bar.time);
    } else if (reached) {
      targets++;
      _close(p.plan.tp, bar.time);
    }
  }

  void finish(Candle bar) {
    final p = position;
    if (p == null) return;
    forced++;
    _close(p.plan.buy ? bar.close : bar.close + spread, bar.time);
  }

  void _close(double price, int time) {
    final p = position!;
    final move = (price - p.plan.entry) * (p.plan.buy ? 1 : -1) - slippage * 2;
    final pnl = move * p.quantity;
    final r = move / p.risk;
    equity += pnl;
    netR += r;
    peak = math.max(peak, equity);
    maxDrawdown = math.max(maxDrawdown, (peak - equity) / peak);
    if (pnl > 0) {
      wins += pnl;
      winCount++;
    } else {
      losses -= pnl;
    }
    for (final tag in p.plan.tags) {
      final tally = byTag.putIfAbsent(tag, _Tally.new)
        ..trades += 1
        ..netR += r;
      if (pnl > 0) tally.wins++;
    }
    trades++;
    minutes += (time - p.time) / 60;
    position = null;
  }

  double get winRate => trades == 0 ? 0 : winCount / trades;
  double get returnPct => (equity / 10000 - 1) * 100;
  double? get profitFactor => losses == 0 ? null : wins / losses;
  double get averageR => trades == 0 ? 0 : netR / trades;
  double get averageRr => trades == 0 ? 0 : rrSum / trades;
  double get averageRiskAtr => trades == 0 ? 0 : riskAtrSum / trades;
  double get averageMinutes => trades == 0 ? 0 : minutes / trades;
}

class _Position {
  const _Position(this.plan, this.time, this.quantity, this.risk);
  final _Pending plan;
  final int time;
  final double quantity, risk;
}

class _Pending {
  const _Pending(
    this.entry,
    this.sl,
    this.tp,
    this.buy,
    this.time,
    this.atr,
    this.tags,
  );
  final double entry, sl, tp, atr;
  final bool buy;
  final int time;
  final List<String> tags;
}
