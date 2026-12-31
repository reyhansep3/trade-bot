import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'background_monitor.dart' as background_monitor;
import 'mobile_engine.dart';
import 'overlay_bridge.dart';
import 'signal_tracker.dart';
import 'managed_paper.dart';

void main() => runApp(const TradingBotApp());

@pragma('vm:entry-point')
void backgroundMain() => background_monitor.backgroundMain();

class AppColor {
  static const background = Color(0xFF0B1018);
  static const surface = Color(0xFF151C27);
  static const border = Color(0xFF2B3745);
  static const text = Color(0xFFF2F6FA);
  static const muted = Color(0xFF92A0AE);
  static const green = Color(0xFF48D5A4);
  static const red = Color(0xFFFF687B);
  static const amber = Color(0xFFFFC46B);
  static const blue = Color(0xFF74A9FF);
}

class AppFontStyle {
  static const title = TextStyle(
    fontSize: 26,
    fontWeight: FontWeight.w700,
    color: AppColor.text,
  );
  static const heading = TextStyle(
    fontSize: 17,
    fontWeight: FontWeight.w700,
    color: AppColor.text,
  );
  static const body = TextStyle(fontSize: 14, color: AppColor.text);
  static const muted = TextStyle(fontSize: 12, color: AppColor.muted);
  static const number = TextStyle(
    fontSize: 22,
    fontWeight: FontWeight.w700,
    color: AppColor.text,
  );
}

extension ScreenSize on BuildContext {
  double get width => MediaQuery.sizeOf(this).width;
  double get height => MediaQuery.sizeOf(this).height;
}

class ResponsiveLayout extends StatelessWidget {
  const ResponsiveLayout({
    super.key,
    required this.mobile,
    required this.tablet,
    required this.desktop,
  });
  final Widget mobile, tablet, desktop;
  @override
  Widget build(BuildContext context) {
    if (context.width >= 1100) return desktop;
    if (context.width >= 700) return tablet;
    return mobile;
  }
}

class TradingBotApp extends StatelessWidget {
  const TradingBotApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Trading Bot',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: AppColor.background,
      colorScheme: ColorScheme.fromSeed(
        seedColor: AppColor.green,
        brightness: Brightness.dark,
      ),
      textTheme: const TextTheme(bodyMedium: AppFontStyle.body),
    ),
    home: const Dashboard(),
  );
}

class Dashboard extends StatefulWidget {
  const Dashboard({super.key});
  @override
  State<Dashboard> createState() => _DashboardState();
}

class _DashboardState extends State<Dashboard> with WidgetsBindingObserver {
  final engine = MobileEngine();
  String symbol = 'BTCUSD';
  String selectedMode = OverlayBridge.supported ? 'mt5_overlay' : 'replay';
  bool overlayActive = false;
  bool overlayAllowed = false;
  String overlaySignal = 'Menunggu data';
  List<String> trackReport = const [];
  String? trackJournal;
  bool accessibilityOn = false;
  Map<String, Object?> bot = const {};
  Timer? botPoll;

