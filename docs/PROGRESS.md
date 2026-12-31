# Progress

Catatan kondisi dan langkah untuk sesi berikutnya: [HANDOFF.md](HANDOFF.md).

## 31 Desember 2026

- [x] Tombol ⟳ Refresh di overlay (ambil ulang candle + berita sekarang).
- [x] Skor kualitas rencana 0–100 di halaman Entry.
- [x] Halaman Setup Terbaik: tren besar H1/H4 + area konfluensi (S/R, Fibonacci, EMA H4, high/low kemarin, angka bulat), SL, TP1/TP2.
- [x] Rencana Entry dan Entry Yakin digabung menjadi halaman Entry.
- [x] Backtest Setup Terbaik pada data pendek dan data H1 ±2,5 tahun: tidak ada keunggulan; filter tren gagal di data uji 2026 ([BEST_SETUP_BACKTEST.md](BEST_SETUP_BACKTEST.md)).
- [x] `flutter analyze`, 69 tes, APK release.
- [ ] Uji tampilan baru di HP di atas MT5.
- [ ] Commit perubahan hari ini.
- [ ] (Usulan) Lacak hasil Setup Terbaik secara prospektif di `signal_tracker.dart`.

- [x] Switched Android MT5 overlay to public BTCUSD/XAUUSD Bid/Ask and M5/H1 candles, with no feed URL, token, account login, or desktop backend.
- [x] Added deterministic trend/ATR entry, SL, and TP recommendations with HOLD on stale or invalid data. Tested live public quote and candle endpoints; provider prices are not Exness BTCUSDm/XAUUSDm prices.
- [x] Flutter analyze and tests pass; release APK built and installed on the connected Samsung phone.
- [ ] Verify the new overlay visually over MT5 on the phone and check continuous background operation. No automatic MT5 order path exists.

## Earlier broker-feed work (not used by current overlay)

- [x] Added a read-only broker quote stream that checks MT5 Bid/Ask for changes every 250 ms and sends updates to the Android overlay.
- [x] Added a scikit-learn logistic model with separate chronological training, calibration, and test windows; scores are withheld when test Brier score does not beat a constant-rate baseline.
- [x] Live Bid/Ask updates do not move an active entry/SL/TP. A setup expires after five minutes or is suppressed when the quote is stale, spread widens, or price leaves the entry area.
- [x] Exercised scikit-learn scoring with synthetic candles and one historical BTCUSDT spot slice. Both sides were withheld on the real spot slice because held-out Brier scores did not beat the baseline.
- [x] Flutter analysis, Flutter tests, Python feed tests, Python model smoke test, debug APK, and sideloadable release APK completed.
- [ ] The real MT5 broker stream has not been exercised because no desktop MT5 terminal is available; a Windows terminal/VPS test is required.
- [ ] Checked the official Exness-linked MT5 Mac installer, but macOS reported an invalid package signature. It was not installed. A Windows/VPS terminal or a working, independently installed Mac terminal remains necessary; no feed token was configured and no demo entry was placed.
- [x] Inspected MT5 Android's accessibility hierarchy on the connected phone, including a chart with crosshair: it exposes the symbol/timeframe label but not historical OHLC candles or a broker data API. USB/ADB access alone cannot provide the M1 history required by the advice model.
- [x] Added a read-only MT5 desktop/VPS feed for BTCUSD and XAUUSD broker candles, Bid/Ask, precision, and minimum stop distance.
- [x] The phone applies BUY/SELL trend and spread gates and derives ATR-based entry/SL/TP from broker quotes and completed M5 candles.
- [x] Android overlay now follows either BTCUSD or XAUUSD chart label and shows only that symbol's advice; the app accepts feed address and token for the current session.
- [ ] A desktop/VPS MT5 terminal and Python MetaTrader5 integration are required to supply broker data. They are not available on this Mac, so live broker levels and end-to-end overlay have not been verified.
- [x] Installed the release APK on the connected Samsung SM-S721B, opened the app, started replay, observed live candle drawing, and stopped the test session.
- [x] Visually verified that the active MT5 mobile account is marked Demo and that a BTCUSDm chart is open. No order was placed; the app was still in replay, the overlay service was stopped, and Trading Bot accessibility was disabled.
- [ ] Historical score is preliminary. Broker-specific walk-forward results, commission/slippage measurement, and a prospective demo record are still needed before treating it as accurate.


## Earlier mobile rebuild notes

- [x] Removed legacy backend pairing from replay and paper-live; MT5 overlay uses a separate read-only broker feed.
- [x] Moved replay, local model, four-timeframe analysis, paper broker, risk controls, chart, and trade history into Flutter.
- [x] Added direct HTTPS BTCUSDT candle retrieval on the phone; XAUUSD replay works offline.
- [x] Built and installed the Android debug APK on the connected Samsung phone.
- [x] Opened the new app on the phone; replay drew candles without a backend.
- [x] Started paper-live on the phone; BTCUSDT candles and price appeared directly from Binance.
- [x] Added Android `mt5_overlay` mode with a foreground Dart analysis engine, MT5 chart-label detection, and lower-right accessibility overlay.
- [x] Built and installed the overlay APK on the connected Samsung phone; the mode and Android accessibility settings flow appear correctly.
- [x] Started the foreground analysis service as the app UID for a diagnostic test, sent the app to the background, and observed a real BTCUSDT HOLD signal when it returned; Berhenti stopped the service.
- [ ] The user must enable Trading Bot under Android Accessibility > Installed apps before the overlay can be tested over MT5. No accessibility permission was enabled by automation.
- [ ] End-to-end overlay visibility and long-running background behavior have not yet been verified on the phone.
- [x] Flutter analysis and tests pass.
- [ ] XAUUSD live broker data is unavailable in the standalone app.
- [ ] MT5 demo order execution requires a desktop/VPS terminal integration and is not available in the standalone app.
- [x] Checked the connected Android phone: MT5 mobile is installed and displays an XAUUSDm chart. No order was sent.
- [ ] No MT5 desktop terminal was found on this Mac. Despite the verified demo account on the phone, a broker-data signal and demo order test remain blocked until a desktop/VPS feed is connected.
- [ ] Paper state persistence and reliable background operation are not implemented.
- [ ] Physical iPhone installation has not been tested.
- [ ] Cross-app overlay is Android-only; iOS does not support this flow.

The prior backend-based progress is preserved in [PROGRESS_LEGACY.md](PROGRESS_LEGACY.md). Historical BTCUSDT backtest output is in [btcusdt-backtest-2026-10-to-11.json](btcusdt-backtest-2026-10-to-11.json); no strategy profit is demonstrated.
