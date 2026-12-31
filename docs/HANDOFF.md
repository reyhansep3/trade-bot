# Catatan lanjutan — 21 Desember 2026

## Pembaruan 31 Desember 2026 (sore) — Auto Bot (trading otomatis, akun demo)

Pengguna memilih jalur **auto-tap MT5 HP lewat aksesibilitas** (sudah diberi tahu risikonya: Play Protect pernah menandai aplikasi, label MT5 bisa berubah) dan **hanya akun demo**.

- Menu baru **Auto Bot** di layar utama (`mt5_autobot`). Mulai → izin overlay + aksesibilitas "Trading Bot Auto" + dialog risiko → tombol mengambang **▶/■** di atas MT5. Tekan ▶ = mulai, ■ = berhenti (posisi terbuka tetap dijaga SL/TP broker). **Tekan lama ▶** = uji formulir: mengisi order BUY tanpa mengirim, lalu menyimpan rekaman layar MT5 (bisa dilihat/disalin di aplikasi: "Lihat rekaman layar MT5").
- `lib/auto_trader.dart` (`AutoTrader`): keputusan murni Dart, XAUUSD saja, memakai sinyal Scalping (state BUY/SELL). Pengaman: 0.01 lot, 1 posisi, SL wajib 1–6 (≈$1–6), TP maks 1,5R, min 1R, skor setup ≥55, maks 4 trade/hari, stop setelah rugi $10/hari atau 2 rugi beruntun, jeda 30 menit setelah rugi, jam 07–20 UTC hari kerja, tidak ada posisi baru Jumat ≥18 UTC, tidak saat blackout berita. Tutup lebih awal: 90 menit, sinyal berlawanan, blackout, profit ≥0,7R balik ke ≤0,1R. Order yang tidak dikonfirmasi 60 detik atau gagal → bot berhenti (⛔) sampai ▶ ditekan lagi. Hasil P/L = **estimasi harga publik**, bukan P/L broker. Status di `auto_trader.json`. Tes: `test/auto_trader_test.dart` (9 tes).
- `MT5AutoTradeService.kt`: AccessibilityService terbatas `net.metaquotes.metatrader5`. Buka order: New order → cek simbol XAUUSD & Market Execution → baca bid/ask broker dari formulir (harus tepat 2 angka dekat harga publik, spread ≤0,8) → isi volume, SL, TP dari harga broker dan **baca kembali** → tekan Buy/Sell by Market → tunggu teks sukses/gagal. Tutup: tab Trade → tepat satu baris "XAUUSD… buy/sell 0.01" → tekan lama → Close position → Close with…. Cek demo setiap ▶: teks layar harus memuat Trial/Demo dan tidak memuat Real; akun real terlihat saat berjalan → bot berhenti.
- `AutoBot.kt` (state bersama), `BotButtonController.kt` (tombol ▶/■), `SignalService.kt` (mode bot: tanpa panel saran, scalping dipaksa), `MainActivity.kt` (izin aksesibilitas, ringkasan bot, rekaman layar).
- **BELUM DIUJI DI HP.** Label/regex MT5 (New order, Buy by Market, Stop Loss, Close position, dll.) masih tebakan dan belum dipetakan pada MT5 nyata. Langkah berikutnya: pasang APK, jalankan uji formulir (tekan lama ▶) di chart XAUUSD akun demo, salin rekaman layar, perbaiki pola label dari rekaman itu, baru uji order demo sungguhan. Strategi scalping tetap tanpa keunggulan terbukti.
- `flutter analyze` bersih, 78 tes lulus, APK release ter-build.

## Ringkasan sesi 31 Desember 2026 — baca ini dulu

Rincian per fitur ada di bagian bertanggal 31 Desember di bawah.

