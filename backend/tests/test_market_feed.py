import sys
import types
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import market_feed
from sklearn_model import m5_bars


class MarketFeedTest(unittest.TestCase):
    def test_only_completed_m5_bars_are_used(self):
        rows = [{'time': i * 60, 'open': 100, 'high': 101,
                 'low': 99, 'close': 100, 'volume': 1} for i in range(7)]
        bars = m5_bars(rows)
        self.assertEqual([bar['time'] for bar in bars], [0])

    def test_changed_ticks_are_emitted_without_order_calls(self):
        calls = [0]
        fake = types.SimpleNamespace(
            initialize=lambda: True,
            symbols_get=lambda: [types.SimpleNamespace(name='BTCUSDm')],
            symbol_select=lambda symbol, enabled: True,
        )

        def tick(symbol):
            calls[0] += 1
            return types.SimpleNamespace(time=100, time_msc=100000 + calls[0],
                                         bid=50000 + calls[0],
                                         ask=50001 + calls[0])

        fake.symbol_info_tick = tick
        emitted = []
        with patch.dict(sys.modules, {'MetaTrader5': fake}):
            market_feed.quote_stream(emitted.append,
                                     lambda: len(emitted) >= 2, interval=0)
        quotes = [event for event in emitted if event['type'] == 'quote']
        self.assertTrue(quotes)
        self.assertEqual(quotes[0]['symbol'], 'BTCUSDm')
        self.assertIn('tick_time_msc', quotes[0])

    def test_analysis_snapshot_reads_only_four_closed_timeframes(self):
        periods = (15, 30, 60, 240)
        calls = []
        fake = types.SimpleNamespace(
            TIMEFRAME_M15=15, TIMEFRAME_M30=30,
            TIMEFRAME_H1=60, TIMEFRAME_H4=240,
            initialize=lambda: True,
            symbols_get=lambda: [types.SimpleNamespace(name='BTCUSDm')],
            symbol_select=lambda symbol, enabled: True,
            symbol_info=lambda symbol: types.SimpleNamespace(digits=2),
            symbol_info_tick=lambda symbol: types.SimpleNamespace(
                time=1000, bid=50000.0, ask=50001.0),
        )

        def rates(symbol, period, start, count):
            calls.append((symbol, period, start, count))
            return [{'time': i * period * 60, 'open': 50000.0,
                     'high': 50002.0, 'low': 49998.0,
                     'close': 50001.0, 'tick_volume': 2}
                    for i in range(50)]

        fake.copy_rates_from_pos = rates
        with patch.dict(sys.modules, {'MetaTrader5': fake}), \
                patch.object(market_feed.time, 'time', return_value=1000):
            result = market_feed.analysis_snapshot('BTCUSD')
        self.assertEqual(result['symbol'], 'BTCUSDm')
        self.assertEqual(result['bid'], 50000.0)
        self.assertEqual(set(result['frames']), {'15m', '30m', '1h', '4h'})
        self.assertEqual([call[1] for call in calls], list(periods))
        self.assertTrue(all(call[2:] == (1, 180) for call in calls))


if __name__ == '__main__':
    unittest.main()
