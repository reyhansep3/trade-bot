import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:developer' as developer;
import 'package:flutter/foundation.dart';
import 'advice_config.dart';
import 'managed_paper.dart';
import 'paper_store.dart';
import 'news_analysis.dart';
import 'prediction.dart';
import 'public_feed.dart';

class Candle {
  const Candle(
    this.time,
    this.open,
    this.high,
    this.low,
    this.close,
    this.volume,
  );
  final int time;
  final double open, high, low, close, volume;
}

class SignalView {
  const SignalView(this.label, this.probability, this.up);
  final String label;
  final double probability;
  final bool up;
}

class BotSignal {
  const BotSignal(this.buy, this.probability, this.views);
  final bool buy;
  final double probability;
  final List<SignalView> views;
}

List<Candle> aggregate(List<Candle> candles, int minutes) {
  if (minutes == 1) return candles;
  final result = <Candle>[];
  final step = minutes * 60;
  for (var i = 0; i < candles.length;) {
    final bucket = candles[i].time ~/ step;
    final start = i;
    var high = candles[i].high;
    var low = candles[i].low;
    var volume = 0.0;
    while (i < candles.length && candles[i].time ~/ step == bucket) {
      high = math.max(high, candles[i].high);
      low = math.min(low, candles[i].low);
      volume += candles[i].volume;
      i++;
    }
    if (i - start == minutes &&
        candles[start].time == bucket * step &&
        candles[i - 1].time == bucket * step + (minutes - 1) * 60) {
      result.add(
        Candle(
          candles[start].time,
          candles[start].open,
          high,
          low,
          candles[i - 1].close,
          volume,
        ),
      );
    }
  }
  return result;
}

double _ema(List<double> values, int period) {
  var result = values.first;
  final alpha = 2 / (period + 1);
  for (final value in values.skip(1)) {
    result += alpha * (value - result);
  }
  return result;
}

List<double> candleFeatures(List<Candle> candles) {
  if (candles.length < 30) return [0, 0, 0, 0];
  final closes = candles
      .skip(math.max(0, candles.length - 60))
      .map((c) => c.close)
      .toList();
  final price = closes.last;
  final trend = (_ema(closes, 9) - _ema(closes, 21)) / price;
  final momentum =
      (price - closes[closes.length - 6]) / closes[closes.length - 6];
  final longTrend =
      (price - closes[closes.length - 21]) / closes[closes.length - 21];
  var volatility = 0.0;
  for (var i = 1; i < closes.length; i++) {
    volatility += (closes[i] / closes[i - 1] - 1).abs();
  }
  volatility /= closes.length - 1;
  return [
    (trend * 150).clamp(-1, 1).toDouble(),
    (momentum * 100).clamp(-1, 1).toDouble(),
    (longTrend * 50).clamp(-1, 1).toDouble(),
    (volatility * 200).clamp(0, 1).toDouble(),
  ];
}

class LocalModel {
  final weights = List<double>.filled(5, 0);
  bool trained = false;

  void train(List<Candle> candles) {
    if (candles.length < 120) throw StateError('Minimal 120 candle diperlukan');
    final inputs = <List<double>>[];
    final targets = <double>[];
    for (var i = 60; i < candles.length - 6; i += 3) {
      inputs.add([1, ...candleFeatures(candles.sublist(i - 60, i))]);
      targets.add(
        candles[i + 5].close / candles[i - 1].close - 1 > 0.001 ? 1 : 0,
      );
    }
    weights.fillRange(0, weights.length, 0);
    for (var epoch = 0; epoch < 90; epoch++) {
      final gradient = List<double>.filled(5, 0);
      for (var i = 0; i < inputs.length; i++) {
        final difference = _predict(inputs[i]) - targets[i];
        for (var j = 0; j < 5; j++) {
          gradient[j] += difference * inputs[i][j];
        }
      }
      for (var j = 0; j < 5; j++) {
        weights[j] -= 0.7 * gradient[j] / inputs.length;
      }
    }
    trained = true;
  }

  double _predict(List<double> input) {
    var z = 0.0;
    for (var i = 0; i < 5; i++) {
      z += weights[i] * input[i];
    }
    return 1 / (1 + math.exp(-z.clamp(-30, 30)));
  }

