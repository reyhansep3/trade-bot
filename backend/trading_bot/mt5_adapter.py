"""Windows MT5 adapter; all order paths require a connected demo account."""
from __future__ import annotations
import math
from .core import Candle


class DemoMT5:
    def __init__(self):
        try:
            import MetaTrader5 as mt5
        except ImportError as exc:
            raise RuntimeError('MetaTrader5 Python package is required on Windows') from exc
        self.mt5 = mt5
        if not mt5.initialize():
            raise RuntimeError(f'MT5 initialize failed: {mt5.last_error()}')
        self._assert_demo()

    def _assert_demo(self):
        info = self.mt5.account_info()
        if info is None or info.trade_mode != self.mt5.ACCOUNT_TRADE_MODE_DEMO:
            raise RuntimeError('MT5 demo account required; orders are blocked')
        if not info.trade_allowed:
            raise RuntimeError('MT5 account does not allow trading')
        return info

    def candles(self, symbol: str, count: int = 1600) -> list[Candle]:
        self._assert_demo()
        mt5 = self.mt5
        rows = mt5.copy_rates_from_pos(symbol, mt5.TIMEFRAME_M1, 1, count)
        if rows is None or len(rows) < 120:
            raise RuntimeError(f'Could not read enough closed candles for {symbol}: {mt5.last_error()}')
        candles = [Candle(int(r['time']), float(r['open']), float(r['high']), float(r['low']),
                          float(r['close']), float(r['tick_volume'])) for r in rows]
        return sorted(candles, key=lambda candle: candle.time)

    def positions(self, symbol: str):
        self._assert_demo()
        return self.mt5.positions_get(symbol=symbol) or ()

    def account(self) -> dict:
        info = self._assert_demo()
        return {'balance': float(info.balance), 'equity': float(info.equity),
                'server': str(info.server), 'login': int(info.login)}

    def position_summaries(self, symbol: str) -> list[dict]:
        return [{'ticket': int(p.ticket), 'symbol': str(p.symbol), 'volume': float(p.volume),
                 'price_open': float(p.price_open), 'profit': float(p.profit),
                 'sl': float(p.sl), 'tp': float(p.tp)} for p in self.positions(symbol)]

    def _fill_policy(self, spec):
        mt5 = self.mt5
        if spec.filling_mode & mt5.SYMBOL_FILLING_FOK:
            return mt5.ORDER_FILLING_FOK
        if spec.filling_mode & mt5.SYMBOL_FILLING_IOC:
            return mt5.ORDER_FILLING_IOC
        if spec.trade_exemode != mt5.SYMBOL_TRADE_EXECUTION_MARKET:
            return mt5.ORDER_FILLING_RETURN
        raise RuntimeError('Broker does not permit a supported fill policy')

    def buy(self, symbol: str, risk_fraction: float = 0.01, stop_pct: float = 0.003,
            take_pct: float = 0.006) -> dict:
        info = self._assert_demo()
        mt5 = self.mt5
        if self.positions(symbol):
            raise RuntimeError('A position is already open for this symbol')
        spec = mt5.symbol_info(symbol)
        if spec is None:
            raise RuntimeError(f'MT5 symbol unavailable: {symbol}')
        if not spec.visible and not mt5.symbol_select(symbol, True):
            raise RuntimeError(f'Could not select {symbol}')
        tick = mt5.symbol_info_tick(symbol)
        if tick is None or tick.ask <= 0:
            raise RuntimeError(f'No live quote for {symbol}')
        if spec.trade_tick_size <= 0 or spec.trade_tick_value <= 0 or spec.volume_step <= 0:
            raise RuntimeError('Invalid broker contract specification')
        stop_distance = tick.ask * stop_pct
        loss_per_lot = stop_distance / spec.trade_tick_size * spec.trade_tick_value
        volume = math.floor((info.equity * risk_fraction / loss_per_lot) / spec.volume_step) * spec.volume_step
        volume = round(min(volume, spec.volume_max), 8)
        if volume < spec.volume_min:
            raise RuntimeError('Risk budget is below broker minimum volume')
        request = {'action': mt5.TRADE_ACTION_DEAL, 'symbol': symbol, 'volume': volume,
                   'type': mt5.ORDER_TYPE_BUY, 'price': tick.ask,
                   'sl': round(tick.ask * (1 - stop_pct), spec.digits),
                   'tp': round(tick.ask * (1 + take_pct), spec.digits),
                   'deviation': 20, 'magic': 472100, 'comment': 'trading_bot demo',
                   'type_time': mt5.ORDER_TIME_GTC,
                   'type_filling': self._fill_policy(spec)}
        check = mt5.order_check(request)
        if check is None or check.retcode not in (0, mt5.TRADE_RETCODE_DONE):
            raise RuntimeError(f'MT5 order_check rejected: {check}')
        result = mt5.order_send(request)
        if result is None or result.retcode != mt5.TRADE_RETCODE_DONE:
            raise RuntimeError(f'MT5 order_send failed: {result or mt5.last_error()}')
        return {'symbol': symbol, 'volume': volume, 'price': result.price,
                'order': result.order, 'deal': result.deal, 'retcode': result.retcode}

    def close_positions(self, symbol: str) -> list[dict]:
        self._assert_demo()
        mt5 = self.mt5
        results = []
        spec = mt5.symbol_info(symbol)
        if spec is None:
            raise RuntimeError(f'MT5 symbol unavailable: {symbol}')
        for position in self.positions(symbol):
            tick = mt5.symbol_info_tick(symbol)
            if tick is None or tick.bid <= 0:
                raise RuntimeError(f'No live bid for {symbol}')
            request = {'action': mt5.TRADE_ACTION_DEAL, 'symbol': symbol,
                       'volume': position.volume, 'type': mt5.ORDER_TYPE_SELL,
                       'position': position.ticket, 'price': tick.bid,
                       'deviation': 20, 'magic': 472100, 'comment': 'trading_bot demo close',
                       'type_time': mt5.ORDER_TIME_GTC,
                       'type_filling': self._fill_policy(spec)}
            check = mt5.order_check(request)
            if check is None or check.retcode != 0:
                raise RuntimeError(f'MT5 close check rejected: {check}')
            result = mt5.order_send(request)
            if result is None or result.retcode not in (mt5.TRADE_RETCODE_DONE, mt5.TRADE_RETCODE_DONE_PARTIAL):
                raise RuntimeError(f'MT5 close failed: {result or mt5.last_error()}')
            results.append({'ticket': int(position.ticket), 'retcode': int(result.retcode),
                            'filled_volume': float(result.volume)})
        return results

    def shutdown(self):
        self.mt5.shutdown()
