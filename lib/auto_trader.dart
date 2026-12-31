import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:path_provider/path_provider.dart';

import 'public_feed.dart';

/// Hard limits for the auto-scalping bot. These are deliberately small: the
/// scalping strategy has no proven edge (see docs/SCALPING_BACKTEST.md), so
/// the limits only cap how much a bad day can cost.
class AutoTraderConfig {
  const AutoTraderConfig({
    this.symbol = 'XAUUSD',
    this.lot = 0.01,
    this.contractSize = 100,
    this.maxTradesPerDay = 4,
    this.maxDailyLoss = 10,
    this.maxConsecutiveLosses = 2,
    this.cooldownAfterLossSeconds = 1800,
    this.minStopDistance = 1.0,
    this.maxStopDistance = 6.0,
    this.maxRewardRisk = 1.5,
    this.minRewardRisk = 1.0,
    this.maxEntryDrift = 0.3,
    this.minSetupScore = 55,
    this.maxQuoteAgeSeconds = 15,
    this.maxHoldSeconds = 5400,
    this.protectAfterR = 0.7,
    this.protectFloorR = 0.1,
    this.sessionStartHourUtc = 7,
    this.sessionEndHourUtc = 20,
    this.pendingTimeoutSeconds = 60,
  });

  final String symbol;

  /// Fixed volume. 0.01 lot XAUUSD = 1 oz: a 1.00 price move is about $1.
  final double lot;
  final double contractSize;
  final int maxTradesPerDay;

  /// Account currency (USD). Estimated from public prices, not broker P/L.
  final double maxDailyLoss;
  final int maxConsecutiveLosses;
  final int cooldownAfterLossSeconds;

  /// Stop distance in price units (XAUUSD dollars).
  final double minStopDistance, maxStopDistance;

  /// "Low profit": the target is capped at this multiple of the risk.
  final double maxRewardRisk, minRewardRisk;

  /// How far price may have moved from the planned entry, as a share of the
  /// stop distance, before the setup counts as missed.
  final double maxEntryDrift;
  final int minSetupScore;
  final int maxQuoteAgeSeconds;

  /// Time stop: a scalp that has not resolved in this time is closed.
  final int maxHoldSeconds;

  /// Once a trade has gone this many R in profit, it is closed if it falls
  /// back to [protectFloorR] instead of being allowed to turn into a loss.
  final double protectAfterR, protectFloorR;
  final int sessionStartHourUtc, sessionEndHourUtc;

  /// An order the phone has not confirmed in this time halts the bot.
  final int pendingTimeoutSeconds;

  double money(double priceMove) => priceMove * lot * contractSize;
}

/// One instruction for the MT5 executor on the Android side.
class BotAction {
  const BotAction.open({
    required this.id,
    required this.side,
    required this.lot,
    required this.slDistance,
    required this.tpDistance,
    required this.reason,
  }) : type = 'open';

  const BotAction.close({
    required this.id,
    required this.side,
    required this.reason,
  }) : type = 'close',
       lot = 0,
       slDistance = 0,
       tpDistance = 0;

  final String type, id, side, reason;
  final double lot, slDistance, tpDistance;

  Map<String, Object?> toMap(String symbol) => {
    'type': type,
    'id': id,
    'symbol': symbol,
    'side': side,
    'lot': lot,
    'slDistance': slDistance,
    'tpDistance': tpDistance,
    'reason': reason,
  };
}

/// A position the bot opened. Prices are public-feed prices; the broker's
/// fill is recorded separately when the executor can read it.
class BotPosition {
  BotPosition({
    required this.id,
    required this.side,
    required this.openedAt,
    required this.publicEntry,
    required this.slDistance,
    required this.tpDistance,
    this.brokerEntry,
    this.peakR = 0,
  });

  final String id, side;
  final int openedAt;
  final double publicEntry, slDistance, tpDistance;
  double? brokerEntry;
  double peakR;

  int get sign => side == 'BUY' ? 1 : -1;

  /// Exit-side public price: a buy closes at the bid, a sell at the ask.
  double move(PublicQuote quote) =>
      ((side == 'BUY' ? quote.bid : quote.ask) - publicEntry) * sign;