  bool get botMode => selectedMode == 'mt5_autobot';
  bool get serviceMode => selectedMode == 'mt5_overlay' || botMode;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    engine.restorePaper();
    _refreshOverlayStatus();
    // The bot's status lives in the service; poll it while the app is open.
    botPoll = Timer.periodic(const Duration(seconds: 3), (_) {
      if (botMode && overlayActive) _refreshBot();
    });
  }

  Future<void> _refreshBot() async {
    if (!OverlayBridge.supported) return;
    try {
      final summary = await OverlayBridge.botSummary();
      final access = await OverlayBridge.accessibilityEnabled();
      if (mounted) {
        setState(() {
          bot = summary;
          accessibilityOn = access;
        });
      }
    } catch (_) {
      // The service may be starting or stopping.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && engine.mode == 'paper_live') {
      engine.refreshLive();
    }
    if (state == AppLifecycleState.resumed) _refreshOverlayStatus();
  }

  Future<void> _refreshOverlayStatus() async {
    if (!OverlayBridge.supported) return;
    try {
      final allowed = await OverlayBridge.overlayPermission();
      final active = await OverlayBridge.monitoring();
      final signal = active ? await OverlayBridge.signal() : 'Menunggu data';
      final access = await OverlayBridge.accessibilityEnabled();
      if (mounted) {
        setState(() {
          accessibilityOn = access;
          overlayAllowed = allowed;
          overlayActive = active;
          overlaySignal = signal;
        });
      }
    } catch (_) {
      // Android settings can be unavailable while the activity is resuming.
    }
    try {
      // Written by the overlay's background analysis; read-only here.
      final store = SignalStore();
      final saved = await store.load();
      final report = saved == null
          ? const <String>[]
          : (SignalTracker()..restore(saved)).report();
      final path = await store.journalPath();
      if (mounted) {
        setState(() {
          trackReport = report;
          trackJournal = path;
        });
      }
    } catch (_) {
      // The record stays as last shown when the file is mid-write.
    }
  }

  Future<void> _start() async {
    if (botMode) return _startBot();
    if (selectedMode != 'mt5_overlay') {
      await engine.start(selectedMode, symbol);
      return;
    }
    if (!overlayAllowed) {
      await OverlayBridge.openOverlaySettings();
      await _refreshOverlayStatus();
      return;
    }
    try {
      await OverlayBridge.start();
      if (mounted) setState(() => overlayActive = true);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Pemantauan gagal: $error')));
      }
    }
  }

  Future<void> _startBot() async {
    if (!overlayAllowed) {
      await OverlayBridge.openOverlaySettings();
      await _refreshOverlayStatus();
      return;
    }
    if (!accessibilityOn) {
      final open = await _confirm(
        'Aktifkan aksesibilitas',
        'Bot perlu layanan aksesibilitas "Trading Bot Auto" untuk menekan tombol di MT5. '
            'Layanan ini hanya bekerja pada aplikasi MT5.\n\n'
            'Di halaman berikutnya pilih "Trading Bot Auto" lalu aktifkan. Google Play Protect '
            'bisa memberi peringatan untuk aplikasi dengan izin ini.',
        'Buka pengaturan',
      );
      if (open) await OverlayBridge.openAccessibilitySettings();
      return;
    }
    final agreed = await _confirm(
      'Jalankan bot di akun DEMO',
      'Bot membuka dan menutup trade XAUUSD sendiri dengan 0.01 lot, SL dan TP wajib, '
          'maksimal 4 trade dan rugi \$10 per hari.\n\n'
          'Strategi scalping ini BELUM terbukti untung: backtest masih negatif. Bot hanya mau '
          'berjalan di akun demo.\n\n'
          'Selama bot aktif, MT5 harus tetap terbuka di layar dan layar tetap menyala.',
      'Saya mengerti, lanjut',
    );
    if (!agreed) return;
    try {
      await OverlayBridge.start(autoBot: true);
      if (mounted) setState(() => overlayActive = true);
      await _refreshBot();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Bot gagal dimulai: $error')));
      }
    }
  }

  Future<bool> _confirm(String title, String body, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _showScreenDump() async {
    final dump = await OverlayBridge.lastScreenDump();
    if (!mounted) return;
    if (dump == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Belum ada rekaman. Tekan lama tombol ▶ di atas MT5 untuk uji formulir.',
          ),
        ),
      );
      return;
    }
    final text = dump['text']?.toString() ?? '';
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(dump['name']?.toString() ?? 'Layar MT5'),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: SelectableText(
              text,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 10),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: text));
              Navigator.pop(context);
            },
            child: const Text('Salin'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Tutup'),
          ),
        ],
      ),
    );
  }

  Future<void> _stop() async {
    engine.stop();
    if (OverlayBridge.supported && overlayActive) {
      await OverlayBridge.stop();
    }
    if (mounted) setState(() => overlayActive = false);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    botPoll?.cancel();
    engine.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (context.width < 100) return const Scaffold(body: SizedBox.shrink());
    return AnimatedBuilder(
      animation: engine,
      builder: (context, _) {
        final running = engine.mode != 'stopped' || overlayActive;
        final content = <Widget>[
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: AppColor.surface,
                  border: Border.all(color: AppColor.border),
                  borderRadius: BorderRadius.circular(17),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.asset(
                    'assets/branding/app-icon.png',
                    width: 42,
                    height: 42,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Trading Bot',
                      style: TextStyle(
                        color: AppColor.text,
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.6,
                      ),
                    ),
                    Text(
                      'Pendamping chart MT5',
                      style: AppFontStyle.muted.copyWith(fontSize: 12),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: (running ? AppColor.green : AppColor.muted).withValues(
                    alpha: 0.12,
                  ),
                  border: Border.all(
                    color: (running ? AppColor.green : AppColor.border)
                        .withValues(alpha: 0.6),
                  ),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.circle,
                      size: 7,
                      color: running ? AppColor.green : AppColor.muted,
                    ),
                    const SizedBox(width: 7),
                    Text(
                      running ? 'Aktif' : 'Siap',
                      style: TextStyle(
                        color: running ? AppColor.green : AppColor.muted,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 22),
          _controls(running),
          const SizedBox(height: 16),
          if (engine.error != null) ...[
            const SizedBox(height: 10),
            _notice(engine.error!, AppColor.red),
          ],
          if (engine.broker is ManagedPaperBroker &&
              (engine.broker as ManagedPaperBroker).alert != null) ...[
            const SizedBox(height: 10),
            _notice(
              (engine.broker as ManagedPaperBroker).alert!,
              AppColor.amber,
            ),
          ],
          if (engine.mode == 'stopped' &&
              engine.broker is ManagedPaperBroker &&
              engine.broker.position != null) ...[
            const SizedBox(height: 10),
            _notice(
              'Posisi paper tersimpan. Saat pemantauan berhenti, SL/TP paper tidak dievaluasi; mulai paper_live untuk sinkronisasi.',
              AppColor.amber,
            ),
          ],
          if (serviceMode && !overlayAllowed) ...[
            const SizedBox(height: 10),
            _notice(
              'Tekan Mulai lalu izinkan "Tampilkan di atas aplikasi lain" untuk Trading Bot. Setelah kembali, tekan Mulai lagi.',
              AppColor.amber,
            ),
          ],
          if (overlayActive && !botMode) ...[
            const SizedBox(height: 10),
            _notice(overlaySignal, AppColor.green),
          ],
          if (engine.source.startsWith('SIMULASI')) ...[
            const SizedBox(height: 10),
            _notice(
              'Replay memakai candle buatan. Hasilnya bukan performa pasar.',
              AppColor.amber,
            ),
          ],
          const SizedBox(height: 8),
          if (botMode) ...[
            _botStatus(),
            const SizedBox(height: 16),
            _botGuide(),
          ] else if (selectedMode == 'mt5_overlay') ...[
            _overlayGuide(),
            const SizedBox(height: 16),
            _trackRecord(),
          ] else ...[
            ResponsiveLayout(
              mobile: Column(
                children: [_chart(), const SizedBox(height: 16), _signal()],
              ),
              tablet: Column(
                children: [_chart(), const SizedBox(height: 16), _signal()],
              ),
              desktop: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 7, child: _chart()),
                  const SizedBox(width: 16),
                  Expanded(flex: 3, child: _signal()),
                ],
              ),
            ),
            const SizedBox(height: 18),
            _stats(),
            const SizedBox(height: 18),
            _trades(),
          ],
        ];
        return Scaffold(
          body: DecoratedBox(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color(0xFF101B23),
                  AppColor.background,
                  AppColor.background,
                ],
              ),
            ),
            child: SafeArea(
              child: SingleChildScrollView(
                padding: EdgeInsets.symmetric(
                  horizontal: context.width >= 1100 ? 32 : 16,
                  vertical: 24,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1440),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: content,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _notice(String message, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.10),
      border: Border.all(color: color.withValues(alpha: 0.28)),
      borderRadius: BorderRadius.circular(14),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          color == AppColor.red
              ? Icons.error_outline_rounded
              : color == AppColor.amber
              ? Icons.info_outline_rounded
              : Icons.check_circle_outline_rounded,
          color: color,
          size: 18,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            message,
            style: TextStyle(color: color, fontSize: 12.5, height: 1.4),
          ),
        ),
      ],
    ),
  );

  Widget _panel(Widget child) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: AppColor.surface,
      border: Border.all(color: AppColor.border),
      borderRadius: BorderRadius.circular(14),
    ),
    child: child,
  );

  Widget _dropdown(
    String label,
    String value,
    List<String> choices,
    ValueChanged<String?>? changed,
  ) => SizedBox(
    width: 180,
    child: DropdownButtonFormField<String>(
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: label,
        isDense: true,
        border: const OutlineInputBorder(),
      ),
      items: choices
          .map((item) => DropdownMenuItem(value: item, child: Text(item)))
          .toList(),
      onChanged: changed,
    ),
  );

  Widget _controls(bool running) {
    final overlay = serviceMode;
    final paper = selectedMode == 'paper_live';
    final startEnabled =
        !engine.busy &&
        !running &&
        (overlay || !engine.broker.killSwitch) &&
        !(paper && symbol == 'XAUUSD');
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF19343A), Color(0xFF15242F), AppColor.surface],
        ),
        border: Border.all(color: const Color(0xFF39766E)),
        borderRadius: BorderRadius.circular(26),
        boxShadow: [
          BoxShadow(
            color: AppColor.green.withValues(alpha: 0.06),
            blurRadius: 28,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: AppColor.green.withValues(alpha: 0.13),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(
                  overlay ? Icons.layers_outlined : Icons.candlestick_chart,
                  color: AppColor.green,
                  size: 23,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  overlay
                      ? 'OVERLAY MT5'
                      : paper
                      ? 'SIMULASI LANGSUNG'
                      : 'SIMULASI OFFLINE',
                  style: const TextStyle(
                    color: AppColor.green,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.4,
                  ),
                ),
              ),
              if (overlay)
                const Icon(
                  Icons.arrow_outward_rounded,
                  color: AppColor.green,
                  size: 20,
                ),
            ],
          ),
          const SizedBox(height: 18),
          Text(
            overlay
                ? 'Saran langsung di chart'
                : paper
                ? 'Perdagangan simulasi'
                : 'Putar ulang pasar',
            style: const TextStyle(
              color: AppColor.text,
              fontSize: 27,
              fontWeight: FontWeight.w800,
              height: 1.12,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            overlay
                ? 'Lihat prediksi, rencana entry, dan berita saat membuka chart BTCUSD atau XAUUSD.'
                : paper
                ? 'Uji strategi BTCUSD dengan data publik tanpa mengirim order.'
                : 'Lihat cara bot bekerja memakai candle simulasi tanpa internet.',
            style: const TextStyle(
              color: AppColor.muted,
              fontSize: 14,
              height: 1.35,
            ),
          ),
          if (overlay) ...[
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final market in ['BTCUSD', 'XAUUSD'])
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.08),
                      ),
                    ),
                    child: Text(
                      market,
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColor.text,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.4,
                      ),
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 22),
          const Divider(height: 1, color: AppColor.border),
          const SizedBox(height: 20),
          const Text(
            'Pilih mode',
            style: TextStyle(
              color: AppColor.muted,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (OverlayBridge.supported)
                _modeChoice('mt5_overlay', 'Overlay MT5', running),
              if (OverlayBridge.supported)
                _modeChoice('mt5_autobot', 'Auto Bot', running),
              _modeChoice('paper_live', 'Simulasi langsung', running),
              _modeChoice('replay', 'Putar ulang', running),
            ],
          ),
          if (!overlay) ...[
            const SizedBox(height: 16),
            _dropdown(
              'Pasar',
              symbol,
              ['BTCUSD', 'XAUUSD'],
              running ? null : (value) => setState(() => symbol = value!),
            ),
          ],
          const SizedBox(height: 24),
          SizedBox(
            height: 62,
            child: FilledButton.icon(
              key: const Key('primary-session-button'),
              onPressed: running
                  ? _stop
                  : startEnabled
                  ? _start
                  : null,
              style: FilledButton.styleFrom(
                backgroundColor: running
                    ? const Color(0xFF23323C)
                    : AppColor.green,
                foregroundColor: running ? AppColor.text : AppColor.background,
                side: running ? const BorderSide(color: AppColor.border) : null,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                textStyle: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              icon: Icon(
                running ? Icons.stop_circle_outlined : Icons.play_arrow_rounded,
                size: 28,
              ),
              label: Text(
                engine.busy
                    ? 'Memuat...'
                    : running
                    ? 'Berhenti'
                    : 'Mulai',
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            botMode
                ? running
                      ? 'Buka MT5 dan tekan ▶ di atas MT5 untuk mulai trading'
                      : 'Bot trading otomatis · hanya akun demo'
                : overlay
                ? 'Saran saja · keputusan entry tetap di tangan Anda'
                : paper
                ? 'Posisi paper tersimpan saat aplikasi ditutup'
                : 'Data replay adalah simulasi',
            textAlign: TextAlign.center,
            style: AppFontStyle.muted,
          ),
          if (!overlay) ...[
            const Divider(height: 28, color: AppColor.border),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed:
                      engine.broker.position == null ||
                          engine.mode != 'paper_live'
                      ? null
                      : engine.closePosition,
                  icon: const Icon(Icons.close),
                  label: const Text('Tutup paper'),
                ),
                OutlinedButton.icon(
                  onPressed: () {
                    if (!engine.broker.killSwitch) _stop();
                    engine.setKillSwitch(!engine.broker.killSwitch);
                  },
                  icon: const Icon(Icons.emergency),
                  label: Text(
                    engine.broker.killSwitch
                        ? 'Reset kill switch'
                        : 'Kill switch',
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: _riskSettings,
                  icon: const Icon(Icons.tune),
                  label: const Text('Risiko'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _modeChoice(String value, String label, bool running) => ChoiceChip(
    label: Text(label),
    selected: selectedMode == value,
    onSelected: running ? null : (_) => setState(() => selectedMode = value),
    selectedColor: AppColor.green.withValues(alpha: 0.16),
    backgroundColor: const Color(0xFF101A23),
    showCheckmark: true,
    checkmarkColor: AppColor.green,
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 9),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
    labelStyle: TextStyle(
      color: selectedMode == value ? AppColor.green : AppColor.text,
      fontWeight: selectedMode == value ? FontWeight.w700 : FontWeight.w500,
      fontSize: 12,
    ),
    side: BorderSide(
      color: selectedMode == value ? AppColor.green : AppColor.border,
    ),
  );

  Widget _overlayGuide() => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: AppColor.surface,
      border: Border.all(color: AppColor.border),
      borderRadius: BorderRadius.circular(22),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Row(
          children: [
            Icon(Icons.route_outlined, color: AppColor.blue, size: 20),
            SizedBox(width: 9),
            Text('Cara memakai overlay', style: AppFontStyle.heading),
          ],
        ),
        const SizedBox(height: 18),
        _guideStep(
          '01',
          'Izinkan panel mengambang',
          'Tekan Mulai, lalu izinkan "Tampilkan di atas aplikasi lain".',
        ),
        _guideStep(
          '02',
          'Pilih simbol di panel',
          'Ketuk judul panel untuk berganti BTCUSD atau XAUUSD. Buka MT5 di sampingnya.',
        ),
        _guideStep(
          '03',
          'Baca saran lalu input manual',
          'Geser panel untuk Prediksi, Rencana entry, dan Berita. Ketik entry/SL/TP sendiri di MT5.',
          last: true,
        ),
        const Divider(height: 26, color: AppColor.border),
        const Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.info_outline_rounded, color: AppColor.muted, size: 18),
            SizedBox(width: 9),
            Expanded(
              child: Text(
                'Panel hanya menampilkan saran dari data publik M15/M30/H1/H4 dan tidak membaca atau mengisi MT5. Harga publik bisa berbeda dari broker; periksa sebelum entry.',
                style: AppFontStyle.muted,
              ),
            ),
          ],
        ),
      ],
    ),
  );

  Widget _botStatus() {
    final summary = bot['summary'] is Map
        ? Map<String, Object?>.from(bot['summary'] as Map)
        : const <String, Object?>{};
    final trading = bot['running'] == true;
    final history = (summary['history'] as List?) ?? const [];
    return _panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                trading ? Icons.smart_toy : Icons.smart_toy_outlined,
                color: trading ? AppColor.green : AppColor.muted,
                size: 20,
              ),
              const SizedBox(width: 9),
              Text(
                !overlayActive
                    ? 'Bot belum disiapkan'
                    : trading
                    ? 'Bot sedang trading'
                    : 'Bot siap · tekan ▶ di MT5',
                style: AppFontStyle.heading,
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (!accessibilityOn)
            _notice(
              'Aksesibilitas "Trading Bot Auto" belum aktif. Tekan Mulai untuk membuka pengaturannya.',
              AppColor.amber,
            ),
          if (overlayActive) ...[
            Text(
              bot['status']?.toString() ?? 'Memuat...',
              style: AppFontStyle.body,
            ),
            if (summary['today_line'] != null) ...[
              const SizedBox(height: 8),
              Text(summary['today_line'].toString(), style: AppFontStyle.body),
            ],
          ],
          const SizedBox(height: 8),
          Text(
            summary['limits_line']?.toString() ??
                '0.01 lot · SL maks -\$6.00 · rugi harian maks -\$10.00',
            style: AppFontStyle.muted,
          ),
          if (history.isNotEmpty) ...[
            const Divider(height: 24, color: AppColor.border),
            const Text(
              'Trade terakhir (estimasi harga publik)',
              style: AppFontStyle.muted,
            ),
            const SizedBox(height: 6),
            for (final item in history.whereType<Map>())
              Text(
                '${item['side']} · ${(item['r'] as num).toStringAsFixed(2)}R · '
                '${(item['pnl'] as num) >= 0 ? '+' : '-'}\$${(item['pnl'] as num).abs().toStringAsFixed(2)} · ${item['exit']}',
                style: AppFontStyle.body,
              ),
          ],
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _showScreenDump,
            icon: const Icon(Icons.article_outlined),
            label: const Text('Lihat rekaman layar MT5'),
          ),
        ],
      ),
    );
  }

  Widget _botGuide() => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: AppColor.surface,
      border: Border.all(color: AppColor.border),
      borderRadius: BorderRadius.circular(22),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Row(
          children: [
            Icon(Icons.route_outlined, color: AppColor.blue, size: 20),
            SizedBox(width: 9),
            Text('Cara memakai Auto Bot', style: AppFontStyle.heading),
          ],
        ),
        const SizedBox(height: 18),
        _guideStep(
          '01',
          'Siapkan izin',
          'Tekan Mulai. Izinkan "Tampilkan di atas aplikasi lain" dan aktifkan aksesibilitas "Trading Bot Auto".',
        ),
        _guideStep(
          '02',
          'Uji dulu (wajib pertama kali)',
          'Buka chart XAUUSD di MT5, lalu TEKAN LAMA tombol ▶. Bot mengisi formulir BUY tanpa mengirim. '
              'Hasilnya tampil di bawah tombol; rekaman layar bisa dilihat di sini.',
        ),
        _guideStep(
          '03',
          'Mulai di akun demo',
          'Buka menu ☰ MT5 sampai nama server demo terlihat (mis. Exness-MT5Trial), tekan ▶, lalu kembali ke chart XAUUSD.',
        ),
        _guideStep(
          '04',
          'Berhenti',
          'Tekan ■. Bot berhenti membuka trade; posisi yang masih terbuka tetap dijaga SL/TP di broker.',
          last: true,
        ),
        const Divider(height: 26, color: AppColor.border),
        const Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.shield_outlined, color: AppColor.muted, size: 18),
            SizedBox(width: 9),
            Expanded(
              child: Text(
                'Pengaman: 1 posisi sekaligus, 0.01 lot, SL wajib (maks ±\$6), TP maks 1,5× risiko, '
                'maks 4 trade/hari, berhenti setelah rugi \$10 atau 2 kali rugi beruntun, jeda 30 menit setelah rugi, '
                'hanya jam London/New York, tidak saat blackout berita USD. Posisi ditutup lebih awal setelah 90 menit, '
                'saat sinyal berbalik, atau saat profit berbalik. Strategi belum terbukti untung; ini untuk uji demo.',
                style: AppFontStyle.muted,
              ),
            ),
          ],
        ),
      ],
    ),
  );

  Widget _trackRecord() => _panel(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Rekam jejak saran', style: AppFontStyle.heading),
        const SizedBox(height: 6),
        const Text(
          'Setiap sinyal dan rencana diikuti sampai harga publik menyentuh TP atau SL. R = kelipatan risiko. Buka lagi aplikasi untuk memperbarui.',
          style: AppFontStyle.muted,
        ),
        const SizedBox(height: 12),
        if (trackReport.isEmpty)
          const Text(
            'Belum ada hasil. Jalankan overlay agar saran mulai dicatat.',
            style: AppFontStyle.muted,
          ),
        for (final line in trackReport)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(line, style: AppFontStyle.body),
          ),
        if (trackReport.isNotEmpty && trackJournal != null)
          Text('Detail CSV: $trackJournal', style: AppFontStyle.muted),
      ],
    ),
  );

  Widget _guideStep(
    String number,
    String title,
    String detail, {
    bool last = false,
  }) => Padding(
    padding: EdgeInsets.only(bottom: last ? 0 : 16),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 32,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: AppColor.blue.withValues(alpha: 0.13),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            number,
            style: const TextStyle(
              color: AppColor.blue,
              fontSize: 11,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: AppColor.text,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                detail,
                style: const TextStyle(
                  color: AppColor.muted,
                  fontSize: 12.5,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _chart() => _panel(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text('Grafik harga', style: AppFontStyle.heading),
            ),
            Text(engine.symbol, style: AppFontStyle.muted),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          engine.lastPrice == null ? '—' : '\$' + _number(engine.lastPrice!),
          style: AppFontStyle.number,
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: math.max(220, math.min(320, context.height * 0.34)),
          child: engine.chart.isEmpty
              ? const Center(
                  child: Text(
                    'Tekan Mulai untuk melihat candle',
                    style: AppFontStyle.muted,
                  ),
                )
              : CustomPaint(
                  size: Size.infinite,
                  painter: CandlePainter(engine.chart),
                ),
        ),
        const SizedBox(height: 8),
        Text(
          engine.source +
              ' · ' +
              engine.processed.toString() +
              ' candle diproses',
          style: AppFontStyle.muted,
        ),
      ],
    ),
  );

  Widget _signal() {
    final signal = engine.signal;
    return _panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Model lokal', style: AppFontStyle.heading),
          const SizedBox(height: 14),
          Text(
            signal.buy ? 'BUY' : 'HOLD',
            style: TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.bold,
              color: signal.buy ? AppColor.green : AppColor.amber,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Skor naik: ' + (signal.probability * 100).toStringAsFixed(1) + '%',
            style: AppFontStyle.body,
          ),
          const SizedBox(height: 6),
          const Text(
            'Model dilatih dari candle sebelumnya; skor bukan jaminan pergerakan harga.',
            style: AppFontStyle.muted,
          ),
          if (engine.mode == 'paper_live' && engine.paperScenario != null) ...[
            const SizedBox(height: 10),
            Text(
              'Filter paper: ${engine.paperScenario!['state']} · ${engine.paperScenario!['detail']}',
              style: AppFontStyle.muted,
            ),
          ],
          const Divider(height: 28, color: AppColor.border),
          const Text('Timeframe', style: AppFontStyle.heading),
          if (signal.views.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('Menunggu data', style: AppFontStyle.muted),
            ),
          for (final view in signal.views)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  Expanded(child: Text(view.label, style: AppFontStyle.body)),
                  Text(
                    view.up ? 'Naik' : 'Turun',
                    style: TextStyle(
                      color: view.up ? AppColor.green : AppColor.red,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    (view.probability * 100).toStringAsFixed(0) + '%',
                    style: AppFontStyle.muted,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _stats() {
    final broker = engine.broker;
    final pnl = broker.trades.fold<double>(0, (sum, trade) => sum + trade.pnl);
    final wins = broker.trades.where((trade) => trade.pnl > 0).length;
    final items = [
      ('Saldo paper', '\$' + _number(broker.balance)),
      if (broker is ManagedPaperBroker)
        ('Equity paper', '\$' + _number(broker.equity)),
      (
        'Posisi',
        broker.position == null
            ? 'Tidak ada'
            : broker.position!.quantity.toStringAsFixed(4) +
                  ' ' +
                  broker.position!.symbol,
      ),
      ('Net PnL', '\$' + _number(pnl)),
      (
        'Win rate',
        broker.trades.isEmpty
            ? '—'
            : (wins / broker.trades.length * 100).toStringAsFixed(0) + '%',
      ),
      ('Transaksi', broker.trades.length.toString()),
      ('Risiko / trade', (broker.riskPerTrade * 100).toStringAsFixed(1) + '%'),
    ];
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      children: items
          .map(
            (item) => SizedBox(
              width: context.width < 700 ? (context.width - 44) / 2 : 205,
              child: _panel(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.$1, style: AppFontStyle.muted),
                    const SizedBox(height: 8),
                    Text(item.$2, style: AppFontStyle.heading),
                  ],
                ),
              ),
            ),
          )
          .toList(),
    );
  }

  Widget _trades() => _panel(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Riwayat paper trade', style: AppFontStyle.heading),
        const SizedBox(height: 12),
        if (engine.broker.trades.isEmpty)
          const Text('Belum ada transaksi', style: AppFontStyle.muted),
        for (final trade in engine.broker.trades.take(10))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    trade.position.symbol + ' · ' + trade.reason,
                    style: AppFontStyle.body,
                  ),
                ),
                Text(
                  (trade.pnl >= 0 ? '+' : '') +
                      '\$' +
                      trade.pnl.toStringAsFixed(2),
                  style: TextStyle(
                    color: trade.pnl >= 0 ? AppColor.green : AppColor.red,
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
  );

  Future<void> _riskSettings() async {
    final risk = TextEditingController(
      text: (engine.broker.riskPerTrade * 100).toString(),
    );
    final daily = TextEditingController(
      text: (engine.broker.dailyLossLimit * 100).toString(),
    );
    final save = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Batas risiko paper'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: risk,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Risiko per trade (%)',
              ),
            ),
            TextField(
              controller: daily,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Batas rugi harian (%)',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
    if (save == true) {
      final a = double.tryParse(risk.text);
      final b = double.tryParse(daily.text);
      if (a != null && b != null && a > 0 && a <= 5 && b > 0 && b <= 5) {
        engine.setRisk(a / 100, b / 100);
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Masukkan nilai lebih dari 0 sampai 5%'),
          ),
        );
      }
    }
    risk.dispose();
    daily.dispose();
  }

  String _number(double value) =>
      value.toStringAsFixed(value.abs() >= 100 ? 2 : 4);
}

