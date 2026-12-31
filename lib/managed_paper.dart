import 'dart:math' as math;
import 'advice_config.dart';
import 'mobile_engine.dart';

/// Optional managed broker for BTCUSDT paper_live. One long position at a time.
class ManagedPaperBroker extends PaperBroker {
  double equityPeak = 10000;
  double dailyStartEquity = 10000;
  double lastPrice = 0;
  double initialRisk = 0;
  double atrH1 = 0;
  double cyclePnl = 0;
  int losingStreak = 0;
  bool partialTaken = false;
  String dayKey = '';
  int lastProcessedTime = 0;
  String? alert;
  Map<String, Object?> entryContext = {};
  final journal = <Map<String, Object?>>[];

  double get equity {
    final p = position;
    if (p == null || lastPrice <= 0) return balance;
    final estimatedExit =
        lastPrice *
        (1 - AdviceConfig.paperSpreadRate / 2 - AdviceConfig.paperSlippageRate);
    return balance +
        (estimatedExit - p.entry) * p.quantity -
        estimatedExit * p.quantity * AdviceConfig.paperFeeRate;
  }

  void _rollDay(int time) {
    final day = DateTime.fromMillisecondsSinceEpoch(
      time * 1000,
      isUtc: true,
    ).toIso8601String().substring(0, 10);
    if (day != dayKey) {
      dayKey = day;
      dailyStartEquity = equity;
      losingStreak = 0;
      alert = null;
    }
  }

  @override
  bool canOpen(int time) {
    _rollDay(time);
    if (killSwitch || position != null) return false;
    if (equity <= dailyStartEquity * (1 - dailyLossLimit)) {
      alert = 'Batas rugi harian tercapai';
      return false;
    }
    if (losingStreak >= AdviceConfig.paperMaxLosingStreak) {
      alert = 'Losing streak: tunggu hari berikutnya';
      return false;
    }
    return true;
  }

  /// Returns false when closed H1/H4 structure cannot support wide 1:2 stops.
  bool openManaged(
    String symbol,
    Candle candle,
    List<Candle> h1,
    List<Candle> h4, {
    Map<String, Object?>? scenario,
    Map<String, Object?> context = const {},
    double riskMultiplier = 1.0,
  }) {
    if (!canOpen(candle.time) ||
        symbol != 'BTCUSD' ||
        h1.length < 30 ||
        h4.length < 20)
      return false;
    final a1 = _atr(h1);
    final a4 = _atr(h4);
    if (a1 <= 0 || a4 <= 0) return false;
    final entry =
        candle.close *
        (1 + AdviceConfig.paperSpreadRate / 2 + AdviceConfig.paperSlippageRate);
    final swingLow = h1
        .skip(h1.length - AdviceConfig.swingLookback)
        .map((c) => c.low)
        .reduce(math.min);
    final calculatedRisk = [
      AdviceConfig.minSlDistance[symbol]!,
      a1 * AdviceConfig.slAtrH1,
      a4 * AdviceConfig.slAtrH4,
      entry - swingLow + a1 * AdviceConfig.structureBufferAtr,
    ].reduce(math.max);
    final risk = scenario == null
        ? calculatedRisk
        : entry - (scenario['sl'] as num).toDouble();
    if (risk < AdviceConfig.minSlDistance[symbol]! || !risk.isFinite)
      return false;
    final reward = math.max(
      AdviceConfig.minTpDistance[symbol]!,
      math.max(
        risk * AdviceConfig.minRewardRisk,
        scenario == null ? 0 : (scenario['tp'] as num).toDouble() - entry,
      ),
    );
    final resistance = math.max(
      h1
          .skip(h1.length - AdviceConfig.swingLookback)
          .map((c) => c.high)
          .reduce(math.max),
      h4
          .skip(h4.length - AdviceConfig.swingLookback)
          .map((c) => c.high)
          .reduce(math.max),
    );
    final room = resistance - entry;
    if (room > 0 && room < reward) return false;
    final roundTripCost =
        entry *
        (AdviceConfig.paperFeeRate * 2 +
            AdviceConfig.paperSpreadRate +
            AdviceConfig.paperSlippageRate * 2);
    final quantity = math.min(
      equity * riskPerTrade * riskMultiplier / (risk + roundTripCost),
      equity * AdviceConfig.paperMaxExposureFraction / entry,
    );
    if (!quantity.isFinite || quantity <= 0) return false;
    final fee = quantity * entry * AdviceConfig.paperFeeRate;
    balance -= fee;
    position = PaperPosition(
      symbol,
      candle.time,
      entry,
      quantity,
      entry - risk,
      entry + reward,
      fee,
    );
    lastPrice = entry;
    initialRisk = risk;
    atrH1 = a1;
    partialTaken = false;
    cyclePnl = -fee;
    entryContext = context;
    alert = null;
    return true;
  }

