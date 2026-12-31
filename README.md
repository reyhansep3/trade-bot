# Trading Bot

## Arsitektur: cara kerja bot

![Diagram arsitektur Trading Bot](docs/architecture.png)

Bot ini **hanya memberi saran**. Ia mengambil data pasar publik, menganalisisnya di HP, lalu menampilkan hasilnya di panel mengambang. Ia tidak terhubung ke akun MT5 dan tidak mengirim order; entry, SL, dan TP tetap diketik sendiri.

Jalur utama (mode **Overlay MT5**) berjalan dari kiri ke kanan pada diagram:

1. **Data publik dari internet.** Semua lewat HTTPS tanpa login atau token.
   - Harga Bid/Ask dari `biquote.io`, diambil tiap 5 detik.
   - Histori candle tertutup M15, M30, H1, dan H4 dari `biquote.io`, diambil ulang tiap 5 menit.
   - Berita pasar dan kalender USD dari `biquote.io`, ditambah RSS CoinDesk untuk BTC.

2. **Mesin analisis (Dart, berjalan di latar belakang).** `lib/background_monitor.dart` berputar tiap 5 detik untuk BTCUSD dan XAUUSD.
   - **Data pasar** (`public_feed.dart`, `live_candle_sync.dart`): mengambil dan memvalidasi harga dan candle, lalu menyusun candle yang masih berjalan dari Bid yang teramati.
   - **Analisis berita** (`news_analysis.dart`): menilai judul berita menjadi bias −1 sampai +1. Event USD berdampak tinggi membuat jendela larangan entry.
   - **Prediksi** (`prediction.dart`), lima langkah berurutan:
     1. Periksa data: harga masih segar, pasar buka, minimal 40 candle tertutup per timeframe.
     2. Tren per timeframe: EMA 9 terhadap EMA 21, dengan bobot M15 ×1, M30 ×1, H1 ×2, H4 ×3. Mode Scalping hanya memakai M15 dan M30.
     3. Regime pasar: trending, ranging, atau volatile, dari ATR H1 dan H4.
     4. Level entry/SL/TP: perencana struktur lebih dulu (`structure_plan.dart`, `price_action.dart`). Bila ditolak, dipakai rencana cadangan pullback ATR/EMA.
     5. Filter pengaman: blackout berita, sesi trading, berita berlawanan, regime, spread, dan konfirmasi pullback M15.

     Hasilnya **BUY/SELL** bila semua filter lolos, selain itu **HOLD (TUNGGU)**. Rencana entry, SL, TP, RR, dan skor setup selalu disertakan.
   - **Pelacakan hasil** (`signal_tracker.dart`): mengikuti setiap sinyal dan rencana sampai harga menyentuh TP atau SL, lalu mencatat hasilnya dalam R di HP.
   - **Pengaturan** (`advice_config.dart`): semua ambang dan saklar fitur ada di satu file.

3. **Sisi Android (Kotlin).**
   - `SignalService.kt` adalah foreground service dengan notifikasi tetap. Ia menjalankan mesin Dart, menerima setiap harga dan sinyal, menyusun teksnya, dan menyimpan pilihan Reguler/Scalping.
   - `OverlayController.kt` menggambar panel mengambang dengan izin biasa "Tampilkan di atas aplikasi lain". Halamannya: Prediction, Entry, Setup Terbaik, Berita, dan tersembunyi.

4. **Kamu.** Baca saran di panel yang mengambang di atas chart MT5, lalu ketik entry, SL, dan TP sendiri. Bot tidak membaca layar, akun, atau posisi MT5, dan tidak bisa mengetuk atau mengetik di dalamnya.

Baris bawah diagram adalah layar aplikasi (`lib/main.dart`), tempat memilih salah satu dari tiga mode:

| Mode | Sumber data | Fungsi |
| --- | --- | --- |
| **Overlay MT5** | Feed publik `biquote.io` | Jalur utama di atas. Tombol Mulai/Berhenti memeriksa izin overlay lalu menyalakan atau mematikan service lewat `overlay_bridge.dart` dan `MainActivity.kt`. |
| **Simulasi langsung** (`paper_live`) | Candle spot BTCUSDT Binance, tiap 1 menit | Latihan trade BTCUSD tanpa uang nyata: `mobile_engine.dart` memberi sinyal, `managed_paper.dart` mengatur ukuran posisi dan batas rugi, `paper_store.dart` menyimpan hasilnya di HP. |
| **Putar ulang** (`replay`) | Candle buatan | Demo saja. Hasilnya bukan performa pasar. |

`lib/broker_advice.dart` dan `lib/realtime_advice.dart` tidak dipakai aplikasi; hanya tes yang merujuknya.

## Android overlay saat ini

> **Perubahan 27 Desember 2026:** overlay tidak lagi memakai layanan aksesibilitas. Panel sekarang digambar dengan izin biasa **"Tampilkan di atas aplikasi lain"** (SYSTEM_ALERT_WINDOW). Aplikasi tidak lagi membaca layar MT5, tidak mengisi formulir order, dan tidak membaca posisi terbuka. Perubahan ini menghilangkan perilaku yang membuat Google Play Protect menandai aplikasi sebagai berbahaya. Lihat [`docs/SAFE_APP.md`](docs/SAFE_APP.md).