  BotSignal evaluate(List<Candle> candles) {
    if (!trained) throw StateError('Model belum dilatih');
    final views = <SignalView>[];
    for (final minutes in [1, 15, 60, 240]) {
      final bars = aggregate(candles, minutes);
      if (bars.length < 30) continue;
      final f = candleFeatures(bars);
      final label = minutes < 60 ? '${minutes}m' : '${minutes ~/ 60}h';
      views.add(SignalView(label, _predict([1, ...f]), f.first > 0));
    }
    if (views.isEmpty) return const BotSignal(false, 0, []);
    const weights = [1.0, 1.5, 2.0, 2.5];
    var total = 0.0;
    var weighted = 0.0;
    for (var i = 0; i < views.length; i++) {
      total += weights[i];
      weighted += views[i].probability * weights[i];
    }
    final probability = weighted / total;
    final recent = views.skip(math.max(0, views.length - 2));
    return BotSignal(
      probability >= 0.64 && recent.every((v) => v.up),
      probability,
      views,
    );
  }
}

class PaperPosition {
  const PaperPosition(
    this.symbol,
    this.entryTime,
    this.entry,
    this.quantity,
    this.stop,
    this.take,
    this.entryFee,
  );
  final String symbol;
  final int entryTime;
  final double entry, quantity, stop, take, entryFee;
}

class PaperTrade {
  const PaperTrade(
    this.position,
    this.exitTime,
    this.exit,
    this.pnl,
    this.reason,
  );
  final PaperPosition position;
  final int exitTime;
  final double exit, pnl;
  final String reason;
}

class PaperBroker {
  double balance = 10000;
  double riskPerTrade = 0.01;
  double dailyLossLimit = 0.03;
  bool killSwitch = false;
  PaperPosition? position;
  final trades = <PaperTrade>[];
  String _day = '';
  double _dayStart = 10000;

  void reset() {
    balance = 10000;
    position = null;
    trades.clear();
    _day = '';
    _dayStart = 10000;
  }

  bool canOpen(int time) {
    final day = DateTime.fromMillisecondsSinceEpoch(
      time * 1000,
      isUtc: true,
    ).toIso8601String().substring(0, 10);
    if (day != _day) {
      _day = day;
      _dayStart = balance;
    }
    return !killSwitch &&
        position == null &&
        balance > _dayStart * (1 - dailyLossLimit);
  }

  void open(String symbol, Candle candle) {
    if (!canOpen(candle.time)) return;
    const spread = 0.0002, slippage = 0.0001, fee = 0.001;
    final entry = candle.close * (1 + spread / 2 + slippage);
    final quantity = math.min(
      balance * riskPerTrade / (entry * 0.003),
      balance / entry,
    );
    if (quantity <= 0) return;
    final entryFee = quantity * entry * fee;
    balance -= entryFee;
    position = PaperPosition(
      symbol,
      candle.time,
      entry,
      quantity,
      entry * 0.997,
      entry * 1.006,
      entryFee,
    );
  }

  void close(Candle candle, String reason, [double? atPrice]) {
    final current = position;
    if (current == null) return;
    const spread = 0.0002, slippage = 0.0001, fee = 0.001;
    final exit = (atPrice ?? candle.close) * (1 - spread / 2 - slippage);
    final exitFee = current.quantity * exit * fee;
    final pnl =
        (exit - current.entry) * current.quantity - current.entryFee - exitFee;
    balance += (exit - current.entry) * current.quantity - exitFee;
    trades.insert(0, PaperTrade(current, candle.time, exit, pnl, reason));
    position = null;
  }

  void onCandle(Candle candle) {
    final current = position;
    if (current == null) return;
    if (candle.low <= current.stop) {
      close(candle, 'STOP', current.stop);
    } else if (candle.high >= current.take) {
      close(candle, 'TAKE', current.take);
    }
  }
}

