import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trading_bot/managed_paper.dart';
import 'package:trading_bot/mobile_engine.dart';
import 'package:trading_bot/paper_store.dart';

void main() {
  List<Candle> bars(int step) => [
    for (var i = 0; i < 40; i++)
      Candle(
        i * step,
        78000 + i * 40,
        78020 + i * 40,
        77980 + i * 40,
        78000 + i * 40,
        1,
      ),
  ];
  const entry = Candle(40 * 14400, 81000, 81020, 80980, 81000, 1);

  test('wide ATR stop sizes paper position and manages partial trade', () {
    final broker = ManagedPaperBroker();
    expect(
      broker.openManaged('BTCUSD', entry, bars(3600), bars(14400)),
      isTrue,
    );
    final p = broker.position!;
    expect(p.entry - p.stop, greaterThanOrEqualTo(250));
    expect(p.take - p.entry, greaterThanOrEqualTo(2 * (p.entry - p.stop)));
    expect(p.quantity * (p.entry - p.stop), lessThanOrEqualTo(100));
    final partialPrice = p.entry + broker.initialRisk;
    broker.onCandle(
      Candle(
        entry.time + 60,
        p.entry,
        partialPrice + 10,
        p.entry,
        partialPrice + 5,
        1,
      ),
    );
    expect(broker.partialTaken, isTrue);
    expect(broker.position!.quantity, closeTo(p.quantity * 0.5, 1e-8));
    expect(broker.position!.stop, greaterThan(p.stop));
    expect(broker.trades.single.reason, 'PARTIAL_1R');
    broker.onCandle(
      Candle(entry.time + 120, p.take, p.take + 1, p.take - 1, p.take, 1),
    );
    expect(broker.position, isNull);
    expect(broker.trades.length, 2);
  });

  test('state and CSV journal survive restart', () async {
    final folder = await Directory.systemTemp.createTemp('trading_bot_paper_');
    try {
      final broker = ManagedPaperBroker();
      expect(
        broker.openManaged('BTCUSD', entry, bars(3600), bars(14400)),
        isTrue,
      );
      broker.close(
        Candle(entry.time + 60, 81000, 81000, 81000, 81000, 1),
        'MANUAL',
      );
      final store = PaperStore(directory: folder);
      await store.save(broker);
      final restored = ManagedPaperBroker()..restore((await store.load())!);
      expect(restored.balance, closeTo(broker.balance, 1e-8));
      expect(restored.trades.single.reason, 'MANUAL');
      expect(
        await File(await store.journalPath()).readAsString(),
        contains('MANUAL'),
      );
    } finally {
      await folder.delete(recursive: true);
    }
  });

  test('open position and risk state survive restart', () {
    final broker = ManagedPaperBroker();
    expect(
      broker.openManaged('BTCUSD', entry, bars(3600), bars(14400)),
      isTrue,
    );
    broker.onCandle(Candle(entry.time + 60, 81000, 81010, 80990, 81000, 1));
    final restored = ManagedPaperBroker()..restore(broker.toJson());
    expect(restored.position, isNotNull);
    expect(restored.position!.stop, broker.position!.stop);
    expect(restored.lastProcessedTime, broker.lastProcessedTime);
    expect(restored.canOpen(entry.time + 120), isFalse);
  });

  test('drawdown kill switch blocks new paper entries until reset', () {
    final broker = ManagedPaperBroker();
    expect(
      broker.openManaged('BTCUSD', entry, bars(3600), bars(14400)),
      isTrue,
    );
    broker.onCandle(Candle(entry.time + 60, 81000, 81000, 50000, 50000, 1));
    expect(broker.killSwitch, isTrue);
    expect(broker.canOpen(entry.time + 120), isFalse);
    broker.resetKillSwitch();
    expect(broker.killSwitch, isFalse);
  });

  test('daily loss and losing streak pause new entries', () {
    final broker = ManagedPaperBroker();
    broker.dayKey = DateTime.fromMillisecondsSinceEpoch(
      entry.time * 1000,
      isUtc: true,
    ).toIso8601String().substring(0, 10);
    broker.dailyStartEquity = 10000;
    broker.balance = 9600;
    expect(broker.canOpen(entry.time), isFalse);
    expect(broker.alert, contains('harian'));
    broker.balance = 10000;
    broker.losingStreak = 3;
    expect(broker.canOpen(entry.time), isFalse);
    expect(broker.alert, contains('Losing streak'));
  });

  test('one confirmation scales paper size down', () {
    final full = ManagedPaperBroker();
    final half = ManagedPaperBroker();
    expect(full.openManaged('BTCUSD', entry, bars(3600), bars(14400)), isTrue);
    expect(
      half.openManaged(
        'BTCUSD',
        entry,
        bars(3600),
        bars(14400),
        riskMultiplier: 0.5,
      ),
      isTrue,
    );
    expect(
      half.position!.quantity,
      closeTo(full.position!.quantity * 0.5, 1e-8),
    );
  });
}
