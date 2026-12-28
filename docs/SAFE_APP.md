# Kenapa ditandai berbahaya, dan apa yang diubah — 27 Desember 2026

## Masalahnya

Google Play Protect menandai aplikasi dari **kemampuannya**, bukan niatnya. Versi sebelumnya memakai `AccessibilityService` yang sekaligus:

1. **Membaca isi layar aplikasi lain** — `canRetrieveWindowContent="true"` + `flagRetrieveInteractiveWindows`, dan memang membaca jendela MT5 (`net.metaquotes.metatrader5`) untuk simbol chart dan detail posisi.
2. **Mengetuk & mengetik di aplikasi lain** — `canPerformGestures="true"` + `dispatchGesture` + `ACTION_SET_TEXT`/`ACTION_CLICK` (isi-otomatis formulir order).
3. **Menggambar overlay di atas aplikasi lain.**

Kombinasi baca-layar-app-lain + ketuk-app-lain + overlay adalah **sidik jari banking trojan dan spyware**. Classifier tidak bisa membedakannya dari malware. Pemicu tambahan: `usesCleartextTraffic="true"`, APK bertanda debug key, dan service `exported="true"`.

Ini bukan false positive yang bisa "disembunyikan". Satu-satunya cara jujur agar aman adalah **menghapus kemampuan berbahaya yang tidak diperlukan**. Karena semua harga dan candle sudah dari feed publik (`biquote.io`), pembacaan layar MT5 dan isi-otomatis order hanya kenyamanan, bukan inti fungsi.

## Yang diubah

- **Hapus `AccessibilityService` sepenuhnya.** File `OverlayAccessibilityService.kt`, `PositionTpEstimate.kt`, dan `res/xml/trading_bot_accessibility.xml` dihapus.
- **Overlay memakai izin biasa** "Tampilkan di atas aplikasi lain" (`SYSTEM_ALERT_WINDOW` / `TYPE_APPLICATION_OVERLAY`). Panel baru `OverlayController.kt` digambar oleh foreground service `SignalService`.
- **Tidak ada lagi:** membaca layar MT5, membaca simbol chart, membaca posisi terbuka, estimasi TP posisi, dan isi-otomatis formulir order (semua gesture/`dispatchGesture`/`ACTION_SET_TEXT`/`ACTION_CLICK`).
- **Simbol dipilih pengguna:** ketuk judul panel untuk berganti BTCUSD/XAUUSD. Panel bisa diseret dan disembunyikan.
- **`usesCleartextTraffic="false"`** — semua jaringan sudah HTTPS (`biquote.io`, RSS CoinDesk).

Izin yang tersisa: `INTERNET`, `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_SPECIAL_USE`, dan `SYSTEM_ALERT_WINDOW`. Tidak ada lagi `BIND_ACCESSIBILITY_SERVICE`.

## Sisa yang tetap terlihat biasa

"Tampilkan di atas aplikasi lain" adalah izin umum (banyak aplikasi chat/pengukur FPS memakainya) dan jauh lebih tidak mengkhawatirkan daripada aksesibilitas. Play Protect mestinya tidak lagi menandai aplikasi ini sebagai berbahaya.

Jika Play Protect masih memperingatkan karena APK di-sideload dan ditandatangani debug key, itu peringatan **"aplikasi tidak dikenal"** yang berbeda dari "berbahaya". Untuk pemakaian pribadi, pada perangkatmu sendiri kamu bisa memilih **Install anyway / Tetap pasang**. Opsional, buat keystore release sendiri agar bisa memperbarui APK dengan bersih:

```sh
keytool -genkey -v -keystore ~/trading-bot.jks -keyalg RSA -keysize 2048 -validity 10000 -alias trading-bot
```

lalu isi `android/key.properties` dan ganti `signingConfig` di `android/app/build.gradle.kts` dari `debug` ke konfigurasi rilis. Jangan commit keystore atau passwordnya.

## Yang hilang dari sisi fitur

Panel tidak lagi tahu chart MT5 mana yang terbuka, jadi kamu pilih simbol sendiri di panel. Isi-otomatis order (yang memang belum pernah teruji) dan estimasi TP posisi dihilangkan. Saran yang dihitung **tidak berubah** karena datanya tetap dari feed publik — kamu hanya mengetik entry/SL/TP ke MT5 secara manual, yang memang disarankan demi keamanan.
