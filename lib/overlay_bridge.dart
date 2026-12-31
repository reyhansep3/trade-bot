import 'dart:io';
import 'package:flutter/services.dart';

class OverlayBridge {
  static const _channel = MethodChannel('trading_bot/overlay');

  static bool get supported => Platform.isAndroid;

  /// Whether "display over other apps" (SYSTEM_ALERT_WINDOW) is granted.
  static Future<bool> overlayPermission() async =>
      await _channel.invokeMethod<bool>('overlayPermission') ?? false;

  static Future<bool> monitoring() async =>
      await _channel.invokeMethod<bool>('monitoring') ?? false;

  static Future<String> signal() async =>
      await _channel.invokeMethod<String>('monitorSignal') ?? 'Menunggu data';

  static Future<void> openOverlaySettings() =>
      _channel.invokeMethod<void>('openOverlaySettings');

  static Future<void> start({bool autoBot = false}) =>
      _channel.invokeMethod<void>('startMonitoring', {'autoBot': autoBot});

  /// Whether the "Trading Bot Auto" accessibility service is switched on.
  static Future<bool> accessibilityEnabled() async =>
      await _channel.invokeMethod<bool>('accessibilityEnabled') ?? false;

  static Future<void> openAccessibilitySettings() =>
      _channel.invokeMethod<void>('openAccessibilitySettings');

  /// Bot switch, status line and today's numbers, as the service holds them.
  static Future<Map<String, Object?>> botSummary() async =>
      await _channel.invokeMapMethod<String, Object?>('botSummary') ?? {};

  /// Newest MT5 screen layout saved by the bot (dry test, errors).
  static Future<Map<String, Object?>?> lastScreenDump() =>
      _channel.invokeMapMethod<String, Object?>('lastScreenDump');

  static Future<void> stop() => _channel.invokeMethod<void>('stopMonitoring');
}
