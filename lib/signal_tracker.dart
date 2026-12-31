import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'advice_config.dart';
import 'mobile_engine.dart';

/// One advised setup that is followed until price decides it.
///
/// `kind` is `SIGNAL` for an active BUY/SELL, or `PLAN_STRUCTURE` /
/// `PLAN_ATR` for the always-on scenario of the Rencana Entry page.
class TrackedSetup {
  TrackedSetup({
    required this.symbol,
    required this.mode,
    required this.kind,
    required this.buy,
    required this.entry,
    required this.sl,
    required this.tp,
    required this.spread,
    required this.created,
    required this.status,
    this.entryType = 'LIMIT',
    this.regime,
    this.alignment,
    this.score,
    this.newsBias,
  }) : seen = created;

  final String symbol, mode, kind, entryType;
  final bool buy;
  final double entry, sl, tp, spread;
  final int created;
  final String? regime;
  final double? alignment, newsBias;
  final int? score;

  /// PENDING, OPEN, then TP, SL, TIMEOUT or UNKNOWN.
  String status;
  int seen;
  int? filledAt, closedAt;
  double? exit, r;

  /// `tick` when a live quote decided it, `candle` when M15 history did.
  String? resolvedBy;

  int get side => buy ? 1 : -1;
  double get risk => (entry - sl).abs();
  double get rr => (tp - entry).abs() / risk;
  String get slot => '$symbol|$mode|${kind == 'SIGNAL' ? 'SIGNAL' : 'PLAN'}';

  Map<String, Object?> toJson() => {
    'symbol': symbol,
    'mode': mode,
    'kind': kind,
    'entry_type': entryType,
    'buy': buy,
    'entry': entry,
    'sl': sl,
    'tp': tp,
    'spread': spread,
    'created': created,
    'status': status,
    'seen': seen,
    'filled_at': filledAt,
    'closed_at': closedAt,
    'exit': exit,
    'r': r,
    'resolved_by': resolvedBy,
    'regime': regime,
    'alignment': alignment,
    'score': score,
    'news_bias': newsBias,
  };

  static TrackedSetup fromJson(Map<String, dynamic> data) =>
      TrackedSetup(
          symbol: data['symbol'] as String,
          mode: data['mode'] as String,
          kind: data['kind'] as String,
          entryType: (data['entry_type'] as String?) ?? 'LIMIT',
          buy: data['buy'] as bool,
          entry: (data['entry'] as num).toDouble(),
          sl: (data['sl'] as num).toDouble(),
          tp: (data['tp'] as num).toDouble(),
          spread: (data['spread'] as num).toDouble(),
          created: (data['created'] as num).toInt(),
          status: data['status'] as String,
          regime: data['regime'] as String?,
          alignment: (data['alignment'] as num?)?.toDouble(),
          score: (data['score'] as num?)?.toInt(),
          newsBias: (data['news_bias'] as num?)?.toDouble(),
        )
        ..seen = (data['seen'] as num).toInt()
        ..filledAt = (data['filled_at'] as num?)?.toInt()
        ..closedAt = (data['closed_at'] as num?)?.toInt()
        ..exit = (data['exit'] as num?)?.toDouble()
        ..r = (data['r'] as num?)?.toDouble()
        ..resolvedBy = data['resolved_by'] as String?;
}

class TrackStats {
  int targets = 0, stops = 0, timeouts = 0, unknown = 0, unfilled = 0;
  int wins = 0, running = 0;
  double netR = 0;

  /// Setups that were filled and then decided by price.
  int get resolved => targets + stops + timeouts;
  double? get winRate => resolved == 0 ? null : wins / resolved;
  double? get averageR => resolved == 0 ? null : netR / resolved;
}

/// Follows advised setups against later prices and keeps the results.
///
/// Rules match the backtests: a buy fills on ask and closes on bid, a sell is
/// mirrored, and when a candle contains both the stop and the target the stop
/// wins. Only one setup per symbol, mode and type (signal or plan) is followed
/// at a time, so a signal that stays on screen is counted once.
class SignalTracker {
  final List<TrackedSetup> open = [];
  final List<TrackedSetup> closed = [];
  final Map<String, int> unfilled = {};
  final List<TrackedSetup> _journal = [];

  /// Set when something worth saving changed.
  bool dirty = false;

  static String _group(String symbol, String mode, String kind) =>
      '$symbol|$mode|$kind';

