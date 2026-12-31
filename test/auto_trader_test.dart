import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trading_bot/auto_trader.dart';
import 'package:trading_bot/public_feed.dart';

// Wednesday 30 Dec 2026, 10:00 UTC: inside the London/New York window.
final start = DateTime.utc(2026, 12, 30, 10).millisecondsSinceEpoch ~/ 1000;

PublicQuote quote(double bid, int time, {double spread = 0.2}) =>
    PublicQuote('XAUUSD', bid, bid + spread, time, true);

Map<String, Object?> signal(
  String side, {
  double entry = 2650.2,
  double sl = 2647.2,
  double tp = 2658.2,
  int score = 70,
}) => {
  'mode': 'SCALPING',
  'state': side,
  'entry': entry,
  'sl': sl,
  'tp': tp,
  'setup_score': score,
  'detail': 'test',
};

const hold = <String, Object?>{
  'mode': 'SCALPING',
  'state': 'HOLD',
  'detail': 'wait',
};

/// Opens a BUY at 2650.0/2650.2 and confirms it.
AutoTrader opened({int? at}) {
  final trader = AutoTrader();
  final now = at ?? start;
  final action = trader.decide(
    running: true,
    prediction: signal('BUY'),
    quote: quote(2650.0, now),
    now: now,
  )!;
  trader.confirm(action.id, quote(2650.0, now), now);
  return trader;
}