  @override
  void onCandle(Candle candle) {
    if (candle.time <= lastProcessedTime) return;
    lastProcessedTime = candle.time;
    lastPrice = candle.close;
    _rollDay(candle.time);
    equityPeak = math.max(equityPeak, equity);
    if (!killSwitch &&
        equityPeak > 0 &&
        (equityPeak - equity) / equityPeak >= AdviceConfig.paperMaxDrawdown) {
      killSwitch = true;
      alert = 'Kill switch: drawdown paper mencapai batas';
    }
    final p = position;
    if (p == null) return;
    // Pessimistic order when high and low cross multiple levels in one bar.
    if (candle.low <= p.stop) {
      close(candle, 'STOP', math.min(p.stop, candle.open));
      return;
    }
    if (candle.high >= p.take) {
      close(candle, 'TAKE', p.take);
      return;
    }
    if (AdviceConfig.usePaperTradeManagement &&
        !partialTaken &&
        candle.high >= p.entry + initialRisk * AdviceConfig.paperPartialAtR) {
      _partial(candle, p.entry + initialRisk * AdviceConfig.paperPartialAtR);
    }
    if (AdviceConfig.usePaperTradeManagement && partialTaken) {
      final current = position;
      if (current != null) {
        final breakEven =
            current.entry *
            (1 +
                AdviceConfig.paperFeeRate * 2 +
                AdviceConfig.paperSpreadRate +
                AdviceConfig.paperSlippageRate * 2);
        final candidate = math.max(
          breakEven,
          candle.close - atrH1 * AdviceConfig.paperTrailingAtr,
        );
        final wideStop = math.min(
          candidate,
          candle.close - atrH1 * (1 + AdviceConfig.paperBreakevenBufferAtr),
        );
        if (wideStop > current.stop) _moveStop(wideStop);
      }
    }
  }

  void _partial(Candle candle, double rawPrice) {
    final p = position!;
    final quantity = p.quantity * AdviceConfig.paperPartialFraction;
    final exit =
        rawPrice *
        (1 - AdviceConfig.paperSpreadRate / 2 - AdviceConfig.paperSlippageRate);
    final entryFee = p.entryFee * AdviceConfig.paperPartialFraction;
    final exitFee = quantity * exit * AdviceConfig.paperFeeRate;
    final pnl = (exit - p.entry) * quantity - entryFee - exitFee;
    balance += (exit - p.entry) * quantity - exitFee;
    trades.insert(
      0,
      PaperTrade(
        PaperPosition(
          p.symbol,
          p.entryTime,
          p.entry,
          quantity,
          p.stop,
          p.take,
          entryFee,
        ),
        candle.time,
        exit,
        pnl,
        'PARTIAL_1R',
      ),
    );
    _recordJournal(p, candle.time, exit, quantity, pnl, 'PARTIAL_1R');
    cyclePnl += pnl + entryFee; // entry fee was counted on open.
    position = PaperPosition(
      p.symbol,
      p.entryTime,
      p.entry,
      p.quantity - quantity,
      p.stop,
      p.take,
      p.entryFee - entryFee,
    );
    partialTaken = true;
  }

  void _moveStop(double stop) {
    final p = position!;
    position = PaperPosition(
      p.symbol,
      p.entryTime,
      p.entry,
      p.quantity,
      stop,
      p.take,
      p.entryFee,
    );
  }

  @override
  void close(Candle candle, String reason, [double? atPrice]) {
    final p = position;
    if (p == null) return;
    final raw = atPrice ?? candle.close;
    final exit =
        raw *
        (1 - AdviceConfig.paperSpreadRate / 2 - AdviceConfig.paperSlippageRate);
    final exitFee = p.quantity * exit * AdviceConfig.paperFeeRate;
    final pnl = (exit - p.entry) * p.quantity - p.entryFee - exitFee;
    balance += (exit - p.entry) * p.quantity - exitFee;
    trades.insert(0, PaperTrade(p, candle.time, exit, pnl, reason));
    _recordJournal(p, candle.time, exit, p.quantity, pnl, reason);
    cyclePnl += pnl + p.entryFee;
    position = null;
    partialTaken = false;
    entryContext = {};
    losingStreak = cyclePnl < 0 ? losingStreak + 1 : 0;
    equityPeak = math.max(equityPeak, balance);
  }

  @override
  void reset() {
    super.reset();
    equityPeak = balance;
    dailyStartEquity = balance;
    lastPrice = initialRisk = atrH1 = cyclePnl = 0;
    losingStreak = 0;
    partialTaken = false;
    dayKey = '';
    lastProcessedTime = 0;
    alert = null;
    entryContext = {};
    journal.clear();
  }

