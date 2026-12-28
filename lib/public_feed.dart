import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'mobile_engine.dart';
import 'market_regime.dart';

/// Public, read-only market data. No MT5 credentials or order endpoint.
class PublicFeed {
  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 6);

  Future<Map<String, dynamic>> _get(String path) async {
    final request = await _client
        .getUrl(Uri.parse('https://biquote.io$path'))
        .timeout(const Duration(seconds: 8));
    final response = await request.close().timeout(const Duration(seconds: 8));
    if (response.statusCode != 200) {
      throw StateError('Sumber publik HTTP ${response.statusCode}');
    }
    final body = await utf8.decoder.bind(response).join().timeout(
      const Duration(seconds: 8),
    );
    return (jsonDecode(body) as Map).cast<String, dynamic>();
  }

  Future<PublicQuote> quote(String symbol) async {
    final data = await _get('/api/$symbol');
    final timestamp = DateTime.parse(data['timestamp'] as String).toUtc();
    return PublicQuote(
      symbol,
      (data['bid'] as num).toDouble(),
      (data['ask'] as num).toDouble(),
      timestamp.millisecondsSinceEpoch ~/ 1000,
      data['marketState'] == 'open' && data['stale'] != true,
    );
  }

  Future<List<Candle>> candles(String symbol, String interval) async {
    final data = await _get('/api/$symbol/ohlc?interval=$interval&limit=180');
    final rows = (data['bars'] as List).cast<Map>();
    final bars = <Candle>[];
    for (final row in rows) {
      if (row['isOpen'] == true) continue;
      final time = DateTime.parse(row['openTime'] as String)
          .toUtc()
          .millisecondsSinceEpoch ~/ 1000;
      final candle = Candle(
        time,
        (row['open'] as num).toDouble(),
        (row['high'] as num).toDouble(),
        (row['low'] as num).toDouble(),
        (row['close'] as num).toDouble(),
        ((row['tickVolume'] ?? row['volume'] ?? 0) as num).toDouble(),
      );
      if (candle.low > 0 &&
          candle.high >= candle.low &&
          candle.open >= candle.low &&
          candle.open <= candle.high &&
          candle.close >= candle.low &&
          candle.close <= candle.high) {
        bars.add(candle);
      }
    }
    bars.sort((a, b) => a.time.compareTo(b.time));
    return bars;
  }

  void close() => _client.close(force: true);
}

class PublicQuote {
  const PublicQuote(this.symbol, this.bid, this.ask, this.time, this.open);
  final String symbol;
  final double bid, ask;
  final int time;
  final bool open;
}

class PublicAdvisor {
  int? _barTime;
  Map<String, Object?>? _setup;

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
    for (var i = bars.length - 14; i < bars.length; i++) {
      final previous = bars[i - 1].close;
      sum += math.max(
        bars[i].high - bars[i].low,
        math.max(
          (bars[i].high - previous).abs(),
          (bars[i].low - previous).abs(),
        ),
      );
    }
    return sum / 14;
  }

  Map<String, Object?> evaluate(
    String symbol,
    PublicQuote quote,
    List<Candle> m5,
    List<Candle> h1,
    int now,
  ) {
    final digits = symbol == 'XAUUSD' ? 2 : 2;
    var regime = 'unknown';
    Map<String, Object?> hold(String detail) => {
      'symbol': symbol,
      'state': 'HOLD',
      'detail': detail,
      'bid': quote.bid,
      'ask': quote.ask,
      'tickTime': quote.time,
      'digits': digits,
      'source': 'biquote',
      'regime': regime,
    };
    if (!quote.open || now - quote.time > 30 || quote.time > now + 10) {
      return hold('Pasar tutup atau kutipan publik terlambat');
    }
    if (quote.bid <= 0 || quote.ask <= quote.bid) {
      return hold('Kutipan publik tidak valid');
    }
    if (m5.length < 40 || h1.length < 30) {
      return hold('Candle publik belum cukup');
    }
    final latest = m5.last;
    if (now - (latest.time + 300) > 600) {
      return hold('Candle M5 publik terlambat');
    }
    if (now - (h1.last.time + 3600) > 7200) {
      return hold('Candle H1 publik terlambat');
    }
    if (latest.time + 300 > now || h1.last.time + 3600 > now) {
      return hold('Candle publik belum tertutup');
    }
    final ranging = MarketRegime.evaluate(m5)?.sideways == true ||
        MarketRegime.evaluate(h1)?.sideways == true;
    regime = ranging ? 'ranging' : 'trending';
    if (ranging) {
      _barTime = latest.time;
      _setup = null;
      return hold('Pasar sideways / ranging; tunggu tren');
    }
    final atr = _atr(m5);
    final spread = quote.ask - quote.bid;
    if (atr <= 0 || spread > atr * 0.2) {
      return hold('Spread terlalu lebar');
    }
    final mid = (quote.bid + quote.ask) / 2;
    if ((mid - latest.close).abs() > 2 * atr) {
      return hold('Kutipan jauh dari candle M5');
    }
    if (_barTime != latest.time) {
      _barTime = latest.time;
      _setup = null;
      final up = _ema(m5, 9) > _ema(m5, 21) &&
          _ema(h1, 9) > _ema(h1, 21) &&
          latest.close > m5[m5.length - 4].close;
      final down = _ema(m5, 9) < _ema(m5, 21) &&
          _ema(h1, 9) < _ema(h1, 21) &&
          latest.close < m5[m5.length - 4].close;
      if (up != down) {
        final buy = up;
        final entry = buy ? quote.ask : quote.bid;
        final risk = math.max(1.5 * atr, 4 * spread);
        double round(double x) => double.parse(x.toStringAsFixed(digits));
        _setup = {
          'symbol': symbol,
          'state': buy ? 'BUY' : 'SELL',
          'detail': 'Setup M5/H1 publik · RR 1:2 · cocokkan harga MT5',
          'entry': round(entry),
          'sl': round(buy ? entry - risk : entry + risk),
          'tp': round(buy ? entry + 2 * risk : entry - 2 * risk),
          'digits': digits,
          'source': 'biquote',
        };
      }
    }
    final setup = _setup;
    if (setup == null) return hold('Belum ada setup searah tren M5/H1');
    final entry = setup['entry'] as double;
    final sl = setup['sl'] as double;
    final tp = setup['tp'] as double;
    final buy = setup['state'] == 'BUY';
    final liveEntry = buy ? quote.ask : quote.bid;
    if ((liveEntry - entry).abs() > (entry - sl).abs() * 0.25 ||
        (buy && (quote.bid <= sl || quote.bid >= tp)) ||
        (!buy && (quote.ask >= sl || quote.ask <= tp))) {
      _setup = null;
      return hold('Harga menjauh; menunggu candle M5 berikutnya');
    }
    return {
      ...setup,
      'regime': regime,
      'bid': quote.bid,
      'ask': quote.ask,
      'tickTime': quote.time,
    };
  }
}