void main() {
  test('opens a capped buy with broker-side SL/TP distances', () {
    final trader = AutoTrader();
    final action = trader.decide(
      running: true,
      prediction: signal('BUY'),
      quote: quote(2650.0, start),
      now: start,
    );
    expect(action, isNotNull);
    expect(action!.type, 'open');
    expect(action.side, 'BUY');
    expect(action.lot, 0.01);
    // Entry at the ask 2650.2, SL 2647.2: risk 3.0. TP capped at 1.5R.
    expect(action.slDistance, 3.0);
    expect(action.tpDistance, 4.5);
    // Nothing more while MT5 has not answered.
    expect(
      trader.decide(
        running: true,
        prediction: signal('BUY'),
        quote: quote(2650.0, start + 5),
        now: start + 5,
      ),
      isNull,
    );
  });

  test(
    'does nothing when stopped, off-session, in blackout or at the weekend',
    () {
      final saturday =
          DateTime.utc(2027, 1, 2, 10).millisecondsSinceEpoch ~/ 1000;
      final night =
          DateTime.utc(2026, 12, 30, 22).millisecondsSinceEpoch ~/ 1000;
      for (final (running, now, blackout) in [
        (false, start, false),
        (true, saturday, false),
        (true, night, false),
        (true, start, true),
      ]) {
        final trader = AutoTrader();
        expect(
          trader.decide(
            running: running,
            prediction: signal('BUY'),
            quote: quote(2650.0, now),
            now: now,
            newsBlackout: blackout,
          ),
          isNull,
        );
      }
    },
  );

  test('skips stale quotes, hold states, low scores and wide stops', () {
    final trader = AutoTrader();
    expect(
      trader.decide(
        running: true,
        prediction: signal('BUY'),
        quote: quote(2650.0, start - 60),
        now: start,
      ),
      isNull,
    );
    expect(
      trader.decide(
        running: true,
        prediction: hold,
        quote: quote(2650.0, start),
        now: start,
      ),
      isNull,
    );
    expect(
      trader.decide(
        running: true,
        prediction: signal('BUY', score: 40),
        quote: quote(2650.0, start),
        now: start,
      ),
      isNull,
    );
    expect(
      trader.decide(
        running: true,
        prediction: signal('BUY', sl: 2640.0),
        quote: quote(2650.0, start),
        now: start,
      ),
      isNull,
    );
    expect(trader.status, contains('SL'));
    // Price already ran away from the planned entry.
    expect(
      trader.decide(
        running: true,
        prediction: signal('BUY'),
        quote: quote(2652.0, start),
        now: start,
      ),
      isNull,
    );
  });

  test(
    'books a broker stop from public prices and does not re-enter the same setup',
    () {
      final trader = opened();
      expect(trader.position, isNotNull);
      trader.decide(
        running: true,
        prediction: signal('BUY'),
        quote: quote(2647.0, start + 60),
        now: start + 60,
      );
      expect(trader.position, isNull);
      expect(trader.trades.single.pnl, closeTo(-3.0, 1e-9));
      // Cooldown first, then the same setup is still refused.
      final later = start + 3600;
      expect(
        trader.decide(
          running: true,
          prediction: signal('BUY'),
          quote: quote(2650.0, later),
          now: later,
        ),
        isNull,
      );
      expect(trader.status, contains('sudah ditradingkan'));
    },
  );

  test('stops for the day after two losses in a row', () {
    final trader = AutoTrader();
    var now = start;
    for (var i = 0; i < 2; i++) {
      final action = trader.decide(
        running: true,
        prediction: signal('BUY', sl: 2647.2 - i * 0.1),
        quote: quote(2650.0, now),
        now: now,
      )!;
      trader.confirm(action.id, quote(2650.0, now), now);
      now += 60;
      trader.decide(
        running: true,
        prediction: hold,
        quote: quote(2640.0, now),
        now: now,
      );
      now += 2000;
    }
    expect(trader.trades, hasLength(2));
    expect(
      trader.decide(
        running: true,
        prediction: signal('BUY', sl: 2646.5),
        quote: quote(2650.0, now),
        now: now,
      ),
      isNull,
    );
    expect(trader.status, contains('berturut-turut'));
  });

  test(
    'closes early on time stop, opposite signal and a winner turning back',
    () {
      final timed = opened();
      final late = start + 5400;
      final action = timed.decide(
        running: true,
        prediction: hold,
        quote: quote(2650.5, late),
        now: late,
      );
      expect(action?.type, 'close');

      final reversed = opened();
      final flip = reversed.decide(
        running: true,
        prediction: signal('SELL'),
        quote: quote(2650.5, start + 30),
        now: start + 30,
      );
      expect(flip?.type, 'close');

      final protect = opened();
      // +0.8R, then back to +0.03R.
      expect(
        protect.decide(
          running: true,
          prediction: hold,
          quote: quote(2652.6, start + 30),
          now: start + 30,
        ),
        isNull,
      );
      final giveBack = protect.decide(
        running: true,
        prediction: hold,
        quote: quote(2650.3, start + 60),
        now: start + 60,
      );
      expect(giveBack?.type, 'close');
      protect.confirm(giveBack!.id, quote(2650.3, start + 62), start + 62);
      expect(protect.position, isNull);
      expect(protect.trades.single.pnl, greaterThan(0));
    },
  );

  test('an unconfirmed or failed order halts the bot until restarted', () {
    final trader = AutoTrader();
    final action = trader.decide(
      running: true,
      prediction: signal('BUY'),
      quote: quote(2650.0, start),
      now: start,
    )!;
    trader.decide(
      running: true,
      prediction: hold,
      quote: quote(2650.0, start + 61),
      now: start + 61,
    );
    expect(trader.halted, isNotNull);
    expect(trader.pending, isNull);
    trader.confirm(action.id, quote(2650.0, start + 62), start + 62);
    expect(trader.position, isNull);
    trader.resetHalt();

    final retry = trader.decide(
      running: true,
      prediction: signal('BUY', sl: 2647.0),
      quote: quote(2650.0, start + 70),
      now: start + 70,
    )!;
    trader.fail(retry.id, 'Kolom SL/TP tidak ditemukan');
    expect(trader.halted, contains('Order gagal'));
    expect(
      trader.decide(
        running: true,
        prediction: signal('BUY', sl: 2646.9),
        quote: quote(2650.0, start + 80),
        now: start + 80,
      ),
      isNull,
    );
  });

  test('a skipped open does not halt the bot', () {
    final trader = AutoTrader();
    final action = trader.decide(
      running: true,
      prediction: signal('BUY'),
      quote: quote(2650.0, start),
      now: start,
    )!;
    trader.skip(action.id, 'MT5 tidak tampil di layar');
    expect(trader.halted, isNull);
    expect(trader.pending, isNull);
  });

  test('state survives a restart', () async {
    final folder = await Directory.systemTemp.createTemp('auto_trader');
    final trader = opened();
    final store = AutoTraderStore(directory: folder);
    await store.save(trader);
    final restored = AutoTrader()..restore((await store.load())!);
    expect(restored.position?.side, 'BUY');
    expect(restored.position?.slDistance, 3.0);
    await folder.delete(recursive: true);
  });
}
