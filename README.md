# Trading Bot

## Android overlay saat ini

APK terbaru: `build/app/outputs/flutter-apk/app-release.apk`. Pasang pada Android, buka Trading Bot, pilih `mt5_overlay`, lalu tekan **Mulai** tanpa alamat atau token feed. Aktifkan layanan aksesibilitas Trading Bot jika diminta, kembali ke aplikasi, dan tekan **Mulai** lagi. Buka chart BTCUSDm atau XAUUSDm di MT5. Panel overlay mempunyai tiga halaman berukuran sama: **Prediction**, **Rencana Entry**, dan **Berita**. Geser panel ke kiri atau kanan untuk berpindah halaman; halaman keempat mengecilkan panel menjadi **Saran tersembunyi**. Geser lagi untuk menampilkannya. Pilihan halaman tersimpan di perangkat.

Di Android, layar awal langsung memilih **MT5 Overlay** dan menampilkan tombol **Mulai** berukuran besar. **Paper Live** dan **Replay** tetap dapat dipilih dari kartu mode. Grafik dan statistik paper baru ditampilkan untuk dua mode tersebut. Pratinjau layar awal: [`docs/android-home.png`](docs/android-home.png).

Overlay memakai harga dan histori publik tanpa akses ke akun MT5. Ia hanya memberi saran; tidak membuka atau mengelola posisi. Rencana Entry menunjukkan area entry, SL, TP, dan rasio risiko/hasil dari harga publik. Angka Bid/Ask diberi label **Publik** karena bisa berbeda dari chart MT5. Berita dan event USD ikut memengaruhi filter; saat blackout, Prediction berstatus **PANTAU** dan Rencana Entry tetap menampilkan kandidat level. Panel memakai candle tertutup **M15, M30, H1, H4** dan tidak membaca M5. Candle berjalan empat timeframe dihitung dari pembaruan Bid publik sejak pemantauan dimulai; histori tertutup tidak diubah.

Strategi overlay menilai arah M15/M30/H1/H4 dan menunggu konfirmasi pullback pada candle M15 yang sudah tertutup dan belum kedaluwarsa. Untuk BUY, candle M15 harus menyentuh area entry lalu ditutup naik; untuk SELL, kebalikannya. Filter spread, berita, regime, dan SL/TP berbasis ATR tetap berlaku. Sebelum konfirmasi, level entry/SL/TP hanya rencana dan tidak dapat dipakai untuk mengisi draft order dari overlay.

Di panel overlay, ketuk baris **Mode: Reguler** untuk beralih ke **Scalping**, atau ketuk lagi untuk kembali. Reguler menilai empat timeframe; Scalping memprioritaskan M15/M30 dan memakai target lebih dekat. Kedua mode tidak membaca M5. Halaman **Rencana Entry** menampilkan kandidat arah, area, entry, SL, TP, dan RR selama data valid, termasuk ketika Prediction belum memvalidasi sinyal. Halaman Prediction tetap menjelaskan alasan validasi belum terpenuhi. Pergantian mode biasanya muncul pada pembaruan berikutnya dalam beberapa detik.

Fallback scalping M5 dari versi sebelumnya dinonaktifkan pada overlay karena permintaan analisis tanpa M5. [Backtest proxy sebelumnya](docs/SCALPING_BACKTEST.md) juga menunjukkan hasil negatif setelah biaya simulasi.

Backtest proxy mode Scalping M15/M30 yang baru juga negatif: 144 trade, return simulasi −24,85% setelah biaya. Mode ini diberi label riset dan belum tervalidasi untuk entry uang nyata.

Backtest aturan empat timeframe tanpa M5 pada proxy BTCUSDT menghasilkan 61 setup dan 5 trade pada bagian evaluasi, dengan return simulasi +1,13%. Sampelnya terlalu kecil untuk menyimpulkan keunggulan strategi, dan belum memakai harga broker MT5.

Pembacaan Bid/Ask langsung dari layar MT5 HP belum terpasang. Akibatnya angka dan level dari data publik belum tersinkron persis dengan broker. Overlay tidak menawarkan pengisian draft MT5 untuk rencana dari feed publik.

Ketuk panel **Prediction** atau **Rencana Entry** tidak mengisi draft MT5 selama sumbernya publik. Periksa harga, spread, simbol, serta level di MT5 sendiri sebelum membuat keputusan entry.

Kedua panel menampilkan **Skor setup 0–100** untuk sinyal aktif. Skor merangkum MTF, spread, regime, berita, dan RR; skor ini **bukan probabilitas TP**. Saat TUNGGU, skor ditampilkan sebagai “—”. Hasil historis broker masih terlalu sedikit untuk mengkalibrasi peluang profit yang dapat dipercaya.

Di tab **Trade** MT5 Android, ketuk baris posisi BTCUSD/XAUUSD yang sudah terbuka untuk melihat detailnya. Bila entry, harga sekarang, SL, dan TP terbaca jelas oleh layanan aksesibilitas, overlay menampilkan **estimasi dasar TP sebelum SL** selama 20 detik. Angka memakai model gerak acak tanpa tren atau batas waktu, dihitung dari jarak harga saat ini ke SL dan TP. Ini bukan probabilitas empiris atau prediksi yang terkalibrasi untuk broker. Jika detail posisi tidak terbaca atau SL/TP tidak lengkap, aplikasi tidak menampilkan angka. Fitur ini belum diuji pada MT5 di perangkat nyata; jangan gunakan angkanya sebagai satu-satunya dasar keputusan posisi.

Bagian di bawah adalah dokumentasi jalur replay/paper dan backend lama.

Flutter application for Android and iPhone. Replay and paper trades run on the phone. The Android MT5 advice overlay uses a public read-only feed. **The app does not place MetaTrader orders.**

## Run

```bash
flutter run -d <android-device-id>
```

Or copy [the release APK](build/app/outputs/flutter-apk/app-release.apk) to the phone and install it there; USB debugging is not required. This local release build uses the project's debug signing key for sideloading. Open the app and select:

- `replay` for offline simulated BTCUSD or XAUUSD candles.
- `paper_live` for public BTCUSDT spot candles fetched directly over HTTPS by the phone. This mode is available for BTCUSD only; broker BTCUSD prices may differ.

Tap **Mulai**. The chart, local model signal, paper balance, risk controls, and trade history update in the app. No computer backend is needed for the current modes. `paper_live` saves account state, open positions, and a CSV journal in the app's private documents directory. The app must remain active to monitor paper stops; after restart, starting `paper_live` syncs the available missed candles. `replay` remains a fresh synthetic session.

## Arsip: model feed desktop lama

The old desktop `/market` and `/analysis` endpoints remain in the repository for legacy research. The current overlay calls neither endpoint.

## MetaTrader 5

This mobile build does not send orders. The [official MT5 Python integration](https://www.mql5.com/en/docs/python_metatrader5/mt5initialize_py) connects to a MetaTrader desktop terminal. The separate market feed exposes data only. The prior order-capable Python backend is retained as legacy code and is not used by this advice flow.

The [historical BTCUSDT report](docs/btcusdt-backtest-2026-10-to-11.json) produced no qualifying signals or trades. Replay is synthetic, and neither mode demonstrates profitability.

## Check

```bash
flutter analyze
flutter test
flutter build apk --debug
```
