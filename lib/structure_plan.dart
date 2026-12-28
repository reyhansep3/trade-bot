import 'dart:math' as math;

import 'advice_config.dart';
import 'mobile_engine.dart';
import 'price_action.dart';
import 'public_feed.dart';

/// Entry, stop and target taken from chart structure on closed candles.
///
/// Entry waits at the nearest support (for a buy) the market has already
/// respected. The stop goes behind that whole zone, never tighter than
/// [minRiskAtr] and never wider than [maxRiskAtr]: a stop the structure
/// cannot fit inside that range is a reason to skip the trade, not to trade
/// with an arbitrary one. The target is the first opposing zone that pays at
/// least the minimum reward, capped at a multiple of the risk so it stays
/// within reach.
class StructurePlan {
  const StructurePlan({this.levels, required this.reason});
  final Map<String, Object?>? levels;
  final String reason;
}

class StructurePlanner {
  const StructurePlanner({
    this.minRiskAtr = AdviceConfig.planMinRiskAtr,
    this.maxRiskAtr = AdviceConfig.planMaxRiskAtr,
    this.maxEntryDistanceAtr = AdviceConfig.planMaxEntryDistanceAtr,
    this.zoneToleranceAtr = AdviceConfig.planZoneToleranceAtr,
    this.stopBufferAtr = AdviceConfig.planStopBufferAtr,
    this.minRewardRisk,
    this.maxRewardRisk,
    this.requireStructure = AdviceConfig.planRequireStructure,
    this.strictStructure = AdviceConfig.planStrictStructure,
    this.useTrapFilter = AdviceConfig.planUseTrapFilter,
    this.useRetracementEntry = AdviceConfig.planUseRetracementEntry,
  });

  final double minRiskAtr,
      maxRiskAtr,
      maxEntryDistanceAtr,
      zoneToleranceAtr,
      stopBufferAtr;

  /// Null uses the configured value for the mode.
  final double? minRewardRisk, maxRewardRisk;
  final bool requireStructure, useTrapFilter, useRetracementEntry;

  /// When set, the trading timeframe must already show the trend (HH/HL for
  /// a buy); otherwise it only must not show the opposite one.
  final bool strictStructure;

  double minimumRr(bool scalping) =>
      minRewardRisk ??
      (scalping
          ? AdviceConfig.planMinRewardRiskScalp
          : AdviceConfig.planMinRewardRisk);
  double maximumRr(bool scalping) =>
      maxRewardRisk ??
      (scalping
          ? AdviceConfig.planMaxRewardRiskScalp
          : AdviceConfig.planMaxRewardRisk);

