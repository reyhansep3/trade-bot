import 'dart:math' as math;

import 'advice_config.dart';
import 'mobile_engine.dart';
import 'public_feed.dart';
import 'news_analysis.dart';
import 'structure_plan.dart';

/// Closed-candle technical scenario. It does not estimate calibrated win odds.
class PredictionAdvisor {
  const PredictionAdvisor({
    this.useMtfFilter = AdviceConfig.useMtfFilter,
    this.useRegimeFilter = AdviceConfig.useRegimeFilter,
    this.useAtrSltp = AdviceConfig.useAtrSltp,
    this.useSessionFilter = AdviceConfig.useSessionFilter,
    this.usePlannedEntry = false,
    this.useStructurePlan = false,
    this.usePullbackConfirmation = false,
    this.useScalpFallback = false,
    this.useMtfPrimary = false,
    this.scalpMode = false,
    this.enterOnBounce = AdviceConfig.planEnterOnBounce,
    this.planner = const StructurePlanner(),
  });
  final bool useMtfFilter,
      useRegimeFilter,
      useAtrSltp,
      useSessionFilter,
      usePlannedEntry,
      useStructurePlan,
      usePullbackConfirmation,
      useScalpFallback,
      useMtfPrimary,
      scalpMode,
      enterOnBounce;
  final StructurePlanner planner;

