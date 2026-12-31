import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:trading_bot/best_setup.dart';
import 'package:trading_bot/mobile_engine.dart';
import 'package:trading_bot/public_feed.dart';

// Run explicitly (data files are not in git, see docs/BEST_SETUP_BACKTEST.md):
//   flutter test tool/best_setup_long_backtest_test.dart --reporter expanded
//   SEGMENT=holdout flutter test tool/best_setup_long_backtest_test.dart ...
//
// Setup Terbaik on ~2.5 years of H1 candles (Jul 2024 - Dec 2026). The first
// 60% is the development set used to choose rules; the last 40% is held out
// and is only run once the rules are fixed.
//
// The base candle is H1, so the order of events inside an hour is unknown:
// when one H1 candle reaches both stop and target, the stop wins. Proxy
// prices are treated as bid; a buy fills on ask and closes on bid.

class _Market {
  const _Market(this.label, this.symbol, this.path, this.spread, this.slippage);
  final String label, symbol, path;
  final double spread, slippage;
}

const _markets = [
  _Market(
    'XAUUSD proxy (PAXGUSDT 1h)',
    'XAUUSD',
    'backend/data/paxgusdt_1h_long.csv',
    0.30,
    0.05,
  ),
  _Market(
    'BTCUSD proxy (BTCUSDT 1h)',
    'BTCUSD',
    'backend/data/btcusdt_1h_long.csv',
    20,
    3,
  ),
];

const _window = 180;
const _warmupH4 = 120;
const _devFraction = 0.6;

/// Analyzer configurations. `app` is what the phone runs.
const _analyzers = <String, BestSetupAnalyzer>{'app': BestSetupAnalyzer()};

/// How a shown setup is acted on.
class _Rule {
  const _Rule(
    this.name,
    this.analyzer, {
    required this.confirm,
    required this.target,
    this.maxHoldHours = 72,
    this.filter,
  });
  final String name, analyzer, target;
  final bool confirm;
  final int maxHoldHours;
  final bool Function(Map<String, Object?> setup)? filter;
}

bool _withTrend(Map<String, Object?> setup, double minimum) {
  final buy = setup['direction'] == 'BUY';
  final score = ((setup['trend_score'] as num?) ?? 0).toDouble();
  return (buy ? score : -score) >= minimum;
}

