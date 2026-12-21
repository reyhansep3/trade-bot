# Catatan lanjutan — 20 Desember 2026

## Pembaruan terbaru

Kolom alamat dan token feed sudah dihapus. Overlay dapat dimulai langsung dengan data publik M15/M30/H1/H4 tanpa M5. Bid/Ask di panel berlabel Publik, sehingga tidak diklaim sama dengan quote broker MT5. Draft MT5 dinonaktifkan untuk rencana dari feed publik. Candle berjalan dihitung dari Bid publik yang teramati; histori candle tertutup tetap utuh. Pembacaan angka dari layar MT5 HP masih menunggu contoh screenshot dan pengujian pada perangkat.

Panel overlay kini memiliki pilihan langsung Reguler/Scalping. Rencana Entry menampilkan kandidat level saat data valid meski Prediction belum memvalidasi sinyal. Scalping memakai M15/M30 dan target lebih dekat, tanpa M5. Backtest BTCUSDT proxy untuk Scalping M15/M30: 1.835 setup, 144 trade, return simulasi −24,85%, PF 0,640. Mode ditandai riset; belum ada uji pada broker MT5 pengguna.

## Riwayat 21 Desember 2026

Versi sementara pernah membutuhkan feed dari terminal MT5 desktop/VPS yang login ke akun broker yang sama dengan MT5 HP. Endpoint `/analysis` mengirim Bid/Ask broker dan candle tertutup M15/M30/H1/H4; `/stream` memperbarui Bid/Ask saat tick berubah. Jalur tersebut tidak lagi dipakai overlay. `flutter test`, `flutter analyze`, delapan tes Python backend, build APK debug dan release lulus pada versi sementara itu.

Sinkronisasi candle berjalan dari rangkaian Bid untuk M15/M30/H1/H4 sudah ditambahkan di `lib/live_candle_sync.dart`. Hasilnya hanya OHLC yang teramati sejak sinkronisasi dimulai; histori candle tertutup tetap utuh. Pembacaan Bid/Ask langsung dari tampilan MT5 HP masih memerlukan contoh layar untuk menentukan elemen yang dapat dibaca secara andal. Sumber saat ini ialah quote publik.

Baca [`../NOTES.md`](../NOTES.md) untuk fitur, file yang berubah, konfigurasi, hasil tes, backtest proxy, dan batasan validasi terbaru. Baca [`../README.md`](../README.md) untuk cara memakai APK.

## Kondisi terakhir

- APK Android terbaru: `build/app/outputs/flutter-apk/app-release.apk`. Logo dari pengguna sudah menjadi launcher icon Android/iOS dan tampil di header aplikasi.
- Home Android langsung memilih MT5 Overlay dan menampilkan tombol **Mulai** besar. Mode paper/replay tetap tersedia. Tampilan terbaru diperiksa di emulator; pratinjau ada di `docs/android-home.png`.
- Overlay MT5 memiliki halaman sama lebar **Prediction**, **Rencana Entry**, dan **Berita**. Geser kiri/kanan untuk berpindah; halaman keempat **Saran tersembunyi** mengecilkan panel dan bisa digeser kembali. Panel hanya muncul di chart MT5 BTCUSD/XAUUSD yang dikenali.
- Rencana Entry menampilkan area entry, SL, TP, dan RR, termasuk ketika pasar volatil. Saat status TUNGGU/HOLD, level tersebut hanya skenario. Berita memengaruhi filter dan buffer level; blackout event USD menahan entry.
- `flutter analyze`, `flutter test`, backtest proxy overlay, tujuh tes backend Python, dan `flutter build apk --release` lulus. Android debug build juga lulus setelah perubahan overlay. Build iOS tanpa codesign lulus pada tahap sebelumnya.
- Overlay terbaru belum diuji secara visual di atas MT5 nyata karena tidak ada HP/MT5 yang terhubung. Belum ada hasil paper/demo prospektif atau bukti strategi menguntungkan. Harga feed publik dapat berbeda dari broker.

## Cara mencoba