  StructurePlan plan({
    required String side,
    required bool scalping,
    required PublicQuote quote,
    required Map<String, List<Candle>> frames,
    required double atr,
  }) {
    if (!atr.isFinite || atr <= 0 || quote.ask <= quote.bid) {
      return const StructurePlan(reason: 'ATR atau harga tidak valid');
    }
    final buy = side == 'BUY';
    final spread = quote.ask - quote.bid;
    final frameNames = scalping
        ? const ['15m', '30m']
        : const ['30m', '1h', '4h'];
    final trendFrame = scalping ? '15m' : '1h';
    final guardFrame = scalping ? '1h' : '4h';
    final minimumRr = this.minimumRr(scalping);
    final maximumRr = this.maximumRr(scalping);

    final pivots = <PricePivot>[];
    for (final frame in frameNames) {
      final bars = frames[frame];
      if (bars == null || bars.length < 7) continue;
      pivots.addAll(PriceAction.pivots(bars, frame, atr * 0.2));
    }
    final sameVisit = (scalping ? 900 : 1800) * 4;
    final zones = PriceAction.zones(pivots, atr * zoneToleranceAtr, sameVisit);

    // Everything below is written for a buy. A sell is the same picture
    // upside down, so its prices are negated on the way in and out.
    final sign = buy ? 1.0 : -1.0;
    double top(PriceZone zone) => buy ? zone.upper : -zone.lower;
    double bottom(PriceZone zone) => buy ? zone.lower : -zone.upper;
    final current = buy ? quote.ask : -quote.bid;
    final supportName = buy ? 'support' : 'resistance';
    final barrierName = buy ? 'resistance' : 'support';
    double round(double value) =>
        double.parse(value.toStringAsFixed(quote.digits));

    // Swings on the trading timeframe decide which way structure points.
    List<PricePivot> swingsOf(String frame) {
      final bars = frames[frame];
      if (bars == null || bars.length < 20) return const [];
      final frameAtr = PriceAction.atr(bars);
      if (frameAtr <= 0) return const [];
      return PriceAction.significant(
        PriceAction.pivots(bars, frame, frameAtr * 0.2),
        frameAtr,
      );
    }

    final swings = swingsOf(trendFrame);
    final structure = PriceAction.structure(swings) * sign;
    if (requireStructure) {
      if (structure < 0) {
        return StructurePlan(
          reason:
              'Struktur $trendFrame masih '
              '${buy ? 'turun (LH/LL)' : 'naik (HH/HL)'}; '
              'belum ada dasar untuk $side',
        );
      }
      if (strictStructure && structure <= 0) {
        return StructurePlan(
          reason:
              'Struktur $trendFrame belum ${buy ? 'naik (HH/HL)' : 'turun (LH/LL)'}; '
              'tunggu tren terbentuk',
        );
      }
      if (PriceAction.structure(swingsOf(guardFrame)) * sign < 0) {
        return StructurePlan(
          reason:
              'Struktur $guardFrame berlawanan dengan $side; '
              'tunggu struktur berbalik',
        );
      }
    }
    if (useTrapFilter) {
      final entryBars = frames[trendFrame];
      if (entryBars != null &&
          PriceAction.failedBreakout(entryBars, zones, atr * 0.1) * sign < 0) {
        return StructurePlan(
          reason:
              'Breakout gagal di $barrierName terdekat; '
              'hindari $side sampai ada swing baru',
        );
      }
    }

    // Entry: the nearest zone under price, with a small preference for zones
    // that were tested more than once or that used to be the other side.
    final tick = math.pow(10, -quote.digits).toDouble();
    final supports = zones
        .where((zone) => top(zone) < current - spread)
        .toList();
    PriceZone? anchor;
    var best = double.infinity;
    for (final zone in supports) {
      final distance = (current - top(zone)) / atr;
      if (distance > maxEntryDistanceAtr) continue;
      final flipped = buy ? zone.hasHigh : zone.hasLow;
      final score =
          distance - (zone.strong ? 0.3 : 0.0) - (flipped ? 0.2 : 0.0);
      if (score < best) {
        best = score;
        anchor = zone;
      }
    }

    double entry, stop;
    String entryBasis, stopBasis;
    final buffer = math.max(atr * stopBufferAtr, spread * 2);
    if (anchor != null) {
      entry = math.min(
        top(anchor) + atr * 0.1,
        current - math.max(spread, tick),
      );
      stop = bottom(anchor) - buffer;
      // A stop resting just above another zone is where price goes hunting;
      // sit behind that zone as well when the risk still fits.
      for (final zone in supports) {
        if (identical(zone, anchor)) continue;
        if (top(zone) <= stop &&
            stop - top(zone) < atr * 0.4 &&
            entry - (bottom(zone) - buffer) <= atr * maxRiskAtr) {
          stop = math.min(stop, bottom(zone) - buffer);
        }
      }
      final flipped = buy ? anchor.hasHigh : anchor.hasLow;
      final edge = round(sign * top(anchor));
      entryBasis =
          'Dekat $supportName ${anchor.frame} $edge'
          '${anchor.touches > 1 ? ' · ${anchor.touches}x diuji' : ''}'
          '${flipped ? ' · bekas $barrierName' : ''}';
      stopBasis = 'Di luar zona swing ${anchor.frame} + buffer ATR/spread';
    } else {
      // No zone in reach. In a healthy trend a pullback usually gives back
      // about half of the last leg, so wait there instead of chasing.
      final leg = _lastLeg(swings, buy);
      if (!useRetracementEntry || structure <= 0 || leg == null) {
        return StructurePlan(
          reason: supports.isEmpty
              ? 'Belum ada swing ${buy ? 'low' : 'high'} '
                    'terkonfirmasi untuk entry'
              : 'Swing entry terlalu jauh dari harga',
        );
      }
      final legStart = sign * leg.$1;
      final legEnd = sign * leg.$2;
      final size = legEnd - legStart;
      entry = legEnd - size * 0.5;
      if (size < atr ||
          entry >= current - math.max(spread, tick) ||
          current - entry > atr * maxEntryDistanceAtr) {
        return const StructurePlan(
          reason: 'Swing entry terlalu jauh dari harga',
        );
      }
      stop = legEnd - size * 0.786 - buffer;
      entryBasis = 'Retracement 50% swing $trendFrame terakhir';
      stopBasis =
          '${buy ? 'Di bawah' : 'Di atas'} retracement 78,6% '
          'swing $trendFrame + buffer';
    }

    var risk = entry - stop;
    final minimumRisk = math.max(atr * minRiskAtr, spread * 5);
    if (risk < minimumRisk) {
      risk = minimumRisk;
      stop = entry - risk;
      stopBasis =
          '$stopBasis · dilebarkan ke ${minRiskAtr.toStringAsFixed(1)} ATR';
    }
    if (risk > atr * maxRiskAtr) {
      return StructurePlan(
        reason:
            'SL struktur terlalu lebar '
            '(${(risk / atr).toStringAsFixed(1)} ATR, batas '
            '${maxRiskAtr.toStringAsFixed(1)} ATR)',
      );
    }

    // Target: walk the opposing zones outward. A tested zone that is too
    // close to pay for the risk means there is no room for this trade; an
    // untested single pivot is not enough to cancel it.
    final barriers =
        zones.where((zone) => bottom(zone) > entry + risk * 0.5).toList()
          ..sort((a, b) => bottom(a).compareTo(bottom(b)));
    final margin = atr * 0.1 + spread;
    double? take;
    String? takeBasis;
    for (final zone in barriers) {
      final level = bottom(zone) - margin;
      final rr = (level - entry) / risk;
      if (rr >= minimumRr) {
        final capped = math.min(level, entry + risk * maximumRr);
        take = capped;
        takeBasis = capped < level
            ? 'RR 1:${maximumRr.toStringAsFixed(1)} menuju $barrierName '
                  '${zone.frame} ${round(sign * bottom(zone))}'
            : 'Sebelum $barrierName ${zone.frame} '
                  '${round(sign * bottom(zone))}';
        break;
      }
      if (zone.strong) {
        return StructurePlan(
          reason:
              'Ruang ke $barrierName ${zone.frame} '
              'hanya RR 1:${rr.toStringAsFixed(1)}; '
              'minimal 1:${minimumRr.toStringAsFixed(1)}',
        );
      }
    }
    if (take == null) {
      // Nothing confirmed ahead: project the last leg from the entry
      // (measured move), within the same reward limits.
      final leg = _lastLeg(swings, buy);
      if (leg == null) {
        return StructurePlan(
          reason: 'Belum ada $barrierName tujuan terkonfirmasi',
        );
      }
      final size = (leg.$2 - leg.$1).abs();
      take = entry + size.clamp(risk * minimumRr, risk * maximumRr).toDouble();
      takeBasis = 'Measured move swing $trendFrame terakhir';
    }

    final roundedEntry = round(sign * entry);
    final roundedStop = round(sign * stop);
    final roundedTake = round(sign * take);
    if (!(buy
        ? roundedStop < roundedEntry && roundedEntry < roundedTake
        : roundedTake < roundedEntry && roundedEntry < roundedStop)) {
      return const StructurePlan(
        reason: 'Level tidak valid setelah pembulatan',
      );
    }
    final roundedRr =
        (roundedTake - roundedEntry).abs() / (roundedEntry - roundedStop).abs();
    if (roundedRr < minimumRr - 0.01) {
      return const StructurePlan(reason: 'RR tidak cukup setelah pembulatan');
    }
    final zoneLow = anchor == null
        ? entry - atr * 0.1
        : math.min(bottom(anchor), entry - atr * 0.1);
    final zoneHigh = entry + atr * 0.1;
    return StructurePlan(
      reason: 'Level berasal dari swing candle tertutup',
      levels: {
        'entry': roundedEntry,
        'sl': roundedStop,
        'tp': roundedTake,
        'entry_zone_low': round(buy ? zoneLow : -zoneHigh),
        'entry_zone_high': round(buy ? zoneHigh : -zoneLow),
        'rr': roundedRr,
        'risk_atr': risk / atr,
        'entry_type': 'LIMIT',
        'entry_basis': entryBasis,
        'sl_basis': stopBasis,
        'tp_basis': takeBasis,
      },
    );
  }

  /// The most recent completed leg in the trade direction: (start, end).
  (double, double)? _lastLeg(List<PricePivot> swings, bool buy) {
    for (var i = swings.length - 1; i > 0; i--) {
      final end = swings[i];
      final start = swings[i - 1];
      if (end.isHigh == buy && start.isHigh != buy) {
        return (start.price, end.price);
      }
    }
    return null;
  }
}