**Yang dikerjakan**
1. **Tombol ⟳ Refresh** di atas judul panel overlay. Tombol ini membuang cache candle dan berita, lalu langsung menghitung ulang (jeda 5 detik antar ketukan).
2. **Skor rencana 0–100** di halaman Entry (kualitas rencana, bukan peluang TP).
3. **Halaman Setup Terbaik** (`lib/best_setup.dart`): arah tren besar H1/H4 dan area entry dengan konfluensi terbanyak (S/R, Fibonacci, EMA H4, high/low kemarin, angka bulat), dengan SL dan TP1/TP2.
4. **Rencana Entry + Entry Yakin digabung** menjadi satu halaman **Entry** (✅ AKTIF / ⏳ SKENARIO + "Syarat yakin"). Urutan halaman overlay sekarang: Prediction → Entry → Setup Terbaik → Berita → tersembunyi.
5. **Backtest Setup Terbaik**: data pendek (±41 hari) hanya 4–14 trade, belum bisa disimpulkan. Data panjang (±2,5 tahun H1, BTCUSDT dan PAXGUSDT) **tidak menunjukkan keunggulan**. Filter tren searah ≥ 0,4 bagus di data pengembangan tetapi gagal di data uji 2026 (emas −13,4R, BTC +2,6R), sehingga tidak dipasang.

**Status**
- `flutter analyze` bersih, 69 tes lulus, APK release ter-build di `build/app/outputs/flutter-apk/app-release.apk`.
- **Belum diuji di HP**: tombol Refresh, halaman Entry gabungan, dan Setup Terbaik belum pernah dilihat di perangkat (tidak ada HP terhubung, `adb` tidak terpasang di Mac ini).
- **Belum di-commit.** Nama commit yang disiapkan: `feat : add best setup page with long backtest, merge entry pages, add overlay refresh and plan score`.
- Data uji 2026 untuk Setup Terbaik **sudah terpakai**. Jangan dipakai lagi untuk menyetel aturan.

**Langkah berikutnya yang diusulkan (belum disetujui pengguna)**
- Uji APK di HP: tombol Refresh, halaman Entry, teks Setup Terbaik (panel maksimal 20 baris; cek apakah terpotong).
- Tambahkan Setup Terbaik ke `signal_tracker.dart` supaya rekam jejaknya tercatat ke depan. Ini satu-satunya uji jujur yang tersisa.
- Permintaan bot otomatis (Start/Stop, order MT5) masih belum dikerjakan; lihat bagian di bawah.

## Pembaruan 31 Desember 2026 — backtest Setup Terbaik data panjang

Data H1 ±2,5 tahun (BTCUSDT, PAXGUSDT sebagai proxy emas) diambil dari `data-api.binance.vision` ke `backend/data/*_1h_long.csv` (tidak masuk git; api.binance.com tertolak dari jaringan ini). `tool/best_setup_long_backtest_test.dart` memakai 60% awal sebagai data pengembangan dan 40% akhir (2026) sebagai data uji. Filter "tren searah ≥ 0,4" tampak bagus di data pengembangan (+22R emas, +32R BTC) tetapi **gagal di data uji** (emas −13,4R, BTC +2,6R). **Tidak ada keunggulan**; filter tidak dipasang. `BestSetupAnalyzer` kini punya parameter opsional (`trendThreshold`, `maxDistanceAtrH4`, `minConfluence`, `stopBufferAtrH4`, `minRiskAtrH4`, `extension`); nilai bawaannya sama dengan perilaku sebelumnya. Label panel: "Backtest 2,5 th: belum ada keunggulan". Data uji 2026 sudah terpakai: jangan dipakai lagi untuk menyetel aturan. Rincian di [`BEST_SETUP_BACKTEST.md`](BEST_SETUP_BACKTEST.md).

## Pembaruan 31 Desember 2026 — backtest Setup Terbaik

`tool/best_setup_backtest_test.dart`, hasil di [`BEST_SETUP_BACKTEST.md`](BEST_SETUP_BACKTEST.md). Ringkas: **belum bisa disimpulkan**, karena hanya 4–14 trade per kombinasi dalam ±41 hari data proxy. Lebih dari 94% waktu status MENUNGGU. TP1 cenderung lebih baik daripada TP2. Skor ≥80 tidak lebih baik daripada skor <80. Panel kini berlabel "Backtest: sampel kecil, belum terbukti". Perlu histori H1/H4 yang jauh lebih panjang.