  Map<String, Object?> evaluate(
    String symbol,
    PublicQuote quote,
    Map<String, List<Candle>> frames,
    Map<String, Object?> oldSignal,
    int now, {
    NewsAssessment? news,
  }) {
    final mtfViews = <String, Object?>{};
    final levels = <String, Object?>{};
    // Always-available scenario for the "Rencana Entry" page. `levels` only
    // holds what the strict rules accept; this never goes missing while the
    // quote and candles are valid.
    Map<String, Object?>? plan;
    Map<String, Object?> hold(String reason, {String bias = 'neutral'}) => {
      'state': 'HOLD',
      'mode': scalpMode ? 'SCALPING' : 'REGULER',
      'bias': bias,
      'detail': reason,
      'alignment': 0.0,
      'regime': 'unknown',
      'news_bias': news?.bias ?? 0.0,
      'news_status': news?.status ?? 'disabled',
      'timeframes': mtfViews,
      ...levels,
      'plan': ?plan,
    };
    if (!AdviceConfig.usePrediction) return hold('Prediksi dimatikan');
    if (!quote.open ||
        now - quote.time > 30 ||
        quote.time > now + 10 ||
        quote.ask <= quote.bid ||
        quote.bid <= 0) {
      return hold('Kutipan tidak valid atau terlambat');
    }
    const seconds = {'15m': 900, '30m': 1800, '1h': 3600, '4h': 14400};
    for (final item in seconds.entries) {
      final bars = frames[item.key];
      if (bars == null || bars.length < 40) {
        return hold('Candle ${item.key} belum cukup');
      }
      if (bars.last.time + item.value > now ||
          now - (bars.last.time + item.value) > item.value * 2) {
        return hold('Candle ${item.key} belum tertutup atau terlambat');
      }
    }
    final h1 = frames['1h']!;
    final h4 = frames['4h']!;
    final atr1 = _atr(h1);
    final atr4 = _atr(h4);
    if (atr1 <= 0 || atr4 <= 0) return hold('ATR tidak valid');
    final directions = <String, int>{};
    var score = 0.0;
    var total = 0.0;
    for (final item in AdviceConfig.mtfWeights.entries) {
      final bars = frames[item.key]!;
      final fast = _ema(bars, AdviceConfig.emaFast);
      final slow = _ema(bars, AdviceConfig.emaSlow);
      final localAtr = _atr(bars);
      final slope = fast - slow;
      final direction = slope.abs() < localAtr * AdviceConfig.minTrendAtr
          ? 0
          : (slope > 0 ? 1 : -1);
      directions[item.key] = direction;
      mtfViews[item.key] = {
        'trend': direction > 0
            ? 'up'
            : direction < 0
            ? 'down'
            : 'sideways',
        'momentum_atr': localAtr <= 0
            ? 0
            : (bars.last.close - bars[bars.length - 4].close) / localAtr,
        'support': _low(bars),
        'resistance': _high(bars),
      };
      score += direction * item.value;
      total += item.value;
    }
    final selectedScore = scalpMode
        ? (directions['15m']! + directions['30m']!).toDouble()
        : score;
    final selectedTotal = scalpMode ? 2.0 : total;
    final bias = selectedScore > 0
        ? 'bullish'
        : selectedScore < 0
        ? 'bearish'
        : 'neutral';
    final alignment = selectedScore.abs() / selectedTotal;
    final spread = quote.ask - quote.bid;
    final regime = atr1 > 0 && atr4 / atr1 > AdviceConfig.maxAtrRatioH1
        ? 'volatile'
        : directions['1h'] == 0 || directions['4h'] == 0
        ? 'ranging'
        : 'trending';
    final oldState = oldSignal['state'];
    final signalDirection = oldState == 'BUY' || oldState == 'SELL'
        ? oldState as String
        : null;
    final mtfDirection =
        alignment >= AdviceConfig.minAlignment &&
            directions['1h'] != 0 &&
            directions['1h'] == directions['4h']
        ? (directions['1h'] == 1 ? 'BUY' : 'SELL')
        : null;
    final scalpDirection =
        directions['15m'] != 0 && directions['15m'] == directions['30m']
        ? (directions['15m'] == 1 ? 'BUY' : 'SELL')
        : null;
    final primaryDirection =
        signalDirection ??
        (useMtfPrimary ? (scalpMode ? scalpDirection : mtfDirection) : null);
    final m15 = frames['15m']!;
    final fallbackSide = selectedScore > 0
        ? 1
        : selectedScore < 0
        ? -1
        : directions['15m'] != 0
        ? directions['15m']!
        : m15.last.close > m15.last.open
        ? 1
        : m15.last.close < m15.last.open
        ? -1
        : 0;
    final candidateDirection = fallbackSide > 0
        ? 'BUY'
        : fallbackSide < 0
        ? 'SELL'
        // Flat on every measure: lean with price against the H1 average so
        // the plan page still has a side to show.
        : (quote.bid + quote.ask) / 2 >= _ema(h1, AdviceConfig.emaSlow)
        ? 'BUY'
        : 'SELL';
    final direction =
        primaryDirection ??
        (scalpMode ? scalpDirection : mtfDirection) ??
        candidateDirection;
    final minSl = AdviceConfig.minSlDistance[symbol];
    final minTp = AdviceConfig.minTpDistance[symbol];
    if (minSl != null && minTp != null) {
      Map<String, Object?>? basicLevels() {
        final buy = direction == 'BUY';
        final side = buy ? 1 : -1;
        final quoteEntry = buy ? quote.ask : quote.bid;
        final opposingNews =
            news?.status == 'ok' &&
            news!.bias * side < -AdviceConfig.newsOppositionThreshold;
        final pullback = scalpMode
            ? 0.2
            : regime == 'volatile' || opposingNews
            ? AdviceConfig.volatileEntryPullbackAtr
            : AdviceConfig.entryPullbackAtr;
        final reference = scalpMode ? m15 : h1;
        final referenceAtr = scalpMode ? _atr(m15) : atr1;
        final ema21 = _ema(reference, AdviceConfig.emaSlow);
        final entry = usePlannedEntry
            ? (buy
                  ? math.min(
                      quoteEntry,
                      math.max(ema21, quoteEntry - referenceAtr * pullback),
                    )
                  : math.max(
                      quoteEntry,
                      math.min(ema21, quoteEntry + referenceAtr * pullback),
                    ))
            : quoteEntry;
        final swing = buy ? _low(reference) : _high(reference);
        final structureDistance = buy
            ? entry - swing + referenceAtr * AdviceConfig.structureBufferAtr
            : swing - entry + referenceAtr * AdviceConfig.structureBufferAtr;
        final baseRisk = scalpMode
            ? [
                referenceAtr * 1.5,
                _atr(frames['30m']!) * 0.75,
                spread * 5,
              ].reduce(math.max)
            : useAtrSltp
            ? [
                minSl,
                atr1 * AdviceConfig.slAtrH1,
                atr4 * AdviceConfig.slAtrH4,
                structureDistance,
                spread / AdviceConfig.spreadRiskLimit,
              ].reduce(math.max)
            : oldSignal['sl'] is num
            ? (entry - (oldSignal['sl'] as num).toDouble()).abs()
            : math.max(minSl, atr1 * AdviceConfig.slAtrH1);
        final newsImpact =
            news?.status == 'ok' &&
            (news!.blackout ||
                news.articles.any((item) => item.impact == 'high'));
        final risk =
            baseRisk *
                (regime == 'volatile'
                    ? (scalpMode ? 1.0 : AdviceConfig.volatileStopMultiplier)
                    : 1.0) +
            (newsImpact ? referenceAtr * AdviceConfig.newsStopBufferAtr : 0.0);
        final reward = scalpMode
            ? risk * 1.5
            : math.max(minTp, risk * AdviceConfig.minRewardRisk);
        if (!risk.isFinite || risk <= 0 || entry - side * risk <= 0) {
          return null;
        }
        {
          double round(double value) =>
              double.parse(value.toStringAsFixed(quote.digits));
          final sl = round(entry - side * risk);
          final tp = round(entry + side * reward);
          final zoneHalf = referenceAtr * AdviceConfig.entryZoneAtr / 2;
          return {
            'mode': scalpMode ? 'SCALPING' : 'REGULER',
            'direction': direction,
            'entry': round(entry),
            'sl': sl,
            'tp': tp,
            'entry_zone_low': round(entry - zoneHalf),
            'entry_zone_high': round(entry + zoneHalf),
            'rr': (tp - entry).abs() / (entry - sl).abs(),
            'entry_type': usePlannedEntry ? 'LIMIT' : 'MARKET',
            'news_effect': newsImpact
                ? 'Buffer berita pada SL/TP'
                : 'Berita netral pada level',
            'risk_scale':
                news?.status == 'ok' &&
                    news!.bias.abs() < AdviceConfig.newsOppositionThreshold
                ? AdviceConfig.singleConfirmationRiskMultiplier
                : 1.0,
          };
        }
      }

      if (useStructurePlan && usePlannedEntry) {
        final planned = planner.plan(
          side: direction,
          scalping: scalpMode,
          quote: quote,
          frames: frames,
          atr: scalpMode ? _atr(m15) : atr1,
        );
        if (planned.levels == null) {
          levels['direction'] = direction;
          levels['plan_reason'] = planned.reason;
          final basic = basicLevels();
          if (basic != null) {
            plan = {
              ...basic,
              'plan_source': 'ATR',
              'plan_note': planned.reason,
            };
          }
        } else {
          levels.addAll({
            'mode': scalpMode ? 'SCALPING' : 'REGULER',
            'direction': direction,
            ...planned.levels!,
            'news_effect':
                news?.status == 'ok' &&
                    (news!.blackout ||
                        news.articles.any((item) => item.impact == 'high'))
                ? 'Berita berdampak tinggi · periksa level'
                : 'Berita netral pada level',
            'risk_scale':
                news?.status == 'ok' &&
                    news!.bias.abs() < AdviceConfig.newsOppositionThreshold
                ? AdviceConfig.singleConfirmationRiskMultiplier
                : 1.0,
          });
          plan = {...levels, 'plan_source': 'STRUCTURE'};
        }
      } else {
        final basic = basicLevels();
        if (basic != null) {
          levels.addAll(basic);
          plan = {...basic, 'plan_source': 'ATR'};
        }
      }
    }
    final shown = plan;
    if (shown != null) {
      // Descriptive quality of the scenario, 0-100. Like the setup score it
      // is not a TP probability; it only ranks how many things line up.
      final planSide = shown['direction'] == 'BUY' ? 1 : -1;
      final withBias = selectedScore * planSide > 0 ? alignment : 0.0;
      final spreadLimit = AdviceConfig.maxSpread[symbol] ?? 0;
      final spreadQuality = spreadLimit <= 0
          ? 0.0
          : (1 - spread / spreadLimit).clamp(0.0, 1.0);
      final regimeQuality = regime == 'trending'
          ? 1.0
          : regime == 'volatile'
          ? 0.6
          : 0.3;
      final directionalNews = news?.status == 'ok'
          ? (0.5 + news!.bias * planSide * 0.5).clamp(0.0, 1.0)
          : 0.5;
      final rrQuality = ((shown['rr'] as num).toDouble() / 3).clamp(0.0, 1.0);
      // The ATR fallback has no demonstrated edge in the backtest.
      final sourceQuality = shown['plan_source'] == 'STRUCTURE' ? 1.0 : 0.3;
      final quality =
          0.40 * withBias +
          0.15 * spreadQuality +
          0.15 * regimeQuality +
          0.10 * directionalNews +
          0.10 * rrQuality +
          0.10 * sourceQuality;
      shown['score'] = (100 * quality * (news?.blackout == true ? 0.5 : 1.0))
          .round()
          .clamp(0, 100);
    }
    Map<String, Object?> wait(String reason) => {
      ...hold(reason, bias: bias),
      'alignment': alignment,
      'regime': regime,
    };
    Map<String, Object?> scalpOrWait(String reason) {
      if (useScalpFallback) {
        final scalp = _scalp(
          symbol,
          quote,
          frames,
          directions,
          now,
          news,
          primaryDirection,
        );
        if (scalp != null) {
          return {
            ...scalp,
            'alignment': alignment,
            'regime': regime,
            'timeframes': mtfViews,
            'plan': ?plan,
          };
        }
      }
      return wait(reason);
    }

    if (news?.blackout == true) {
      return wait('Blackout event USD: ${news!.event}; level hanya rencana');
    }
    final utcHour = DateTime.fromMillisecondsSinceEpoch(
      now * 1000,
      isUtc: true,
    ).hour;
    if (useSessionFilter &&
        symbol == 'XAUUSD' &&
        (utcHour < AdviceConfig.goldSessionStartUtcHour ||
            utcHour >= AdviceConfig.goldSessionEndUtcHour)) {
      return wait('Di luar sesi London/New York; level hanya rencana');
    }
    if (AdviceConfig.useBtcQuietHours &&
        symbol == 'BTCUSD' &&
        utcHour >= AdviceConfig.btcQuietStartUtcHour &&
        utcHour < AdviceConfig.btcQuietEndUtcHour) {
      return wait('Jam likuiditas BTC rendah; level hanya rencana');
    }
    if (primaryDirection == null) {
      return scalpOrWait(
        scalpMode
            ? 'Momentum M15/M30 belum searah; level tetap rencana'
            : useMtfPrimary
            ? 'Arah M15/M30/H1/H4 belum cukup sejalan; tunggu setup'
            : 'Sinyal entry utama HOLD; scalping belum terkonfirmasi',
      );
    }
    final side = primaryDirection == 'BUY' ? 1 : -1;
    if (news != null &&
        news.status == 'ok' &&
        news.bias * side < -AdviceConfig.newsOppositionThreshold) {
      return wait('Berita kuat berlawanan dengan entry; level hanya rencana');
    }
    if (!scalpMode &&
        useMtfFilter &&
        (directions['1h'] != side ||
            directions['4h'] != side ||
            alignment < AdviceConfig.minAlignment)) {
      return wait(
        'Arah MTF tidak sejalan dengan entry utama; level hanya rencana',
      );
    }
    if (!scalpMode && useRegimeFilter && regime == 'ranging') {
      return wait('Regime ranging; level hanya rencana');
    }
    if (spread > (AdviceConfig.maxSpread[symbol] ?? 0)) {
      return wait('Spread melebihi batas instrumen; level hanya rencana');
    }
    if (levels['entry'] == null) {
      return wait((levels['plan_reason'] as String?) ?? 'Level belum valid');
    }
    final structural = useStructurePlan && usePlannedEntry;
    if (structural && (scalpMode || usePullbackConfirmation)) {
      // The plan is only a place to wait. It becomes a signal once a closed
      // M15 candle has dipped into the zone and closed back out of it in the
      // trade direction: the level held, and price is leaving it.
      final last = m15.last;
      final previous = m15[m15.length - 2];
      if (now - (last.time + 900) > 900) {
        return wait('Konfirmasi M15 sudah kedaluwarsa; level hanya rencana');
      }
      final planned = (levels['entry'] as num).toDouble();
      final zoneLow = (levels['entry_zone_low'] as num).toDouble();
      final zoneHigh = (levels['entry_zone_high'] as num).toDouble();
      final bounced = side == 1
          ? last.low <= zoneHigh &&
                last.high >= zoneLow &&
                last.close > last.open &&
                last.close > previous.close &&
                last.close >= planned
          : last.high >= zoneLow &&
                last.low <= zoneHigh &&
                last.close < last.open &&
                last.close < previous.close &&
                last.close <= planned;
      if (!bounced) {
        return scalpOrWait(
          'Menunggu candle M15 memantul dari zona entry; level hanya rencana',
        );
      }
      if (enterOnBounce) {
        // Enter at the current price instead of hoping for a second visit,
        // provided the bounce has not already used up the trade.
        final price = side == 1 ? quote.ask : quote.bid;
        var sl = (levels['sl'] as num).toDouble();
        final tp = (levels['tp'] as num).toDouble();
        final referenceAtr = scalpMode ? _atr(m15) : atr1;
        // Price may have slipped back toward the stop since the candle
        // closed; the stop keeps its minimum distance from the real entry.
        final minimumRisk = math.max(
          referenceAtr * planner.minRiskAtr,
          spread * 5,
        );
        if ((price - sl) * side < minimumRisk) {
          sl = double.parse(
            (price - side * minimumRisk).toStringAsFixed(quote.digits),
          );
          levels['sl'] = sl;
        }
        final risk = (price - sl) * side;
        var reward = (tp - price) * side;
        // A cheaper entry must not turn into a target that is out of reach.
        final maximumReward = risk * planner.maximumRr(scalpMode);
        if (reward > maximumReward) {
          reward = maximumReward;
          levels['tp'] = double.parse(
            (price + side * reward).toStringAsFixed(quote.digits),
          );
        }
        if (risk > referenceAtr * planner.maxRiskAtr ||
            reward / risk < planner.minimumRr(scalpMode)) {
          return wait(
            'Harga sudah menjauh dari zona entry; tunggu pullback berikutnya',
          );
        }
        levels['entry'] = double.parse(price.toStringAsFixed(quote.digits));
        levels['entry_type'] = 'MARKET';
        levels['entry_basis'] =
            'Harga pasar setelah pantulan M15 · ${levels['entry_basis']}';
        levels['rr'] = reward / risk;
        levels['risk_atr'] = risk / referenceAtr;
      }
    } else if (scalpMode) {
      final last = m15.last;
      final previous = m15[m15.length - 2];
      if (directions['15m'] != side ||
          (side == 1
              ? last.close <= last.open || last.close <= previous.close
              : last.close >= last.open || last.close >= previous.close)) {
        return wait('Momentum M15 belum mengonfirmasi arah scalping');
      }
    } else if (usePullbackConfirmation) {
      final last = m15.last;
      final previous = m15[m15.length - 2];
      if (now - (last.time + 900) > 900) {
        return wait('Konfirmasi M15 sudah kedaluwarsa; level hanya rencana');
      }
      final entry = (levels['entry'] as num).toDouble();
      final zoneLow = (levels['entry_zone_low'] as num).toDouble();
      final zoneHigh = (levels['entry_zone_high'] as num).toDouble();
      final confirmed =
          directions['15m'] == side &&
          (side == 1
              ? last.low <= zoneHigh &&
                    last.high >= zoneLow &&
                    last.close > last.open &&
                    last.close > previous.close &&
                    last.close >= entry
              : last.high >= zoneLow &&
                    last.low <= zoneHigh &&
                    last.close < last.open &&
                    last.close < previous.close &&
                    last.close <= entry);
      if (!confirmed) {
        return scalpOrWait(
          'Pullback M15 belum dikonfirmasi candle tertutup; level hanya rencana',
        );
      }
    }
    final entry = (levels['entry'] as num).toDouble();
    final reward = ((levels['tp'] as num).toDouble() - entry).abs();
    final buy = primaryDirection == 'BUY';
    final opposing = buy
        ? math.max(_high(h1), _high(h4))
        : math.min(_low(h1), _low(h4));
    final room = buy ? opposing - entry : entry - opposing;
    // The structure plan already measured the room to the next zone.
    if (!structural && !scalpMode && room > 0 && room < reward + spread) {
      return scalpOrWait(
        'Ruang ke struktur berikutnya kurang dari 1:2; level hanya rencana',
      );
    }
    // A descriptive setup score. This is deliberately not a TP probability:
    // the broker-specific prospective sample is too small for calibration.
    final spreadLimit = AdviceConfig.maxSpread[symbol]!;
    final spreadQuality = (1 - spread / spreadLimit).clamp(0.0, 1.0);
    final regimeQuality = regime == 'trending' ? 1.0 : 0.6;
    final directionalNews = news?.status == 'ok'
        ? (0.5 + news!.bias * side * 0.5).clamp(0.0, 1.0)
        : 0.5;
    final rr = (levels['rr'] as num).toDouble();
    final rrQuality = (rr / 3).clamp(0.0, 1.0);
    final setupScore =
        (100 *
                (0.45 * alignment +
                    0.15 * spreadQuality +
                    0.15 * regimeQuality +
                    0.15 * directionalNews +
                    0.10 * rrQuality))
            .round()
            .clamp(0, 100);
    return {
      'state': primaryDirection,
      'mode': scalpMode ? 'SCALPING' : 'REGULER',
      'bias': bias,
      'alignment': alignment,
      'regime': regime,
      ...levels,
      'plan': ?plan,
      'setup_score': setupScore,
      'news_bias': news?.bias ?? 0.0,
      'news_status': news?.status ?? 'disabled',
      'timeframes': mtfViews,
      'detail': structural && (scalpMode || usePullbackConfirmation)
          ? '${scalpMode ? 'Scalping' : 'Tren H1/H4'}: candle M15 memantul '
                'dari zona · SL di luar zona · cocokkan harga MT5'
          : scalpMode
          ? 'Rencana scalping M15/M30 · candle tertutup · harga publik'
          : regime == 'volatile'
          ? usePullbackConfirmation
                ? 'Pullback M15 terkonfirmasi; SL/TP diperlebar; cocokkan MT5'
                : 'Volatile: SL/TP diperlebar; tunggu area entry dan cocokkan MT5'
          : usePullbackConfirmation
          ? 'Tren H1/H4 + pullback M15 terkonfirmasi; cocokkan MT5'
          : 'Skenario teknikal · candle tertutup · cocokkan harga MT5',
    };
  }

