import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:trading_bot/best_setup.dart';
import 'package:trading_bot/mobile_engine.dart';
import 'package:trading_bot/public_feed.dart';

// Run explicitly:
//   flutter test tool/best_setup_backtest_test.dart --reporter expanded
//
// Replays the "Setup Terbaik" page (BestSetupAnalyzer) as displayed. Rules
// were fixed before the first run; nothing here is tuned to the result.
//
// The analyzer runs at every H1 open with the last 180 closed H1/H4 candles,
// the same window the phone fetches. Two ways to act on it, each with TP1 and
// TP2 as separate accounts:
//
//   LIMIT    The latest setup's entry rests as a limit order and is replaced
//            every hour; it is cancelled when no setup is shown or the setup
//            reads INVALID. A buy limit at or above the ask fills at the ask.
//   CONFIRM  Market entry at the next base candle after the setup reads
//            CONFIRMED (price in the area and the last H1 candle bounced).
//
// One position per account. Positions close at SL, TP, or at market after
// 72 hours. Proxy prices are treated as bid; a buy fills on ask and closes on
// bid; the stop wins when one base candle contains both stop and target.
// Costs as the other backtests: spread + slippage per side, no commission,
// 1% of equity risked per trade.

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

const _maxHoldSeconds = 72 * 3600;
const _window = 180;
const _warmupH4 = 120;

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