## Pembaruan 31 Desember 2026 — Rencana Entry + Entry Yakin digabung

Overlay kini punya empat halaman isi: Prediction, **Entry**, Setup Terbaik, Berita (halaman kelima = tersembunyi). Halaman Entry menampilkan teks Entry Yakin lama (✅ AKTIF) ketika state BUY/SELL; selain itu ia menampilkan skenario Rencana Entry dengan label ⏳ SKENARIO, baris "Syarat yakin: …" (`plan_reason`, atau `detail` bila kosong), serta kedua baris rekam jejak (rencana dan sinyal). Hanya `SignalService.kt` dan `OverlayController.kt` yang berubah; Dart, kunci payload, dan pelacakan tidak berubah.

## Pembaruan 31 Desember 2026 — halaman Setup Terbaik

Halaman **Setup Terbaik** ditambahkan ke overlay (sesudah halaman Entry). `lib/best_setup.dart` (`BestSetupAnalyzer`) berdiri sendiri dan tidak mengubah `prediction.dart`, sehingga backtest lama tidak terpengaruh. Analisisnya memakai H1/H4 dan sama untuk mode Reguler maupun Scalping.

- **Arah besar**: struktur swing H4 (bobot 3) dan H1 (1,5), susunan EMA21/50 H4 (2) dan H1 (1), momentum 20 candle H4 (1), serta bias berita (0,5). Skor ≥ +0,2 berarti BULLISH, ≤ −0,2 BEARISH, selebihnya SIDEWAYS. Saat SIDEWAYS, sisi dengan konfluensi lebih tinggi yang dipilih.
- **Area**: kandidat level berupa zona S/R H1/H4 (bobot naik sesuai jumlah sentuhan, H4, dan flip R↔S), Fibonacci 38,2/50/61,8/70,5/78,6% dari leg impuls H4 terakhir, EMA50/21 H4, high/low hari sebelumnya, dan angka bulat (BTC 1000, XAU 25). Level dalam jendela max(0,6 ATR H1, 0,25 ATR H4) digabung; tiap jenis alasan dihitung sekali. Area maksimal 6 ATR H4 dari harga dan tidak melewati titik awal leg Fibonacci. Skor konfluensi minimal 2.
- **SL** 0,3 ATR H4 di luar area (di luar swing terdekat bila ada), risiko minimal 1 ATR H4. **TP1** = ujung leg H4 (retest) atau S/R terdekat; **TP2** = ekstensi Fibonacci 127,2% atau S/R sebelum ekstensi tersebut.
- **Status**: MENUNGGU (jarak dalam ATR H1), DI AREA, TERKONFIRMASI (candle H1 terakhir memantul dari area), atau INVALID (candle H1 tutup melewati SL).
- Sisi SELL dihitung sebagai BUY pada grafik yang dicerminkan, jadi kedua sisi memakai satu jalur kode.

Contoh data live 31 Des: BTCUSD BULLISH, BUY di 48.567–49.252 (Support H4 2× + Fib 50% + EMA50/21 H4 + angka bulat), RR TP2 1:5,0. XAUUSD BEARISH, SELL di 3.568–3.579 (Resistance H4 3× + Fib 61,8% + high kemarin), RR 1:3,2. **Belum di-backtest**: skor hanya mengukur konfluensi, bukan peluang. Tes `test/best_setup_test.dart` (3 tes); total 69 tes lulus, `flutter analyze` bersih, APK debug ter-build; belum diuji di perangkat.

## Pembaruan 31 Desember 2026 — tombol Refresh + skor rencana

