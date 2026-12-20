import 'broker_advice.dart';
import 'mobile_engine.dart';

/// Holds a published setup fixed while live Bid/Ask continues to change.
class RealtimeAdvice {
  RealtimeAdvice(this.advisor);
  final BrokerAdvisor advisor;
  BrokerSnapshot? _market;
  EntryAdvice? _decision;
  int? _evaluatedBar;
  int? _expiresAt;
  bool _invalidated = false;

  Map<String, Object?> updateMarket(BrokerSnapshot market, int now) {
    final previous = _market;
    if (previous != null &&
        previous.symbol == market.symbol &&
        previous.tickTimeMs >= market.tickTimeMs) {
      market = market.withQuote(
        BrokerQuote(
          previous.symbol,
          previous.bid,
          previous.ask,
          previous.tickTime,
          tickTimeMs: previous.tickTimeMs,
        ),
      );
    }
    _market = market;
    final bars = aggregate(market.candles, 5);
    final bar = bars.isEmpty ? null : bars.last.time;
    if (bar != _evaluatedBar || _decision == null) {
      _evaluatedBar = bar;
      _decision = advisor.evaluate(market, now);
      _invalidated = false;
      _expiresAt = (_decision!.state == 'BUY' || _decision!.state == 'SELL')
          ? now + 300
          : null;
    }
    return _payload(now);
  }

  Map<String, Object?> updateQuote(BrokerQuote quote, int now) {
    final market = _market;
    if (market == null) {
      return {
        'symbol': quote.symbol,
        'state': 'HOLD',
        'detail': 'Menunggu candle broker',
      };
    }
    if (quote.symbol != market.symbol ||
        quote.ask <= quote.bid ||
        quote.bid <= 0) {
      return _payload(now);
    }
    if (quote.tickTimeMs < market.tickTimeMs) return _payload(now);
    _market = market.withQuote(quote);
    return _payload(now);
  }

  Map<String, Object?> current(int now) => _payload(now);

  Map<String, Object?> _payload(int now) {
    final market = _market;
    final decision = _decision;
    if (market == null || decision == null) {
      return {
        'symbol': market?.symbol ?? '',
        'state': 'HOLD',
        'detail': 'Menunggu analisis broker',
      };
    }
    Map<String, Object?> hold(String reason) => {
      'symbol': market.symbol,
      'state': 'HOLD',
      'detail': reason,
      'bid': market.bid,
      'ask': market.ask,
      'tickTime': market.tickTime,
      'digits': market.digits,
    };
    if (now - market.tickTime > 15 || market.tickTime > now + 10) {
      return hold('Kutipan broker tidak bergerak / terlambat');
    }
    if (market.ask <= market.bid) return hold('Spread broker tidak valid');
    final active = decision.state == 'BUY' || decision.state == 'SELL';
    if (active) {
      if (_invalidated) return hold('Setup batal; tunggu candle berikutnya');
      if (_expiresAt == null || now >= _expiresAt!) {
        _invalidated = true;
        return hold('Setup kedaluwarsa; menunggu candle berikutnya');
      }
      final entry = decision.entry!;
      final risk = (decision.sl! - entry).abs();
      final spread = market.ask - market.bid;
      if (spread > risk * 0.25) {
        _invalidated = true;
        return hold('Spread melebar; setup dibatalkan');
      }
      final quoteEntry = decision.state == 'BUY' ? market.ask : market.bid;
      if ((quoteEntry - entry).abs() > risk * 0.25) {
        _invalidated = true;
        return hold('Harga menjauh dari entry; tunggu setup baru');
      }
      if (decision.state == 'BUY' &&
              (market.bid <= decision.sl! || market.bid >= decision.tp!) ||
          decision.state == 'SELL' &&
              (market.ask >= decision.sl! || market.ask <= decision.tp!)) {
        _invalidated = true;
        return hold('SL/TP setup sudah tersentuh');
      }
    }
    return {
      ...decision.toPayload(),
      'bid': market.bid,
      'ask': market.ask,
      'tickTime': market.tickTime,
      'expiresAt': _expiresAt,
      'digits': market.digits,
    };
  }
}
