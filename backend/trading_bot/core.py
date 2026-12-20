"""Candle features, a small locally trained classifier, and paper execution."""
from __future__ import annotations
from dataclasses import asdict, dataclass
from datetime import datetime, timezone
import math
import random
from typing import Iterable


@dataclass(frozen=True)
class Candle:
    time: int
    open: float
    high: float
    low: float
    close: float
    volume: float = 0.0

    def json(self) -> dict:
        return asdict(self)


def synthetic_candles(symbol: str, count: int = 1600) -> list[Candle]:
    """Deterministic teaching data. Never presented as real market history."""
    rng = random.Random(91 if symbol == 'BTCUSD' else 27)
    price = 67000.0 if symbol == 'BTCUSD' else 2350.0
    start = 1_700_000_000
    candles = []
    for i in range(count):
        drift = math.sin(i / 34) * 0.0008 + math.sin(i / 110) * 0.00035
        change = drift + rng.gauss(0, 0.0005)
        last = price
        price = max(1, price * (1 + change))
        wick = abs(rng.gauss(0, 0.0002)) * price
        candles.append(Candle(start + i * 60, last, max(last, price) + wick,
                              min(last, price) - wick, price, 1 + rng.random()))
    return candles


def aggregate(candles: list[Candle], minutes: int) -> list[Candle]:
    if minutes == 1:
        return candles
    groups: dict[int, list[Candle]] = {}
    for c in candles:
        groups.setdefault(c.time // (minutes * 60), []).append(c)
    return [Candle(group[0].time, group[0].open, max(c.high for c in group),
                   min(c.low for c in group), group[-1].close,
                   sum(c.volume for c in group))
            for group in groups.values() if len(group) == minutes]


def ema(values: list[float], period: int) -> float:
    if not values:
        return 0.0
    value = values[0]
    alpha = 2 / (period + 1)
    for item in values[1:]:
        value += alpha * (item - value)
    return value


def features(candles: list[Candle]) -> list[float]:
    if len(candles) < 30:
        return [0.0, 0.0, 0.0, 0.0]
    closes = [c.close for c in candles[-60:]]
    price = closes[-1]
    trend = (ema(closes, 9) - ema(closes, 21)) / price
    momentum = (price - closes[-6]) / closes[-6]
    long_trend = (price - closes[-21]) / closes[-21]
    volatility = sum(abs(closes[i] / closes[i - 1] - 1) for i in range(1, len(closes))) / (len(closes) - 1)
    return [max(-1, min(1, trend * 150)), max(-1, min(1, momentum * 100)),
            max(-1, min(1, long_trend * 50)), max(0, min(1, volatility * 200))]


class LocalModel:
    """Logistic classifier trained on past candle outcomes; no cloud calls."""

    def __init__(self) -> None:
        self.weights = [0.0] * 5
        self.trained_samples = 0

    def train(self, candles: list[Candle]) -> None:
        if len(candles) < 120:
            raise ValueError('At least 120 candles are required to train')
        examples = []
        for index in range(60, len(candles) - 6, 3):
            x = [1.0] + features(candles[index - 60:index])
            future_return = candles[index + 5].close / candles[index - 1].close - 1
            examples.append((x, 1.0 if future_return > 0.001 else 0.0))
        self.weights = [0.0] * 5
        for _ in range(90):
            gradients = [0.0] * 5
            for x, target in examples:
                predicted = self._predict(x)
                for j in range(5):
                    gradients[j] += (predicted - target) * x[j]
            for j in range(5):
                self.weights[j] -= 0.7 * gradients[j] / len(examples)
        self.trained_samples = len(examples)

    def _predict(self, x: list[float]) -> float:
        z = max(-30.0, min(30.0, sum(a * b for a, b in zip(self.weights, x))))
        return 1 / (1 + math.exp(-z))

    def predict(self, candles: list[Candle]) -> float:
        if self.trained_samples == 0:
            raise ValueError('Model is not trained')
        return self._predict([1.0] + features(candles[-60:]))

    def evaluate(self, candles: list[Candle]) -> dict:
        if self.trained_samples == 0:
            raise ValueError('Model is not trained')
        available = []
        for minutes in (1, 15, 60, 240):
            bars = aggregate(candles, minutes)
            if len(bars) >= 30:
                available.append((f'{minutes}m' if minutes < 60 else f'{minutes // 60}h', bars[-60:]))
        return self.evaluate_timeframes(available)

    def evaluate_timeframes(self, available: list[tuple[str, list[Candle]]]) -> dict:
        if self.trained_samples == 0:
            raise ValueError('Model is not trained')
        views = []
        for label, bars in available:
            f = features(bars)
            views.append({'timeframe': label,
                          'probability': round(self._predict([1.0] + f), 4),
                          'trend': 'up' if f[0] > 0 else 'down'})
        if not views:
            return {'action': 'HOLD', 'confidence': 0.0, 'timeframes': [], 'reason': 'Insufficient candles'}
        # Higher timeframes have more weight only when enough complete bars exist.
        weights = [1, 1.5, 2, 2.5][:len(views)]
        probability = sum(v['probability'] * w for v, w in zip(views, weights)) / sum(weights)
        action = 'BUY' if probability >= 0.64 and all(v['trend'] == 'up' for v in views[-2:]) else 'HOLD'
        return {'action': action, 'confidence': round(probability, 4), 'timeframes': views,
                'reason': f'Local model: {probability:.1%} upward probability; {len(views)} timeframes available'}


class PaperBroker:
    def __init__(self, balance: float = 10000.0, fee_rate: float = 0.001,
                 spread_rate: float = 0.0002, slippage_rate: float = 0.0001) -> None:
        self.balance = balance
        self.fee_rate = fee_rate
        self.spread_rate = spread_rate
        self.slippage_rate = slippage_rate
        self.position: dict | None = None
        self.trades: list[dict] = []
        self.equity_peak = balance
        self.daily_start_balance = balance
        self.daily_key = ''
        self.kill_switch = False
        self.daily_loss_limit = 0.03
        self.risk_per_trade = 0.01

    def _daily_reset(self, timestamp: int) -> None:
        key = datetime.fromtimestamp(timestamp, timezone.utc).strftime('%Y-%m-%d')
        if key != self.daily_key:
            self.daily_key = key
            self.daily_start_balance = self.balance

    def can_open(self, timestamp: int) -> tuple[bool, str]:
        self._daily_reset(timestamp)
        if self.kill_switch:
            return False, 'Kill switch is enabled'
        if self.position:
            return False, 'Position already open'
        if self.balance <= self.daily_start_balance * (1 - self.daily_loss_limit):
            return False, 'Daily loss limit reached'
        return True, 'OK'

    def open(self, symbol: str, candle: Candle, stop_pct: float = 0.003,
             take_pct: float = 0.006) -> dict:
        allowed, reason = self.can_open(candle.time)
        if not allowed:
            raise ValueError(reason)
        entry = candle.close * (1 + self.spread_rate / 2 + self.slippage_rate)
        risk_budget = self.balance * self.risk_per_trade
        quantity = min(risk_budget / (entry * stop_pct), self.balance / entry)
        if quantity <= 0:
            raise ValueError('Insufficient balance')
        fee = quantity * entry * self.fee_rate
        self.balance -= fee
        self.position = {'symbol': symbol, 'entry_time': candle.time, 'entry': entry,
                         'quantity': quantity, 'stop': entry * (1 - stop_pct),
                         'take': entry * (1 + take_pct), 'entry_fee': fee}
        return self.position.copy()

    def close(self, candle: Candle, reason: str = 'MANUAL', at_price: float | None = None) -> dict:
        if not self.position:
            raise ValueError('No position open')
        p = self.position
        raw = at_price if at_price is not None else candle.close
        exit_price = raw * (1 - self.spread_rate / 2 - self.slippage_rate)
        exit_fee = p['quantity'] * exit_price * self.fee_rate
        pnl = (exit_price - p['entry']) * p['quantity'] - p['entry_fee'] - exit_fee
        self.balance += (exit_price - p['entry']) * p['quantity'] - exit_fee
        trade = {**p, 'exit_time': candle.time, 'exit': exit_price,
                 'exit_fee': exit_fee, 'pnl': pnl, 'reason': reason}
        self.trades.append(trade)
        self.position = None
        self.equity_peak = max(self.equity_peak, self.balance)
        return trade

    def on_candle(self, candle: Candle) -> dict | None:
        if not self.position:
            return None
        p = self.position
        if candle.low <= p['stop']:
            return self.close(candle, 'STOP', p['stop'])
        if candle.high >= p['take']:
            return self.close(candle, 'TAKE', p['take'])
        return None


def report(trades: Iterable[dict], starting_balance: float = 10000.0) -> dict:
    trades = list(trades)
    wins = [t['pnl'] for t in trades if t['pnl'] > 0]
    losses = [t['pnl'] for t in trades if t['pnl'] < 0]
    balance = peak = starting_balance
    max_drawdown = 0.0
    for trade in trades:
        balance += trade['pnl']
        peak = max(peak, balance)
        max_drawdown = max(max_drawdown, (peak - balance) / peak)
    return {'net_pnl': round(sum(t['pnl'] for t in trades), 2),
            'win_rate': round(len(wins) / len(trades), 4) if trades else 0,
            'max_drawdown': round(max_drawdown, 4),
            'profit_factor': round(sum(wins) / abs(sum(losses)), 4) if losses else None,
            'trade_count': len(trades)}