Pasang APK, buka Trading Bot, pilih `mt5_overlay`, tekan **Mulai**, aktifkan aksesibilitas Trading Bot jika diminta, lalu buka chart BTCUSDm atau XAUUSDm di MT5. Geser panel untuk membaca ketiga halaman atau menyembunyikannya. Aplikasi memberi saran saja dan tidak mengirim order ke MT5.

## Progres 20 Desember 2026

- Menjelaskan kepada pengguna: **Prediction** menilai arah, keselarasan MTF, regime, dan kelayakan setup; **Rencana Entry** menampilkan area entry, SL, TP, dan RR. Jika Prediction menunjukkan TUNGGU, level di Rencana Entry hanya skenario, bukan sinyal aktif.
- Ketukan pada kotak **Prediction** atau **Rencana Entry** kini mencoba membuka **New order** MT5 dan mengisi draft Buy/Sell Limit dengan entry, SL, dan TP dari sinyal aktif. Fitur ini hanya berjalan bila sinyal berumur paling lama 45 detik, simbol broker dan jenis order pada formulir cocok, serta kolom dapat dikenali lewat AccessibilityService. Volume/lot tidak diisi; pengguna wajib memeriksa semua nilai dan menekan **Place** sendiri. Jika formulir atau kolom tidak dikenali, pengisian berhenti dan menampilkan pesan untuk pemeriksaan manual.
- Kedua kotak kini menampilkan Skor setup 0–100 untuk sinyal aktif dan “—” saat TUNGGU. Skor berasal dari MTF, spread, regime, berita, dan RR; ini indikator kualitas setup, bukan probabilitas TP terkalibrasi. `flutter analyze`, seluruh `flutter test`, dan APK release lulus setelah perubahan ini.
- Ketukan pada baris posisi terbuka BTCUSD/XAUUSD di tab Trade MT5 kini dicoba ditangkap oleh AccessibilityService. Jika detail posisi yang dipilih dapat dibaca secara unik (simbol, BUY/SELL, entry, harga sekarang, SL, TP), overlay menampilkan estimasi dasar TP sebelum SL dari jarak dua batas selama 20 detik. Ini model gerak acak tanpa tren dan tanpa batas waktu, bukan probabilitas empiris atau prediksi terkalibrasi. Posisi ambigu, tanpa SL/TP, atau data tidak lengkap tidak diberi angka. Implementasi masih perlu dipetakan dan diuji pada MT5 nyata.
- Strategi overlay ditambah konfirmasi pullback candle M15 tertutup setelah tren H1/H4 dan sinyal dasar M5/H1 searah. Tanpa sentuhan area dan penutupan candle searah, status TUNGGU meski level rencana tetap tampil. Backtest BTCUSDT proxy out-of-sample: 55 setup, 5 trade, win rate 40%, PF 1,415; hasil trade sama dengan aturan sebelumnya (92 setup). Belum ada bukti profitabilitas broker.
- Dokumentasi resmi MT5 Android menjelaskan pengisian order dan SL/TP di dalam MT5, tetapi belum ditemukan antarmuka resmi untuk aplikasi lain mengisi formulir tersebut. Referensi: https://www.metatrader5.com/en/mobile-trading/android/help/trade/pending_place dan https://www.metatrader5.com/en/mobile-trading/android/help/chart . Opsi teknis yang perlu diuji ialah otomasi layar melalui AccessibilityService yang sudah dipakai overlay. Jangan mengirim order otomatis; tombol akhir harus tetap ditekan pengguna.
- `adb devices -l` pada 20 Desember tidak menunjukkan perangkat terhubung. Build debug setelah fitur draft lulus, tetapi pengisian belum teruji pada MT5 nyata. Langkah berikutnya: uji di HP Android dengan MT5 login ke **akun demo** lewat USB, petakan elemen formulir bila belum terdeteksi, dan pastikan simbol/harga broker cocok. Sebelum order dikirim, MT5 memakai formulir order baru; **Modify** berlaku untuk posisi atau pending order yang sudah ada.