  Map<String, Object?> toJson() => {
    'id': id,
    'side': side,
    'openedAt': openedAt,
    'publicEntry': publicEntry,
    'slDistance': slDistance,
    'tpDistance': tpDistance,
    'brokerEntry': brokerEntry,
    'peakR': peakR,
  };

  static BotPosition fromJson(Map<String, dynamic> json) => BotPosition(
    id: json['id'] as String,
    side: json['side'] as String,
    openedAt: json['openedAt'] as int,
    publicEntry: (json['publicEntry'] as num).toDouble(),
    slDistance: (json['slDistance'] as num).toDouble(),
    tpDistance: (json['tpDistance'] as num).toDouble(),
    brokerEntry: (json['brokerEntry'] as num?)?.toDouble(),
    peakR: (json['peakR'] as num?)?.toDouble() ?? 0,
  );
}

/// Closed bot trade, for the day's limits and the in-app history.
class BotTrade {
  const BotTrade({
    required this.side,
    required this.openedAt,
    required this.closedAt,
    required this.r,
    required this.pnl,
    required this.exit,
  });

  final String side, exit;
  final int openedAt, closedAt;
  final double r, pnl;

  Map<String, Object?> toJson() => {
    'side': side,
    'openedAt': openedAt,
    'closedAt': closedAt,
    'r': r,
    'pnl': pnl,
    'exit': exit,
  };

  static BotTrade fromJson(Map<String, dynamic> json) => BotTrade(
    side: json['side'] as String,
    openedAt: json['openedAt'] as int,
    closedAt: json['closedAt'] as int,
    r: (json['r'] as num).toDouble(),
    pnl: (json['pnl'] as num).toDouble(),
    exit: json['exit'] as String,
  );
}

/// Decides when the bot opens and closes a XAUUSD scalp. It never touches
/// MT5 itself: it returns a [BotAction] and waits for [confirm]/[fail].
///
/// Exits are layered so a missed screen action is not fatal: every order is
/// sent with a broker-side SL and TP, and the bot additionally closes early
/// on a time stop, an opposite signal, a news blackout, or a winner that
/// gives its profit back.
class AutoTrader {
  AutoTrader({this.config = const AutoTraderConfig()});

  final AutoTraderConfig config;
  BotPosition? position;
  BotAction? pending;
  int pendingSince = 0;
  final List<BotTrade> trades = [];

  /// Set when a safety rule stopped the bot; cleared by [resetHalt].
  String? halted;
  String status = 'Bot berhenti';

  /// Setup already traded, so the same signal is not entered twice.
  String? _lastSetupKey;
  int _sequence = 0;
  bool dirty = false;

  static int _day(int time) => time ~/ 86400;

  List<BotTrade> today(int now) =>
      trades.where((t) => _day(t.closedAt) == _day(now)).toList();

  double todayPnl(int now) => today(now).fold(0.0, (sum, t) => sum + t.pnl);

  int todayOpened(int now) =>
      today(now).length +
      (position != null && _day(position!.openedAt) == _day(now) ? 1 : 0);

  int consecutiveLosses() {
    var count = 0;
    for (final trade in trades.reversed) {
      if (trade.pnl >= 0) break;
      count++;
    }
    return count;
  }

