import argparse
import json
from pathlib import Path

import numpy as np
import pandas as pd
import talib
import optuna
from sklearn.metrics import accuracy_score, balanced_accuracy_score, precision_score, recall_score, brier_score_loss, f1_score, roc_auc_score, average_precision_score
from sklearn.linear_model import LogisticRegression
from sklearn.pipeline import make_pipeline
from sklearn.preprocessing import StandardScaler
from xgboost import XGBClassifier
from lightgbm import LGBMClassifier
from trading_bot.core import Candle, LocalModel, features, PaperBroker, report

HORIZON = 6


def load(paths):
    names = ['time', 'open', 'high', 'low', 'close', 'volume']
    data = pd.concat([pd.read_csv(p, header=None, usecols=range(6), names=names) for p in paths])
    unit = 'us' if data.time.iloc[0] > 10**14 else 'ms'
    data.index = pd.to_datetime(data.pop('time'), unit=unit, utc=True)
    data = data.sort_index()
    if data.index.has_duplicates or not (data.index.to_series().diff().iloc[1:] == pd.Timedelta(minutes=5)).all():
        raise ValueError('Expected continuous unique 5-minute candles')
    if not np.isfinite(data.to_numpy()).all() or (data.low <= 0).any():
        raise ValueError('Invalid OHLCV')
    return data


def prepare(d):
    close, high, low = (d[k].to_numpy(dtype=float) for k in ('close', 'high', 'low'))
    atr = talib.ATR(high, low, close, 14)
    ema9, ema21 = talib.EMA(close, 9), talib.EMA(close, 21)
    upper, middle, lower = talib.BBANDS(close, 20)
    macd, _, hist = talib.MACD(close)
    efficiency = d.close.diff(20).abs() / d.close.diff().abs().rolling(20).sum().replace(0, np.nan)
    adx = talib.ADX(high, low, close, 14)
    up = np.diff(high)
    down = -np.diff(low)
    positive = np.where((up > down) & (up > 0), up, 0)
    negative = np.where((down > up) & (down > 0), down, 0)
    # Match the exact bounded-window directional-strength calculation on phone.
    strength = np.full(len(d), np.nan)
    p_windows = np.lib.stride_tricks.sliding_window_view(positive, 28)
    m_windows = np.lib.stride_tricks.sliding_window_view(negative, 28)
    p, m = p_windows[:, :14].sum(axis=1), m_windows[:, :14].sum(axis=1)
    average = np.zeros(len(p))
    for j in range(14, 28):
        p = p * (13/14) + p_windows[:, j]
        m = m * (13/14) + m_windows[:, j]
        average += np.divide(100 * abs(p-m), p+m, out=np.zeros_like(p), where=(p+m) != 0) / 14
    strength[28:] = average
    x = pd.DataFrame({'ema_gap': (ema9 - ema21) / atr, 'rsi': talib.RSI(close),
                      'adx': adx, 'phone_strength': strength, 'atr_pct': atr / close, 'bb_width': (upper-lower)/middle,
                      'macd': macd / atr, 'macd_hist': hist / atr, 'efficiency': efficiency,
                      'ret6': d.close.pct_change(6), 'ret24': d.close.pct_change(24),
                      'volume_ratio': d.volume / d.volume.rolling(24).mean()}, index=d.index)
    # The at-close decision predicts the existing model's six-bar, +0.1% outcome.
    future = d.close.shift(-HORIZON) / d.close - 1
    x['target'] = (future > 0.001).where(future.notna())
    # Independently defined future market condition: small net displacement compared with travel.
    travel = d.close.diff().abs().rolling(20).sum().shift(-20)
    next_efficiency = (d.close.shift(-20) - d.close).abs() / travel.replace(0, np.nan)
    x['future_range'] = (next_efficiency <= 0.25).where(next_efficiency.notna())
    return x.dropna()


