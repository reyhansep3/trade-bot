import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'mobile_engine.dart';
import 'public_feed.dart';

class BrokerAnalysisSnapshot {
  BrokerAnalysisSnapshot.fromJson(Map<String, dynamic> data)
    : symbol = data['symbol'] as String,
      digits = (data['digits'] as num).toInt(),
      quote = PublicQuote(
        data['symbol'] as String,
        (data['bid'] as num).toDouble(),
        (data['ask'] as num).toDouble(),
        (data['tick_time'] as num).toInt(),
        true,
        digits: (data['digits'] as num).toInt(),
      ),
      frames = (data['frames'] as Map).map(
        (key, value) => MapEntry(
          key as String,
          (value as List).map((item) {
            final row = item as Map;
            return Candle(
              (row['time'] as num).toInt(),
              (row['open'] as num).toDouble(),
              (row['high'] as num).toDouble(),
              (row['low'] as num).toDouble(),
              (row['close'] as num).toDouble(),
              (row['volume'] as num).toDouble(),
            );
          }).toList(),
        ),
      );

  final String symbol;
  final int digits;
  final PublicQuote quote;
  final Map<String, List<Candle>> frames;
}

class BrokerSnapshot {
  BrokerSnapshot.fromJson(Map<String, dynamic> json)
    : symbol = json['symbol'] as String,
      bid = (json['bid'] as num).toDouble(),
      ask = (json['ask'] as num).toDouble(),
      tickTime = (json['tick_time'] as num).toInt(),
      tickTimeMs =
          (json['tick_time_msc'] as num?)?.toInt() ??
          (json['tick_time'] as num).toInt() * 1000,
      digits = (json['digits'] as num).toInt(),
      minimumStop =
          (json['stops_level'] as num).toDouble() *
          (json['point'] as num).toDouble(),
      model = (json['model'] as Map?)?.cast<String, dynamic>(),
      candles = (json['candles'] as List).map((item) {
        final row = item as Map<String, dynamic>;
        return Candle(
          (row['time'] as num).toInt(),
          (row['open'] as num).toDouble(),
          (row['high'] as num).toDouble(),
          (row['low'] as num).toDouble(),
          (row['close'] as num).toDouble(),
          (row['volume'] as num).toDouble(),
        );
      }).toList();

  final String symbol;
  final double bid, ask, minimumStop;
  final int tickTime, digits;
  final int tickTimeMs;
  final Map<String, dynamic>? model;
  final List<Candle> candles;

  BrokerSnapshot withQuote(BrokerQuote quote) => BrokerSnapshot._copy(
    this,
    quote.bid,
    quote.ask,
    quote.tickTime,
    quote.tickTimeMs,
  );

  BrokerSnapshot._copy(
    BrokerSnapshot source,
    this.bid,
    this.ask,
    this.tickTime,
    this.tickTimeMs,
  ) : symbol = source.symbol,
      digits = source.digits,
      minimumStop = source.minimumStop,
      model = source.model,
      candles = source.candles;
}

class BrokerQuote {
  const BrokerQuote(
    this.symbol,
    this.bid,
    this.ask,
    this.tickTime, {
    int? tickTimeMs,
    this.heartbeat = false,
  }) : tickTimeMs = tickTimeMs ?? tickTime * 1000;
  final String symbol;
  final double bid, ask;
  final int tickTime;
  final int tickTimeMs;
  final bool heartbeat;
}

class BrokerFeed {
  BrokerFeed(this.baseUrl, this.token);
  final String baseUrl, token;

  Uri _endpoint(String path) {
    final base = Uri.parse(baseUrl);
    if (base.scheme != 'http' && base.scheme != 'https') {
      throw StateError('Alamat feed harus HTTP atau HTTPS');
    }
    if (base.host.isEmpty || token.length < 24) {
      throw StateError('Alamat atau token feed tidak valid');
    }
    if (base.scheme == 'http') {
      final address = InternetAddress.tryParse(base.host);
      final bytes = address?.rawAddress;
      final privateIpv4 =
          bytes != null &&
          bytes.length == 4 &&
          (bytes[0] == 10 ||
              bytes[0] == 127 ||
              (bytes[0] == 192 && bytes[1] == 168) ||
              (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31));
      if (!privateIpv4 && base.host != 'localhost') {
        throw StateError('HTTP feed hanya boleh memakai alamat jaringan lokal');
      }
    }
    return base.resolve(path);
  }