  /// Brings every followed setup of [symbol] up to [now]. [m15] is closed
  /// M15 history; it is used only to bridge a pause in the live quotes.
  void update(
    String symbol,
    double bid,
    double ask,
    int now, {
    List<Candle> m15 = const [],
  }) {
    if (bid <= 0 || ask <= bid) return;
    for (final item in [...open]) {
      if (item.symbol != symbol) continue;
      if (now - item.seen > AdviceConfig.trackMaxGapSeconds) {
        if (!_bridge(item, m15, now)) continue;
        if (!open.contains(item)) continue;
      }
      _tick(item, bid, ask, now);
    }
  }

  /// Starts following the setups in [prediction] when their slot is free.
  void observe(
    Map<String, Object?> prediction,
    String symbol,
    double bid,
    double ask,
    int now,
  ) {
    if (bid <= 0 || ask <= bid) return;
    final mode = (prediction['mode'] as String?) ?? 'REGULER';
    final state = prediction['state'];
    if (state == 'BUY' || state == 'SELL') {
      _start(
        prediction,
        prediction,
        symbol,
        mode,
        'SIGNAL',
        state == 'BUY',
        (prediction['entry_type'] as String?) ?? 'MARKET',
        bid,
        ask,
        now,
      );
    }
    final plan = prediction['plan'];
    if (plan is Map) {
      final direction = plan['direction'];
      if (direction == 'BUY' || direction == 'SELL') {
        _start(
          plan,
          prediction,
          symbol,
          mode,
          plan['plan_source'] == 'STRUCTURE' ? 'PLAN_STRUCTURE' : 'PLAN_ATR',
          direction == 'BUY',
          'LIMIT',
          bid,
          ask,
          now,
        );
      }
    }
  }

  void _start(
    Map<dynamic, dynamic> levels,
    Map<String, Object?> context,
    String symbol,
    String mode,
    String kind,
    bool buy,
    String entryType,
    double bid,
    double ask,
    int now,
  ) {
    final entry = levels['entry'], sl = levels['sl'], tp = levels['tp'];
    if (entry is! num || sl is! num || tp is! num) return;
    final side = buy ? 1 : -1;
    if ((entry - sl) * side <= 0 || (tp - entry) * side <= 0) return;
    final item = TrackedSetup(
      symbol: symbol,
      mode: mode,
      kind: kind,
      buy: buy,
      entry: entry.toDouble(),
      sl: sl.toDouble(),
      tp: tp.toDouble(),
      spread: ask - bid,
      created: now,
      status: entryType == 'MARKET' ? 'OPEN' : 'PENDING',
      entryType: entryType,
      regime: context['regime'] as String?,
      alignment: (context['alignment'] as num?)?.toDouble(),
      score: (context['setup_score'] as num?)?.toInt(),
      newsBias: (context['news_bias'] as num?)?.toDouble(),
    );
    if (open.any((other) => other.slot == item.slot)) return;
    if (item.status == 'OPEN') item.filledAt = now;
    open.add(item);
    dirty = true;
    _tick(item, bid, ask, now);
  }

  void _tick(TrackedSetup item, double bid, double ask, int now) {
    if (item.status == 'PENDING') {
      if (now - item.created > AdviceConfig.entryPlanValidityMinutes * 60) {
        _expire(item);
        return;
      }
      if (item.buy ? ask <= item.entry : bid >= item.entry) {
        item.status = 'OPEN';
        item.filledAt = now;
        dirty = true;
      }
    }
    if (item.status == 'OPEN') {
      // Buys close on bid, sells close on ask.
      final price = item.buy ? bid : ask;
      if ((price - item.sl) * item.side <= 0) {
        _close(item, 'SL', item.sl, now, 'tick');
        return;
      }
      if ((price - item.tp) * item.side >= 0) {
        _close(item, 'TP', item.tp, now, 'tick');
        return;
      }
      if (now - item.filledAt! > AdviceConfig.trackMaxHoldHours * 3600) {
        _close(item, 'TIMEOUT', price, now, 'tick');
        return;
      }
    }
    item.seen = now;
  }

  /// Replays closed M15 candles over a pause in the quotes. Returns false
  /// when the candles are not recent enough yet, so the setup waits.
  bool _bridge(TrackedSetup item, List<Candle> m15, int now) {
    if (m15.isEmpty || now - (m15.last.time + 900) > 1800) return false;
    if (m15.first.time > item.seen) {
      // History no longer reaches back to the last price that was seen.
      _close(item, 'UNKNOWN', item.entry, now, 'candle');
      return true;
    }
    for (final bar in m15) {
      if (bar.time + 900 <= item.seen) continue;
      // A candle that began before this setup existed holds prices the
      // setup never lived through.
      if (bar.time < item.created) continue;
      _bar(item, bar);
      if (!open.contains(item)) return true;
    }
    item.seen = now;
    dirty = true;
    return true;
  }