def metrics(y, p, threshold=0.5):
    pred = p >= threshold
    return {'accuracy': accuracy_score(y, pred), 'balanced_accuracy': balanced_accuracy_score(y, pred),
            'precision': precision_score(y, pred, zero_division=0), 'recall': recall_score(y, pred, zero_division=0),
            'brier': brier_score_loss(y, p), 'roc_auc': roc_auc_score(y, p),
            'average_precision': average_precision_score(y, p), 'positive_rate': float(np.mean(pred))}


def candles(data):
    return [Candle(int(t.timestamp()), r.open, r.high, r.low, r.close, r.volume) for t, r in data.iterrows()]


def paper(data, probabilities, threshold, ranging=None):
    broker = PaperBroker()
    bars = candles(data)
    last = -100
    for i in range(1, len(bars)):
        bar = bars[i]
        allowed, _ = broker.can_open(bar.time)
        if (allowed and i-last >= 30 and probabilities[i-1] >= threshold and
                (ranging is None or not ranging[i-1])):
            broker.open('BTCUSD', Candle(bar.time, bar.open, bar.open, bar.open, bar.open, bar.volume))
            last = i
        broker.on_candle(bar)
    if broker.position:
        broker.close(bars[-1], 'END_OF_TEST')
    return report(broker.trades)


