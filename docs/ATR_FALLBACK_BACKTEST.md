# Backtest rencana cadangan ATR/EMA — 28 Desember 2026

## Yang diuji

Halaman **Rencana Entry** selalu menampilkan level. Bila perencana struktur menolak chart, level itu berasal dari rencana cadangan: entry limit di pullback ATR/EMA21, SL dari ATR dan swing 20 candle, TP dari RR tetap (`plan_source: ATR`). Rencana ini belum pernah di-backtest.

`flutter test tool/atr_fallback_backtest_test.dart --reporter expanded`

Yang diputar ulang adalah rencana **persis seperti tampil di panel**: tidak ada filter sesi, berita, regime, atau konfirmasi M15 yang menentukan diambil atau tidak. Rencana berbasis struktur (`plan_source: STRUCTURE`) diputar dengan cara yang sama sebagai pembanding.

- Setiap 5 menit rencana terbaru menggantikan order limit yang menunggu, seperti pengguna mengetik ulang isi panel. Order dibuang setelah 15 menit (`entryPlanValidityMinutes`). Satu posisi sekaligus per sumber rencana.
- Data, biaya, dan aturan isi sama dengan [`STRUCTURE_BACKTEST.md`](STRUCTURE_BACKTEST.md): GC=F 5 menit (15 Okt–24 Des 2026) sebagai proxy XAUUSD dan BTCUSDT spot 1 menit (Okt–Nov 2026) sebagai proxy BTCUSD, keduanya **bukan harga broker**. Spread $0,30 + slippage $0,05 per sisi (emas); spread $20 + slippage $3 per sisi (BTC); tanpa komisi. Buy terisi di ask dan ditutup di bid; SL menang bila SL dan TP ada di candle dasar yang sama. Risiko 1% ekuitas per trade.
- Berita tidak tersedia di data historis, jadi buffer berita tidak ikut diuji.
- Tidak ada parameter yang di-tuning. Pembagian 70%/30% hanya untuk melihat apakah hasil konsisten antar periode.

## Hasil rencana cadangan ATR

`R` = kelipatan risiko per trade, sudah termasuk biaya. "Perlu" = win rate impas untuk RR rata-ratanya.

| Pasar | Mode | Periode | Trade | Win rate | Perlu | Net | Rata-rata/trade | Max DD |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Emas | Reguler | 70% awal | 9 | 33,3% | 33,3% | −1,8R | −0,196R | 3,0% |
| Emas | Reguler | 30% akhir | 4 | 25,0% | 33,3% | −2,9R | −0,733R | 3,0% |
| Emas | Reguler | semua | 12 | 25,0% | 33,3% | −4,9R | −0,412R | 5,0% |
| Emas | Scalping | 70% awal | 244 | 42,2% | 40,0% | +11,5R | +0,047R | 13,8% |
| Emas | Scalping | 30% akhir | 132 | 43,2% | 40,0% | +10,1R | +0,077R | 9,8% |
| Emas | Scalping | semua | 376 | 42,6% | 40,0% | +21,6R | +0,057R | 13,8% |
| BTC | Reguler | 70% awal | 10 | 20,0% | 33,3% | −5,2R | −0,524R | 5,9% |
| BTC | Reguler | 30% akhir | 5 | 60,0% | 33,3% | +2,1R | +0,410R | 2,0% |
| BTC | Reguler | semua | 14 | 28,6% | 33,3% | −4,0R | −0,285R | 5,9% |
| BTC | Scalping | 70% awal | 323 | 36,8% | 40,0% | −35,6R | −0,110R | 42,9% |
| BTC | Scalping | 30% akhir | 192 | 39,1% | 40,0% | −6,8R | −0,035R | 23,5% |
| BTC | Scalping | semua | 516 | 37,6% | 40,0% | −42,3R | −0,082R | 47,2% |

Jumlah trade "semua" bisa berbeda satu dari penjumlahan dua bagian karena posisi yang masih terbuka di batas periode ditutup paksa.

### Pembanding: rencana struktur tanpa filter

| Pasar | Mode | Trade (semua) | Win rate | Perlu | Net | Rata-rata/trade | Max DD |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Emas | Reguler | 76 | 35,5% | 30,7% | +12,4R | +0,163R | 7,1% |
| Emas | Scalping | 288 | 24,3% | 31,4% | −72,5R | −0,252R | 52,9% |
| BTC | Reguler | 83 | 25,3% | 30,2% | −13,8R | −0,166R | 19,1% |
| BTC | Scalping | 380 | 29,5% | 31,2% | −37,6R | −0,099R | 40,0% |

Ini rencana halaman Rencana Entry yang diambil tanpa menunggu sinyal aktif, jadi berbeda dari angka di `STRUCTURE_BACKTEST.md` (yang menunggu konfirmasi).

## Temuan

1. **Tidak ada bukti rencana cadangan punya keunggulan.** Tiga dari empat kombinasi rugi. Satu-satunya yang positif (emas Scalping) hanya +0,057R per trade; dengan 376 trade, selisih sekecil itu masih dalam rentang kebetulan (galat baku sekitar 0,06R).
2. **Reguler: SL sangat lebar dan trade sangat sedikit.** SL rata-rata 5,4–6,0× ATR H1 (rencana struktur: sekitar 1,05×), posisi bertahan rata-rata 90–115 jam, dan hanya 12–14 trade dalam dua bulan. Sampel sekecil ini tidak cukup untuk menyimpulkan apa pun selain "belum terbukti".
3. **Scalping BTC rugi di kedua periode** (−35,6R lalu −6,8R), dengan drawdown 47%.
4. **Sell jauh lebih baik daripada buy di semua kombinasi** (mis. emas Scalping: sell +37,1R, buy −15,5R; BTC Scalping: sell +13,4R, buy −55,7R). Ini kemungkinan besar ciri periode datanya, bukan sifat rencananya, dan tidak boleh dijadikan aturan.
5. Rencana struktur tanpa filter juga rugi kecuali emas Reguler. Artinya halaman Rencana Entry, dari sumber mana pun, tetap **skenario**, bukan sinyal.

## Batasan

Dua bulan data proxy, satu rezim pasar, tanpa berita, tanpa harga broker. Urutan harga di dalam candle dasar tidak diketahui (SL diasumsikan lebih dulu). Hasil ini tidak membuktikan rencana cadangan pasti rugi; hasil ini menunjukkan belum ada dasar untuk mempercayainya.

Pelacakan hasil langsung (`lib/signal_tracker.dart`) kini mencatat rencana ATR dan struktur secara terpisah di perangkat, jadi angka ini bisa dibandingkan dengan harga publik nyata seiring waktu.
