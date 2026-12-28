"""Read-only MT5 market feed for the phone's advice engine.

Run beside a logged-in desktop MT5 terminal. No order API is exposed.
"""
import json
import os
import secrets
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlsplit

MT5_LOCK = threading.RLock()
MODEL_LOCK = threading.RLock()
MODEL_CACHE = {}


def snapshot(symbol):
    import MetaTrader5 as mt5
    with MT5_LOCK:
        if not mt5.initialize():
            raise RuntimeError(f'MT5 connection failed: {mt5.last_error()}')
        broker_symbol = _resolve_symbol(mt5, symbol)
        spec = mt5.symbol_info(broker_symbol)
        tick = mt5.symbol_info_tick(broker_symbol)
        rows = mt5.copy_rates_from_pos(broker_symbol, mt5.TIMEFRAME_M1, 1, 6000)
        if spec is None or tick is None or rows is None or len(rows) < 1000:
            raise RuntimeError(f'Insufficient broker data for {broker_symbol}')
        if tick.ask <= tick.bid or tick.bid <= 0:
            raise RuntimeError('Invalid broker bid/ask')
        now = int(time.time())
        if now - int(tick.time) > 120:
            raise RuntimeError('Broker quote is stale')
        candles = sorted(({'time': int(r['time']), 'open': float(r['open']),
                           'high': float(r['high']), 'low': float(r['low']),
                           'close': float(r['close']), 'volume': float(r['tick_volume'])}
                          for r in rows), key=lambda r: r['time'])
        result = {'symbol': broker_symbol, 'bid': float(tick.bid),
                'ask': float(tick.ask), 'tick_time': int(tick.time),
                'tick_time_msc': int(tick.time_msc),
                'digits': int(spec.digits), 'point': float(spec.point),
                'stops_level': int(spec.trade_stops_level), 'candles': candles}
    # Model training is outside the MT5 lock so live quotes can keep flowing.
    from sklearn_model import m5_bars, score
    completed = m5_bars(candles)
    if not completed:
        raise RuntimeError('No completed M5 broker candle')
    key = (broker_symbol, completed[-1]['time'])
    with MODEL_LOCK:
        if key not in MODEL_CACHE:
            MODEL_CACHE[key] = score(candles, result['bid'], result['ask'],
                                     result['stops_level'] * result['point'])
            for old in list(MODEL_CACHE):
                if old[0] == broker_symbol and old != key:
                    del MODEL_CACHE[old]
        result['model'] = MODEL_CACHE[key]
    return result


def analysis_snapshot(symbol):
    """Broker Bid/Ask and closed M15/M30/H1/H4 candles; no M5 model."""
    import MetaTrader5 as mt5
    periods = {
        '15m': mt5.TIMEFRAME_M15, '30m': mt5.TIMEFRAME_M30,
        '1h': mt5.TIMEFRAME_H1, '4h': mt5.TIMEFRAME_H4,
    }
    with MT5_LOCK:
        if not mt5.initialize():
            raise RuntimeError(f'MT5 connection failed: {mt5.last_error()}')
        broker_symbol = _resolve_symbol(mt5, symbol)
        spec = mt5.symbol_info(broker_symbol)
        tick = mt5.symbol_info_tick(broker_symbol)
        if spec is None or tick is None or tick.ask <= tick.bid or tick.bid <= 0:
            raise RuntimeError('Invalid broker quote')
        if int(time.time()) - int(tick.time) > 30:
            raise RuntimeError('Broker quote is stale')
        frames = {}
        for name, period in periods.items():
            rows = mt5.copy_rates_from_pos(broker_symbol, period, 1, 180)
            if rows is None or len(rows) < 40:
                raise RuntimeError(f'Insufficient {name} broker candles')
            frames[name] = sorted(({
                'time': int(r['time']), 'open': float(r['open']),
                'high': float(r['high']), 'low': float(r['low']),
                'close': float(r['close']), 'volume': float(r['tick_volume']),
            } for r in rows), key=lambda r: r['time'])
        return {
            'symbol': broker_symbol, 'bid': float(tick.bid),
            'ask': float(tick.ask), 'tick_time': int(tick.time),
            'digits': int(spec.digits), 'frames': frames,
        }