**Tombol ⟳ Refresh** di atas judul panel overlay (disembunyikan di halaman tersembunyi). Ketukan memanggil metode `refresh` di channel `trading_bot/background`; `background_monitor.dart` membuang cache candle dan berita (`NewsFeed.invalidate`) lalu langsung menjalankan satu siklus, atau tepat sesudah siklus yang sedang berjalan. Ada jeda 5 detik antar ketukan. Tombol menampilkan "Memuat ulang..." sampai sinyal simbol terpilih tiba, paling lama 20 detik.

**Skor rencana 0–100** (`plan['score']` di `prediction.dart`) tampil di halaman Rencana Entry. Ini skor kualitas, bukan peluang TP. Rencana ATR mendapat bobot sumber rendah karena backtest tidak menunjukkan keunggulan.

`flutter analyze` bersih, 66 tes lulus, APK debug ter-build; **belum diuji di perangkat**.

## Pembaruan 28 Desember 2026 — pelacakan hasil saran + backtest rencana cadangan

**Pelacakan hasil.** `lib/signal_tracker.dart` (baru) mengikuti setiap saran overlay sampai harga publik memutuskannya. Tiga jenis dicatat terpisah per simbol dan mode: `SIGNAL` (BUY/SELL aktif), `PLAN_STRUCTURE`, dan `PLAN_ATR` (skenario halaman Rencana Entry). Satu saran per simbol/mode/jenis diikuti sekaligus, jadi sinyal yang bertahan di layar dihitung sekali. Aturan sama dengan backtest: buy terisi di ask dan ditutup di bid, rencana limit kedaluwarsa setelah 15 menit bila tidak tersentuh (dihitung "tidak terisi"), posisi ditutup di harga pasar setelah 72 jam (`TIMEOUT`). Hasil dalam R. Bila kutipan terputus lebih dari 5 menit (mis. overlay dimatikan), saran dikejar memakai candle M15 tertutup dengan SL didahulukan; bila histori M15 tidak menjangkau, hasilnya `UNKNOWN` dan tidak masuk statistik. `lib/background_monitor.dart` memanggilnya tiap siklus dan menyimpan ke `signal_tracker.json` + jurnal `signal_outcomes.csv` (folder dokumen aplikasi). Ringkasan satu baris tampil di halaman Rencana Entry dan Entry Yakin (`SignalService.kt`), dan kartu **Rekam jejak saran** di layar aplikasi (`main.dart`). Parameter `track*` di `advice_config.dart`. Batasan: harga dicek tiap 5 detik sehingga sumbu singkat di antaranya bisa terlewat; harga publik bukan harga broker; pelacakan hanya berjalan saat overlay aktif. `flutter analyze` bersih, 66 tes lulus, APK debug ter-build; **belum diuji di perangkat**.

**Backtest rencana cadangan ATR.** `tool/atr_fallback_backtest_test.dart` (baru), hasil di [`ATR_FALLBACK_BACKTEST.md`](ATR_FALLBACK_BACKTEST.md). Ringkas: tidak ada bukti keunggulan. Reguler hanya 12–14 trade per pasar dengan SL ~5–6× ATR H1 dan hasil negatif; Scalping emas +21,6R/376 trade (tidak signifikan), Scalping BTC −42,3R/516 trade. Perilaku aplikasi tidak diubah; rencana cadangan tetap berlabel skenario.

## Pembaruan 27 Desember 2026 — Rencana Entry selalu ada + halaman Entry Yakin

Overlay kini punya empat halaman isi: Prediction, **Rencana Entry**, **Entry Yakin**, Berita (halaman kelima = tersembunyi). `PredictionAdvisor.evaluate` menambah kunci `plan`: level struktur bila perencana memberi level (`plan_source: STRUCTURE`), kalau tidak rencana cadangan pullback ATR/EMA (`plan_source: ATR`, `plan_note` = alasan struktur menolak). `plan` terisi selama kutipan dan candle valid, termasuk regime volatile, blackout, dan pasar datar (arah cadangan: harga terhadap EMA21 H1). Halaman Rencana Entry membaca `plan` dan selalu berlabel skenario. Halaman Entry Yakin memuat perilaku Rencana Entry yang lama (level struktur ketat; AKTIF hanya saat state BUY/SELL). Kunci lama (`entry`, `sl`, `tp`, `plan_reason`, `state`) tidak berubah, jadi backtest tidak terpengaruh. Rencana cadangan ATR **belum di-backtest**. `flutter analyze` dan 54 tes lulus; tampilan belum diuji di perangkat.