  void _bar(TrackedSetup item, Candle bar) {
    final end = bar.time + 900;
    if (item.status == 'PENDING') {
      if (bar.time - item.created >
          AdviceConfig.entryPlanValidityMinutes * 60) {
        _expire(item);
        return;
      }
      if (item.buy
          ? bar.low + item.spread <= item.entry
          : bar.high >= item.entry) {
        item.status = 'OPEN';
        item.filledAt = bar.time;
        dirty = true;
      }
    }
    if (item.status != 'OPEN') return;
    final stopped = item.buy
        ? bar.low <= item.sl
        : bar.high + item.spread >= item.sl;
    final reached = item.buy
        ? bar.high >= item.tp
        : bar.low + item.spread <= item.tp;
    if (stopped) {
      _close(item, 'SL', item.sl, end, 'candle');
    } else if (reached) {
      _close(item, 'TP', item.tp, end, 'candle');
    } else if (end - item.filledAt! > AdviceConfig.trackMaxHoldHours * 3600) {
      _close(
        item,
        'TIMEOUT',
        item.buy ? bar.close : bar.close + item.spread,
        end,
        'candle',
      );
    }
  }

  void _expire(TrackedSetup item) {
    open.remove(item);
    final key = _group(item.symbol, item.mode, item.kind);
    unfilled[key] = (unfilled[key] ?? 0) + 1;
    dirty = true;
  }

  void _close(
    TrackedSetup item,
    String status,
    double price,
    int time,
    String by,
  ) {
    open.remove(item);
    item
      ..status = status
      ..closedAt = time
      ..exit = price
      ..resolvedBy = by
      ..r = status == 'UNKNOWN'
          ? null
          : (price - item.entry) * item.side / item.risk;
    closed.add(item);
    if (closed.length > AdviceConfig.trackMaxClosed) {
      closed.removeRange(0, closed.length - AdviceConfig.trackMaxClosed);
    }
    _journal.add(item);
    dirty = true;
  }

  TrackStats stats(String symbol, String mode, String kind) {
    final result = TrackStats()
      ..unfilled = unfilled[_group(symbol, mode, kind)] ?? 0;
    bool match(TrackedSetup item) =>
        item.symbol == symbol && item.mode == mode && item.kind == kind;
    result.running = open.where(match).length;
    for (final item in closed.where(match)) {
      switch (item.status) {
        case 'TP':
          result.targets++;
        case 'SL':
          result.stops++;
        case 'TIMEOUT':
          result.timeouts++;
        default:
          result.unknown++;
          continue;
      }
      result.netR += item.r!;
      if (item.r! > 0) result.wins++;
    }
    return result;
  }

  /// One line for the overlay panel.
  String summary(String symbol, String mode, String kind) {
    final s = stats(symbol, mode, kind);
    final label = switch (kind) {
      'SIGNAL' => 'Rekam jejak sinyal',
      'PLAN_STRUCTURE' => 'Rekam jejak rencana struktur',
      _ => 'Rekam jejak rencana ATR',
    };
    if (s.resolved == 0) {
      return '$label: belum ada hasil'
          '${s.running > 0 ? ' · ${s.running} berjalan' : ''}';
    }
    return '$label: ${s.resolved} selesai · TP ${s.targets} · SL ${s.stops}'
        '${s.timeouts > 0 ? ' · lewat waktu ${s.timeouts}' : ''}'
        ' · ${s.netR >= 0 ? '+' : ''}${s.netR.toStringAsFixed(1)}R';
  }