def _resolve_symbol(mt5, symbol):
    names = [s.name for s in (mt5.symbols_get() or ())
             if s.name.upper().startswith(symbol)]
    exact = next((name for name in names if name.upper() == symbol), None)
    selected = exact or (names[0] if len(names) == 1 else None)
    if not selected:
        raise RuntimeError(f'MT5 symbol {symbol} unavailable or ambiguous')
    if not mt5.symbol_select(selected, True):
        raise RuntimeError(f'Cannot select {selected}')
    return selected


def quote_stream(send, stop, interval=0.25):
    """Emit changed broker quotes; never call an MT5 order method."""
    import MetaTrader5 as mt5
    with MT5_LOCK:
        if not mt5.initialize():
            raise RuntimeError(f'MT5 connection failed: {mt5.last_error()}')
        symbols = {}
        for key in ('BTCUSD', 'XAUUSD'):
            try:
                symbols[key] = _resolve_symbol(mt5, key)
            except RuntimeError:
                continue
    last = {}
    heartbeat = 0.0
    while not stop():
        for key, symbol in symbols.items():
            with MT5_LOCK:
                tick = mt5.symbol_info_tick(symbol)
            if tick is None or tick.bid <= 0 or tick.ask <= tick.bid:
                continue
            marker = (int(tick.time_msc), float(tick.bid), float(tick.ask))
            if marker == last.get(key):
                continue
            last[key] = marker
            send({'type': 'quote', 'symbol': symbol, 'bid': marker[1],
                  'ask': marker[2], 'tick_time': int(tick.time),
                  'tick_time_msc': marker[0]})
        if time.monotonic() - heartbeat >= 5:
            send({'type': 'heartbeat', 'time': int(time.time())})
            heartbeat = time.monotonic()
        time.sleep(interval)


class Handler(BaseHTTPRequestHandler):
    token = ''

    def do_GET(self):
        if not secrets.compare_digest(self.headers.get('X-Bot-Token', ''), self.token):
            self.send_json(401, {'error': 'Unauthorized'})
            return
        parsed = urlsplit(self.path)
        if parsed.path == '/stream':
            self.stream_quotes()
            return
        symbol = parse_qs(parsed.query).get('symbol', [''])[0].upper()
        if parsed.path not in ('/market', '/analysis') or symbol not in ('BTCUSD', 'XAUUSD'):
            self.send_json(404, {'error': 'Unknown market'})
            return
        try:
            self.send_json(200, analysis_snapshot(symbol) if parsed.path == '/analysis'
                           else snapshot(symbol))
        except Exception as error:
            self.send_json(503, {'error': str(error)})

    def stream_quotes(self):
        self.send_response(200)
        self.send_header('Content-Type', 'text/event-stream')
        self.send_header('Cache-Control', 'no-store')
        self.send_header('Connection', 'keep-alive')
        self.end_headers()

        def send(event):
            body = ('data: ' + json.dumps(event, allow_nan=False) + '\n\n').encode()
            self.wfile.write(body)
            self.wfile.flush()

        try:
            quote_stream(send, lambda: False)
        except (BrokenPipeError, ConnectionResetError):
            return
        except Exception as error:
            try:
                send({'type': 'error', 'message': str(error)})
            except (BrokenPipeError, ConnectionResetError):
                pass

    def send_json(self, status, data):
        body = json.dumps(data, allow_nan=False).encode()
        self.send_response(status)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Cache-Control', 'no-store')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)


if __name__ == '__main__':
    Handler.token = os.environ.get('TRADING_BOT_TOKEN', '')
    if len(Handler.token) < 24:
        raise SystemExit('Set TRADING_BOT_TOKEN to at least 24 random characters')
    host = os.environ.get('TRADING_BOT_HOST', '127.0.0.1')
    port = int(os.environ.get('TRADING_BOT_PORT', '8766'))
    print(f'Read-only MT5 feed on {host}:{port}', flush=True)
    ThreadingHTTPServer((host, port), Handler).serve_forever()
