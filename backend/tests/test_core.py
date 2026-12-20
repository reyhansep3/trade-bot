import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch
from trading_bot.core import Candle, LocalModel, PaperBroker, report, synthetic_candles
from trading_bot.storage import Storage
from trading_bot.mt5_adapter import DemoMT5


class CoreTests(unittest.TestCase):
    def test_model_uses_chronological_training_data(self):
        candles = synthetic_candles('BTCUSD', 500)
        model = LocalModel()
        model.train(candles[:350])
        self.assertGreater(model.trained_samples, 0)
        prediction = model.evaluate(candles[:400])
        self.assertIn(prediction['action'], ('BUY', 'HOLD'))
        self.assertTrue(prediction['timeframes'])

    def test_stop_take_fees_and_limits(self):
        broker = PaperBroker(balance=10000)
        candle = Candle(1700000000, 100, 100, 100, 100)
        position = broker.open('BTCUSD', candle)
        self.assertLess(broker.balance, 10000)
        stop = Candle(1700000060, 100, 100, position['stop'] - 1, 100)
        trade = broker.on_candle(stop)
        self.assertEqual(trade['reason'], 'STOP')
        self.assertLess(trade['pnl'], 0)
        broker.kill_switch = True
        with self.assertRaisesRegex(ValueError, 'Kill switch'):
            broker.open('BTCUSD', candle)
        self.assertEqual(report(broker.trades)['trade_count'], 1)

    def test_state_survives_storage_reopen(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / 'bot.sqlite3'
            first = Storage(path)
            first.set('broker', {'balance': 9900, 'position': {'symbol': 'XAUUSD'}})
            first.save_trade({'pnl': -100})
            second = Storage(path)
            self.assertEqual(second.get('broker')['position']['symbol'], 'XAUUSD')
            self.assertEqual(second.trades()[0]['pnl'], -100)

    def test_mt5_real_account_is_rejected_before_any_order(self):
        calls = []
        fake_mt5 = SimpleNamespace(
            initialize=lambda: True,
            account_info=lambda: SimpleNamespace(trade_mode=2, trade_allowed=True),
            ACCOUNT_TRADE_MODE_DEMO=0,
            order_send=lambda request: calls.append(request),
        )
        with patch.dict('sys.modules', {'MetaTrader5': fake_mt5}):
            with self.assertRaisesRegex(RuntimeError, 'demo account required'):
                DemoMT5()
        self.assertEqual(calls, [])

    def test_mt5_uses_symbol_fill_flags_not_enum_values(self):
        adapter = DemoMT5.__new__(DemoMT5)
        adapter.mt5 = SimpleNamespace(SYMBOL_FILLING_FOK=1, SYMBOL_FILLING_IOC=2,
                                      ORDER_FILLING_FOK=0, ORDER_FILLING_IOC=1,
                                      ORDER_FILLING_RETURN=2, SYMBOL_TRADE_EXECUTION_MARKET=2)
        spec = SimpleNamespace(filling_mode=3, trade_exemode=2)
        self.assertEqual(adapter._fill_policy(spec), 0)


if __name__ == '__main__':
    unittest.main()
