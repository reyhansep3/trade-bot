"""Background worker and persistent paper account."""
from __future__ import annotations
from dataclasses import asdict
import threading
import time
from .core import LocalModel, PaperBroker, report, synthetic_candles
from .market import binance_candles
from .mt5_adapter import DemoMT5
from .storage import Storage


class Engine:
    def __init__(self, db_path: str):
        self.store = Storage(db_path)
        self.lock = threading.RLock()
        self.stop_event = threading.Event()
        self.worker: threading.Thread | None = None
        self.broker = PaperBroker()
        saved = self.store.get('broker', {})
        for key in ('balance', 'position', 'equity_peak', 'daily_start_balance', 'daily_key',
                    'kill_switch', 'daily_loss_limit', 'risk_per_trade'):
            if key in saved:
                setattr(self.broker, key, saved[key])
        self.mode = 'stopped'
        self.symbol = self.store.get('symbol', 'BTCUSD')
        self.signal: dict = {'action': 'HOLD', 'confidence': 0, 'reason': 'Not started', 'timeframes': []}
        self.latest_candles: list[dict] = []
        self.error: str | None = None
        self.source = 'none'
        self.last_price: float | None = None
        self.demo_order: dict | None = None
        self.demo_account: dict | None = None
        self.demo_positions: list[dict] = []
        self.demo_daily_key = self.store.get('demo_daily_key', '')
        self.demo_daily_equity = self.store.get('demo_daily_equity', 0.0)
        self.processed = 0
        self.last_entry_index = -1000

    def _save(self):
        b = self.broker
        self.store.set('broker', {key: getattr(b, key) for key in
                       ('balance', 'position', 'equity_peak', 'daily_start_balance', 'daily_key',
                        'kill_switch', 'daily_loss_limit', 'risk_per_trade')})

    def status(self) -> dict:
        with self.lock:
            return {'mode': self.mode, 'symbol': self.symbol, 'source': self.source,
                    'balance': round(self.broker.balance, 2), 'position': self.broker.position,
                    'signal': self.signal, 'last_price': self.last_price,
                    'candles': self.latest_candles, 'error': self.error,
                    'processed': self.processed, 'kill_switch': self.broker.kill_switch,
                    'risk_per_trade': self.broker.risk_per_trade,
                    'daily_loss_limit': self.broker.daily_loss_limit,
                    'demo_order': self.demo_order,
                    'demo_account': self.demo_account,
                    'demo_positions': self.demo_positions,
                    'trades': self.store.trades(30),
                    'metrics': report(self.store.trades(10000))}

    def start(self, mode: str, symbol: str):
        if mode not in ('replay', 'paper_live', 'mt5_demo'):
            raise ValueError('Mode must be replay, paper_live, or mt5_demo')
        if symbol not in ('BTCUSD', 'XAUUSD'):
            raise ValueError('Symbol must be BTCUSD or XAUUSD')
        if mode == 'paper_live' and symbol != 'BTCUSD':
            raise ValueError('Live XAUUSD candles require MT5 demo')
        with self.lock:
            if self.worker and self.worker.is_alive():
                raise ValueError('Worker is already running')
            if self.demo_positions and (mode != 'mt5_demo' or symbol != self.symbol):
                raise ValueError('Close the open MT5 demo position before switching mode or symbol')
            if self.broker.kill_switch:
                raise ValueError('Kill switch is enabled')
            self.stop_event.clear()
            self.mode, self.symbol = mode, symbol
            self.store.set('symbol', symbol)
            self.error = None
            self.processed = 0
            self.last_entry_index = -1000
            self.worker = threading.Thread(target=self._run, args=(mode, symbol), daemon=True)
            self.worker.start()

    def stop(self):
        self.stop_event.set()
        with self.lock:
            if self.mode in ('replay', 'paper_live') and self.broker.position and self.latest_candles:
                from .core import Candle
                trade = self.broker.close(Candle(**self.latest_candles[-1]), 'STOPPED')
                self.store.save_trade(trade)
                self._save()
            self.mode = 'stopped'

    def close(self):
        with self.lock:
            if self.mode == 'mt5_demo' or self.demo_positions:
                adapter = DemoMT5()
                try:
                    result = adapter.close_positions(self.symbol)
                    self.demo_positions = adapter.position_summaries(self.symbol)
                    self.demo_account = adapter.account()
                    return {'demo_closes': result}
                finally:
                    adapter.shutdown()
            if not self.broker.position or not self.latest_candles:
                raise ValueError('No paper position to close')
            from .core import Candle
            candle = Candle(**self.latest_candles[-1])
            trade = self.broker.close(candle)
            self.store.save_trade(trade)
            self._save()
            return trade

    def settings(self, changes: dict):
        with self.lock:
            if 'kill_switch' in changes:
                self.broker.kill_switch = bool(changes['kill_switch'])
                if self.broker.kill_switch:
                    self.stop()
            for key in ('risk_per_trade', 'daily_loss_limit'):
                if key in changes:
                    value = float(changes[key])
                    if not 0 < value <= 0.05:
                        raise ValueError(f'{key} must be > 0 and <= 0.05')
                    setattr(self.broker, key, value)
            self._save()

    def _run(self, mode: str, symbol: str):
        adapter = None
        try:
            if mode == 'replay':
                candles = synthetic_candles(symbol, 2400)
                model = LocalModel()
                model.train(candles[:1000])
                with self.lock:
                    self.source = 'SYNTHETIC REPLAY'
                for index in range(1000, len(candles)):
                    if self.stop_event.is_set():
                        break
                    self._process(candles[:index + 1], model, paper=True)
                    time.sleep(0.012)
            elif mode == 'paper_live':
                with self.lock:
                    self.source = 'BINANCE BTCUSDT'
                cached = []
                while not self.stop_event.is_set():
                    page = binance_candles(8000 if not cached else 1000)
                    cached = sorted({c.time: c for c in cached + page}.values(), key=lambda c: c.time)[-8000:]
                    candles = cached
                    model = LocalModel()
                    model.train(candles[:int(len(candles) * 0.7)])
                    self._process(candles, model, paper=True)
                    self.stop_event.wait(60)
            else:
                adapter = DemoMT5()
                with self.lock:
                    self.source = 'MT5 DEMO'
                while not self.stop_event.is_set():
                    candles = adapter.candles(symbol, 8000)
                    model = LocalModel()
                    model.train(candles[:int(len(candles) * 0.7)])
                    self._process(candles, model, paper=False, adapter=adapter)
                    self.stop_event.wait(60)
        except Exception as exc:
            with self.lock:
                self.error = str(exc)
        finally:
            if adapter:
                adapter.shutdown()
            with self.lock:
                if mode in ('replay', 'paper_live') and self.broker.position and self.latest_candles:
                    from .core import Candle
                    trade = self.broker.close(Candle(**self.latest_candles[-1]), 'SESSION_END')
                    self.store.save_trade(trade)
                    self._save()
                self.mode = 'stopped'

    def _process(self, candles, model: LocalModel, paper: bool, adapter=None):
        candle = candles[-1]
        with self.lock:
            if self.latest_candles and self.latest_candles[-1]['time'] == candle.time:
                return
            self.latest_candles = [c.json() for c in candles[-120:]]
            self.last_price = candle.close
            self.signal = model.evaluate(candles)
            self.processed += 1
            if paper:
                trade = self.broker.on_candle(candle)
                if trade:
                    self.store.save_trade(trade)
                    self._save()
                if (self.signal['action'] == 'BUY' and not self.broker.position and
                        self.processed - self.last_entry_index >= 30):
                    allowed, _ = self.broker.can_open(candle.time)
                    if allowed:
                        self.broker.open(self.symbol, candle)
                        self.last_entry_index = self.processed
                        self._save()
            else:
                self.demo_account = adapter.account()
                self.demo_positions = adapter.position_summaries(self.symbol)
                day = time.strftime('%Y-%m-%d', time.gmtime(candle.time))
                if day != self.demo_daily_key:
                    self.demo_daily_key = day
                    self.demo_daily_equity = self.demo_account['equity']
                    self.store.set('demo_daily_key', day)
                    self.store.set('demo_daily_equity', self.demo_daily_equity)
                allowed = self.demo_account['equity'] > self.demo_daily_equity * (1 - self.broker.daily_loss_limit)
                if (not self.stop_event.is_set() and not self.broker.kill_switch and allowed and
                        self.signal['action'] == 'BUY' and self.processed - self.last_entry_index >= 30
                        and not self.demo_positions):
                    self.demo_order = adapter.buy(self.symbol, self.broker.risk_per_trade)
                    self.last_entry_index = self.processed
                    self.demo_positions = adapter.position_summaries(self.symbol)
