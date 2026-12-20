"""Reproducible walk-forward report from 1-minute OHLC CSV.

Usage: python3 backend/backtest.py --csv candles.csv --symbol BTCUSD
CSV columns: time,open,high,low,close,volume; time is Unix seconds or ISO-8601.
"""
import argparse
from bisect import bisect_right
import csv
from datetime import datetime
import json
from pathlib import Path
from trading_bot.core import Candle, LocalModel, PaperBroker, aggregate, features, report


def load_csv(path: Path) -> list[Candle]:
    rows = []
    with path.open(newline='') as file:
        for row in csv.DictReader(file):
            stamp = row['time']
            timestamp = int(float(stamp)) if stamp.replace('.', '', 1).isdigit() else int(datetime.fromisoformat(stamp.replace('Z', '+00:00')).timestamp())
            rows.append(Candle(timestamp, float(row['open']), float(row['high']),
                               float(row['low']), float(row['close']), float(row.get('volume') or 0)))
    rows.sort(key=lambda c: c.time)
    if len(rows) < 600:
        raise ValueError('At least 600 one-minute candles required')
    if len({c.time for c in rows}) != len(rows):
        raise ValueError('Duplicate timestamps in CSV')
    return rows


def evaluate(symbol: str, candles: list[Candle], minutes: int, fee: float, spread: float,
             slippage: float) -> dict:
    bars = aggregate(candles, minutes)
    cut = int(len(bars) * 0.7)
    if cut < 120 or len(bars) - cut < 30:
        return {'error': 'Insufficient bars for this timeframe'}
    model = LocalModel()
    model.train(bars[:cut])
    broker = PaperBroker(fee_rate=fee, spread_rate=spread, slippage_rate=slippage)
    last_entry = -100
    signal_bars = 0
    max_probability = 0.0
    for index in range(cut, len(bars)):
        candle = bars[index]
        # The signal uses only completed bars; an entry fills at the next bar's open.
        history = bars[max(0, index - 60):index]
        f = features(history)
        probability = model.predict(history)
        max_probability = max(max_probability, probability)
        buy = probability >= 0.64 and f[0] > 0
        signal_bars += int(buy)
        if buy and not broker.position and index - last_entry >= 30:
            allowed, _ = broker.can_open(candle.time)
            if allowed:
                broker.open(symbol, Candle(candle.time, candle.open, candle.open,
                                           candle.open, candle.open, candle.volume))
                last_entry = index
        broker.on_candle(candle)
    if broker.position:
        broker.close(bars[-1], 'END_OF_TEST')
    return {**report(broker.trades), 'train_bars': cut,
            'out_of_sample_bars': len(bars) - cut,
            'signal_bars': signal_bars,
            'max_probability': round(max_probability, 4),
            'fee_rate_per_side': fee, 'spread_rate': spread,
            'slippage_rate_per_side': slippage}


def evaluate_combined(symbol: str, candles: list[Candle], fee: float, spread: float,
                      slippage: float) -> dict:
    cut = int(len(candles) * 0.7)
    model = LocalModel()
    model.train(candles[:cut])
    broker = PaperBroker(fee_rate=fee, spread_rate=spread, slippage_rate=slippage)
    timeframes = ((1, '1m'), (15, '15m'), (60, '1h'), (240, '4h'))
    aggregated = {minutes: aggregate(candles, minutes) for minutes, _ in timeframes}
    close_times = {minutes: [bar.time + minutes * 60 for bar in aggregated[minutes]]
                   for minutes, _ in timeframes}
    last_entry = -100
    signal_bars = 0
    max_probability = 0.0
    for index in range(cut, len(candles)):
        candle = candles[index]
        available = []
        for minutes, label in timeframes:
            end = bisect_right(close_times[minutes], candle.time)
            if end >= 30:
                available.append((label, aggregated[minutes][max(0, end - 60):end]))
        signal = model.evaluate_timeframes(available)
        max_probability = max(max_probability, signal['confidence'])
        buy = signal['action'] == 'BUY'
        signal_bars += int(buy)
        if buy and not broker.position and index - last_entry >= 30:
            allowed, _ = broker.can_open(candle.time)
            if allowed:
                broker.open(symbol, Candle(candle.time, candle.open, candle.open,
                                           candle.open, candle.open, candle.volume))
                last_entry = index
        broker.on_candle(candle)
    if broker.position:
        broker.close(candles[-1], 'END_OF_TEST')
    return {**report(broker.trades), 'train_bars': cut,
            'out_of_sample_bars': len(candles) - cut,
            'signal_bars': signal_bars,
            'max_probability': round(max_probability, 4),
            'fee_rate_per_side': fee, 'spread_rate': spread,
            'slippage_rate_per_side': slippage}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--csv', required=True, type=Path)
    parser.add_argument('--symbol', choices=('BTCUSD', 'XAUUSD'), required=True)
    parser.add_argument('--fee', type=float, default=0.001)
    parser.add_argument('--spread', type=float, default=0.0002)
    parser.add_argument('--slippage', type=float, default=0.0001)
    args = parser.parse_args()
    candles = load_csv(args.csv)
    if args.symbol == 'BTCUSD':
        for previous, current in zip(candles, candles[1:]):
            if current.time - previous.time != 60:
                raise ValueError(f'BTC minute data has a gap at {previous.time}')
    results = {f'{minutes}m' if minutes < 60 else f'{minutes // 60}h':
               evaluate(args.symbol, candles, minutes, args.fee, args.spread, args.slippage)
               for minutes in (1, 15, 60, 240)}
    results['combined'] = evaluate_combined(args.symbol, candles, args.fee, args.spread,
                                            args.slippage)
    print(json.dumps({'source': str(args.csv), 'symbol': args.symbol,
                      'method': 'chronological 70% train / 30% out-of-sample',
                      'period_start': candles[0].time, 'period_end': candles[-1].time,
                      'results': results}, indent=2))


if __name__ == '__main__':
    main()
