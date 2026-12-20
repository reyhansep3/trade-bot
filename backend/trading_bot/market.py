"""Public BTC candles. MT5 supplies broker-specific XAUUSD candles in demo mode."""
import json
import time
from urllib.parse import urlencode
from urllib.request import urlopen
from .core import Candle
from .tls import public_context


def binance_candles(limit: int = 8000) -> list[Candle]:
    rows = []
    end_time = None
    while len(rows) < limit:
        query = {'symbol': 'BTCUSDT', 'interval': '1m', 'limit': min(1000, limit - len(rows) + 1)}
        if end_time is not None:
            query['endTime'] = end_time
        url = f'https://data-api.binance.vision/api/v3/klines?{urlencode(query)}'
        with urlopen(url, timeout=8, context=public_context()) as response:
            page = json.load(response)
        if not page:
            break
        now_ms = int(time.time() * 1000)
        closed = [row for row in page if int(row[6]) < now_ms]
        rows = closed + rows
        end_time = int(page[0][0]) - 1
        if len(page) < query['limit']:
            break
    rows = rows[-limit:]
    return [Candle(int(r[0] / 1000), float(r[1]), float(r[2]), float(r[3]),
                   float(r[4]), float(r[5])) for r in rows]