  Map<String, Object?>? _scalp(
    String symbol,
    PublicQuote quote,
    Map<String, List<Candle>> frames,
    Map<String, int> directions,
    int now,
    NewsAssessment? news,
    String? primaryDirection,
  ) {
    final m5 = frames['5m'];
    if (m5 == null ||
        m5.length < 40 ||
        m5.last.time + 300 > now ||
        now - (m5.last.time + 300) > 300) {
      return null;
    }
    final atr = _atr(m5);
    final spread = quote.ask - quote.bid;
    if (atr <= 0 ||
        spread > (AdviceConfig.maxSpread[symbol] ?? 0) ||
        spread > atr * 0.2 ||
        ((quote.ask + quote.bid) / 2 - m5.last.close).abs() > atr) {
      return null;
    }
    final fast = _ema(m5, AdviceConfig.emaFast);
    final slow = _ema(m5, AdviceConfig.emaSlow);
    final side = fast - slow > atr * AdviceConfig.minTrendAtr
        ? 1
        : slow - fast > atr * AdviceConfig.minTrendAtr
        ? -1
        : 0;
    if (side == 0 ||
        directions['15m'] != side ||
        (primaryDirection != null &&
            primaryDirection != (side == 1 ? 'BUY' : 'SELL')) ||
        directions['30m'] == -side ||
        directions['1h'] == -side) {
      return null;
    }
    final last = m5.last;
    final previous = m5[m5.length - 2];
    final confirmed = side == 1
        ? last.close > last.open &&
              last.close > previous.close &&
              last.close > fast
        : last.close < last.open &&
              last.close < previous.close &&
              last.close < fast;
    if (!confirmed ||
        news?.blackout == true ||
        (news?.status == 'ok' &&
            news!.bias * side < -AdviceConfig.newsOppositionThreshold)) {
      return null;
    }
    final entry = side == 1 ? quote.ask : quote.bid;
    final risk = math.max(atr * 1.5, spread * 5);
    if (entry - side * risk <= 0) return null;
    final reward = risk * 1.5;
    double round(double value) =>
        double.parse(value.toStringAsFixed(quote.digits));
    final sl = round(entry - side * risk);
    final tp = round(entry + side * reward);
    if (sl == entry || tp == entry) return null;
    final score =
        (100 *
                (0.4 +
                    0.2 * (directions['30m'] == side ? 1 : 0) +
                    0.2 * (directions['1h'] == side ? 1 : 0) +
                    0.2 * (1 - spread / (atr * 0.2)).clamp(0.0, 1.0)))
            .round();
    return {
      'state': side == 1 ? 'BUY' : 'SELL',
      'direction': side == 1 ? 'BUY' : 'SELL',
      'mode': 'SCALPING',
      'entry_type': 'MARKET',
      'entry': round(entry),
      'sl': sl,
      'tp': tp,
      'rr': (tp - entry).abs() / (entry - sl).abs(),
      'setup_score': score,
      'bias': side == 1 ? 'bullish' : 'bearish',
      'news_bias': news?.bias ?? 0.0,
      'news_status': news?.status ?? 'disabled',
      'detail':
          'Scalping M5/M15 terkonfirmasi · target dekat · cocokkan harga MT5',
    };
  }

  double _ema(List<Candle> bars, int period) {
    var value = bars.first.close;
    final alpha = 2 / (period + 1);
    for (final bar in bars.skip(1)) {
      value += alpha * (bar.close - value);
    }
    return value;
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

  double _low(List<Candle> bars) => bars
      .skip(bars.length - AdviceConfig.swingLookback)
      .map((bar) => bar.low)
      .reduce(math.min);
  double _high(List<Candle> bars) => bars
      .skip(bars.length - AdviceConfig.swingLookback)
      .map((bar) => bar.high)
      .reduce(math.max);
}
