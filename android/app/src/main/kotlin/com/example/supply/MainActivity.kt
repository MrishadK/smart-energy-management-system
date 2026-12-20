package com.example.supply

import android.content.Intent
import android.os.Build
import android.os.Bundle
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "com.example.supply/live_service"
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startLiveService" -> {
                        val url = call.argument<String>("supabaseUrl")
                        val apiKey = call.argument<String>("supabaseApiKey")
                        val deviceId = call.argument<String>("deviceId") ?: "ESP32_MAIN_GATEWAY"
                        val accessToken = call.argument<String>("accessToken") ?: ""
                        val refreshToken = call.argument<String>("refreshToken") ?: ""
                        val ksebThreshold = call.argument<Double>("ksebThreshold") ?: 230.0
                        val inverterRatingVa = call.argument<Double>("inverterRatingVa") ?: 1350.0

                        if (url.isNullOrBlank() || apiKey.isNullOrBlank()) {
                            result.error("INVALID_ARGS", "Missing Supabase config", null)
                            return@setMethodCallHandler
                        }

                        KeravoltLiveService.saveConfig(
                            context = applicationContext,
                            supabaseUrl = url,
                            apiKey = apiKey,
                            deviceId = deviceId,
                            accessToken = accessToken,
                            refreshToken = refreshToken,
                            ksebThreshold = ksebThreshold,
                            inverterRatingVa = inverterRatingVa,
                        )
                        val intent = Intent(applicationContext, KeravoltLiveService::class.java).apply {
                            action = KeravoltLiveService.ACTION_START
                        }
                        runCatching {
                            ContextCompat.startForegroundService(applicationContext, intent)
                            result.success(true)
                        }.onFailure { err ->
                            result.error("START_FAILED", err.message, null)
                        }
                    }

                    "stopLiveService" -> {
                        KeravoltLiveService.clearConfig(applicationContext)
                        val intent = Intent(applicationContext, KeravoltLiveService::class.java).apply {
                            action = KeravoltLiveService.ACTION_STOP
                        }
                        runCatching {
                            stopService(intent)
                        }
                        result.success(true)
                    }

                    "consumeRotatedRefreshToken" -> {
                        result.success(
                            KeravoltLiveService.consumeRotatedRefreshToken(applicationContext),
                        )
                    }

                    else -> result.notImplemented()
                }
            }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        applyOptimalDisplayRefreshRate()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            applyOptimalDisplayRefreshRate()
        }
    }

    @Suppress("DEPRECATION")
    private fun applyOptimalDisplayRefreshRate() {
        runCatching {
            val activeDisplay = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                display ?: windowManager.defaultDisplay
            } else {
                windowManager.defaultDisplay
            } ?: return

            val currentMode = activeDisplay.mode
            val bestMode = activeDisplay.supportedModes
                .filter {
                    it.physicalWidth == currentMode.physicalWidth &&
                        it.physicalHeight == currentMode.physicalHeight
                }
                .maxByOrNull { it.refreshRate }
                ?: currentMode

            val params = window.attributes
            if (params.preferredDisplayModeId != bestMode.modeId ||
                params.preferredRefreshRate != bestMode.refreshRate
            ) {
                params.preferredDisplayModeId = bestMode.modeId
                params.preferredRefreshRate = bestMode.refreshRate
                window.attributes = params
            }
        }
    }
}