List<Candle> syntheticCandles(String symbol, {int count = 2400}) {
  final rng = math.Random(symbol == 'BTCUSD' ? 91 : 27);
  var price = symbol == 'BTCUSD' ? 67000.0 : 2350.0;
  const start = 1700000000;
  final result = <Candle>[];
  for (var i = 0; i < count; i++) {
    final drift = math.sin(i / 34) * 0.0008 + math.sin(i / 110) * 0.00035;
    final change =
        drift +
        (rng.nextDouble() +
                rng.nextDouble() +
                rng.nextDouble() +
                rng.nextDouble() -
                2) *
            0.0005;
    final previous = price;
    price = math.max(1, price * (1 + change));
    final wick = rng.nextDouble() * 0.0003 * price;
    result.add(
      Candle(
        start + i * 60,
        previous,
        math.max(previous, price) + wick,
        math.min(previous, price) - wick,
        price,
        1 + rng.nextDouble(),
      ),
    );
  }
  return result;
}

class BinanceMarket {
  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8);

  Future<List<Candle>> latest({int limit = 8000}) async {
    final rows = <List<dynamic>>[];
    int? endTime;
    while (rows.length < limit) {
      final query = <String, String>{
        'symbol': 'BTCUSDT',
        'interval': '1m',
        'limit': '${math.min(1000, limit - rows.length + 1)}',
        if (endTime != null) 'endTime': '$endTime',
      };
      final uri = Uri.https('data-api.binance.vision', '/api/v3/klines', query);
      final request = await _client
          .getUrl(uri)
          .timeout(const Duration(seconds: 10));
      final response = await request.close().timeout(
        const Duration(seconds: 10),
      );
      if (response.statusCode != 200) {
        throw HttpException('Binance HTTP ${response.statusCode}', uri: uri);
      }
      final page =
          (jsonDecode(await utf8.decoder.bind(response).join()) as List)
              .cast<List<dynamic>>();
      if (page.isEmpty) break;
      final now = DateTime.now().millisecondsSinceEpoch;
      rows.insertAll(0, page.where((row) => (row[6] as num).toInt() < now));
      endTime = (page.first[0] as num).toInt() - 1;
      if (page.length < int.parse(query['limit']!)) break;
    }
    final unique = <int, Candle>{};
    for (final row in rows) {
      final time = (row[0] as num).toInt() ~/ 1000;
      unique[time] = Candle(
        time,
        double.parse(row[1] as String),
        double.parse(row[2] as String),
        double.parse(row[3] as String),
        double.parse(row[4] as String),
        double.parse(row[5] as String),
      );
    }
    final result = unique.values.toList()
      ..sort((a, b) => a.time.compareTo(b.time));
    if (result.length < 120) throw StateError('Data BTCUSDT belum cukup');
    return result.length > limit
        ? result.sublist(result.length - limit)
        : result;
  }

  void dispose() => _client.close(force: true);
}

class MobileEngine extends ChangeNotifier {
  final market = BinanceMarket();
  PaperBroker broker = PaperBroker();
  final _paperStore = PaperStore();
  final _newsFeed = NewsFeed();
  final _predictor = PredictionAdvisor();
  NewsAssessment? _paperNews;
  Map<String, Object?>? paperScenario;
  Timer? _timer;
  List<Candle> _replay = [];
  List<Candle> _candles = [];
  LocalModel? _model;
  int _replayIndex = 1000;
  int _lastEntry = -1000;
  int processed = 0;
  String symbol = 'BTCUSD';
  String mode = 'stopped';
  String source = 'Belum ada data';
  String? error;
  BotSignal signal = const BotSignal(false, 0, []);
  bool busy = false;

  List<Candle> get chart => _candles.length > 100
      ? _candles.sublist(_candles.length - 100)
      : _candles;
  double? get lastPrice => _candles.isEmpty ? null : _candles.last.close;

  Future<void> restorePaper() async {
    if (!AdviceConfig.useDynamicRisk ||
        !AdviceConfig.usePaperPersistence ||
        mode != 'stopped')
      return;
    try {
      final saved = await _paperStore.load();
      if (mode != 'stopped') return;
      if (saved == null) return;
      final managed = ManagedPaperBroker()..restore(saved);
      broker = managed;
      notifyListeners();
    } catch (caught) {
      error = 'State paper tidak dapat dibaca: $caught';
      notifyListeners();
    }
  }

