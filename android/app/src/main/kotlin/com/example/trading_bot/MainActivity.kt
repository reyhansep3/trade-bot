package com.example.trading_bot

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "trading_bot/overlay")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "overlayPermission" -> result.success(canDrawOverlays())
                    "monitoring" -> result.success(SignalService.running)
                    "monitorSignal" -> result.success(SignalService.latestSignal)
                    "accessibilityEnabled" -> result.success(accessibilityEnabled())
                    "openAccessibilitySettings" -> {
                        startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
                        result.success(null)
                    }
                    "botSummary" -> result.success(
                        mapOf(
                            "enabled" to (SignalService.running && AutoBot.enabled),
                            "running" to AutoBot.running,
                            "status" to AutoBot.status,
                            "summary" to AutoBot.summary,
                        ),
                    )
                    "lastScreenDump" -> {
                        val latest = File(filesDir, "mt5_screens").listFiles()
                            ?.maxByOrNull { it.name }
                        result.success(latest?.let { mapOf("name" to it.name, "text" to it.readText()) })
                    }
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
                        val autoBot = call.argument<Boolean>("autoBot") == true
                        if (autoBot && !accessibilityEnabled()) {
                            result.error(
                                "ACCESSIBILITY_REQUIRED",
                                "Aktifkan aksesibilitas 'Trading Bot Auto' untuk bot otomatis",
                                null,
                            )
                        } else if (SignalService.running && AutoBot.enabled != autoBot) {
                            result.error(
                                "ALREADY_RUNNING",
                                "Hentikan mode yang sedang berjalan dulu",
                                null,
                            )
                        } else if (!canDrawOverlays()) {
                            result.error(
                                "OVERLAY_REQUIRED",
                                "Izinkan 'Tampilkan di atas aplikasi lain' untuk Trading Bot",
                                null,
                            )
                        } else {
                            try {
                                AutoBot.enabled = autoBot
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

    private fun accessibilityEnabled(): Boolean {
        val enabled = Settings.Secure.getString(
            contentResolver,
            Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES,
        ) ?: return false
        return enabled.split(':').any {
            it.equals("$packageName/${MT5AutoTradeService::class.java.name}", true) ||
                it.equals("$packageName/.MT5AutoTradeService", true)
        }
    }
}
