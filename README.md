# Trading Bot

## Android overlay saat ini

APK terbaru: `build/app/outputs/flutter-apk/app-release.apk`. Pasang pada Android, buka Trading Bot, pilih `mt5_overlay`, lalu tekan **Mulai**. Aktifkan layanan aksesibilitas Trading Bot jika diminta, kembali ke aplikasi, dan tekan **Mulai** lagi. Buka chart BTCUSDm atau XAUUSDm di MT5. Panel overlay mempunyai tiga halaman berukuran sama: **Prediction**, **Rencana Entry**, dan **Berita**. Geser panel ke kiri atau kanan untuk berpindah halaman; halaman keempat mengecilkan panel menjadi **Saran tersembunyi**. Geser lagi untuk menampilkannya. Pilihan halaman tersimpan di perangkat.

Di Android, layar awal langsung memilih **MT5 Overlay** dan menampilkan tombol **Mulai** berukuran besar. **Paper Live** dan **Replay** tetap dapat dipilih dari kartu mode. Grafik dan statistik paper baru ditampilkan untuk dua mode tersebut. Pratinjau layar awal: [`docs/android-home.png`](docs/android-home.png).

Overlay ini membaca harga dan candle publik via HTTPS tanpa login MT5, desktop, atau backend lokal. Ia hanya memberi saran; tidak membuka atau mengelola posisi. Rencana Entry menunjukkan area entry, SL, TP, dan rasio risiko/hasil. Saat volatilitas tinggi, jarak entry dan SL/TP diperlebar. Berita dan event USD ikut memengaruhi filter serta jarak level; berita yang berlawanan atau blackout dapat membuat status **TUNGGU**. Level yang tampil saat TUNGGU hanya skenario, bukan sinyal aktif. Panel memakai candle tertutup M15/M30/H1/H4. Periksa harga dan spread broker sebelum menggunakan level. Lihat `NOTES.md` untuk parameter, hasil backtest proxy, dan batasan validasi.

Ketuk panel **Prediction** atau **Rencana Entry** saat sinyal BUY/SELL aktif untuk mencoba membuka **New order** MT5 dan mengisi draft pending Limit dengan entry, SL, dan TP. Jika MT5 tidak menampilkan kolom yang dapat dikenali, buka formulir secara manual; percobaan akan berhenti setelah 20 detik. Periksa simbol, jenis order, harga, SL/TP, dan lot di MT5 sebelum menekan **Place** sendiri. Fitur pengisian draft belum diuji pada MT5 di perangkat nyata.

Kedua panel menampilkan **Skor setup 0–100** untuk sinyal aktif. Skor merangkum MTF, spread, regime, berita, dan RR; skor ini **bukan probabilitas TP**. Saat TUNGGU, skor ditampilkan sebagai “—”. Hasil historis broker masih terlalu sedikit untuk mengkalibrasi peluang profit yang dapat dipercaya.

Di tab **Trade** MT5 Android, ketuk baris posisi BTCUSD/XAUUSD yang sudah terbuka untuk melihat detailnya. Bila entry, harga sekarang, SL, dan TP terbaca jelas oleh layanan aksesibilitas, overlay menampilkan **estimasi dasar TP sebelum SL** selama 20 detik. Angka memakai model gerak acak tanpa tren atau batas waktu, dihitung dari jarak harga saat ini ke SL dan TP. Ini bukan probabilitas empiris atau prediksi yang terkalibrasi untuk broker. Jika detail posisi tidak terbaca atau SL/TP tidak lengkap, aplikasi tidak menampilkan angka. Fitur ini belum diuji pada MT5 di perangkat nyata; jangan gunakan angkanya sebagai satu-satunya dasar keputusan posisi.

Bagian di bawah adalah dokumentasi jalur replay/paper dan backend lama; langkah desktop feed untuk overlay sudah tidak berlaku.

Flutter application for Android and iPhone. Replay and paper trades run on the phone. The Android MT5 advice overlay uses a public HTTPS feed. **The app does not place MetaTrader orders.**

## Run

```bash
flutter run -d <android-device-id>
```

Or copy [the release APK](build/app/outputs/flutter-apk/app-release.apk) to the phone and install it there; USB debugging is not required. This local release build uses the project's debug signing key for sideloading. Open the app and select:

- `replay` for offline simulated BTCUSD or XAUUSD candles.
- `paper_live` for public BTCUSDT spot candles fetched directly over HTTPS by the phone. This mode is available for BTCUSD only; broker BTCUSD prices may differ.

Tap **Mulai**. The chart, local model signal, paper balance, risk controls, and trade history update in the app. No computer backend is needed. `paper_live` saves account state, open positions, and a CSV journal in the app's private documents directory. The app must remain active to monitor paper stops; after restart, starting `paper_live` syncs the available missed candles. `replay` remains a fresh synthetic session.

## Arsip: alur feed desktop lama

1. On a **Windows desktop/VPS with a logged-in MT5 terminal**, install `backend/requirements-market-feed.txt` into its Python environment and run `backend/market_feed.py`. Set `TRADING_BOT_TOKEN` to a random secret of at least 24 characters and `TRADING_BOT_HOST` to the computer's LAN address. The default port is `8766`. Allow that port only on a trusted private network. Example in PowerShell: `python -m pip install -r backend/requirements-market-feed.txt`; `$env:TRADING_BOT_TOKEN = '<random-secret>'; $env:TRADING_BOT_HOST = '<LAN-IP>'; python backend/market_feed.py`.
2. On Android, choose `mt5_overlay`, enter `http://<LAN-IP>:8766` and the same token, then tap **Mulai**.
3. In Android Accessibility settings, enable **Trading Bot** under **Installed apps**. Return to Trading Bot and tap **Mulai** again.
4. Open a BTCUSD or XAUUSD chart in MT5 Android. The lower-right panel shows HOLD, a feed error, or broker Ask (BUY) or Bid (SELL) entry with ATR-based SL/TP when a setup passes its gates.
5. Return to Trading Bot and tap **Berhenti** to stop the monitor.

This mode uses a persistent Android foreground notification. The desktop feed checks broker ticks every 250 ms and streams changed Bid/Ask values to the phone; the overlay shows those prices as they arrive. A scikit-learn model updates its BUY/SELL score on each completed M5 candle, using separate training, calibration, and test periods. The phone checks trend, spread, and quote freshness before showing a setup. Entry/SL/TP stay fixed for up to five minutes, then expire. The current spread approximates historical spread; historical spread, commission, and slippage are unknown. The score and profit are **not proven** for your broker. No entry/SL/TP is shown for HOLD or stale data. The overlay never places an MT5 order. The feed URL and token are held only for the current app session. Android may stop the foreground service; this overlay is unavailable on iPhone.

## MetaTrader 5

This mobile build does not send orders. The [official MT5 Python integration](https://www.mql5.com/en/docs/python_metatrader5/mt5initialize_py) connects to a MetaTrader desktop terminal. The separate market feed exposes data only. The prior order-capable Python backend is retained as legacy code and is not used by this advice flow.

The [historical BTCUSDT report](docs/btcusdt-backtest-2026-10-to-11.json) produced no qualifying signals or trades. Replay is synthetic, and neither mode demonstrates profitability.

## Check

```bash
flutter analyze
flutter test
flutter build apk --debug
```
