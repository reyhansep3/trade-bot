package com.example.trading_bot

import android.content.ComponentName
import android.content.Intent
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "trading_bot/overlay")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "accessibilityEnabled" -> result.success(accessibilityEnabled())
                    "monitoring" -> result.success(SignalService.running)
                    "monitorSignal" -> result.success(SignalService.latestSignal)
                    "openAccessibilitySettings" -> {
                        startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
                        result.success(null)
                    }
                    "startMonitoring" -> {
                        if (!accessibilityEnabled()) {
                            result.error("ACCESSIBILITY_REQUIRED", "Aktifkan aksesibilitas Trading Bot", null)
                        } else {
                            try {
                                val intent = Intent(this, SignalService::class.java)
                                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                    startForegroundService(intent)
                                } else {
                                    startService(intent)
                                }
                                result.success(null)
                            } catch (error: Exception) {
                                result.error("START_FAILED", error.message, null)
                            }
                        }
                    }
                    "stopMonitoring" -> {
                        stopService(Intent(this, SignalService::class.java))
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun accessibilityEnabled(): Boolean {
        val expected = ComponentName(this, OverlayAccessibilityService::class.java)
        val enabled = Settings.Secure.getString(
            contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES
        ) ?: return false
        return enabled.split(':').any { ComponentName.unflattenFromString(it) == expected }
    }
}