class CandlePainter extends CustomPainter {
  CandlePainter(this.candles);
  final List<Candle> candles;
  @override
  void paint(Canvas canvas, Size size) {
    if (candles.isEmpty) return;
    final high = candles.map((c) => c.high).reduce(math.max);
    final low = candles.map((c) => c.low).reduce(math.min);
    final range = math.max(high - low, 0.000001);
    double y(double price) => 12 + (high - price) / range * (size.height - 24);
    final grid = Paint()
      ..color = AppColor.border
      ..strokeWidth = 1;
    for (var i = 1; i <= 3; i++) {
      final gy = size.height * i / 4;
      canvas.drawLine(Offset(0, gy), Offset(size.width, gy), grid);
    }
    final step = size.width / candles.length;
    final bodyWidth = math.max(1.0, math.min(8.0, step * 0.65));
    for (var i = 0; i < candles.length; i++) {
      final candle = candles[i];
      final x = (i + 0.5) * step;
      final paint = Paint()
        ..color = candle.close >= candle.open ? AppColor.green : AppColor.red
        ..strokeWidth = 1;
      canvas.drawLine(
        Offset(x, y(candle.high)),
        Offset(x, y(candle.low)),
        paint,
      );
      canvas.drawRect(
        Rect.fromLTRB(
          x - bodyWidth / 2,
          math.min(y(candle.open), y(candle.close)),
          x + bodyWidth / 2,
          math.max(y(candle.open), y(candle.close)) + 1,
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant CandlePainter oldDelegate) =>
      oldDelegate.candles != candles;
}
