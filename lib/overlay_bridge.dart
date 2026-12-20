import 'dart:io';
import 'package:flutter/services.dart';

class OverlayBridge {
  static const _channel = MethodChannel('trading_bot/overlay');

  static bool get supported => Platform.isAndroid;

  static Future<bool> accessibilityEnabled() async =>
      await _channel.invokeMethod<bool>('accessibilityEnabled') ?? false;

  static Future<bool> monitoring() async =>
      await _channel.invokeMethod<bool>('monitoring') ?? false;

  static Future<String> signal() async =>
      await _channel.invokeMethod<String>('monitorSignal') ?? 'Menunggu data';

  static Future<void> openAccessibilitySettings() =>
      _channel.invokeMethod<void>('openAccessibilitySettings');

  static Future<void> start() =>
      _channel.invokeMethod<void>('startMonitoring');

  static Future<void> stop() => _channel.invokeMethod<void>('stopMonitoring');
}
