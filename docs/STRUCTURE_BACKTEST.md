# Rencana struktur: perubahan dan backtest — 27 Desember 2026

## Yang berubah

Overlay MT5 (Reguler dan Scalping) sekarang menyusun entry, SL, dan TP dari struktur harga, bukan dari satu pivot terdekat. Konsepnya diambil dari analyzer berbasis aturan di [gold-analysis-v4](https://github.com/enhk2728-ui/gold-analysis-v4) (price action gaya Al Brooks) dan ditulis ulang di Dart. Bagian LLM dari repo itu tidak dipakai; semua tetap dihitung di perangkat dari candle tertutup.

- `lib/price_action.dart` (baru): swing terkonfirmasi, swing signifikan, struktur HH/HL dan LH/LL, zona support/resistance dari beberapa timeframe, dan breakout gagal. Semua ambang memakai kelipatan ATR, jadi aturan yang sama berlaku untuk emas dan BTC.
- `lib/structure_plan.dart`: perencana level ditulis ulang.
- `lib/prediction.dart`: sinyal aktif hanya setelah candle M15 memantul dari zona, lalu entry di harga pasar.
- `lib/advice_config.dart`: parameter `plan*`.

### Aturan level

| Bagian | Aturan |
| --- | --- |
| Arah | Ditolak bila struktur timeframe trading (H1 Reguler, M15 Scalping) atau timeframe di atasnya (H4, H1) berlawanan. Ditolak juga bila ada breakout gagal yang berlawanan pada tiga candle terakhir. |
| Entry | Zona support/resistance terdekat dalam 2 ATR, dengan preferensi zona yang sudah diuji lebih dari sekali atau bekas sisi seberang (flip). Tanpa zona dalam jangkauan dan struktur searah: retracement 50% swing terakhir. |
| SL | Di luar seluruh zona ditambah buffer 0,3 ATR (minimal 2× spread). Paling sempit 1,0 ATR, paling lebar 2,5 ATR. Jika struktur membutuhkan SL lebih lebar dari itu, setup dibatalkan. |
| TP | Zona lawan pertama yang memberi RR minimal 1:1,5, dibatasi maksimal 1:3 (Reguler) atau 1:2,5 (Scalping). Zona yang sudah teruji dan terlalu dekat membatalkan setup; satu pivot yang belum teruji tidak. Tanpa zona di depan: measured move dari swing terakhir. |
| Pemicu | Candle M15 tertutup menyentuh zona lalu menutup searah dan di atas/bawah penutupan sebelumnya. Entry di harga pasar; dibatalkan bila harga sudah menjauh sehingga RR di bawah minimum. |

ATR yang dipakai: H1 untuk Reguler, M15 untuk Scalping.

## Metode backtest

`flutter test tool/structure_backtest_test.dart --reporter expanded`

- Emas: kontrak berjangka GC=F 5 menit, 15 Oktober–24 Desember 2026, sebagai proxy XAUUSD. BTC: BTCUSDT spot 1 menit, Oktober–November 2026, sebagai proxy BTCUSD. Keduanya bukan harga broker.
- Biaya asumsi: spread $0,30 dan slippage $0,05 per sisi untuk emas; spread $20 dan slippage $3 per sisi untuk BTC; tanpa komisi.
- Harga file dianggap bid. Buy terisi di ask; SL dan TP buy dicek di bid; sell sebaliknya. SL menang bila SL dan TP tersentuh di candle dasar yang sama. Risiko 1% ekuitas per trade, satu posisi sekaligus.
- Data dibagi kronologis 70% (tuning) dan 30% (held-out). Hasil held-out sempat terlihat selama pengembangan, dan satu perbaikan logika (aturan breakout gagal) dibuat setelahnya, jadi bagian itu bukan uji yang sepenuhnya buta. Default parameter tidak dipilih dari grid hasil.

## Hasil

`R` = kelipatan risiko per trade, sudah termasuk biaya.

### Reguler

| Data | Sebelum | Sesudah |
| --- | --- | --- |
| Emas, tuning | 2 trade, −2,0R | 18 trade, win 44,4%, +8,2R, PF 1,78 |
| Emas, held-out | 0 trade | 8 trade, win 37,5%, +2,3R, PF 1,45 |
| BTC, tuning | 0 trade | 15 trade, win 46,7%, +8,0R, PF 1,96 |
| BTC, held-out | 2 trade, −2,0R | 18 trade, win 16,7%, **−8,7R**, PF 0,43 |
| Total | 4 trade, −4,0R | 59 trade, +9,8R |

SL rata-rata sesudah: 1,14–1,31 ATR H1 (sekitar $19–23 di emas, $595–700 di BTC). Sebelumnya SL selalu jatuh tepat di batas minimum 0,75 ATR.

### Scalping

| Data | Sebelum | Sesudah |
| --- | --- | --- |
| Emas, tuning | 34 trade, +2,7R | 44 trade, win 25,0%, **−13,4R** |
| Emas, held-out | 13 trade, +5,4R | 24 trade, win 41,7%, +5,0R |
| BTC, tuning | 63 trade, −18,3R | 96 trade, win 29,2%, **−19,2R** |
| BTC, held-out | 19 trade, −13,2R | 46 trade, win 30,4%, **−7,1R** |
| Total | 129 trade, −23,4R | 210 trade, −34,7R |

## Cara membaca hasil ini

- Reguler sekarang menghasilkan setup (59 trade, dulu 4) dan totalnya positif, tetapi tidak konsisten: BTC held-out rugi 8,7R dengan 3 TP dari 18 trade. Lima puluh sembilan trade terlalu sedikit untuk menyebut ini edge.
- Scalping tetap rugi sebelum maupun sesudah, sekitar −0,17R per trade. Perubahan ini tidak memperbaikinya. Mode ini tetap riset, bukan sinyal untuk uang nyata.
- Belum ada uji pada harga, spread, dan eksekusi broker, dan filter berita tidak ikut diuji karena tidak ada histori berita bertimestamp.

## Riset lanjutan

`BT_SEGMENT=tuning BT_VARIANTS=grid flutter test tool/structure_backtest_test.dart --reporter expanded` menjalankan variasi RR dan struktur ketat pada bagian tuning saja.