  /// One cycle. [running] is the Play/Stop switch on the MT5 screen.
  BotAction? decide({
    required bool running,
    required Map<String, Object?> prediction,
    required PublicQuote quote,
    required int now,
    bool newsBlackout = false,
  }) {
    final held = position;
    if (held != null) _track(held, quote, now);

    if (pending != null) {
      if (now - pendingSince > config.pendingTimeoutSeconds) {
        final what = pending!.type == 'open' ? 'membuka' : 'menutup';
        pending = null;
        _halt('MT5 tidak mengonfirmasi saat $what posisi. Cek tab Trade MT5.');
      } else {
        status = pending!.type == 'open'
            ? 'Mengirim order ${pending!.side} ke MT5...'
            : 'Menutup posisi di MT5...';
      }
      return null;
    }
    if (!running) {
      status = halted != null
          ? '⛔ $halted'
          : position != null
          ? 'Bot berhenti · posisi tetap dijaga SL/TP broker'
          : 'Bot berhenti · tekan ▶ di MT5 untuk mulai';
      return null;
    }
    if (halted != null) {
      status = '⛔ $halted';
      return null;
    }
    final fresh =
        quote.open && (now - quote.time).abs() <= config.maxQuoteAgeSeconds;

    final open = position;
    if (open != null) {
      if (!fresh) {
        status = 'Harga publik terputus · posisi dijaga SL/TP broker';
        return null;
      }
      final r = open.move(quote) / open.slDistance;
      String? exit;
      if (now - open.openedAt >= config.maxHoldSeconds) {
        exit = 'Batas waktu ${config.maxHoldSeconds ~/ 60} menit';
      } else if (newsBlackout) {
        exit = 'Blackout berita USD';
      } else if (open.peakR >= config.protectAfterR &&
          r <= config.protectFloorR) {
        exit = 'Profit ${open.peakR.toStringAsFixed(1)}R berbalik; amankan';
      } else if (prediction['state'] == (open.side == 'BUY' ? 'SELL' : 'BUY')) {
        exit = 'Sinyal berlawanan muncul';
      }
      if (exit != null) {
        return _send(
          BotAction.close(id: open.id, side: open.side, reason: exit),
          now,
        );
      }
      status =
          '${open.side} terbuka · ${r >= 0 ? '+' : ''}${r.toStringAsFixed(2)}R '
          '(${_usd(config.money(open.move(quote)))}) · ${(now - open.openedAt) ~/ 60} mnt';
      return null;
    }

    final blocker = _entryBlocker(now, fresh, newsBlackout, prediction);
    if (blocker != null) {
      status = blocker;
      return null;
    }
    final side = prediction['state'] as String;
    final sign = side == 'BUY' ? 1 : -1;
    final price = side == 'BUY' ? quote.ask : quote.bid;
    final entry = (prediction['entry'] as num).toDouble();
    final sl = (prediction['sl'] as num).toDouble();
    final tp = (prediction['tp'] as num).toDouble();
    final plannedRisk = (entry - sl) * sign;
    if (plannedRisk <= 0 || (tp - entry) * sign <= 0) {
      status = 'Level sinyal tidak valid';
      return null;
    }
    if ((price - entry).abs() > plannedRisk * config.maxEntryDrift) {
      status = 'Harga sudah menjauh dari entry sinyal; lewati';
      return null;
    }
    final risk = (price - sl) * sign;
    if (risk < config.minStopDistance || risk > config.maxStopDistance) {
      status =
          'Jarak SL ${risk.toStringAsFixed(2)} di luar batas '
          '${config.minStopDistance}–${config.maxStopDistance}; lewati';
      return null;
    }
    final reward = math.min((tp - price) * sign, risk * config.maxRewardRisk);
    if (reward < risk * config.minRewardRisk) {
      status = 'Ruang TP kurang dari 1:${config.minRewardRisk}; lewati';
      return null;
    }
    _lastSetupKey = _setupKey(prediction);
    return _send(
      BotAction.open(
        id: 'bot-${now}-${_sequence++}',
        side: side,
        lot: config.lot,
        slDistance: _round(risk),
        tpDistance: _round(reward),
        reason: prediction['detail']?.toString() ?? 'Sinyal scalping aktif',
      ),
      now,
    );
  }