## Pembaruan 27 Desember 2026 — aplikasi aman (tanpa aksesibilitas)

Layanan aksesibilitas dihapus sepenuhnya karena membuat Google Play Protect menandai aplikasi sebagai berbahaya (baca layar + ketuk aplikasi lain + overlay = profil spyware). Overlay sekarang memakai izin biasa "Tampilkan di atas aplikasi lain" (`SYSTEM_ALERT_WINDOW`) lewat `OverlayController.kt` yang dimiliki `SignalService`. Tidak ada lagi pembacaan layar MT5, pembacaan posisi, atau isi-otomatis order; simbol dipilih pengguna dengan mengetuk judul panel. `usesCleartextTraffic` dimatikan. Dihapus: `OverlayAccessibilityService.kt`, `PositionTpEstimate.kt`, `res/xml/trading_bot_accessibility.xml`. Detail di [`SAFE_APP.md`](SAFE_APP.md). `flutter analyze`, 53 tes Flutter, dan build APK debug + release lulus setelah perubahan.

## Pembaruan 27 Desember 2026 — rencana struktur

Perencana entry/SL/TP overlay ditulis ulang memakai swing signifikan, struktur HH/HL, zona support/resistance, dan breakout gagal; sinyal aktif setelah candle M15 memantul dari zona. SL dibatasi 1,0–2,5 ATR dan TP di zona lawan pertama dengan RR 1:1,5 sampai 1:3. Backtest proxy: Reguler 59 trade, +9,8R total tetapi BTC held-out −8,7R; Scalping tetap negatif (−34,7R pada 210 trade). Rincian aturan, metode, dan hasil ada di [`STRUCTURE_BACKTEST.md`](STRUCTURE_BACKTEST.md). APK belum dibangun ulang setelah perubahan ini.

## Permintaan bot otomatis — status terbaru

Pengguna meminta bot scalping yang membuka posisi beserta SL/TP secara otomatis, menutup posisi lebih awal ketika arah berbalik dan posisi berisiko rugi, lalu mencari setup berikutnya. Pengguna juga meminta tombol **Start/Stop** di overlay menggantikan kotak informasi; **Stop** harus menghentikan bot. Ini **belum diimplementasikan**. APK dan overlay saat ini tetap hanya memberi saran, memakai harga publik, dan tidak mengirim atau menutup order MT5.

