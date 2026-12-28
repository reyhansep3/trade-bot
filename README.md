# Trading Bot

## Android overlay saat ini

> **Perubahan 27 Desember 2026:** overlay tidak lagi memakai layanan aksesibilitas. Panel sekarang digambar dengan izin biasa **"Tampilkan di atas aplikasi lain"** (SYSTEM_ALERT_WINDOW). Aplikasi tidak lagi membaca layar MT5, tidak mengisi formulir order, dan tidak membaca posisi terbuka. Perubahan ini menghilangkan perilaku yang membuat Google Play Protect menandai aplikasi sebagai berbahaya. Lihat [`docs/SAFE_APP.md`](docs/SAFE_APP.md).

APK terbaru: `build/app/outputs/flutter-apk/app-release.apk`. Pasang pada Android, buka Trading Bot, pilih `mt5_overlay`, lalu tekan **Mulai**. Izinkan **"Tampilkan di atas aplikasi lain"** untuk Trading Bot saat diminta, kembali ke aplikasi, dan tekan **Mulai** lagi. Panel saran mengambang akan muncul. Buka MT5 di sampingnya dan cocokkan secara manual.

Panel mempunyai empat halaman berukuran sama: **Prediction**, **Rencana Entry**, **Entry Yakin**, dan **Berita**. **Rencana Entry** selalu menampilkan entry/SL/TP selama harga dan candle valid, termasuk saat volatile atau struktur belum mendukung (memakai zona swing bila ada, kalau tidak rencana cadangan pullback ATR/EMA); isinya skenario, bukan sinyal. **Entry Yakin** hanya berstatus AKTIF ketika semua syarat ketat terpenuhi (struktur, filter, dan pantulan candle M15); selain itu ia menampilkan alasan menunggu. Geser panel ke kiri atau kanan untuk berpindah halaman; halaman kelima mengecilkan panel menjadi **Saran tersembunyi**. **Ketuk judul panel** untuk berganti simbol BTCUSD/XAUUSD (aplikasi tidak bisa membaca simbol chart MT5, jadi kamu pilih sendiri). Seret panel untuk memindahkannya. Pilihan halaman dan simbol tersimpan di perangkat.

Di Android, layar awal langsung memilih **MT5 Overlay** dan menampilkan tombol **Mulai** berukuran besar. **Paper Live** dan **Replay** tetap dapat dipilih dari kartu mode. Grafik dan statistik paper ditampilkan untuk dua mode tersebut. Pratinjau layar awal: [`docs/android-home.png`](docs/android-home.png).

Overlay memakai harga dan histori publik tanpa akses ke akun MT5. Ia hanya memberi saran; tidak membuka atau mengelola posisi, dan tidak mengisi apa pun di MT5 — kamu mengetik entry/SL/TP sendiri. Angka Bid/Ask diberi label **Publik** karena bisa berbeda dari chart broker. Berita dan event USD ikut memengaruhi filter; saat blackout, Prediction berstatus **PANTAU** dan Rencana Entry tetap menampilkan kandidat level. Panel memakai candle tertutup **M15, M30, H1, H4** dan tidak membaca M5. Candle berjalan empat timeframe dihitung dari pembaruan Bid publik sejak pemantauan dimulai; histori tertutup tidak diubah.

Di panel overlay, ketuk baris **Mode: Reguler** untuk beralih ke **Scalping**, atau ketuk lagi untuk kembali. Reguler menilai empat timeframe; Scalping memprioritaskan M15/M30 dan memakai target lebih dekat. Kedua mode tidak membaca M5.

### Level entry/SL/TP

Level dari rencana struktur ditulis ulang pada 27 Desember 2026. Arah ditolak bila struktur H1/H4 (Reguler) atau M15/H1 (Scalping) berlawanan, atau ada breakout gagal yang berlawanan. Entry menunggu di zona support/resistance terdekat (dalam 2 ATR); sinyal aktif setelah candle M15 memantul dari zona, lalu masuk di harga pasar. **SL** di luar seluruh zona ditambah buffer, dibatasi 1,0–2,5 ATR — jika struktur butuh SL lebih lebar, setup dibatalkan. **TP** di zona lawan pertama dengan RR minimal 1:1,5, dibatasi 1:3 (Reguler) atau 1:2,5 (Scalping). Panel menampilkan dasar entry, SL, dan TP.

Konsep price action (swing signifikan, struktur HH/HL, zona S/R, breakout gagal, measured move) ditulis ulang di Dart dari analyzer berbasis aturan [gold-analysis-v4](https://github.com/enhk2728-ui/gold-analysis-v4); bagian LLM-nya tidak dipakai. Metode dan hasil backtest ada di [`docs/STRUCTURE_BACKTEST.md`](docs/STRUCTURE_BACKTEST.md). Ringkas: mode Reguler menghasilkan setup positif pada data proxy tetapi tidak konsisten (BTC held-out rugi), dan mode **Scalping tetap negatif** — mode riset, bukan untuk uang nyata. Data candle dari feed publik, **bukan candle broker MT5**; periksa perbedaan harga sebelum entry.

Setiap sinyal dan rencana yang ditampilkan overlay kini diikuti sampai harga publik menyentuh TP atau SL, dan hasilnya (dalam R) tampil di panel serta di kartu **Rekam jejak saran** pada layar aplikasi. Rencana cadangan ATR/EMA di halaman Rencana Entry sudah di-backtest dan **belum menunjukkan keunggulan**; lihat [`docs/ATR_FALLBACK_BACKTEST.md`](docs/ATR_FALLBACK_BACKTEST.md).

Kedua panel menampilkan **Skor setup 0–100** untuk sinyal aktif. Skor merangkum MTF, spread, regime, berita, dan RR; skor ini **bukan probabilitas TP**. Saat TUNGGU, skor ditampilkan sebagai "—".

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
