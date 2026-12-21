import 'dart:math' as math;

import 'mobile_engine.dart';

/// Observed Bid OHLC since the first synchronized tick in each open bar.
/// Closed historical bars remain untouched.
class LiveCandleSync {
  LiveCandleSync(Map<String, List<Candle>> history)
    : _anchors = {
        for (final entry in _periods.entries)
          if (history[entry.key]?.isNotEmpty == true)
            entry.key: history[entry.key]!.last.time,
      };

  static const _periods = <String, int>{
    '15m': 900,
    '30m': 1800,
    '1h': 3600,
    '4h': 14400,
  };

  final Map<String, int> _anchors;
  final Map<String, ObservedCandle> _current = {};
  int _lastTickMs = 0;

  Map<String, ObservedCandle> get current => Map.unmodifiable(_current);

  bool matches(Map<String, List<Candle>> history) =>
      _periods.keys.every((key) => _anchors[key] == history[key]?.last.time);

  Map<String, ObservedCandle> update(
    double bid,
    int tickTime, {
    int? tickTimeMs,
  }) {
    final marker = tickTimeMs ?? tickTime * 1000;
    if (!bid.isFinite || bid <= 0 || marker <= _lastTickMs) {
      return current;
    }
    _lastTickMs = marker;
    for (final entry in _periods.entries) {
      final anchor = _anchors[entry.key];
      if (anchor == null || tickTime < anchor + entry.value) continue;
      final start = anchor + ((tickTime - anchor) ~/ entry.value) * entry.value;
      final prior = _current[entry.key];
      if (prior == null || prior.candle.time != start) {
        _current[entry.key] = ObservedCandle(
          Candle(start, bid, bid, bid, bid, 0),
          tickTime,
          tickTime,
        );
      } else {
        _current[entry.key] = ObservedCandle(
          Candle(
            start,
            prior.candle.open,
            math.max(prior.candle.high, bid),
            math.min(prior.candle.low, bid),
            bid,
            0,
          ),
          prior.firstObservedAt,
          tickTime,
        );
      }
    }
    return current;
  }
}

class ObservedCandle {
  const ObservedCandle(this.candle, this.firstObservedAt, this.lastObservedAt);

  final Candle candle;
  final int firstObservedAt, lastObservedAt;

  bool get startedAtOpen => firstObservedAt - candle.time <= 5;
}
