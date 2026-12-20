import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trading_bot/main.dart';
import 'package:trading_bot/overlay_bridge.dart';

void main() {
  testWidgets('phone waits for viewport metrics before laying out', (
    tester,
  ) async {
    tester.view.physicalSize = Size.zero;
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(const TradingBotApp());
    expect(tester.takeException(), isNull);
    tester.view.physicalSize = const Size(390, 844);
    await tester.pump();
    expect(find.text('Trading Bot'), findsOneWidget);
  });

  testWidgets('phone starts without backend pairing', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(const TradingBotApp());
    expect(find.text('Pilih mode'), findsOneWidget);
    expect(find.text('Hubungkan ke komputer'), findsNothing);
    expect(find.text('Mulai'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dashboard renders local controls', (tester) async {
    await tester.pumpWidget(const TradingBotApp());
    expect(find.text('Trading Bot'), findsOneWidget);
    expect(find.text('Pilih mode'), findsOneWidget);
    expect(find.byKey(const Key('primary-session-button')), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const Key('primary-session-button'))).height,
      62,
    );
    if (OverlayBridge.supported) {
      expect(find.text('Saran langsung di chart'), findsOneWidget);
      expect(find.text('Cara memakai overlay'), findsOneWidget);
    }
  });
}