  String? _entryBlocker(
    int now,
    bool fresh,
    bool newsBlackout,
    Map<String, Object?> prediction,
  ) {
    final time = DateTime.fromMillisecondsSinceEpoch(now * 1000, isUtc: true);
    final losses = consecutiveLosses();
    final lastLoss = trades.isNotEmpty && trades.last.pnl < 0
        ? trades.last.closedAt
        : null;
    if (todayPnl(now) <= -config.maxDailyLoss) {
      return '⛔ Batas rugi harian ${_usd(-config.maxDailyLoss)} tercapai · lanjut besok';
    }
    if (losses >= config.maxConsecutiveLosses &&
        lastLoss != null &&
        _day(lastLoss) == _day(now)) {
      return '⛔ $losses kali rugi berturut-turut · lanjut besok';
    }
    if (todayOpened(now) >= config.maxTradesPerDay) {
      return 'Batas ${config.maxTradesPerDay} trade hari ini tercapai';
    }
    if (lastLoss != null && now - lastLoss < config.cooldownAfterLossSeconds) {
      return 'Jeda setelah rugi · ${(config.cooldownAfterLossSeconds - (now - lastLoss)) ~/ 60} mnt lagi';
    }
    if (time.weekday >= DateTime.saturday)
      return 'Pasar akhir pekan · menunggu';
    if (time.hour < config.sessionStartHourUtc ||
        time.hour >= config.sessionEndHourUtc) {
      return 'Di luar jam London/New York · menunggu';
    }
    if (time.weekday == DateTime.friday &&
        time.hour >= config.sessionEndHourUtc - 2) {
      return 'Jumat malam · tidak buka posisi baru';
    }
    if (!fresh) return 'Harga publik belum segar · menunggu';
    if (newsBlackout) return 'Blackout berita USD · menunggu';
    if (prediction['mode'] != 'SCALPING') return 'Menunggu analisis scalping';
    final state = prediction['state'];
    if (state != 'BUY' && state != 'SELL') {
      return 'Mencari setup · ${prediction['detail'] ?? 'menunggu sinyal'}';
    }
    if (prediction['entry'] is! num ||
        prediction['sl'] is! num ||
        prediction['tp'] is! num) {
      return 'Sinyal tanpa level lengkap; lewati';
    }
    final score = prediction['setup_score'];
    if (score is num && score < config.minSetupScore) {
      return 'Skor setup $score < ${config.minSetupScore}; lewati';
    }
    if (_setupKey(prediction) == _lastSetupKey) {
      return 'Setup ini sudah ditradingkan · cari setup baru';
    }
    return null;
  }

  /// Follows an open position with public prices. A cross of the broker-side
  /// SL or TP is booked here, because MT5 closes it there on its own.
  void _track(BotPosition held, PublicQuote quote, int now) {
    if (!quote.open || (now - quote.time).abs() > config.maxQuoteAgeSeconds)
      return;
    final move = held.move(quote);
    final r = move / held.slDistance;
    if (r > held.peakR) {
      held.peakR = r;
      dirty = true;
    }
    if (pending?.type == 'close') return;
    if (move <= -held.slDistance) {
      _book(held, -held.slDistance, 'SL broker (estimasi)', now);
    } else if (move >= held.tpDistance) {
      _book(held, held.tpDistance, 'TP broker (estimasi)', now);
    }
  }

  BotAction _send(BotAction action, int now) {
    pending = action;
    pendingSince = now;
    status = action.type == 'open'
        ? 'Mengirim ${action.side} ${action.lot} lot ke MT5 · ${action.reason}'
        : 'Menutup posisi: ${action.reason}';
    dirty = true;
    return action;
  }

  /// The executor placed or closed the order. [publicQuote] is the public
  /// price at that moment, used to follow the trade.
  void confirm(
    String id,
    PublicQuote publicQuote,
    int now, {
    double? brokerPrice,
  }) {
    final action = pending;
    if (action == null || action.id != id) return;
    pending = null;
    dirty = true;
    if (action.type == 'open') {
      position = BotPosition(
        id: action.id,
        side: action.side,
        openedAt: now,
        publicEntry: action.side == 'BUY' ? publicQuote.ask : publicQuote.bid,
        slDistance: action.slDistance,
        tpDistance: action.tpDistance,
        brokerEntry: brokerPrice,
      );
      status =
          '${action.side} terbuka · SL ${action.slDistance} · TP ${action.tpDistance}';
    } else {
      final held = position;
      if (held != null) _book(held, held.move(publicQuote), action.reason, now);
    }
  }

  /// The executor could not finish. A failed open halts the bot; a failed
  /// close also halts it, since the position is still out there.
  void fail(String id, String error) {
    final action = pending;
    if (action == null || action.id != id) return;
    pending = null;
    _halt(
      action.type == 'open'
          ? 'Order gagal: $error'
          : 'Gagal menutup posisi: $error. Posisi tetap dijaga SL/TP broker',
    );
  }