final _rules = <_Rule>[
  const _Rule('LIMIT TP1', 'app', confirm: false, target: 'tp1'),
  const _Rule('LIMIT TP2', 'app', confirm: false, target: 'tp2'),
  const _Rule('CONFIRM TP1', 'app', confirm: true, target: 'tp1'),
  const _Rule('CONFIRM TP2', 'app', confirm: true, target: 'tp2'),
  for (final minimum in [0.2, 0.3, 0.4, 0.5, 0.6])
    for (final target in ['tp1', 'tp2'])
      _Rule(
        'LIMIT ${target.toUpperCase()} trend>=$minimum',
        'app',
        confirm: false,
        target: target,
        filter: (setup) => _withTrend(setup, minimum),
      ),
  for (final target in ['tp1', 'tp2'])
    _Rule(
      'LIMIT ${target.toUpperCase()} t>=0.4 120h',
      'app',
      confirm: false,
      target: target,
      maxHoldHours: 120,
      filter: (setup) => _withTrend(setup, 0.4),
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

List<Candle> _bucket(List<Candle> base, int seconds) {
  final result = <Candle>[];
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
    if (i - start >= 3) {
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

List<String> _tags(Map<String, Object?> setup) {
  final buy = setup['direction'] == 'BUY';
  final trend = setup['trend'].toString();
  final trendScore = ((setup['trend_score'] as num?) ?? 0).toDouble();
  final withTrend = (trend == 'BULLISH' && buy) || (trend == 'BEARISH' && !buy);
  final reasons = (setup['confluence'] as List).map((r) => r.toString());
  final distance = ((setup['distance_atr'] as num?) ?? 0).toDouble();
  final score = ((setup['score'] as num?) ?? 0).toInt();
  final strength = (trendScore.abs() * 10).floor() / 10;
  return [
    buy ? 'side BUY' : 'side SELL',
    withTrend ? 'trend searah' : 'trend $trend',
    '|trend| >=${strength.toStringAsFixed(1)}',
    'reasons ${math.min(reasons.length, 5)}',
    reasons.any((r) => r.startsWith('Fib')) ? 'fib ya' : 'fib tidak',
    reasons.any((r) => r.contains('4H') || r.contains('H4'))
        ? 'H4 ya'
        : 'H4 tidak',
    'status ${setup['status']}',
    'dist ${distance < 1
        ? '<1'
        : distance < 3
        ? '1-3'
        : distance < 6
        ? '3-6'
        : '6+'} ATRH1',
    'score ${(score ~/ 10) * 10}s',
  ];
}

void main() {
  final holdout = Platform.environment['SEGMENT'] == 'holdout';
  for (final market in _markets) {
    test(
      'best setup long replay: ${market.label}',
      () {
        final h1 = _load(market.path);
        final h4 = _bucket(h1, 14400);
        final split = (h1.length * _devFraction).round();
        final from = holdout ? split : 0;
        final to = holdout ? h1.length : split;
        DateTime day(int i) =>
            DateTime.fromMillisecondsSinceEpoch(h1[i].time * 1000, isUtc: true);
        print('\n=== ${market.label} · ${holdout ? 'HOLDOUT' : 'DEV'} ===');
        print(
          '${day(from).toIso8601String().substring(0, 10)} .. '
          '${day(to - 1).toIso8601String().substring(0, 10)}, '
          'spread=${market.spread} slippage=${market.slippage}/side, '
          'risk 1%/trade',
        );
        final accounts = {
          for (final rule in _rules)
            rule.name: _Account(market.spread, market.slippage, rule),
        };
        var c4 = 0;
        final statusCount = <String, int>{};
        for (var i = 0; i < to; i++) {
          final bar = h1[i];
          while (c4 < h4.length && h4[c4].time + 14400 <= bar.time) {
            c4++;
          }
          if (i < from || c4 < _warmupH4) continue;
          // Setups are read at this hour's open from closed candles only.
          final setups = <String, Map<String, Object?>?>{};
          for (final entry in _analyzers.entries) {
            setups[entry.key] = entry.value.analyze(
              market.symbol,
              PublicQuote(
                market.symbol,
                bar.open,
                bar.open + market.spread,
                bar.time,
                true,
              ),
              {
                '1h': h1.sublist(math.max(0, i - _window), i),
                '4h': h4.sublist(math.max(0, c4 - _window), c4),
              },
            );
          }
          final app = setups['app'];
          final status = app?['status']?.toString() ?? 'NULL';
          statusCount[status] = (statusCount[status] ?? 0) + 1;
          for (final rule in _rules) {
            final account = accounts[rule.name]!;
            final setup = setups[rule.analyzer];
            final usable =
                setup != null &&
                setup['entry'] != null &&
                setup['status'] != 'INVALID' &&
                (rule.filter?.call(setup) ?? true);
            if (rule.confirm) {
              if (usable && setup['status'] == 'CONFIRMED') {
                // The bounce candle just closed; enter at this open.
                account.market(setup, bar);
              }
            } else if (usable) {
              account.limit(setup, bar);
            } else {
              account.cancel();
            }
            account.mark(bar);
          }
        }
        print('hourly status $statusCount');
        for (final account in accounts.values) {
          account.finish(h1[to - 1]);
          account.report();
        }
      },
      timeout: const Timeout(Duration(minutes: 60)),
    );
  }
}

class _Tally {
  final results = <double>[];
}

class _Order {
  const _Order(this.entry, this.sl, this.tp, this.buy, this.tags);
  final double entry, sl, tp;
  final bool buy;
  final List<String> tags;
}

class _Account {
  _Account(this.spread, this.slippage, this.rule);
  final double spread, slippage;
  final _Rule rule;
  double equity = 10000, peak = 10000, maxDrawdown = 0, rrSum = 0;
  int targets = 0, stops = 0, timeouts = 0, forced = 0;
  final results = <double>[];
  final byTag = <String, _Tally>{};
  _Order? pending, open;
  double fill = 0, risk = 0, quantity = 0;
  int openedAt = 0;

  _Order? _order(Map<String, Object?> setup) {
    final entry = (setup['entry'] as num).toDouble();
    final sl = (setup['sl'] as num).toDouble();
    final tp = (setup[rule.target] as num).toDouble();
    final buy = setup['direction'] == 'BUY';
    final sign = buy ? 1 : -1;
    if ((entry - sl) * sign <= 0 || (tp - entry) * sign <= 0) return null;
    return _Order(entry, sl, tp, buy, _tags(setup));
  }

  void cancel() => pending = null;

  void limit(Map<String, Object?> setup, Candle bar) {
    if (open != null) return;
    final order = _order(setup);
    pending = order;
    if (order == null) return;
    final ask = bar.open + spread;
    if (order.buy ? ask <= order.entry : bar.open >= order.entry) {
      _open(order, order.buy ? ask : bar.open, bar);
    }
  }

  void market(Map<String, Object?> setup, Candle bar) {
    if (open != null) return;
    final order = _order(setup);
    if (order == null) return;
    final price = order.buy ? bar.open + spread : bar.open;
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
      _close(p.sl);
    } else if (reached) {
      targets++;
      _close(p.tp);
    } else if (bar.time + 3600 - openedAt >= rule.maxHoldHours * 3600) {
      timeouts++;
      _close(p.buy ? bar.close : bar.close + spread);
    }
  }

  void finish(Candle bar) {
    if (open == null) return;
    forced++;
    _close(open!.buy ? bar.close : bar.close + spread);
  }

  void _close(double price) {
    final p = open!;
    final move = (price - fill) * (p.buy ? 1 : -1) - slippage * 2;
    final r = move / risk;
    equity += move * quantity;
    peak = math.max(peak, equity);
    maxDrawdown = math.max(maxDrawdown, (peak - equity) / peak);
    results.add(r);
    for (final tag in p.tags) {
      byTag.putIfAbsent(tag, _Tally.new).results.add(r);
    }
    open = null;
  }

  static String _stats(List<double> r) {
    if (r.isEmpty) return 'trades=0';
    final n = r.length;
    final mean = r.reduce((a, b) => a + b) / n;
    final sd = n > 1
        ? math.sqrt(
            r.map((x) => (x - mean) * (x - mean)).reduce((a, b) => a + b) /
                (n - 1),
          )
        : 0.0;
    final t = sd > 0 ? mean / (sd / math.sqrt(n)) : 0.0;
    final wins = r.where((x) => x > 0).length;
    final gain = r.where((x) => x > 0).fold(0.0, (a, b) => a + b);
    final loss = -r.where((x) => x <= 0).fold(0.0, (a, b) => a + b);
    return 'trades=$n win=${(wins / n * 100).toStringAsFixed(1)}% '
        'net=${(mean * n).toStringAsFixed(1)}R '
        'avg=${mean.toStringAsFixed(3)}R t=${t.toStringAsFixed(2)} '
        'PF=${loss > 0 ? (gain / loss).toStringAsFixed(2) : 'n/a'}';
  }

  void report() {
    final n = results.length;
    print(
      '${rule.name.padRight(22)} ${_stats(results)} '
      '(tp=$targets sl=$stops timeout=$timeouts open=$forced) '
      'avgRR=1:${n == 0 ? 0 : (rrSum / n).toStringAsFixed(2)} '
      'return=${((equity / 10000 - 1) * 100).toStringAsFixed(1)}% '
      'maxDD=${(maxDrawdown * 100).toStringAsFixed(1)}%',
    );
    if (Platform.environment['TAGS'] == '1') {
      final keys = byTag.keys.toList()..sort();
      for (final key in keys) {
        print('    ${key.padRight(20)} ${_stats(byTag[key]!.results)}');
      }
    }
  }
}