  Future<BrokerSnapshot> read(String symbol) async {
    final uri = _endpoint('/market?symbol=$symbol');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 7));
      request.headers.set('X-Bot-Token', token);
      final response = await request.close().timeout(
        const Duration(seconds: 40),
      );
      final data =
          jsonDecode(await utf8.decoder.bind(response).join())
              as Map<String, dynamic>;
      if (response.statusCode != 200) {
        throw StateError(
          '${data['error'] ?? 'Feed HTTP ${response.statusCode}'}',
        );
      }
      return BrokerSnapshot.fromJson(data);
    } finally {
      client.close(force: true);
    }
  }

  Future<BrokerAnalysisSnapshot> analysis(String symbol) async {
    final uri = _endpoint('/analysis?symbol=$symbol');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 7));
      request.headers.set('X-Bot-Token', token);
      final response = await request.close().timeout(
        const Duration(seconds: 12),
      );
      final data =
          jsonDecode(await utf8.decoder.bind(response).join())
              as Map<String, dynamic>;
      if (response.statusCode != 200) {
        throw StateError(
          '${data['error'] ?? 'Feed HTTP ${response.statusCode}'}',
        );
      }
      return BrokerAnalysisSnapshot.fromJson(data);
    } finally {
      client.close(force: true);
    }
  }

  Stream<BrokerQuote> quotes() async* {
    final uri = _endpoint('/stream');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 7));
      request.headers.set('X-Bot-Token', token);
      final response = await request.close().timeout(
        const Duration(seconds: 7),
      );
      if (response.statusCode != 200) {
        throw StateError('Stream broker HTTP ${response.statusCode}');
      }
      await for (final line
          in response.transform(utf8.decoder).transform(const LineSplitter())) {
        if (!line.startsWith('data: ')) continue;
        final data = jsonDecode(line.substring(6)) as Map<String, dynamic>;
        if (data['type'] == 'heartbeat') {
          yield BrokerQuote(
            '',
            0,
            0,
            (data['time'] as num).toInt(),
            heartbeat: true,
          );
        } else if (data['type'] == 'error') {
          throw StateError('${data['message']}');
        } else if (data['type'] == 'quote') {
          yield BrokerQuote(
            data['symbol'] as String,
            (data['bid'] as num).toDouble(),
            (data['ask'] as num).toDouble(),
            (data['tick_time'] as num).toInt(),
            tickTimeMs: (data['tick_time_msc'] as num?)?.toInt(),
          );
        }
      }
      throw StateError('Stream broker terputus');
    } finally {
      client.close(force: true);
    }
  }
}

class EntryAdvice {
  const EntryAdvice({
    required this.state,
    required this.detail,
    required this.symbol,
    required this.score,
    required this.sampleCount,
    this.entry,
    this.sl,
    this.tp,
    this.spread,
  });
  final String state, detail, symbol;
  final double score;
  final int sampleCount;
  final double? entry, sl, tp, spread;

  Map<String, Object?> toPayload() => {
    'state': state,
    'detail': detail,
    'symbol': symbol,
    'confidence': score,
    'sampleCount': sampleCount,
    'entry': entry,
    'sl': sl,
    'tp': tp,
    'spread': spread,
  };
}

class BrokerAdvisor {
  static double _atr(List<Candle> bars, int end) {
    var sum = 0.0;
    for (var i = end - 13; i <= end; i++) {
      sum += math.max(
        bars[i].high - bars[i].low,
        math.max(
          (bars[i].high - bars[i - 1].close).abs(),
          (bars[i].low - bars[i - 1].close).abs(),
        ),
      );
    }
    return sum / 14;
  }

  EntryAdvice evaluate(BrokerSnapshot snapshot, int now) {
    EntryAdvice hold(String reason, [double score = 0, int count = 0]) =>
        EntryAdvice(
          state: 'HOLD',
          detail: reason,
          symbol: snapshot.symbol,
          score: score,
          sampleCount: count,
        );
    if (now - snapshot.tickTime > 120 || snapshot.tickTime > now + 10) {
      return hold('Kutipan broker terlambat');
    }
    final bars = aggregate(snapshot.candles, 5);
    if (bars.length < 260 || snapshot.ask <= snapshot.bid) {
      return hold('Riwayat broker belum cukup');
    }
    final latest = bars.last;
    if (now - (latest.time + 300) > 600) return hold('Candle broker terlambat');
    final spread = snapshot.ask - snapshot.bid;
    final atr = _atr(bars, bars.length - 1);
    if (atr <= 0 || spread > atr * 0.2) {
      return hold('Spread terlalu besar dibanding volatilitas');
    }
    if ((snapshot.ask - latest.close).abs() > atr * 2) {
      return hold('Harga kutipan jauh dari candle terakhir');
    }
    final model = snapshot.model;
    if (model == null || model['bar_time'] != latest.time) {
      return hold('Model broker belum tersedia untuk candle terbaru');
    }
    if (model['error'] != null) return hold('${model['error']}');
    final risk = math.max(1.5 * atr, snapshot.minimumStop * 1.2);
    final candidates = <EntryAdvice>[];
    final factor = math.pow(10, snapshot.digits).toDouble();
    double round(double value) => (value * factor).round() / factor;
    for (final buy in [true, false]) {
      final trend = buy
          ? latest.close > bars[bars.length - 25].close &&
                latest.close > bars[bars.length - 7].close
          : latest.close < bars[bars.length - 25].close &&
                latest.close < bars[bars.length - 7].close;
      if (!trend) continue;
      final side = model[buy ? 'buy' : 'sell'];
      if (side is! Map || side['score'] is! num) continue;
      final frequency = (side['score'] as num).toDouble();
      final count = (side['test_count'] as num?)?.toInt() ?? 0;
      if (count < 30 || !frequency.isFinite) continue;
      // TP/SL is 2:1. Require a margin beyond the break-even frequency.
      final expectedR = frequency * 2 - (1 - frequency);
      if (expectedR <= 0.15 || frequency < 0.45) continue;
      final entry = buy ? snapshot.ask : snapshot.bid;
      candidates.add(
        EntryAdvice(
          state: buy ? 'BUY' : 'SELL',
          symbol: snapshot.symbol,
          detail:
              'Model broker · RR 1:2 · $count data uji · '
              'spread perkiraan; komisi belum dihitung',
          score: frequency,
          sampleCount: count,
          entry: round(entry),
          sl: round(buy ? entry - risk : entry + risk),
          tp: round(buy ? entry + risk * 2 : entry - risk * 2),
          spread: round(spread),
        ),
      );
    }
    if (candidates.isEmpty) {
      return hold('Belum ada setup tervalidasi untuk entry');
    }
    candidates.sort((a, b) => b.score.compareTo(a.score));
    return candidates.first;
  }
}
