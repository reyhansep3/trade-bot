# Architecture

Current phone application:

```text
Flutter Android / iOS
  ├── lib/main.dart: mobile UI, chart, controls, lifecycle handling
  ├── lib/background_monitor.dart: Android public-feed polling entrypoint
  ├── lib/public_feed.dart: keyless BTCUSD/XAUUSD quote and M5/H1 candle client, trend/ATR advice
  ├── lib/broker_advice.dart: broker snapshot/quote client and entry gates
  ├── lib/realtime_advice.dart: live quote state and fixed setup levels
  ├── lib/overlay_bridge.dart: platform channel for monitor controls
  └── lib/mobile_engine.dart
       ├── local candle model and multi-timeframe signal
       ├── deterministic offline replay
       ├── HTTPS public Binance BTCUSDT 1m candles
       └── in-memory paper broker and risk gates

Android only:
  ├── SignalService.kt: user-started foreground service and FlutterEngine
  └── OverlayAccessibilityService.kt: reads MT5 chart label and draws panel
```

Replay and paper-live do not connect to the legacy Python backend. Replay uses synthetic BTCUSD/XAUUSD candles. Paper-live mode downloads closed BTCUSDT spot candles directly from Binance over HTTPS and labels the price source. XAUUSD paper-live is disabled. Paper execution occurs on the phone. MT5 overlay mode reads public BTCUSD/XAUUSD quotes and M5/H1 candles directly over HTTPS from biquote.io without login or a backend.

The model is a locally trained logistic classifier using EMA trend, momentum, and volatility features. It evaluates available 1m/15m/1h/4h aggregates. Signals are research output; the October–November 2026 BTCUSDT backtest produced no qualifying signals or trades. Paper balance, trades, and settings currently live in app memory and reset when a new session starts or the app process restarts.

On Android, `mt5_overlay` starts a foreground service with a separate FlutterEngine. It polls public BTCUSD/XAUUSD quotes and M5/H1 candles every 20 seconds. The client rejects stale quotes, missing candles, wide spreads, and displaced prices. A deterministic trend/ATR rule publishes entry/SL/TP with 1:2 reward/risk; levels stay fixed for a completed M5 bar and disappear if price moves away. This is technical advice, not a calibrated AI probability. An AccessibilityService reads only the active MT5 chart label and shows the matching symbol at the lower right. Public prices may differ from Exness BTCUSDm/XAUUSDm; users must compare the levels with the MT5 quote. The phone sends no orders. iOS has no cross-app overlay.

The previous Python backend and launchers remain as legacy code. `market_feed.py` is a separate authenticated, read-only endpoint and has no order route; it is not used by the current overlay. The phone app has no MT5 order path and makes no broker orders.