/// Time-bucketed bars; a bucket needs 60% of its base candles.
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
      'best setup replay: ${market.label}',
      () {
        final base = _load(market.path);
        final h1 = _bucket(base, market.baseSeconds, 3600);
        final h4 = _bucket(base, market.baseSeconds, 14400);
        print('\n=== ${market.label} ===');
        print(
          'spread=${market.spread} slippage=${market.slippage}/side, '
          'no commission, risk 1%/trade, max hold 72h',
        );

        final names = ['LIMIT TP1', 'LIMIT TP2', 'CONFIRM TP1', 'CONFIRM TP2'];
        final accounts = {
          for (final name in names)
            name: _Account(market.spread, market.slippage),
        };
        var c1 = 0, c4 = 0, evaluations = 0, shown = 0;
        final statusCount = <String, int>{};
        int? firstTime, lastTime;
        Map<String, Object?>? confirmedSetup;
        const analyzer = BestSetupAnalyzer();

        for (final bar in base) {
          // A confirmed setup seen at the last H1 open is acted on at the
          // first base candle after it.
          final confirmed = confirmedSetup;
          if (confirmed != null) {
            accounts['CONFIRM TP1']!.market(confirmed, 'tp1', bar);
            accounts['CONFIRM TP2']!.market(confirmed, 'tp2', bar);
            confirmedSetup = null;
          }
          for (final account in accounts.values) {
            account.mark(bar);
          }

          while (c1 < h1.length && h1[c1].time + 3600 <= bar.time) {
            c1++;
          }
          while (c4 < h4.length && h4[c4].time + 14400 <= bar.time) {
            c4++;
          }
          if (bar.time % 3600 != 0 || c4 < _warmupH4) continue;
          firstTime ??= bar.time;
          lastTime = bar.time;
          evaluations++;
          final setup = analyzer.analyze(
            market.symbol,
            PublicQuote(
              market.symbol,
              bar.open,
              bar.open + market.spread,
              bar.time,
              true,
            ),
            {
              '1h': h1.sublist(math.max(0, c1 - _window), c1),
              '4h': h4.sublist(math.max(0, c4 - _window), c4),
            },
          );
          final status = setup?['status']?.toString() ?? 'NULL';
          statusCount[status] = (statusCount[status] ?? 0) + 1;
          final usable =
              setup != null &&
              setup['entry'] != null &&
              status != 'INVALID' &&
              status != 'NONE';
          if (usable) shown++;
          for (final target in ['tp1', 'tp2']) {
            final account = accounts['LIMIT ${target.toUpperCase()}']!;
            if (usable) {
              account.limit(setup, target, bar);
            } else {
              account.cancel();
            }
          }
          if (usable && status == 'CONFIRMED') confirmedSetup = setup;
        }

        final days = ((lastTime ?? 0) - (firstTime ?? 0)) / 86400;
        print(
          'tested ${days.toStringAsFixed(0)} days, $evaluations hourly checks, '
          'setup shown $shown, status $statusCount',
        );
        for (final entry in accounts.entries) {
          final a = entry.value..finish(base.last);
          final breakEven = a.trades == 0 ? 0.0 : 1 / (1 + a.averageRr);
          print(
            '${entry.key.padRight(11)} trades=${a.trades} '
            '(tp=${a.targets} sl=${a.stops} timeout=${a.timeouts} '
            'open=${a.forced}) '
            'win=${(a.winRate * 100).toStringAsFixed(1)}% '
            '(needs ${(breakEven * 100).toStringAsFixed(1)}%) '
            'PF=${a.profitFactor?.toStringAsFixed(2) ?? 'n/a'} '
            'net=${a.netR.toStringAsFixed(1)}R '
            'avg=${a.averageR.toStringAsFixed(3)}R '
            'return=${a.returnPct.toStringAsFixed(1)}% '
            'maxDD=${(a.maxDrawdown * 100).toStringAsFixed(1)}% '
            'avgRR=1:${a.averageRr.toStringAsFixed(2)} '
            'avgHours=${(a.averageMinutes / 60).toStringAsFixed(1)}',
          );
          for (final tag in a.byTag.entries) {
            final t = tag.value;
            print(
              '    ${tag.key.padRight(18)} trades=${t.trades} '
              'win=${(t.wins / t.trades * 100).toStringAsFixed(1)}% '
              'net=${t.netR.toStringAsFixed(1)}R '
              'avg=${(t.netR / t.trades).toStringAsFixed(3)}R',
            );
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

class _Order {
  const _Order(this.entry, this.sl, this.tp, this.buy, this.tags);
  final double entry, sl, tp;
  final bool buy;
  final List<String> tags;
}

class _Account {
  _Account(this.spread, this.slippage);
  final double spread, slippage;
  double equity = 10000, peak = 10000, maxDrawdown = 0;
  double wins = 0, losses = 0, netR = 0, rrSum = 0, minutes = 0;
  int trades = 0, winCount = 0, targets = 0, stops = 0;
  int timeouts = 0, forced = 0;
  final byTag = <String, _Tally>{};
  _Order? pending;
  _Order? open;
  double fill = 0, risk = 0, quantity = 0;
  int openedAt = 0;

  _Order? _order(Map<String, Object?> setup, String target) {
    final entry = (setup['entry'] as num).toDouble();
    final sl = (setup['sl'] as num).toDouble();
    final tp = (setup[target] as num).toDouble();
    final buy = setup['direction'] == 'BUY';
    final sign = buy ? 1 : -1;
    if ((entry - sl) * sign <= 0 || (tp - entry) * sign <= 0) return null;
    final score = (setup['score'] as num?)?.toInt() ?? 0;
    final trend = setup['trend'].toString();
    final withTrend =
        (trend == 'BULLISH' && buy) || (trend == 'BEARISH' && !buy);
    return _Order(entry, sl, tp, buy, [
      buy ? 'side BUY' : 'side SELL',
      withTrend ? 'trend searah' : 'trend $trend',
      score >= 80 ? 'score >=80' : 'score <80',
    ]);
  }

  void cancel() => pending = null;

  /// Latest setup replaces the resting order. Already through the entry:
  /// the order would be marketable, so it fills now at the market.
  void limit(Map<String, Object?> setup, String target, Candle bar) {
    if (open != null) return;
    final order = _order(setup, target);
    pending = order;
    if (order == null) return;
    final ask = bar.open + spread;
    if (order.buy ? ask <= order.entry : bar.open >= order.entry) {
      _open(order, order.buy ? ask : bar.open, bar);
    }
  }

  void market(Map<String, Object?> setup, String target, Candle bar) {
    if (open != null) return;
    final order = _order(setup, target);
    if (order == null) return;
    final price = order.buy ? bar.open + spread : bar.open;
    // Price already past the stop or target: nothing sensible to enter.
    if (order.buy
        ? price <= order.sl || price >= order.tp
        : price >= order.sl || price <= order.tp) {
      return;
    }
    _open(order, price, bar);
  }

  void _open(_Order order, double price, Candle bar) {
    pending = null;
    open = order;
    fill = price;
    risk = (price - order.sl).abs();
    quantity = equity * 0.01 / risk;
    openedAt = bar.time;
    rrSum += (order.tp - price).abs() / risk;
  }

  void mark(Candle bar) {
    final order = pending;
    if (open == null && order != null) {
      if (order.buy
          ? bar.low + spread <= order.entry
          : bar.high >= order.entry) {
        _open(order, order.entry, bar);
      }
    }
    final p = open;
    if (p == null) return;
    final stopped = p.buy ? bar.low <= p.sl : bar.high + spread >= p.sl;
    final reached = p.buy ? bar.high >= p.tp : bar.low + spread <= p.tp;
    if (stopped) {
      stops++;
      _close(p.sl, bar.time);
    } else if (reached) {
      targets++;
      _close(p.tp, bar.time);
    } else if (bar.time - openedAt >= _maxHoldSeconds) {
      timeouts++;
      _close(p.buy ? bar.close : bar.close + spread, bar.time);
    }
  }

  void finish(Candle bar) {
    final p = open;
    if (p == null) return;
    forced++;
    _close(p.buy ? bar.close : bar.close + spread, bar.time);
  }

  void _close(double price, int time) {
    final p = open!;
    final move = (price - fill) * (p.buy ? 1 : -1) - slippage * 2;
    final pnl = move * quantity;
    final r = move / risk;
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
    for (final tag in p.tags) {
      final tally = byTag.putIfAbsent(tag, _Tally.new)
        ..trades += 1
        ..netR += r;
      if (pnl > 0) tally.wins++;
    }
    trades++;
    minutes += (time - openedAt) / 60;
    open = null;
  }

  double get winRate => trades == 0 ? 0 : winCount / trades;
  double get returnPct => (equity / 10000 - 1) * 100;
  double? get profitFactor => losses == 0 ? null : wins / losses;
  double get averageR => trades == 0 ? 0 : netR / trades;
  double get averageRr => trades == 0 ? 0 : rrSum / trades;
  double get averageMinutes => trades == 0 ? 0 : minutes / trades;
}
