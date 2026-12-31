# Backtest Setup Terbaik — 31 Desember 2026

## Yang diuji

Halaman **Setup Terbaik** (`lib/best_setup.dart`, `BestSetupAnalyzer`) diputar ulang persis seperti tampil di panel. Aturan eksekusi ditetapkan sebelum backtest pertama dijalankan, dan tidak ada parameter yang di-tuning.

`flutter test tool/best_setup_backtest_test.dart --reporter expanded`

- Analisis berjalan di setiap pembukaan candle H1 dengan 180 candle H1/H4 tertutup terakhir, sama seperti yang diambil HP. Pengujian dimulai setelah 120 candle H4 tersedia (±20 hari pemanasan).
- **LIMIT**: entry setup terbaru dipasang sebagai order limit dan diganti setiap jam. Order dibatalkan bila setup kosong atau INVALID. Bila harga sudah melewati entry, order terisi di harga pasar.
- **CONFIRM**: masuk di harga pasar pada candle dasar berikutnya setelah status TERKONFIRMASI (harga di area dan candle H1 terakhir memantul).
- TP1 dan TP2 diuji sebagai akun terpisah. Satu posisi sekaligus per akun. Posisi ditutup di SL, TP, atau di harga pasar setelah 72 jam.
- Data, biaya, dan aturan isi sama dengan [`STRUCTURE_BACKTEST.md`](STRUCTURE_BACKTEST.md): GC=F 5 menit (15 Okt–24 Des 2026) sebagai proxy XAUUSD dan BTCUSDT 1 menit (Okt–Nov 2026) sebagai proxy BTCUSD. Keduanya **bukan harga broker**. Spread $0,30 + slippage $0,05 per sisi (emas), $20 + $3 per sisi (BTC), tanpa komisi. SL menang bila SL dan TP ada di candle yang sama. Risiko 1% per trade.
- Berita tidak tersedia di data historis, jadi bias dan blackout berita tidak ikut diuji.

## Hasil

`R` = kelipatan risiko per trade, sudah termasuk biaya. "Perlu" = win rate impas untuk RR rata-ratanya.

| Pasar | Cara | Trade | Win rate | Perlu | Net | Rata-rata/trade | Max DD |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Emas (42 hari) | LIMIT TP1 | 7 | 42,9% | 29,3% | +1,5R | +0,21R | 2,5% |
| Emas | LIMIT TP2 | 7 | 42,9% | 22,7% | 0,0R | +0,01R | 3,4% |
| Emas | CONFIRM TP1 | 5 | 60,0% | 34,2% | +2,5R | +0,50R | 1,0% |
| Emas | CONFIRM TP2 | 4 | 25,0% | 25,4% | −0,9R | −0,24R | 1,8% |
| BTC (41 hari) | LIMIT TP1 | 14 | 28,6% | 26,3% | +0,5R | +0,04R | 4,0% |
| BTC | LIMIT TP2 | 13 | 15,4% | 20,2% | −6,6R | −0,51R | 7,8% |
| BTC | CONFIRM TP1 | 8 | 25,0% | 36,1% | −0,7R | −0,09R | 3,3% |
| BTC | CONFIRM TP2 | 8 | 25,0% | 27,9% | +0,3R | +0,04R | 3,3% |

Status setup per jam: emas WAITING 600, IN_ZONE 8, CONFIRMED 7, NONE 23 dari 638 jam; BTC WAITING 949, IN_ZONE 19, CONFIRMED 13, NONE 3 dari 984 jam.

## Kesimpulan

**Belum bisa disimpulkan.** Hanya 4–14 trade per kombinasi. Dengan sebaran hasil sekitar ±1,5R per trade, galat rata-rata pada 14 trade sekitar ±0,4R, lebih besar daripada semua hasil di atas. Tidak ada yang signifikan, baik positif maupun negatif.

Pengamatan (bukan bukti):
- Lebih dari 94% waktu statusnya MENUNGGU: area konfluensi biasanya jauh dari harga, jadi setup ini jarang terisi. Itu sesuai desainnya sebagai "peta besar", tetapi membuat sampel kecil.
- TP1 cenderung lebih baik daripada TP2. TP2 (ekstensi 127,2%) sering tidak tercapai dalam 72 jam: emas CONFIRM TP2 0 dari 4 kena TP.
- Skor ≥80 **tidak** lebih baik daripada skor <80 di sampel ini (emas LIMIT 0/2, BTC LIMIT TP1 1/5, BTC CONFIRM 0/3). Skor tidak boleh dibaca sebagai peluang.
- Label tren "searah" tidak konsisten lebih baik daripada SIDEWAYS.

