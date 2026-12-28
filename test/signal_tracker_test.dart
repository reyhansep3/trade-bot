import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trading_bot/advice_config.dart';
import 'package:trading_bot/mobile_engine.dart';
import 'package:trading_bot/signal_tracker.dart';

Map<String, Object?> _signal(String state, double entry, double sl, double tp) =>
    {
      'state': state,
      'mode': 'REGULER',
      'entry': entry,
      'sl': sl,
      'tp': tp,
      'entry_type': 'MARKET',
      'regime': 'trending',
      'setup_score': 70,
    };

Map<String, Object?> _plan(
  String direction,
  double entry,
  double sl,
  double tp, {
  String source = 'ATR',
}) => {
  'state': 'HOLD',
  'mode': 'REGULER',
  'plan': {
    'direction': direction,
    'entry': entry,
    'sl': sl,
    'tp': tp,
    'plan_source': source,
  },
};

void main() {
  test('a buy signal that reaches its target wins its reward in R', () {
    final tracker = SignalTracker();
    tracker.observe(_signal('BUY', 100, 98, 104), 'XAUUSD', 99.9, 100, 1000);
    expect(tracker.open.single.status, 'OPEN');
    tracker.update('XAUUSD', 103.9, 104.0, 1005);
    expect(tracker.open, hasLength(1), reason: 'buys close on bid, not ask');
    tracker.update('XAUUSD', 104.0, 104.1, 1010);
    expect(tracker.open, isEmpty);
    expect(tracker.closed.single.status, 'TP');
    expect(tracker.closed.single.r, closeTo(2, 1e-9));
    final stats = tracker.stats('XAUUSD', 'REGULER', 'SIGNAL');
    expect(stats.resolved, 1);
    expect(stats.winRate, 1);
  });

  test('a sell signal is stopped on ask and loses one R', () {
    final tracker = SignalTracker();
    tracker.observe(_signal('SELL', 100, 102, 96), 'XAUUSD', 100, 100.1, 1000);
    tracker.update('XAUUSD', 101.9, 102.0, 1005);
    expect(tracker.closed.single.status, 'SL');
    expect(tracker.closed.single.r, closeTo(-1, 1e-9));
  });

  test('a signal that stays on screen is counted once', () {
    final tracker = SignalTracker();
    for (var i = 0; i < 5; i++) {
      tracker.observe(
        _signal('BUY', 100, 98, 104),
        'XAUUSD',
        99.9,
        100,
        1000 + i * 5,
      );
    }
    expect(tracker.open, hasLength(1));
  });

  test('a plan waits for its limit price, then is followed', () {
    final tracker = SignalTracker();
    tracker.observe(_plan('BUY', 99, 97, 103), 'XAUUSD', 99.9, 100, 1000);
    expect(tracker.open.single.status, 'PENDING');
    tracker.update('XAUUSD', 98.9, 99.0, 1060);
    expect(tracker.open.single.status, 'OPEN');
    tracker.update('XAUUSD', 96.9, 97.0, 1120);
    expect(tracker.closed.single.status, 'SL');
    expect(tracker.stats('XAUUSD', 'REGULER', 'PLAN_ATR').stops, 1);
  });

  test('a plan that is never reached expires as unfilled', () {
    final tracker = SignalTracker();
    tracker.observe(_plan('BUY', 99, 97, 103), 'XAUUSD', 99.9, 100, 1000);
    final end = 1000 + AdviceConfig.entryPlanValidityMinutes * 60 + 5;
    for (var now = 1060; now <= end + 60; now += 60) {
      tracker.update('XAUUSD', 99.9, 100, now);
    }
    expect(tracker.open, isEmpty);
    expect(tracker.closed, isEmpty);
    final stats = tracker.stats('XAUUSD', 'REGULER', 'PLAN_ATR');
    expect(stats.unfilled, 1);
    expect(stats.resolved, 0);
  });

  test('structure and ATR plans are counted separately', () {
    final tracker = SignalTracker();
    tracker.observe(
      _plan('SELL', 100, 102, 96, source: 'STRUCTURE'),
      'BTCUSD',
      100,
      100.1,
      1000,
    );
    tracker.update('BTCUSD', 95.8, 95.9, 1005);
    expect(tracker.stats('BTCUSD', 'REGULER', 'PLAN_STRUCTURE').targets, 1);
    expect(tracker.stats('BTCUSD', 'REGULER', 'PLAN_ATR').resolved, 0);
  });

  test('levels on the wrong side of entry are not followed', () {
    final tracker = SignalTracker();
    tracker.observe(_signal('BUY', 100, 101, 104), 'XAUUSD', 99.9, 100, 1000);
    expect(tracker.open, isEmpty);
  });

  test('a pause in quotes is caught up from M15 candles, stop first', () {
    final tracker = SignalTracker();
    tracker.observe(_signal('BUY', 100, 98, 104), 'XAUUSD', 99.9, 100, 900);
    final candles = [
      const Candle(0, 100, 100.5, 99.5, 100, 1),
      const Candle(900, 100, 101, 99.5, 100.5, 1),
      // Touches both levels: the stop is assumed to come first.
      const Candle(1800, 100.5, 104.5, 97.5, 103, 1),
      const Candle(2700, 103, 103.5, 102.5, 103, 1),
    ];
    tracker.update('XAUUSD', 103, 103.1, 3700, m15: candles);
    expect(tracker.closed.single.status, 'SL');
    expect(tracker.closed.single.resolvedBy, 'candle');
  });

  test('a pause longer than the candle history is left undecided', () {
    final tracker = SignalTracker();
    tracker.observe(_signal('BUY', 100, 98, 104), 'XAUUSD', 99.9, 100, 900);
    final candles = [
      const Candle(90000, 100, 101, 99.5, 100.5, 1),
      const Candle(90900, 100.5, 101, 100, 100.5, 1),
    ];
    tracker.update('XAUUSD', 100.5, 100.6, 91900, m15: candles);
    final stats = tracker.stats('XAUUSD', 'REGULER', 'SIGNAL');
    expect(stats.unknown, 1);
    expect(stats.resolved, 0);
  });

  test('a pause without recent candles keeps the setup waiting', () {
    final tracker = SignalTracker();
    tracker.observe(_signal('BUY', 100, 98, 104), 'XAUUSD', 99.9, 100, 900);
    tracker.update('XAUUSD', 90, 90.1, 5000);
    expect(tracker.open.single.status, 'OPEN');
  });

  test('a filled setup is closed at market after the maximum hold', () {
    final tracker = SignalTracker();
    tracker.observe(_signal('BUY', 100, 98, 104), 'XAUUSD', 99.9, 100, 0);
    var now = 0;
    while (now <= AdviceConfig.trackMaxHoldHours * 3600) {
      now += 240;
      tracker.update('XAUUSD', 101, 101.1, now);
    }
    expect(tracker.closed.single.status, 'TIMEOUT');
    expect(tracker.closed.single.r, closeTo(0.5, 1e-9));
  });

  test('state and journal survive a restart', () async {
    final folder = await Directory.systemTemp.createTemp('tracker_test');
    addTearDown(() => folder.delete(recursive: true));
    final store = SignalStore(directory: folder);
    final tracker = SignalTracker();
    tracker.observe(_signal('BUY', 100, 98, 104), 'XAUUSD', 99.9, 100, 1000);
    tracker.observe(_plan('BUY', 99, 97, 103), 'XAUUSD', 99.9, 100, 1000);
    tracker.update('XAUUSD', 104, 104.1, 1010);
    await store.save(tracker);
    expect(tracker.dirty, isFalse);

    final restored = SignalTracker()..restore((await store.load())!);
    expect(restored.closed.single.status, 'TP');
    expect(restored.open.single.kind, 'PLAN_ATR');
    expect(restored.report(), hasLength(2));

    restored.update('XAUUSD', 98.9, 99.0, 1020);
    restored.update('XAUUSD', 96.9, 97.0, 1030);
    await store.save(restored);
    final lines = await File(await store.journalPath()).readAsLines();
    expect(lines, hasLength(3), reason: 'header plus one row per result');
    expect(lines[1], contains('"TP"'));
    expect(lines[2], contains('"SL"'));
  });
}
