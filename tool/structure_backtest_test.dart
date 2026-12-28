import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:trading_bot/mobile_engine.dart';
import 'package:trading_bot/prediction.dart';
import 'package:trading_bot/public_feed.dart';
import 'package:trading_bot/advice_config.dart';
import 'package:trading_bot/structure_plan.dart';

// Run explicitly:
//   flutter test tool/structure_backtest_test.dart --reporter expanded
//
// Replays the two advisors the MT5 overlay actually runs (Reguler and
// Scalping, both with the structure plan) over historical candles.
//
// Both datasets are proxies, not broker prices: BTCUSDT spot stands in for
// BTCUSD and the GC=F gold future stands in for XAUUSD. Costs are an assumed
// CFD-style spread plus slippage, with no commission.
//
// Prices in the files are treated as bid. A buy fills at ask, so a buy limit
// needs the bid low to reach entry - spread; its stop and target are hit on
// bid. Sells are mirrored. When a stop and a target fall inside the same base
// candle the stop wins.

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

void main() {
  for (final market in _markets) {
    test(
      'structure plan replay: ${market.label}',
      () {
        final base = _load(market.path);
        const periods = {'15m': 900, '30m': 1800, '1h': 3600, '4h': 14400};
        final frames = {
          for (final item in periods.entries)
            item.key: _bucket(base, market.baseSeconds, item.value),
        };
        final split = base.length * 7 ~/ 10;
        final advisors = <String, PredictionAdvisor>{
          'reguler': const PredictionAdvisor(
            usePlannedEntry: true,
            useStructurePlan: true,
            usePullbackConfirmation: true,
            useMtfPrimary: true,
          ),
          'scalping': const PredictionAdvisor(
            usePlannedEntry: true,
            useStructurePlan: true,
            useMtfPrimary: true,
            scalpMode: true,
          ),
          // Research variants, tuning segment only: BT_VARIANTS=grid
          if (Platform.environment['BT_VARIANTS'] == 'grid')
            for (final rr in const [
              [1.0, 1.5],
              [1.2, 2.0],
              [1.5, 2.5],
              [2.0, 3.0],
            ])
              for (final strict in const [false, true])
                for (final scalp in const [true, false])
                  '${scalp ? 'scalping' : 'reguler'} rr${rr[0]}-${rr[1]}'
                      '${strict ? ' strict' : ''}': PredictionAdvisor(
                    usePlannedEntry: true,
                    useStructurePlan: true,
                    usePullbackConfirmation: !scalp,
                    useMtfPrimary: true,
                    scalpMode: scalp,
                    planner: StructurePlanner(
                      minRewardRisk: rr[0],
                      maxRewardRisk: rr[1],
                      strictStructure: strict,
                    ),
                  ),
        };
        final only = Platform.environment['BT_SEGMENT'];
        print('\n=== ${market.label} ===');
        print(
          'spread=${market.spread} slippage=${market.slippage}/side, '
          'no commission, risk 1% of equity per trade',
        );
        for (final segment in const ['tuning 70%', 'held-out 30%']) {
          if (only != null && !segment.startsWith(only)) continue;
          final from = segment.startsWith('tuning') ? 600 : split;
          final to = segment.startsWith('tuning') ? split : base.length;
          for (final entry in advisors.entries) {
            final account = _Account(market.spread, market.slippage);
            final cursors = {for (final key in periods.keys) key: 0};
            final reasons = <String, int>{};
            var checks = 0, plans = 0;
            for (var i = 0; i < to; i++) {
              final bar = base[i];
              if (i >= from) account.mark(bar);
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
              final quote = PublicQuote(
                market.symbol,
                bar.open,
                bar.open + market.spread,
                bar.time,
                true,
              );
              final signal = entry.value.evaluate(
                market.symbol,
                quote,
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
              if (signal['entry'] != null) plans++;
              final state = signal['state'];
              if (state == 'BUY' || state == 'SELL') {
                final atr = _atr(
                  frames[entry.key.startsWith('scalping') ? '15m' : '1h']!,
                  cursors[entry.key.startsWith('scalping') ? '15m' : '1h']!,
                );
                account.enter(signal, bar, atr);
              } else {
                final reason = (signal['plan_reason'] ?? signal['detail'] ?? '')
                    .toString();
                final key = reason.length > 46
                    ? reason.substring(0, 46)
                    : reason;
                reasons[key] = (reasons[key] ?? 0) + 1;
              }
            }
            account.finish(base[to - 1]);
            final top = reasons.entries.toList()
              ..sort((a, b) => b.value.compareTo(a.value));
            print(
              '[$segment] ${entry.key.padRight(28)} '
              'checks=$checks plans=$plans signals=${account.signals} '
              'trades=${account.trades} (tp=${account.targets} '
              'sl=${account.stops} open=${account.forced}) '
              'win=${(account.winRate * 100).toStringAsFixed(1)}% '
              'PF=${account.profitFactor?.toStringAsFixed(2) ?? 'n/a'} '
              'net=${account.netR.toStringAsFixed(1)}R '
              'return=${account.returnPct.toStringAsFixed(2)}% '
              'maxDD=${(account.maxDrawdown * 100).toStringAsFixed(1)}% '
              'avgRR=1:${account.averageRr.toStringAsFixed(2)} '
              'avgSL=${account.averageRisk.toStringAsFixed(2)} '
              '(${account.averageRiskAtr.toStringAsFixed(2)} ATR) '
              'avgTP=${account.averageReward.toStringAsFixed(2)} '
              'avgHours=${(account.averageMinutes / 60).toStringAsFixed(1)}',
            );
            if (Platform.environment['BT_VARIANTS'] != 'grid') {
              print(
                '    waiting reasons: '
                '${top.take(4).map((e) => '${e.value}x ${e.key}').join(' | ')}',
              );
            }
          }
        }
      },
      timeout: const Timeout(Duration(minutes: 10)),
    );
  }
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

class _Account {
  _Account(this.spread, this.slippage);
  final double spread, slippage;
  double equity = 10000, peak = 10000, maxDrawdown = 0;
  double wins = 0, losses = 0, netR = 0;
  double rrSum = 0, riskSum = 0, riskAtrSum = 0, rewardSum = 0, minutes = 0;
  int signals = 0, trades = 0, winCount = 0;
  int targets = 0, stops = 0, forced = 0;
  _Position? position;
  _Pending? pending;

  void enter(Map<String, Object?> setup, Candle bar, double atr) {
    signals++;
    if (position != null) return;
    final plan = _Pending(setup, bar.time, atr);
    if (setup['entry_type'] == 'MARKET') {
      // Filled at the quoted price the signal was computed from, which is
      // this candle's open, so the rest of the candle can already hit a level.
      pending = null;
      _open(plan, (setup['entry'] as num).toDouble(), bar.time);
      _manage(bar);
      return;
    }
    pending = plan;
  }

  void mark(Candle bar) {
    final plan = pending;
    if (position == null && plan != null) {
      final age = bar.time - plan.time;
      if (age > AdviceConfig.entryPlanValidityMinutes * 60) {
        pending = null;
      } else if (age >= 0) {
        final entry = (plan.setup['entry'] as num).toDouble();
        final buy = plan.setup['state'] == 'BUY';
        if (buy ? bar.low + spread <= entry : bar.high >= entry) {
          _open(plan, entry, bar.time);
          pending = null;
        }
      }
    }
    _manage(bar);
  }

  void _manage(Candle bar) {
    final p = position;
    if (p == null) return;
    // Buys close on bid, sells close on ask.
    final stopped = p.buy ? bar.low <= p.sl : bar.high + spread >= p.sl;
    final reached = p.buy ? bar.high >= p.tp : bar.low + spread <= p.tp;
    if (stopped) {
      stops++;
      _close(p.sl, bar.time);
    } else if (reached) {
      targets++;
      _close(p.tp, bar.time);
    }
  }

  void _open(_Pending plan, double entry, int time) {
    final sl = (plan.setup['sl'] as num).toDouble();
    final tp = (plan.setup['tp'] as num).toDouble();
    final buy = plan.setup['state'] == 'BUY';
    final risk = (entry - sl).abs();
    if (risk <= 0) return;
    position = _Position(time, entry, sl, tp, buy, equity * 0.01 / risk, risk);
    rrSum += (tp - entry).abs() / risk;
    riskSum += risk;
    rewardSum += (tp - entry).abs();
    if (plan.atr > 0) riskAtrSum += risk / plan.atr;
  }

  void finish(Candle bar) {
    final p = position;
    if (p == null) return;
    forced++;
    _close(p.buy ? bar.close : bar.close + spread, bar.time);
  }

  void _close(double price, int time) {
    final p = position!;
    final move = (price - p.entry) * (p.buy ? 1 : -1) - slippage * 2;
    final pnl = move * p.quantity;
    equity += pnl;
    netR += move / p.risk;
    peak = math.max(peak, equity);
    maxDrawdown = math.max(maxDrawdown, (peak - equity) / peak);
    if (pnl > 0) {
      wins += pnl;
      winCount++;
    } else {
      losses -= pnl;
    }
    trades++;
    minutes += (time - p.time) / 60;
    position = null;
  }

  double get winRate => trades == 0 ? 0 : winCount / trades;
  double get returnPct => (equity / 10000 - 1) * 100;
  double? get profitFactor => losses == 0 ? null : wins / losses;
  double get averageRr => trades == 0 ? 0 : rrSum / trades;
  double get averageRisk => trades == 0 ? 0 : riskSum / trades;
  double get averageRiskAtr => trades == 0 ? 0 : riskAtrSum / trades;
  double get averageReward => trades == 0 ? 0 : rewardSum / trades;
  double get averageMinutes => trades == 0 ? 0 : minutes / trades;
}

class _Position {
  const _Position(
    this.time,
    this.entry,
    this.sl,
    this.tp,
    this.buy,
    this.quantity,
    this.risk,
  );
  final int time;
  final double entry, sl, tp, quantity, risk;
  final bool buy;
}

class _Pending {
  const _Pending(this.setup, this.time, this.atr);
  final Map<String, Object?> setup;
  final int time;
  final double atr;
}