  Future<void> start(String selectedMode, String selectedSymbol) async {
    stop();
    if (selectedMode == 'paper_live' && AdviceConfig.useDynamicRisk) {
      final previousRisk = broker.riskPerTrade;
      final previousDaily = broker.dailyLossLimit;
      final managed = ManagedPaperBroker();
      if (AdviceConfig.usePaperPersistence) {
        try {
          final saved = await _paperStore.load();
          if (saved != null)
            managed.restore(saved);
          else {
            managed.riskPerTrade = previousRisk;
            managed.dailyLossLimit = previousDaily;
          }
        } catch (caught) {
          error = 'State paper tidak dapat dibaca: $caught';
          notifyListeners();
          return;
        }
      }
      broker = managed;
    } else {
      broker = PaperBroker()..reset();
    }
    symbol = selectedSymbol;
    mode = selectedMode;
    error = null;
    processed = 0;
    _lastEntry = -1000;
    _candles = [];
    paperScenario = null;
    busy = true;
    notifyListeners();
    try {
      if (selectedMode == 'replay') {
        _replay = syntheticCandles(symbol);
        _model = LocalModel()..train(_replay.sublist(0, 1000));
        _replayIndex = 1000;
        _candles = _replay.sublist(0, 1000);
        source = 'SIMULASI · candle buatan';
        busy = false;
        _timer = Timer.periodic(const Duration(milliseconds: 30), (_) {
          if (_replayIndex >= _replay.length) {
            stop();
            return;
          }
          _candles.add(_replay[_replayIndex++]);
          _process();
        });
      } else {
        if (symbol != 'BTCUSD')
          throw StateError('Data XAUUSD langsung belum tersedia');
        source = 'BINANCE BTCUSDT · spot publik';
        await _refreshLive(initial: true);
        busy = false;
        _timer = Timer.periodic(
          const Duration(minutes: 1),
          (_) => _refreshLive(),
        );
      }
    } catch (caught) {
      error = '$caught';
      stop();
    }
    busy = false;
    notifyListeners();
  }

  Future<void> _refreshLive({bool initial = false}) async {
    if (mode != 'paper_live') return;
    try {
      final managedMode = broker is ManagedPaperBroker;
      var fetched = await market.latest(
        limit: initial ? (managedMode ? 12000 : 8000) : 1000,
      );
      if (mode != 'paper_live') return;
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      if (managedMode && now - (fetched.last.time + 60) > 120) {
        throw StateError('Candle BTCUSDT publik terlambat');
      }
      final oldTime = _candles.isEmpty ? null : _candles.last.time;
      if (oldTime != null && fetched.last.time - oldTime > 120) {
        if (broker is ManagedPaperBroker) {
          fetched = await market.latest(limit: 12000);
          if (fetched.first.time > oldTime + 60) {
            (broker as ManagedPaperBroker).alert =
                'Data terputus terlalu lama; periksa posisi paper';
            (broker as ManagedPaperBroker).killSwitch = true;
          }
        } else {
          throw StateError('Data terputus lebih dari 2 menit; sesi dihentikan');
        }
      }
      final merged = <int, Candle>{
        for (final c in _candles) c.time: c,
        for (final c in fetched) c.time: c,
      };
      _candles = merged.values.toList()
        ..sort((a, b) => a.time.compareTo(b.time));
      final capacity = managedMode ? 12000 : 8000;
      if (_candles.length > capacity)
        _candles = _candles.sublist(_candles.length - capacity);
      final managed = broker;
      if (managed is ManagedPaperBroker && managed.position != null) {
        for (final bar in _candles) {
          if (bar.time > managed.lastProcessedTime) managed.onCandle(bar);
        }
        _saveManaged();
      }
      if (oldTime == _candles.last.time) return;
      error = null;
      if (managedMode && AdviceConfig.useNewsAnalysis) {
        _paperNews = await _newsFeed.latest('BTCUSD', DateTime.now().toUtc());
      }
      _model = LocalModel()
        ..train(_candles.sublist(0, (_candles.length * 0.7).toInt()));
      _process();
    } catch (caught) {
      error = '$caught';
      if (broker is ManagedPaperBroker) {
        (broker as ManagedPaperBroker).alert =
            'Koneksi paper terputus: $caught';
        _saveManaged();
      } else {
        stop();
      }
    }
    notifyListeners();
  }