def independent_backtests(data, signal):
    engine_results = {}
    equity = None
    try:
        from backtesting import Strategy
        from backtesting.lib import FractionalBacktest
        frame = data.rename(columns=str.capitalize).copy()
        frame['Signal'] = np.asarray(signal, dtype=bool)

        class SignalStrategy(Strategy):
            def init(self):
                pass

            def next(self):
                if self.data.Signal[-1] and not self.position:
                    price = self.data.Close[-1]
                    self.buy(size=0.95, sl=price*0.997, tp=price*1.006)

        stats = FractionalBacktest(frame, SignalStrategy, cash=10000, commission=0.0011,
                         spread=0.0002, exclusive_orders=True, finalize_trades=True).run()
        engine_results['backtesting_py'] = {'return_pct': float(stats['Return [%]']),
                                            'trades': int(stats['# Trades'])}
        equity = stats['_equity_curve']['Equity']
    except Exception as exc:
        engine_results['backtesting_py_error'] = repr(exc)
    try:
        import vectorbt as vbt
        entries = pd.Series(signal, index=data.index).shift(1, fill_value=False)
        portfolio = vbt.Portfolio.from_signals(data.close, entries, price=data.open,
                                             sl_stop=0.003, tp_stop=0.006, open=data.open,
                                             high=data.high, low=data.low, fees=0.0011,
                                             slippage=0.0001, init_cash=10000, freq='5min')
        engine_results['vectorbt'] = {'return_pct': float(portfolio.total_return()*100),
                                      'trades': int(portfolio.trades.count())}
        equity = portfolio.value()
    except Exception as exc:
        engine_results['vectorbt_error'] = repr(exc)
    try:
        from qlib.contrib.evaluate import risk_analysis
        if equity is None:
            raise ValueError('No independent equity curve available')
        daily = equity.resample('1D').last().pct_change().dropna()
        analysis = risk_analysis(daily, N=365)
        engine_results['qlib_daily_risk'] = json.loads(analysis.to_json())
    except Exception as exc:
        engine_results['qlib_error'] = repr(exc)
    return engine_results


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('archives', nargs='*', type=Path)
    parser.add_argument('--cross-check-only', action='store_true', help='Use the existing held-out signal CSV')
    parser.add_argument('--out', type=Path, required=True)
    parser.add_argument('--trials', type=int, default=15)
    args = parser.parse_args()
    if args.cross_check_only:
        result = json.loads(args.out.read_text(encoding='utf-8'))
        saved = pd.read_csv(args.out.with_suffix('.csv'), index_col=0, parse_dates=True)
        signal = saved.pop('signal').to_numpy(dtype=bool)
        saved.pop('sideways')
        result['independent_engines'] = independent_backtests(saved, signal)
        result.pop('independent_engines_error', None)
        args.out.write_text(json.dumps(result, indent=2), encoding='utf-8')
        print(json.dumps(result['independent_engines'], indent=2))
        return
    if not args.archives:
        parser.error('Provide historical archives or --cross-check-only')
    data = load(args.archives)
    frame = prepare(data)
    x = frame.drop(columns=['target', 'future_range'])
    y = frame.target.astype(int)
    a, b = int(len(x)*0.6), int(len(x)*0.8)
    train, valid, test = slice(0, a-20), slice(a, b-20), slice(b, len(x))
    base_model = LocalModel()
    raw = candles(data.loc[:x.index[a-21]])
    base_model.train(raw)
    raw = candles(data)
    indices = data.index.get_indexer(x.index)
    baseline_features = [features(raw[max(0, i-59):i+1]) for i in indices]
    baseline = np.array([base_model._predict([1.0] + f) for f in baseline_features])
    baseline_trend = np.array([f[0] > 0 for f in baseline_features])
    models = {'logistic_talib': make_pipeline(StandardScaler(), LogisticRegression(max_iter=500)),
              'xgboost': XGBClassifier(n_estimators=250, max_depth=3, learning_rate=0.03, n_jobs=4, random_state=42),
              'lightgbm': LGBMClassifier(n_estimators=250, num_leaves=15, learning_rate=0.03, n_jobs=4, random_state=42, verbosity=-1)}
    probabilities = {'existing_logistic': baseline}
    matrix = np.ascontiguousarray(x.to_numpy(dtype=np.float64, copy=True))
    labels = np.ascontiguousarray(y.to_numpy(dtype=np.int32, copy=True))
    training_errors = {}
    for name, model in models.items():
        print(f'Training {name}', flush=True)
        try:
            model.fit(matrix[train].copy(), labels[train].copy())
            probabilities[name] = model.predict_proba(matrix)[:, 1]
        except Exception as exc:
            training_errors[name] = repr(exc)
            print(f'{name} failed: {exc}', flush=True)
    actual = y.iloc[test]
    results = {name: metrics(actual, p[test]) for name, p in probabilities.items()}
    for name, p in probabilities.items():
        thresholds = np.linspace(0.05, 0.95, 91)
        threshold = max(thresholds, key=lambda t: balanced_accuracy_score(y.iloc[valid], p[valid] >= t))
        results[name]['validation_selected_threshold'] = float(threshold)
        results[name]['at_selected_threshold'] = metrics(actual, p[test], threshold)
    results['majority'] = metrics(actual, np.full(len(actual), y.iloc[train].mean()))
    # Select model, entry threshold, and range filter using validation only.
    optuna.logging.set_verbosity(optuna.logging.WARNING)
    valid_data, test_data = data.loc[x.index[valid]], data.loc[x.index[test]]
    def objective(trial):
        name = trial.suggest_categorical('model', list(probabilities))
        threshold = trial.suggest_float('threshold', 0.35, 0.8)
        er = trial.suggest_float('efficiency', 0.15, 0.4)
        adx = trial.suggest_float('adx', 15, 35)
        mask = ((x.efficiency <= er) & (x.phone_strength <= adx)).to_numpy()
        scores = paper(valid_data, probabilities[name][valid], threshold, mask[valid])
        return scores['net_pnl'] if scores['trade_count'] >= 5 else -10000 + scores['trade_count']
    study = optuna.create_study(direction='maximize', sampler=optuna.samplers.TPESampler(seed=42))
    print('Optimizing entry and range parameters on validation data', flush=True)
    study.optimize(objective, n_trials=args.trials)
    params = study.best_params
    p = probabilities[params['model']][test]
    mask = ((x.efficiency <= params['efficiency']) & (x.phone_strength <= params['adx'])).to_numpy()[test]
    default_mask = ((x.efficiency <= 0.25) & (x.phone_strength <= 25)).to_numpy()[test]
    range_y = frame.future_range.astype(int)
    range_model = XGBClassifier(n_estimators=160, max_depth=3, learning_rate=0.03, n_jobs=4, random_state=42)
    range_model.fit(matrix[train], range_y.iloc[train].to_numpy(dtype=np.int32))
    range_p = range_model.predict_proba(matrix)[:, 1]
    range_threshold = max(np.linspace(0.05, 0.95, 91),
                          key=lambda t: balanced_accuracy_score(range_y.iloc[valid], range_p[valid] >= t))
    # Save research models in their portable native formats for later validation.
    model_dir = args.out.with_suffix('.models')
    model_dir.mkdir(parents=True, exist_ok=True)
    manifest = {'features': list(x.columns), 'direction_horizon_bars': HORIZON,
                'direction_return_threshold': 0.001, 'range_horizon_bars': 20,
                'train_end': str(x.index[a-21]), 'strategy_parameters': params,
                'range_threshold': float(range_threshold), 'existing_weights': base_model.weights}
    if 'logistic_talib' in probabilities:
        scaler, classifier = models['logistic_talib'].steps
        manifest['logistic_talib'] = {'mean': scaler[1].mean_.tolist(),
                                      'scale': scaler[1].scale_.tolist(),
                                      'coefficients': classifier[1].coef_.tolist(),
                                      'intercept': classifier[1].intercept_.tolist()}
    if 'xgboost' in probabilities:
        models['xgboost'].save_model(model_dir / 'direction-xgboost.json')
    if 'lightgbm' in probabilities:
        models['lightgbm'].booster_.save_model(str(model_dir / 'direction-lightgbm.txt'))
    range_model.save_model(model_dir / 'range-xgboost.json')
    (model_dir / 'manifest.json').write_text(json.dumps(manifest, indent=2), encoding='utf-8')
    result = {'data': {'bars': len(data), 'start': str(data.index[0]), 'end': str(data.index[-1]),
                       'test_start': str(x.index[b]), 'test_end': str(x.index[-1]), 'test_samples': len(actual), 'test_positive_rate': float(actual.mean())},
              'models': results, 'training_errors': training_errors, 'optuna': {'parameters': params, 'validation_objective': study.best_value},
              'paper': {'baseline': paper(test_data, baseline[test], .64, ~baseline_trend[test]),
                        'optimized': paper(test_data, p, params['threshold'], mask),
                        'optimized_without_range_filter': paper(test_data, p, params['threshold']),
                        'optimized_with_phone_default': paper(test_data, p, params['threshold'], default_mask)},
              'range': {'coverage': float(default_mask.mean()), 'future_range_f1': f1_score(frame.future_range.iloc[test].astype(int), default_mask.astype(int), zero_division=0),
                        'future_range_balanced_accuracy': balanced_accuracy_score(range_y.iloc[test], default_mask.astype(int)),
                        'future_range_positive_rate': float(range_y.iloc[test].mean()),
                        'ml_future_range_threshold': float(range_threshold),
                        'ml_future_range': metrics(range_y.iloc[test], range_p[test], range_threshold)}}
    args.out.write_text(json.dumps(result, indent=2), encoding='utf-8')
    test_data.assign(signal=(p >= params['threshold']) & ~mask, sideways=default_mask).to_csv(args.out.with_suffix('.csv'))
    try:
        result['independent_engines'] = independent_backtests(test_data, (p >= params['threshold']) & ~mask)
    except Exception as exc:
        result['independent_engines_error'] = repr(exc)
    args.out.write_text(json.dumps(result, indent=2), encoding='utf-8')
    chart_data = []
    for i, (timestamp, row) in enumerate(test_data.iterrows()):
        item = {'time': int(timestamp.timestamp()), **{k: float(row[k]) for k in ('open', 'high', 'low', 'close')}}
        if default_mask[i]:
            item.update(color='#d4a64f', wickColor='#d4a64f', borderColor='#d4a64f')
        chart_data.append(item)
    chart = Path(__file__).with_name('research_chart.html').read_text(encoding='utf-8')
    args.out.with_suffix('.html').write_text(chart.replace('__CANDLES__', json.dumps(chart_data)), encoding='utf-8')
    print(json.dumps(result, indent=2))


if __name__ == '__main__':
    main()