Sudah dijelaskan kepada pengguna bahwa EA tidak berjalan di MT5 Android. Jalur yang dibahas ialah memasang MT5 desktop pada laptop, login ke akun Exness **bertipe MT5** yang sama dengan di HP, lalu menjalankan bot di terminal desktop dan menghubungkan kontrol Start/Stop dari overlay HP. Aplikasi Exness desktop tidak wajib untuk menjalankan EA. Memasang MT5 desktop saja belum membuat tombol overlay terhubung; mekanisme komunikasi laptop–HP, autentikasi, sumber quote broker, dan eksekusi order masih harus dibangun. Alternatif API resmi Exness juga perlu dievaluasi bila pengguna memilihnya. Referensi: [panduan MT5 desktop Exness](https://get.exness.help/hc/en-us/articles/360011514572-MT5-Trading-guide-Desktop), [dukungan EA Exness](https://get.exness.help/hc/en-us/articles/360019530859-Using-Expert-Advisors-EA), [Exness API](https://get.exness.help/hc/en-us/articles/27866287512476-Exness-API).

Sebelum order riil, implementasi perlu diuji pada akun demo dengan spesifikasi simbol broker (spread, minimum stop, lot minimum), biaya, slippage, eksekusi SL/TP, serta perilaku Stop ketika posisi masih terbuka. SL tipis tidak menjamin rugi kecil; backtest proxy Scalping M15/M30 yang sudah ada masih negatif (−24,85% pada 144 trade). Belum ada persetujuan desain rinci maupun koneksi MT5 desktop pengguna, dan belum ada tes order pada akun broker.

## Pembaruan terbaru

Kolom alamat dan token feed sudah dihapus. Overlay dapat dimulai langsung dengan data publik M15/M30/H1/H4 tanpa M5. Bid/Ask di panel berlabel Publik, sehingga tidak diklaim sama dengan quote broker MT5. Draft MT5 dinonaktifkan untuk rencana dari feed publik. Candle berjalan dihitung dari Bid publik yang teramati; histori candle tertutup tetap utuh. Pembacaan angka dari layar MT5 HP masih menunggu contoh screenshot dan pengujian pada perangkat.

Panel overlay kini memiliki pilihan langsung Reguler/Scalping. Rencana Entry menampilkan kandidat level saat data valid meski Prediction belum memvalidasi sinyal. Scalping memakai M15/M30 dan target lebih dekat, tanpa M5. Backtest BTCUSDT proxy untuk Scalping M15/M30: 1.835 setup, 144 trade, return simulasi −24,85%, PF 0,640. Mode ditandai riset; belum ada uji pada broker MT5 pengguna.

## Riwayat 21 Desember 2026

Versi sementara pernah membutuhkan feed dari terminal MT5 desktop/VPS yang login ke akun broker yang sama dengan MT5 HP. Endpoint `/analysis` mengirim Bid/Ask broker dan candle tertutup M15/M30/H1/H4; `/stream` memperbarui Bid/Ask saat tick berubah. Jalur tersebut tidak lagi dipakai overlay. `flutter test`, `flutter analyze`, delapan tes Python backend, build APK debug dan release lulus pada versi sementara itu.

Sinkronisasi candle berjalan dari rangkaian Bid untuk M15/M30/H1/H4 sudah ditambahkan di `lib/live_candle_sync.dart`. Hasilnya hanya OHLC yang teramati sejak sinkronisasi dimulai; histori candle tertutup tetap utuh. Pembacaan Bid/Ask langsung dari tampilan MT5 HP masih memerlukan contoh layar untuk menentukan elemen yang dapat dibaca secara andal. Sumber saat ini ialah quote publik.

Baca [`../NOTES.md`](../NOTES.md) untuk fitur, file yang berubah, konfigurasi, hasil tes, backtest proxy, dan batasan validasi terbaru. Baca [`../README.md`](../README.md) untuk cara memakai APK.

## Kondisi terakhir

*Diperbarui 31 Desember 2026.*

- APK Android terbaru: `build/app/outputs/flutter-apk/app-release.apk`. Logo dari pengguna sudah menjadi launcher icon Android/iOS dan tampil di header aplikasi.
- Home Android langsung memilih MT5 Overlay dan menampilkan tombol **Mulai** besar. Mode paper/replay tetap tersedia. Pratinjau ada di `docs/android-home.png`.
- Overlay memakai izin "Tampilkan di atas aplikasi lain" (tanpa aksesibilitas, lihat [`SAFE_APP.md`](SAFE_APP.md)). Halamannya **Prediction**, **Entry**, **Setup Terbaik**, **Berita**, dan **Saran tersembunyi**. Geser kiri/kanan untuk berpindah, ketuk judul untuk berganti BTCUSD/XAUUSD, ketuk baris mode untuk Reguler/Scalping, dan ketuk **⟳ Refresh** untuk mengambil ulang data.
- Halaman Entry selalu menampilkan area entry, SL, TP, dan RR selama data valid. Statusnya ⏳ SKENARIO, dan menjadi ✅ AKTIF hanya bila semua syarat ketat terpenuhi. Berita memengaruhi filter dan buffer level; blackout event USD menahan entry.
- Belum ada strategi yang terbukti menguntungkan. Backtest struktur Scalping negatif, rencana cadangan ATR tanpa keunggulan, Setup Terbaik tanpa keunggulan pada 2,5 tahun data. Harga feed publik dapat berbeda dari broker.
- Overlay terbaru belum diuji secara visual di atas MT5 nyata.

## Cara mencoba

Pasang APK, buka Trading Bot, pilih `mt5_overlay`, tekan **Mulai**, izinkan "Tampilkan di atas aplikasi lain" bila diminta, lalu buka MT5. Ketuk judul panel untuk memilih simbol yang sama dengan chart, lalu geser panel untuk membaca halamannya atau menyembunyikannya. Aplikasi hanya memberi saran dan tidak mengirim order ke MT5.

## Progres 20 Desember 2026

- Menjelaskan kepada pengguna: **Prediction** menilai arah, keselarasan MTF, regime, dan kelayakan setup; **Rencana Entry** menampilkan area entry, SL, TP, dan RR. Jika Prediction menunjukkan TUNGGU, level di Rencana Entry hanya skenario, bukan sinyal aktif.
- ~~Ketukan pada kotak Prediction/Rencana Entry mengisi draft order MT5.~~ **Dihapus 27 Desember 2026** bersama layanan aksesibilitas (lihat [`SAFE_APP.md`](SAFE_APP.md)); ketukan tidak lagi mengisi apa pun di MT5.
- Kedua kotak kini menampilkan Skor setup 0–100 untuk sinyal aktif dan “—” saat TUNGGU. Skor berasal dari MTF, spread, regime, berita, dan RR; ini indikator kualitas setup, bukan probabilitas TP terkalibrasi. `flutter analyze`, seluruh `flutter test`, dan APK release lulus setelah perubahan ini.
- Ketukan pada baris posisi terbuka BTCUSD/XAUUSD di tab Trade MT5 kini dicoba ditangkap oleh AccessibilityService. Jika detail posisi yang dipilih dapat dibaca secara unik (simbol, BUY/SELL, entry, harga sekarang, SL, TP), overlay menampilkan estimasi dasar TP sebelum SL dari jarak dua batas selama 20 detik. Ini model gerak acak tanpa tren dan tanpa batas waktu, bukan probabilitas empiris atau prediksi terkalibrasi. Posisi ambigu, tanpa SL/TP, atau data tidak lengkap tidak diberi angka. Implementasi masih perlu dipetakan dan diuji pada MT5 nyata.
- Strategi overlay ditambah konfirmasi pullback candle M15 tertutup setelah tren H1/H4 dan sinyal dasar M5/H1 searah. Tanpa sentuhan area dan penutupan candle searah, status TUNGGU meski level rencana tetap tampil. Backtest BTCUSDT proxy out-of-sample: 55 setup, 5 trade, win rate 40%, PF 1,415; hasil trade sama dengan aturan sebelumnya (92 setup). Belum ada bukti profitabilitas broker.
- Dokumentasi resmi MT5 Android menjelaskan pengisian order dan SL/TP di dalam MT5, tetapi belum ditemukan antarmuka resmi untuk aplikasi lain mengisi formulir tersebut. Referensi: https://www.metatrader5.com/en/mobile-trading/android/help/trade/pending_place dan https://www.metatrader5.com/en/mobile-trading/android/help/chart . Opsi teknis yang perlu diuji ialah otomasi layar melalui AccessibilityService yang sudah dipakai overlay. Jangan mengirim order otomatis; tombol akhir harus tetap ditekan pengguna.
- `adb devices -l` pada 20 Desember tidak menunjukkan perangkat terhubung. Build debug setelah fitur draft lulus, tetapi pengisian belum teruji pada MT5 nyata. Langkah berikutnya: uji di HP Android dengan MT5 login ke **akun demo** lewat USB, petakan elemen formulir bila belum terdeteksi, dan pastikan simbol/harga broker cocok. Sebelum order dikirim, MT5 memakai formulir order baru; **Modify** berlaku untuk posisi atau pending order yang sudah ada.
