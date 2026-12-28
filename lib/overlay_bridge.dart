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

  static Future<void> start() => _channel.invokeMethod<void>('startMonitoring');

  static Future<void> stop() => _channel.invokeMethod<void>('stopMonitoring');
}
