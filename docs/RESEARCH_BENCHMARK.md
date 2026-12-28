# Historical model benchmark

Run date: 2026-12-28. Source: Binance public BTCUSDT spot five-minute monthly archives, 2026-08-01 through 2026-11-30 UTC. Downloaded 35,136 closed candles. The final 7,017 labeled decisions (2026-11-06 to 2026-11-30 UTC) were reserved for evaluation. The first 60% was training and next 20% validation, with 20-bar gaps before each boundary. The direction target matches the existing classifier's six-bar horizon and +0.1% return threshold. This is a five-minute adaptation of the existing local model, so it is not a full multi-timeframe overlay backtest.

## Reproduce

From the repository root on Windows with Python 3.12:

```powershell
python -m venv backend/data/venv
& backend/data/venv/Scripts/python.exe -m pip install -r backend/requirements-research.txt
npm.cmd install --prefix backend/data/chart lightweight-charts@5.4.0
& backend/data/venv/Scripts/python.exe backend/research.py backend/data/BTCUSDT-5m-2026-08.zip backend/data/BTCUSDT-5m-2026-09.zip backend/data/BTCUSDT-5m-2026-10.zip backend/data/BTCUSDT-5m-2026-11.zip --out backend/data/btc-benchmark.json --trials 40
```

Archives are available under `https://data.binance.vision/data/spot/monthly/klines/BTCUSDT/5m/`. The local output directory contains the JSON metrics, held-out signal CSV, and interactive Lightweight Charts HTML. The HTML requires its locally installed chart dependency; amber bars indicate the phone detector's sideways regime. `--cross-check-only` with the existing output path evaluates independent engines without retraining. LightGBM is pinned to 4.6.0 because native training with 4.7.0 failed on Windows.

## Held-out results

| Model | Accuracy at 0.5 | Balanced accuracy at 0.5 | Balanced accuracy at validation threshold | ROC AUC | Brier (lower is better) |
|---|---:|---:|---:|---:|---:|
| Majority | 68.11% | 50.00% | — | 0.5000 | 0.21950 |
| Existing logistic | 68.11% | 50.00% | 54.84% | 0.5752 | 0.21768 |
| TA-Lib logistic | 64.97% | 54.03% | 55.32% | 0.6067 | 0.22221 |
| XGBoost | 67.02% | 51.46% | 57.87% | 0.6037 | 0.21319 |
| LightGBM | 66.52% | 51.83% | 57.13% | 0.5944 | 0.21477 |

The existing model predicts no positive outcomes at the conventional 0.5 cutoff. XGBoost improves class-balanced discrimination and probability error, yet raw accuracy is lower. Optuna selected LightGBM threshold 0.6040 using 40 validation-only trials. The best validation objective was already negative (-$136.59). The held-out paper account started at $10,000 and included 0.1% fees per side, 0.02% spread, 0.01% slippage per side, the existing 0.3% stop and 0.6% take profit, and existing risk/cooldown rules. This strategy is long-only.

| Strategy | Trades | Win rate | Net P&L | Max closed-trade drawdown |
|---|---:|---:|---:|---:|
| Existing model at 0.64 | 0 | — | $0.00 | 0% |
| Tuned model without range filter | 36 | 38.89% | -$597.53 | 7.04% |
| Tuned model with range filter | 35 | 40.00% | -$548.42 | 6.55% |

The additional range filter improved the tested strategy's net P&L by $49.11. The strategy remains loss-making and the candidate ML models are research-only. The phone implements a bounded 28-bar directional-movement strength calculation and 20-bar path efficiency, with sideways thresholds at 25 and 0.25. The detector blocked trend setups in both M5/H1 and prediction paths. In the held-out M5 data it marked 34.56% of bars as sideways. Its future-20-bar range balanced accuracy was 51.17% and the separate XGBoost predictor achieved 50.23%, so there is no reliable advance forecast of a sideways period from this experiment. Current regime detection is descriptive and uses completed candles only.

XAUUSD testing remains unverified. The Dukascopy downloader and direct archive connection failed, and the alternate Yahoo spot-symbol endpoint returned 404. BTCUSDT spot prices and cost assumptions cannot establish Exness instrument performance. Higher-timeframe, broker-specific, and prospective paper results are still needed.

## Independent backtesting and risk analysis

The same held-out probability and range-filter signal was passed to Backtesting.py (fractional BTC units) and VectorBT. These independent engines use their own position sizing, bracket execution, and reentry semantics, so the results differ from the existing paper broker.

| Engine | Net return | Trades |
|---|---:|---:|
| Existing paper broker | -5.48% | 35 |
| Backtesting.py | -18.18% | 79 |
| VectorBT | -14.22% | 63 |

Qlib evaluated daily returns derived from the VectorBT equity curve. Mean daily return was -0.64% and daily return standard deviation was 1.27%. The short evaluation window limits the meaning of annualized risk metrics. The complete results and Qlib output are in the JSON report.

All 31 Flutter tests passed after adding the sideways indicator to timeframe views and withholding trend-based entries when a confirming timeframe is sideways. The research-model artifacts were generated offline and the app continues to use its local model for signals.