  void resetKillSwitch() {
    killSwitch = false;
    equityPeak = equity;
    losingStreak = 0;
    alert = null;
  }

  Map<String, Object?> toJson() => {
    'balance': balance,
    'riskPerTrade': riskPerTrade,
    'dailyLossLimit': dailyLossLimit,
    'killSwitch': killSwitch,
    'equityPeak': equityPeak,
    'dailyStartEquity': dailyStartEquity,
    'lastPrice': lastPrice,
    'initialRisk': initialRisk,
    'atrH1': atrH1,
    'cyclePnl': cyclePnl,
    'losingStreak': losingStreak,
    'partialTaken': partialTaken,
    'dayKey': dayKey,
    'lastProcessedTime': lastProcessedTime,
    'position': position == null ? null : _positionJson(position!),
    'entryContext': entryContext,
    'journal': journal,
    'trades': [
      for (final t in trades.take(2000))
        {
          'position': _positionJson(t.position),
          'exitTime': t.exitTime,
          'exit': t.exit,
          'pnl': t.pnl,
          'reason': t.reason,
        },
    ],
  };

  void restore(Map<String, dynamic> data) {
    double number(String key, double fallback) =>
        (data[key] as num?)?.toDouble() ?? fallback;
    balance = number('balance', 10000);
    riskPerTrade = number('riskPerTrade', 0.01);
    dailyLossLimit = number('dailyLossLimit', 0.03);
    killSwitch = data['killSwitch'] == true;
    equityPeak = number('equityPeak', balance);
    dailyStartEquity = number('dailyStartEquity', balance);
    lastPrice = number('lastPrice', 0);
    initialRisk = number('initialRisk', 0);
    atrH1 = number('atrH1', 0);
    cyclePnl = number('cyclePnl', 0);
    losingStreak = (data['losingStreak'] as num?)?.toInt() ?? 0;
    partialTaken = data['partialTaken'] == true;
    dayKey = data['dayKey']?.toString() ?? '';
    lastProcessedTime = (data['lastProcessedTime'] as num?)?.toInt() ?? 0;
    position = data['position'] is Map
        ? _positionFrom(data['position'] as Map)
        : null;
    entryContext = data['entryContext'] is Map
        ? Map<String, Object?>.from(data['entryContext'] as Map)
        : {};
    journal.clear();
    for (final row in (data['journal'] as List? ?? const [])) {
      if (row is Map) journal.add(Map<String, Object?>.from(row));
    }
    trades.clear();
    for (final row in (data['trades'] as List? ?? const [])) {
      if (row is! Map || row['position'] is! Map) continue;
      trades.add(
        PaperTrade(
          _positionFrom(row['position'] as Map),
          (row['exitTime'] as num).toInt(),
          (row['exit'] as num).toDouble(),
          (row['pnl'] as num).toDouble(),
          row['reason'].toString(),
        ),
      );
    }
  }

  Map<String, Object> _positionJson(PaperPosition p) => {
    'symbol': p.symbol,
    'entryTime': p.entryTime,
    'entry': p.entry,
    'quantity': p.quantity,
    'stop': p.stop,
    'take': p.take,
    'entryFee': p.entryFee,
  };

  PaperPosition _positionFrom(Map row) => PaperPosition(
    row['symbol'].toString(),
    (row['entryTime'] as num).toInt(),
    (row['entry'] as num).toDouble(),
    (row['quantity'] as num).toDouble(),
    (row['stop'] as num).toDouble(),
    (row['take'] as num).toDouble(),
    (row['entryFee'] as num).toDouble(),
  );

  void _recordJournal(
    PaperPosition p,
    int time,
    double exit,
    double quantity,
    double pnl,
    String reason,
  ) {
    journal.add({
      'entry_time': p.entryTime,
      'exit_time': time,
      'symbol': p.symbol,
      'direction': 'BUY',
      'entry': p.entry,
      'sl': p.stop,
      'tp': p.take,
      'size': quantity,
      'exit': exit,
      'pnl': pnl,
      'reason': reason,
      'old_signal': entryContext['old_signal'] ?? 'BUY',
      'mtf_bias': entryContext['mtf_bias'] ?? 'unknown',
      'news_bias': entryContext['news_bias'] ?? 0,
      'regime': entryContext['regime'] ?? 'unknown',
      'entry_reason': entryContext['entry_reason'] ?? '',
    });
  }

  double _atr(List<Candle> bars) {
    var sum = 0.0;
    for (var i = bars.length - AdviceConfig.atrPeriod; i < bars.length; i++) {
      final previous = bars[i - 1].close;
      sum += math.max(
        bars[i].high - bars[i].low,
        math.max(
          (bars[i].high - previous).abs(),
          (bars[i].low - previous).abs(),
        ),
      );
    }
    return sum / AdviceConfig.atrPeriod;
  }
}
