package com.example.trading_bot

import android.content.Intent
import android.net.Uri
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
                    "overlayPermission" -> result.success(canDrawOverlays())
                    "monitoring" -> result.success(SignalService.running)
                    "monitorSignal" -> result.success(SignalService.latestSignal)
                    "openOverlaySettings" -> {
                        startActivity(
                            Intent(
                                Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                                Uri.parse("package:$packageName"),
                            ),
                        )
                        result.success(null)
                    }
                    "startMonitoring" -> {
                        if (!canDrawOverlays()) {
                            result.error(
                                "OVERLAY_REQUIRED",
                                "Izinkan 'Tampilkan di atas aplikasi lain' untuk Trading Bot",
                                null,
                            )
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

    private fun canDrawOverlays(): Boolean = Settings.canDrawOverlays(this)
}
