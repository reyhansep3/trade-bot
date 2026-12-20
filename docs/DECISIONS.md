# Decisions

- **2026-12-18:** Replace the overlay's desktop MT5 feed with keyless public biquote.io BTCUSD/XAUUSD quotes and M5/H1 candles so the Android phone can provide read-only entry/SL/TP advice without login. Use explicit source labeling, freshness/spread gates, and deterministic trend/ATR levels. Do not claim broker-matched prices or calibrated AI accuracy; send no orders. Keep the previous backend as legacy code.

- **2026-12-18:** Stream changed MT5 Bid/Ask quotes to Android for near real-time display, while updating the model only on completed M5 candles. Use scikit-learn on the desktop feed with chronological train/calibration/test slices and a held-out Brier gate. Freeze published entry/SL/TP for a five-minute setup and show HOLD for stale or displaced quotes. This adds no Flutter package and does not send orders.
- **2026-12-18:** Use a separate authenticated read-only desktop MT5 market feed for broker-specific Android advice. Keep all scoring on the phone and send no orders. Reject stale data and use conservative historical outcome labels and chronological validation. Treat the displayed score as a historical estimate until broker-specific prospective testing is available.

- **2026-12-17:** Name the new project `trading_bot`; create a Flutter desktop app and a local Python backend because the referenced starter ZIP and requested docs were absent.
- **2026-12-17:** Use a local candle-feature logistic model, not screenshot recognition or a cloud LLM. This permits deterministic replay and avoids API keys and runtime calls.
- **2026-12-17:** Keep MT5 execution demo-only. The original plan forbids real-money trading without an explicit request, and no such request was made.
- **2026-12-17:** Use Python's standard-library HTTP server and `unittest` instead of FastAPI/Uvicorn/pytest because this environment cannot fetch packages. The JSON API defaults to loopback and can be exposed to LAN by the phone launcher.
- **2026-12-17:** Use only Flutter SDK packages; Flutter's generated `cupertino_icons` dependency was removed because `pub.dev` was unreachable.
- **2026-12-17:** Raise the generated macOS deployment target from 10.15 to 12.0 because this Xcode only supports macOS 12 or later.
- **2026-12-17:** After the user clarified that the app belongs on a phone, add Android and iOS targets. Keep Python and MT5 on the computer; the phone is the chart and control client.
- **2026-12-17:** Bind the backend to loopback by default, require a token on every route, and expose it to LAN only through the phone launchers. The token is held in phone memory for a session because no new Flutter package was authorized for secure storage.
- **2026-12-17:** Allow local HTTP for phone testing with a private-IP-only input check. Keep the demo-only order guard and document the trusted-Wi-Fi constraint.
- **2026-12-17:** Raise the generated iOS deployment target from 13.0 to 15.0 because this Xcode only supports iOS 15 or later.
- **2026-12-18:** Keep the model's signal threshold unchanged after the BTCUSDT historical test produced no trades. Report zero signals transparently instead of tuning on the out-of-sample period.
- **2026-12-18:** Report individual timeframe diagnostics and a separate combined-signal backtest using completed bars. Use the macOS system CA bundle when Python has no CA file, with HTTPS verification still enabled.
- **2026-12-18:** Restart the phone app around on-device analysis and paper trading after the user rejected backend pairing. Keep the previous Python implementation as legacy files; the phone no longer calls it.
- **2026-12-18:** Do not present MT5 execution as available in the standalone phone build. Official MT5 Python integration requires a desktop terminal, and the mobile app has no validated broker order channel.
- **2026-12-18:** The installed MT5 Android app is not used as an automation interface. Demo account type and order behavior must be verified through a connected desktop MT5 terminal before the bot sends any order.
- **2026-12-18:** Implement the requested Android advice overlay with an AccessibilityService that checks only MT5's chart label and a user-started foreground service running the existing Dart candle model. Keep order execution disabled. Label levels as BTCUSDT spot references because MT5 chart candle data are not exposed to this app.