  Future<void> refreshLive() => _refreshLive();

  void _process() {
    final model = _model;
    if (model == null || _candles.isEmpty) return;
    final candle = _candles.last;
    signal = model.evaluate(_candles);
    processed++;
    broker.onCandle(candle);
    final managed = broker is ManagedPaperBroker
        ? broker as ManagedPaperBroker
        : null;
    if (managed != null && AdviceConfig.usePrediction) {
      final now = candle.time + 60;
      final spread = candle.close * AdviceConfig.paperSpreadRate;
      final primary = <String, Object?>{
        'state': signal.buy ? 'BUY' : 'HOLD',
        'sl': candle.close * 0.997,
      };
      paperScenario = _predictor.evaluate(
        'BTCUSD',
        PublicQuote(
          'BTCUSD',
          candle.close - spread / 2,
          candle.close + spread / 2,
          now,
          true,
        ),
        {
          '15m': aggregate(_candles, 15),
          '30m': aggregate(_candles, 30),
          '1h': aggregate(_candles, 60),
          '4h': aggregate(_candles, 240),
        },
        primary,
        now,
        news: _paperNews,
      );
      developer.log(
        jsonEncode({
          'time': now,
          'old_signal': primary['state'],
          'mtf_bias': paperScenario?['bias'],
          'news_bias': paperScenario?['news_bias'],
          'regime': paperScenario?['regime'],
          'timeframes': paperScenario?['timeframes'],
          'entry': paperScenario?['entry'],
          'sl': paperScenario?['sl'],
          'tp': paperScenario?['tp'],
          'rr': paperScenario?['rr'],
          'decision': paperScenario?['state'],
          'reason': paperScenario?['detail'],
        }),
        name: 'TradingBotPaperDecision',
      );
    }
    if (signal.buy && broker.position == null && processed - _lastEntry >= 30) {
      if (broker is ManagedPaperBroker) {
        final scenario = paperScenario;
        if (!AdviceConfig.usePrediction || scenario?['state'] == 'BUY') {
          managed!.openManaged(
            symbol,
            candle,
            aggregate(_candles, 60),
            aggregate(_candles, 240),
            scenario: AdviceConfig.usePrediction ? scenario : null,
            riskMultiplier: (scenario?['risk_scale'] as num?)?.toDouble() ?? 1,
            context: {
              'old_signal': 'BUY',
              'mtf_bias': scenario?['bias'] ?? 'disabled',
              'news_bias': scenario?['news_bias'] ?? 0,
              'regime': scenario?['regime'] ?? 'disabled',
              'entry_reason': scenario?['detail'] ?? 'LocalModel BUY',
            },
          );
        }
      } else {
        broker.open(symbol, candle);
      }
      if (broker.position != null) _lastEntry = processed;
    }
    _saveManaged();
    notifyListeners();
  }

  void _saveManaged() {
    if (AdviceConfig.usePaperPersistence && broker is ManagedPaperBroker) {
      unawaited(
        _paperStore.save(broker as ManagedPaperBroker).catchError((caught) {
          error = 'Jurnal paper gagal disimpan: $caught';
          notifyListeners();
        }),
      );
    }
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    if (broker is! ManagedPaperBroker &&
        broker.position != null &&
        _candles.isNotEmpty) {
      broker.close(_candles.last, 'SESSION_END');
    }
    _saveManaged();
    mode = 'stopped';
    notifyListeners();
  }

  void closePosition() {
    if (_candles.isEmpty) return;
    broker.close(_candles.last, 'MANUAL');
    _saveManaged();
    notifyListeners();
  }

  void setRisk(double risk, double limit) {
    broker.riskPerTrade = risk;
    broker.dailyLossLimit = limit;
    _saveManaged();
    notifyListeners();
  }

  void setKillSwitch(bool value) {
    if (!value && broker is ManagedPaperBroker) {
      (broker as ManagedPaperBroker).resetKillSwitch();
    } else {
      broker.killSwitch = value;
    }
    if (value) stop();
    _saveManaged();
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    market.dispose();
    _newsFeed.close();
    super.dispose();
  }
}