APK terbaru: `build/app/outputs/flutter-apk/app-release.apk`. Pasang pada Android, buka Trading Bot, pilih `mt5_overlay`, lalu tekan **Mulai**. Izinkan **"Tampilkan di atas aplikasi lain"** untuk Trading Bot saat diminta, kembali ke aplikasi, dan tekan **Mulai** lagi. Panel saran mengambang akan muncul. Buka MT5 di sampingnya dan cocokkan secara manual.

Panel mempunyai empat halaman berukuran sama: **Prediction**, **Entry**, **Setup Terbaik**, dan **Berita**. **Entry** selalu menampilkan entry/SL/TP selama harga dan candle valid (zona swing bila ada, kalau tidak rencana cadangan pullback ATR/EMA). Statusnya **⏳ SKENARIO** beserta syarat yang belum terpenuhi, dan berubah menjadi **✅ AKTIF** hanya ketika semua syarat ketat terpenuhi (struktur, filter, dan pantulan candle M15). **Setup Terbaik** membaca H1/H4: arah tren besar dan area entry dengan konfluensi terbanyak (S/R, Fibonacci, EMA H4, high/low kemarin, angka bulat), dengan TP1/TP2 yang lebih jauh; belum di-backtest. Ketuk **⟳ Refresh** untuk mengambil ulang data sekarang. Geser panel ke kiri atau kanan untuk berpindah halaman; halaman kelima mengecilkan panel menjadi **Saran tersembunyi**. **Ketuk judul panel** untuk berganti simbol BTCUSD/XAUUSD (aplikasi tidak bisa membaca simbol chart MT5, jadi kamu pilih sendiri). Seret panel untuk memindahkannya. Pilihan halaman dan simbol tersimpan di perangkat.

Di Android, layar awal langsung memilih **MT5 Overlay** dan menampilkan tombol **Mulai** berukuran besar. **Paper Live** dan **Replay** tetap dapat dipilih dari kartu mode. Grafik dan statistik paper ditampilkan untuk dua mode tersebut. Pratinjau layar awal: [`docs/android-home.png`](docs/android-home.png).

Overlay memakai harga dan histori publik tanpa akses ke akun MT5. Ia hanya memberi saran; tidak membuka atau mengelola posisi, dan tidak mengisi apa pun di MT5 — kamu mengetik entry/SL/TP sendiri. Angka Bid/Ask diberi label **Publik** karena bisa berbeda dari chart broker. Berita dan event USD ikut memengaruhi filter; saat blackout, Prediction berstatus **PANTAU** dan halaman Entry tetap menampilkan kandidat level. Panel memakai candle tertutup **M15, M30, H1, H4** dan tidak membaca M5. Candle berjalan empat timeframe dihitung dari pembaruan Bid publik sejak pemantauan dimulai; histori tertutup tidak diubah.

Di panel overlay, ketuk baris **Mode: Reguler** untuk beralih ke **Scalping**, atau ketuk lagi untuk kembali. Reguler menilai empat timeframe; Scalping memprioritaskan M15/M30 dan memakai target lebih dekat. Kedua mode tidak membaca M5.

### Level entry/SL/TP

Level dari rencana struktur ditulis ulang pada 27 Desember 2026. Arah ditolak bila struktur H1/H4 (Reguler) atau M15/H1 (Scalping) berlawanan, atau ada breakout gagal yang berlawanan. Entry menunggu di zona support/resistance terdekat (dalam 2 ATR); sinyal aktif setelah candle M15 memantul dari zona, lalu masuk di harga pasar. **SL** di luar seluruh zona ditambah buffer, dibatasi 1,0–2,5 ATR — jika struktur butuh SL lebih lebar, setup dibatalkan. **TP** di zona lawan pertama dengan RR minimal 1:1,5, dibatasi 1:3 (Reguler) atau 1:2,5 (Scalping). Panel menampilkan dasar entry, SL, dan TP.

Konsep price action (swing signifikan, struktur HH/HL, zona S/R, breakout gagal, measured move) ditulis ulang di Dart dari analyzer berbasis aturan [gold-analysis-v4](https://github.com/enhk2728-ui/gold-analysis-v4); bagian LLM-nya tidak dipakai. Metode dan hasil backtest ada di [`docs/STRUCTURE_BACKTEST.md`](docs/STRUCTURE_BACKTEST.md). Ringkas: mode Reguler menghasilkan setup positif pada data proxy tetapi tidak konsisten (BTC held-out rugi), dan mode **Scalping tetap negatif** — mode riset, bukan untuk uang nyata. Data candle dari feed publik, **bukan candle broker MT5**; periksa perbedaan harga sebelum entry.

Setiap sinyal dan rencana yang ditampilkan overlay kini diikuti sampai harga publik menyentuh TP atau SL, dan hasilnya (dalam R) tampil di panel serta di kartu **Rekam jejak saran** pada layar aplikasi. Rencana cadangan ATR/EMA di halaman Entry sudah di-backtest dan **belum menunjukkan keunggulan**; lihat [`docs/ATR_FALLBACK_BACKTEST.md`](docs/ATR_FALLBACK_BACKTEST.md).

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