  /// The executor did not act because MT5 was not ready (not on screen,
  /// wrong chart). Nothing was sent, so the bot keeps going: a skipped open
  /// is not retried for the same setup, a skipped close is retried.
  void skip(String id, String reason) {
    final action = pending;
    if (action == null || action.id != id) return;
    pending = null;
    status = 'Dilewati: $reason';
    dirty = true;
  }

  /// MT5 shows no bot position although one is tracked: it was closed at the
  /// broker (SL/TP or by hand).
  void positionGone(PublicQuote quote, int now) {
    final held = position;
    if (held == null || pending != null || now - held.openedAt < 30) return;
    final move = held
        .move(quote)
        .clamp(-held.slDistance, held.tpDistance)
        .toDouble();
    _book(held, move, 'Ditutup di MT5', now);
  }

  void resetHalt() {
    halted = null;
    dirty = true;
  }

  void _book(BotPosition held, double move, String exit, int now) {
    trades.add(
      BotTrade(
        side: held.side,
        openedAt: held.openedAt,
        closedAt: now,
        r: move / held.slDistance,
        pnl: config.money(move),
        exit: exit,
      ),
    );
    if (trades.length > 200) trades.removeRange(0, trades.length - 200);
    position = null;
    dirty = true;
  }

  void _halt(String reason) {
    halted = reason;
    status = '⛔ $reason';
    dirty = true;
  }

  String _setupKey(Map<String, Object?> prediction) =>
      '${prediction['state']}|${prediction['sl']}|${prediction['tp']}';

  static double _round(double value) => double.parse(value.toStringAsFixed(2));

  static String _usd(double value) =>
      '${value < 0 ? '-' : '+'}\$${value.abs().toStringAsFixed(2)}';

  /// Lines for the overlay and the app screen.
  Map<String, Object?> summary(int now) {
    final day = today(now);
    final wins = day.where((t) => t.pnl > 0).length;
    return {
      'status': status,
      'halted': halted,
      'position': position?.toJson(),
      'today_trades': todayOpened(now),
      'today_wins': wins,
      'today_losses': day.length - wins,
      'today_pnl': todayPnl(now),
      'today_line':
          'Hari ini ${todayOpened(now)}/${config.maxTradesPerDay} trade · '
          '$wins menang ${day.length - wins} kalah · ${_usd(todayPnl(now))} (estimasi)',
      'limits_line':
          '${config.lot} lot · SL maks ${_usd(-config.money(config.maxStopDistance))} · '
          'rugi harian maks ${_usd(-config.maxDailyLoss)}',
      'history': [for (final t in trades.reversed.take(10)) t.toJson()],
    };
  }

  Map<String, Object?> toJson() => {
    'position': position?.toJson(),
    'trades': [for (final t in trades) t.toJson()],
    'halted': halted,
    'lastSetupKey': _lastSetupKey,
  };

  void restore(Map<String, dynamic> json) {
    final held = json['position'];
    position = held is Map<String, dynamic> ? BotPosition.fromJson(held) : null;
    trades
      ..clear()
      ..addAll([
        for (final item in (json['trades'] as List? ?? const []))
          if (item is Map<String, dynamic>) BotTrade.fromJson(item),
      ]);
    halted = json['halted'] as String?;
    _lastSetupKey = json['lastSetupKey'] as String?;
  }
}

class AutoTraderStore {
  AutoTraderStore({Directory? directory}) : _directory = directory;
  final Directory? _directory;
  static const name = 'auto_trader.json';

  Future<File> _file() async => File(
    '${(_directory ?? await getApplicationDocumentsDirectory()).path}/$name',
  );

  Future<Map<String, dynamic>?> load() async {
    final file = await _file();
    if (!await file.exists()) return null;
    final data = jsonDecode(await file.readAsString());
    return data is Map<String, dynamic> ? data : null;
  }

  Future<void> save(AutoTrader trader) async {
    final file = await _file();
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(jsonEncode(trader.toJson()));
    await temp.rename(file.path);
    trader.dirty = false;
  }
}