  /// Every group that has any history, for the app screen.
  List<String> report() {
    final keys = <String>{
      ...unfilled.keys,
      for (final item in [...open, ...closed])
        _group(item.symbol, item.mode, item.kind),
    }.toList()..sort();
    return [
      for (final key in keys)
        () {
          final part = key.split('|');
          final s = stats(part[0], part[1], part[2]);
          final name = switch (part[2]) {
            'SIGNAL' => 'sinyal aktif',
            'PLAN_STRUCTURE' => 'rencana struktur',
            _ => 'rencana ATR',
          };
          final rate = s.winRate;
          return '${part[0]} · ${part[1] == 'SCALPING' ? 'Scalping' : 'Reguler'}'
              ' · $name\n'
              '${s.resolved} selesai (TP ${s.targets}, SL ${s.stops}, '
              'lewat waktu ${s.timeouts})'
              '${rate == null ? '' : ' · menang ${(rate * 100).round()}%'}'
              ' · ${s.netR >= 0 ? '+' : ''}${s.netR.toStringAsFixed(1)}R\n'
              '${s.unfilled} tidak terisi · ${s.running} berjalan'
              '${s.unknown > 0 ? ' · ${s.unknown} tanpa data' : ''}';
        }(),
    ];
  }

  /// Closed setups that have not been written to the CSV journal yet.
  List<TrackedSetup> takeJournal() {
    final rows = [..._journal];
    _journal.clear();
    return rows;
  }

  Map<String, Object?> toJson() => {
    'version': 1,
    'open': [for (final item in open) item.toJson()],
    'closed': [for (final item in closed) item.toJson()],
    'unfilled': unfilled,
  };

  void restore(Map<String, dynamic> data) {
    open
      ..clear()
      ..addAll([
        for (final row in (data['open'] as List? ?? const []))
          TrackedSetup.fromJson((row as Map).cast<String, dynamic>()),
      ]);
    closed
      ..clear()
      ..addAll([
        for (final row in (data['closed'] as List? ?? const []))
          TrackedSetup.fromJson((row as Map).cast<String, dynamic>()),
      ]);
    unfilled
      ..clear()
      ..addAll({
        for (final item in (data['unfilled'] as Map? ?? const {}).entries)
          item.key as String: (item.value as num).toInt(),
      });
    _journal.clear();
    dirty = false;
  }
}

/// App-private state plus an append-only CSV of every decided setup.
class SignalStore {
  SignalStore({Directory? directory}) : _directory = directory;
  final Directory? _directory;
  Future<void> _pending = Future.value();

  static const stateName = 'signal_tracker.json';
  static const journalName = 'signal_outcomes.csv';
  static const _columns = [
    'created',
    'closed_at',
    'symbol',
    'mode',
    'kind',
    'direction',
    'entry_type',
    'entry',
    'sl',
    'tp',
    'rr',
    'status',
    'exit',
    'r',
    'resolved_by',
    'filled_at',
    'spread',
    'regime',
    'alignment',
    'score',
    'news_bias',
  ];

  Future<Directory> _folder() async =>
      _directory ?? await getApplicationDocumentsDirectory();

  Future<Map<String, dynamic>?> load() async {
    await _pending;
    final file = File('${(await _folder()).path}/$stateName');
    if (!await file.exists()) return null;
    final data = jsonDecode(await file.readAsString());
    return data is Map<String, dynamic> ? data : null;
  }

  Future<void> save(SignalTracker tracker) {
    final snapshot = jsonEncode(tracker.toJson());
    final rows = tracker.takeJournal();
    tracker.dirty = false;
    _pending = _pending.catchError((_) {}).then((_) async {
      final folder = await _folder();
      await folder.create(recursive: true);
      final temporary = File('${folder.path}/$stateName.tmp');
      await temporary.writeAsString(snapshot, flush: true);
      await temporary.rename('${folder.path}/$stateName');
      if (rows.isEmpty) return;
      final journal = File('${folder.path}/$journalName');
      final text = StringBuffer();
      if (!await journal.exists()) text.writeln(_columns.join(','));
      String iso(int? seconds) => seconds == null
          ? ''
          : DateTime.fromMillisecondsSinceEpoch(
              seconds * 1000,
              isUtc: true,
            ).toIso8601String();
      for (final item in rows) {
        final values = <String, Object?>{
          ...item.toJson(),
          'created': iso(item.created),
          'closed_at': iso(item.closedAt),
          'filled_at': iso(item.filledAt),
          'direction': item.buy ? 'BUY' : 'SELL',
          'rr': item.rr.toStringAsFixed(2),
          'r': item.r?.toStringAsFixed(3),
        };
        text.writeln(
          _columns
              .map(
                (key) =>
                    '"${(values[key] ?? '').toString().replaceAll('"', '""')}"',
              )
              .join(','),
        );
      }
      await journal.writeAsString(
        text.toString(),
        mode: FileMode.append,
        flush: true,
      );
    });
    return _pending;
  }

  Future<String> journalPath() async =>
      '${(await _folder()).path}/$journalName';
}
