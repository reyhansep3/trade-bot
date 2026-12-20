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


if __name__ == '__main__':
    unittest.main()