Perilaku aplikasi tidak diubah. Untuk hasil yang berarti diperlukan histori H1/H4 jauh lebih panjang (minimal 1–2 tahun) atau rekam jejak prospektif di perangkat.

---

# Backtest data panjang — 31 Desember 2026

`flutter test tool/best_setup_long_backtest_test.dart --reporter expanded` (data pengembangan), lalu `SEGMENT=holdout ...` (data uji). `TAGS=1` menampilkan rincian per label.

## Data dan metode

- **BTCUSDT 1 jam** dan **PAXGUSDT 1 jam** (token berbasis emas fisik, proxy XAUUSD; diperdagangkan juga saat akhir pekan, tidak seperti emas spot), 2 Jul 2024 – 31 Des 2026, ±21.900 candle per pasar, dari `data-api.binance.vision`. File ada di `backend/data/*_1h_long.csv` (tidak masuk git). GC=F dari Yahoo ditolak (rate limit).
- Candle dasar H1: urutan harga di dalam satu jam tidak diketahui, jadi SL menang bila SL dan TP ada di candle yang sama. Biaya dan aturan LIMIT/CONFIRM sama dengan bagian atas.
- **60% awal (Jul 2024 – Des 2025) = data pengembangan**, satu-satunya bagian yang dipakai untuk memilih aturan. **40% akhir (Jan – Des 2026) = data uji**, dijalankan **sekali** setelah aturan dikunci.

## Data pengembangan

| Aturan | Emas | BTC |
| --- | --- | --- |
| LIMIT TP1 (aplikasi) | 184 trade, +11,6R, t=0,57 | 185 trade, +10,0R, t=0,46 |
| LIMIT TP2 | 176, +26,8R, t=1,06 | 176, +6,1R, t=0,26 |
| CONFIRM TP1 | 94, −15,1R, t=−1,42 | 106, −8,4R, t=−0,68 |
| CONFIRM TP2 | 88, −13,7R, t=−1,11 | 98, −1,4R, t=−0,11 |

Pola yang konsisten di kedua pasar: entry LIMIT lebih baik daripada menunggu pantulan; tren lemah (|skor| 0,1–0,3) buruk; skor setup tidak membedakan hasil. Hipotesis yang diuji: hanya ambil setup searah tren dengan skor minimal tertentu. Hasil membaik bertahap dengan ambang 0,2 → 0,6 di kedua pasar. Aturan dikunci **sebelum** data uji dibuka: **LIMIT, tren searah ≥ 0,4, TP1, 72 jam**.

| Aturan final | Emas | BTC |
| --- | --- | --- |
| Data pengembangan | 86 trade, win 45,3%, +22,4R, t=1,54, PF 1,47 | 88 trade, win 42,0%, +31,7R, t=1,90, PF 1,62 |
| **Data uji** | **81 trade, win 27,2%, −13,4R, t=−0,98, PF 0,78** | **66 trade, win 33,3%, +2,6R, t=0,20, PF 1,06** |

Pembanding di data uji: aturan aplikasi tanpa filter (LIMIT TP1) emas +2,8R (t=0,13), BTC −5,6R (t=−0,32). Varian lain di data uji tidak dipakai untuk memilih apa pun: sebagian positif (emas ambang 0,6 TP2 +21,0R, t=1,33), sebagian negatif (BTC ambang 0,5 TP2 −10,8R). Sebarannya sesuai dengan kebetulan.

## Kesimpulan

**Setup Terbaik tidak menunjukkan keunggulan** pada ±2,5 tahun data, dengan maupun tanpa filter tren. Perbaikan di data pengembangan tidak bertahan di data uji. Kemungkinan besar perbaikan itu menangkap kondisi pasar 2024–2025 (emas naik kuat), bukan aturan yang berlaku umum. Filter tidak dipasang di aplikasi. Halaman tetap tampil sebagai peta konfluensi H1/H4 dengan label bahwa backtest belum menunjukkan keunggulan.

Data uji sekarang sudah terpakai. Menyetel ulang aturan memakai data uji yang sama akan menghasilkan angka yang terlihat bagus tetapi tidak berarti. Uji yang masih jujur adalah rekam jejak prospektif (saran baru diikuti ke depan) atau data periode lain yang belum pernah dilihat.
