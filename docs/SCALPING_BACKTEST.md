# Backtest fallback scalping

## Data dan metode

- BTCUSDT spot 1 menit, 1 Oktober–30 November 2026, 87.840 candle. Sumber lokal: `backend/data/btcusdt_2026-10_to_11_1m.csv`. Ini proxy, bukan harga BTCUSD broker MT5.
- Bagian evaluasi: 30% terakhir secara kronologis, 12 November 2026 16:48 UTC sampai 30 November 2026 23:59 UTC. Aturan sinyal tidak disesuaikan berdasarkan hasil bagian ini.
- Sinyal dihitung tiap 5 menit dari candle yang sudah tertutup. Entry scalping MARKET pada harga open menit berikutnya dengan spread sintetis 0,02%; rencana tren memakai LIMIT yang hanya terisi jika harga tersentuh dalam 15 menit.
- Biaya simulasi: slippage 0,01% per sisi dan fee 0,1% per sisi. Stop diprioritaskan jika SL dan TP tersentuh dalam candle 1 menit yang sama. Risiko posisi dibatasi sekitar 1% ekuitas; drawdown dihitung dari ekuitas setelah trade ditutup.
- Tidak ada riwayat berita bertimestamp yang cocok, sehingga filter berita tidak dievaluasi. Spread, fee, dan eksekusi broker nyata bisa berbeda.

## Hasil bagian evaluasi

| Strategi | Setup | Trade selesai | Win rate | Return simulasi | Profit factor | Drawdown realized maksimum |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Tren + pullback M15 | 55 | 5 | 40,0% | +1,13% | 1,415 | 2,6% |
| Scalping saja | 671 | 208 | 44,7% | **-30,33%** | 0,490 | 32,2% |
| Tren + fallback scalping | 726 | 132 | 37,9% | **-26,63%** | 0,357 | 28,1% |
| M15/M30/H1/H4 tanpa M5 (aturan overlay baru) | 61 | 5 | 40,0% | +1,13% | 1,415 | 2,6% |
| Scalping M15/M30 tanpa M5 (mode pilihan) | 1.835 | 144 | 38,9% | **-24,85%** | 0,640 | 30,1% |

Rata-rata durasi trade scalping 39,6 menit. Kombinasi menghasilkan lebih sedikit trade daripada jumlah dua strategi karena satu akun hanya memegang satu posisi pada satu waktu. Pada sampel ini fallback scalping menurunkan hasil secara tajam setelah biaya. Sampel tren hanya lima trade, sehingga return positifnya juga belum menjadi bukti keunggulan.

Hasil ini **tidak mendukung penggunaan fallback scalping sebagai sinyal entry uang nyata**. Perlu data broker BTCUSD/XAUUSD, spread dan biaya aktual, riwayat berita, serta evaluasi periode baru sebelum menganggapnya tervalidasi.

Baris empat timeframe memakai quote dan biaya proxy yang sama, tetapi menentukan arah tanpa sinyal M5/H1. Hasil lima trade sama dengan tren + pullback pada sampel ini; jumlah trade terlalu kecil untuk menyimpulkan performanya.

Baris Scalping M15/M30 adalah mode pilihan overlay yang lebih baru. Mode ini menggunakan arah M15/M30 dan target 1,5 kali risiko, tanpa M5. Hasil proxy masih negatif; skor yang tampil di aplikasi bukan peluang profit.

Jalankan ulang dengan `flutter test tool/overlay_backtest_test.dart --reporter expanded`.
