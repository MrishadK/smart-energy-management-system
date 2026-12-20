package com.example.supply

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.Color
import android.os.Build
import android.os.IBinder
import android.util.Log
import androidx.core.app.NotificationCompat
import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedReader
import java.io.InputStreamReader
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.time.Instant
import java.time.ZoneId
import java.time.ZonedDateTime
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.TimeUnit
import kotlin.math.abs

/**
 * Lightweight native Android ForegroundService that polls Supabase every 5 s
 * even after the Flutter app is completely swiped away from Recent Apps.
 */
class KeravoltLiveService : Service() {

    companion object {
        const val TAG = "KeravoltLiveService"
        const val PREFS_NAME = "keravolt_live_prefs"
        const val CHANNEL_ID = "keravolt_live"
        const val CHANNEL_NAME = "Live Telemetry"
        const val NOTIFICATION_ID = 1000

        const val ACTION_START = "com.example.supply.action.START_LIVE"
        const val ACTION_STOP = "com.example.supply.action.STOP_LIVE"

        const val KEY_ENABLED = "enabled"
        const val KEY_URL = "supabase_url"
        const val KEY_API_KEY = "supabase_api_key"
        const val KEY_DEVICE_ID = "device_id"
        const val KEY_ACCESS_TOKEN = "access_token"
        const val KEY_REFRESH_TOKEN = "refresh_token"
        const val KEY_TOKEN_ROTATED = "token_rotated"
        const val KEY_KSEB_THRESHOLD = "kseb_threshold"
        const val KEY_INVERTER_RATING_VA = "inverter_rating_va"

        fun saveConfig(
            context: Context,
            supabaseUrl: String,
            apiKey: String,
            deviceId: String,
            accessToken: String,
            refreshToken: String,
            ksebThreshold: Double,
            inverterRatingVa: Double,
        ) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            prefs.edit()
                .putBoolean(KEY_ENABLED, true)
                .putString(KEY_URL, supabaseUrl.trimEnd('/'))
                .putString(KEY_API_KEY, apiKey)
                .putString(KEY_DEVICE_ID, deviceId)
                .putString(KEY_ACCESS_TOKEN, accessToken)
                .putString(KEY_REFRESH_TOKEN, refreshToken)
                .putBoolean(KEY_TOKEN_ROTATED, false)
                .putFloat(KEY_KSEB_THRESHOLD, ksebThreshold.toFloat())
                .putFloat(KEY_INVERTER_RATING_VA, inverterRatingVa.toFloat())
                .apply()
        }

        fun clearConfig(context: Context) {
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putBoolean(KEY_ENABLED, false)
                .remove(KEY_ACCESS_TOKEN)
                .remove(KEY_REFRESH_TOKEN)
                .putBoolean(KEY_TOKEN_ROTATED, false)
                .apply()
        }

        fun consumeRotatedRefreshToken(context: Context): String? {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            if (!prefs.getBoolean(KEY_TOKEN_ROTATED, false)) return null
            val token = prefs.getString(KEY_REFRESH_TOKEN, null)
            prefs.edit().putBoolean(KEY_TOKEN_ROTATED, false).apply()
            return if (token.isNullOrBlank()) null else token
        }
    }

    private var scheduler: ScheduledExecutorService? = null
    private var lastTitle: String = "Keravolt Live Monitor"
    private var lastBody: String = "Connecting to latest telemetry..."
    @Volatile
    private var isRunning = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        ensureChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            clearConfig(this)
            stopPolling()
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return START_NOT_STICKY
        }

        val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (!prefs.getBoolean(KEY_ENABLED, false)) {
            stopSelf()
            return START_NOT_STICKY
        }

        val initialNotification = buildNotification(lastTitle, lastBody)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                startForeground(
                    NOTIFICATION_ID,
                    initialNotification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
                )
            } else {
                startForeground(NOTIFICATION_ID, initialNotification)
            }
        } catch (e: Exception) {
            Log.e(TAG, "Failed to enter foreground: ${e.message}")
            stopSelf()
            return START_NOT_STICKY
        }

        startPolling()
        return START_STICKY
    }

    override fun onDestroy() {
        stopPolling()
        super.onDestroy()
    }

    private fun startPolling() {
        if (isRunning) return
        isRunning = true
        val exec = Executors.newSingleThreadScheduledExecutor()
        scheduler = exec
        exec.scheduleAtFixedRate(
            {
                runCatching { pollOnce() }.onFailure { err ->
                    Log.w(TAG, "Telemetry poll error: ${err.message}")
                }
            },
            0L,
            5L,
            TimeUnit.SECONDS,
        )
    }

    private fun stopPolling() {
        isRunning = false
        scheduler?.shutdownNow()
        scheduler = null
    }

    private fun pollOnce() {
        val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (!prefs.getBoolean(KEY_ENABLED, false)) return

        val url = prefs.getString(KEY_URL, null) ?: return
        val apiKey = prefs.getString(KEY_API_KEY, null) ?: return
        val deviceId = prefs.getString(KEY_DEVICE_ID, "ESP32_MAIN_GATEWAY") ?: "ESP32_MAIN_GATEWAY"
        var accessToken = prefs.getString(KEY_ACCESS_TOKEN, null)
        val refreshToken = prefs.getString(KEY_REFRESH_TOKEN, null)
        val ksebThreshold = prefs.getFloat(KEY_KSEB_THRESHOLD, 230.0f).toDouble()
        val inverterRatingVa = prefs.getFloat(KEY_INVERTER_RATING_VA, 1350.0f).toDouble()

        if (accessToken.isNullOrBlank()) {
            if (!refreshToken.isNullOrBlank()) {
                accessToken = tryRefreshSession(url, apiKey, refreshToken)
            }
            if (accessToken.isNullOrBlank()) {
                updateNotification("Keravolt Live Monitor", "Open app once to sign in and resume live updates")
                return
            }
        }

        var response = fetchLatestTelemetry(url, apiKey, deviceId, accessToken)
        if (response.code == 401 && !refreshToken.isNullOrBlank()) {
            val newAccess = tryRefreshSession(url, apiKey, refreshToken)
            if (!newAccess.isNullOrBlank()) {
                accessToken = newAccess
                response = fetchLatestTelemetry(url, apiKey, deviceId, accessToken)
            }
        }

        if (response.code !in 200..299 || response.body.isNullOrBlank()) {
            val errHint = if (response.code == 401) "Session expired — open app" else "Waiting for network..."
            updateNotification(lastTitle, errHint)
            return
        }

        val arr = JSONArray(response.body)
        if (arr.length() == 0) {
            updateNotification("Keravolt Live Monitor", "No telemetry rows found yet")
            return
        }

        val row = arr.getJSONObject(0)
        formatAndPush(row, ksebThreshold, inverterRatingVa)
    }

    private data class HttpResult(val code: Int, val body: String?)

    private fun fetchLatestTelemetry(
        baseUrl: String,
        apiKey: String,
        deviceId: String,
        accessToken: String,
    ): HttpResult {
        val endpoint = "$baseUrl/rest/v1/telemetry_data" +
            "?device_id=eq.$deviceId" +
            "&select=created_at,solar_voltage,solar_current,solar_power,battery_voltage," +
            "grid_voltage,grid_current,grid_power,grid_frequency,grid_available,diagnostics" +
            "&order=created_at.desc&limit=1"
        val conn = (URL(endpoint).openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            connectTimeout = 4500
            readTimeout = 4500
            setRequestProperty("apikey", apiKey)
            setRequestProperty("Authorization", "Bearer $accessToken")
            setRequestProperty("Accept", "application/json")
        }
        return try {
            val code = conn.responseCode
            val stream = if (code in 200..299) conn.inputStream else conn.errorStream
            val body = stream?.let { BufferedReader(InputStreamReader(it)).use { r -> r.readText() } }
            HttpResult(code, body)
        } finally {
            conn.disconnect()
        }
    }

    private fun tryRefreshSession(
        baseUrl: String,
        apiKey: String,
        refreshToken: String,
    ): String? {
        val conn = (URL("$baseUrl/auth/v1/token?grant_type=refresh_token").openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            doOutput = true
            connectTimeout = 5000
            readTimeout = 5000
            setRequestProperty("apikey", apiKey)
            setRequestProperty("Content-Type", "application/json")
        }
        return try {
            OutputStreamWriter(conn.outputStream).use { w ->
                w.write(JSONObject().put("refresh_token", refreshToken).toString())
                w.flush()
            }
            if (conn.responseCode !in 200..299) return null
            val text = BufferedReader(InputStreamReader(conn.inputStream)).use { it.readText() }
            val obj = JSONObject(text)
            val newAccess = obj.optString("access_token", "")
            val newRefresh = obj.optString("refresh_token", "")
            if (newAccess.isBlank()) return null

            getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE).edit()
                .putString(KEY_ACCESS_TOKEN, newAccess)
                .apply {
                    if (newRefresh.isNotBlank()) {
                        putString(KEY_REFRESH_TOKEN, newRefresh)
                        putBoolean(KEY_TOKEN_ROTATED, true)
                    }
                }
                .apply()
            newAccess
        } catch (e: Exception) {
            Log.w(TAG, "Token refresh failed: ${e.message}")
            null
        } finally {
            conn.disconnect()
        }
    }

    private fun optDoubleOrNull(obj: JSONObject?, key: String): Double? {
        if (obj == null || !obj.has(key) || obj.isNull(key)) return null
        val v = obj.optDouble(key, Double.NaN)
        return if (v.isFinite()) v else null
    }

    private fun formatAndPush(row: JSONObject, ksebThreshold: Double, inverterRatingVa: Double) {
        val diag = row.optJSONObject("diagnostics")
        val rawSv = optDoubleOrNull(row, "solar_voltage")
        val rawSc = optDoubleOrNull(row, "solar_current")
        val rawSp = optDoubleOrNull(row, "solar_power")
        val rawBv = optDoubleOrNull(row, "battery_voltage")
        val rawGv = optDoubleOrNull(row, "grid_voltage")
        val rawGc = optDoubleOrNull(row, "grid_current")
        val rawGp = optDoubleOrNull(row, "grid_power")
        val rawGf = optDoubleOrNull(row, "grid_frequency")
        val gridAvailFlag = if (row.isNull("grid_available")) true else row.optBoolean("grid_available", true)
        val pzemValid = if (diag != null && diag.has("pzem_sensor_valid")) diag.optBoolean("pzem_sensor_valid", true) else true

        val istHour = ZonedDateTime.now(ZoneId.of("Asia/Kolkata")).hour
        val isNight = istHour < 6 || istHour >= 19

        // Match Flutter app small zero-offset drift handling for ACS712-30A
        val cFault = diag?.optString("current_fault", "")?.trim()?.lowercase() ?: ""
        var rawUnfilt = optDoubleOrNull(diag, "current_unfiltered_a")
        if (rawUnfilt == null) {
            val cAdc = optDoubleOrNull(diag, "current_adc_v")
            val cZero = optDoubleOrNull(diag, "current_zero_v")
            val cSens = optDoubleOrNull(diag, "current_sensitivity_v_per_a")
            if (cAdc != null && cZero != null && cSens != null && cSens > 0) {
                rawUnfilt = (cAdc - cZero) / cSens
            }
        }
        val smallDrift = rawSv != null && rawSv >= 10.0 && rawSc == null &&
            cFault == "reverse_or_offset_error" && rawUnfilt != null &&
            rawUnfilt in -1.2..0.1

        val pvV = if (rawSv != null) {
            if (rawSv < 10.0) 0.0 else rawSv
        } else if (isNight) 0.0 else null

        val pvW = when {
            smallDrift -> 0.0
            rawSv != null && rawSv < 10.0 -> 0.0
            rawSp != null -> abs(rawSp)
            rawSv != null && rawSc != null -> abs(rawSv * rawSc)
            isNight -> 0.0
            else -> null
        }

        val acPresent = pzemValid && gridAvailFlag && rawGv != null && rawGv > 5.0
        val acPart = when {
            !pzemValid -> "AC: Unavailable"
            !acPresent -> "AC: 0 W (Off)"
            rawGp == null -> "AC: W Unavail. (${rawGv!!.toInt()} V)"
            else -> {
                val va = if (rawGc != null) rawGv!! * abs(rawGc) else abs(rawGp)
                val hzSd = optDoubleOrNull(diag, "ac_source_frequency_sd_hz")
                val src = classifySource(
                    gv = rawGv!!,
                    gp = abs(rawGp),
                    va = va,
                    gf = rawGf ?: 0.0,
                    bv = rawBv,
                    pvW = pvW ?: 0.0,
                    hzSd = hzSd,
                    espHint = diag?.optString("ac_source", "") ?: "",
                    ksebThreshold = ksebThreshold,
                    inverterRatingVa = inverterRatingVa,
                )
                "AC: ${abs(rawGp).toInt()} W (${rawGv.toInt()} V · $src)"
            }
        }

        val pvVText = if (pvV == null) "Unavail." else String.format("%.1f V", pvV)
        val pvWText = when {
            pvW == null -> if (isNight) "0 W (Night)" else "Unavail."
            isNight && pvW < 1.0 -> "0 W (Night)"
            else -> "${pvW.toInt()} W"
        }

        val ageSuffix = formatAge(row.optString("created_at", ""))
        val body = "Solar: $pvVText · $pvWText$ageSuffix"
        updateNotification(acPart, body)
    }

    private fun classifySource(
        gv: Double,
        gp: Double,
        va: Double,
        gf: Double,
        bv: Double?,
        pvW: Double,
        hzSd: Double?,
        espHint: String,
        ksebThreshold: Double,
        inverterRatingVa: Double,
    ): String {
        var score = 0.0
        val overloaded = va > inverterRatingVa || gp > inverterRatingVa * 0.96
        if (overloaded) score += 6.0

        if (hzSd != null) {
            if (hzSd >= 0.050) score += 3.0
            else if (hzSd <= 0.025 && abs(gf - 50.0) <= 0.08 && gv < ksebThreshold && !overloaded) {
                score -= 2.0
            }
        }

        if (bv != null && bv > 6.0 && pvW < 20.0 && gp >= 80.0) {
            if (bv < 12.15) score -= 2.5
            else if (bv >= 13.0) score += 2.0
        }

        score += when {
            gv < 195.0 -> 2.5
            gv >= ksebThreshold + 3.0 -> 4.0
            gv >= ksebThreshold -> 2.5
            gv >= 210.0 -> -1.0
            else -> 0.0
        }

        if (!overloaded) {
            val h = espHint.lowercase()
            if (h.contains("grid") || h.contains("kseb")) score += 0.5
            else if (h.contains("inverter")) score -= 0.5
        }

        return when {
            score >= 0.75 -> "KSEB"
            score <= -0.75 -> "Inverter"
            else -> if (gv < ksebThreshold) "Inverter" else "KSEB"
        }
    }

    private fun formatAge(iso: String): String {
        if (iso.isBlank()) return ""
        return try {
            val created = Instant.parse(iso)
            val ageSec = (Instant.now().epochSecond - created.epochSecond).coerceAtLeast(0)
            when {
                ageSec <= 25 -> " · Live"
                ageSec < 60 -> " · ${ageSec}s ago"
                ageSec < 3600 -> " · ${ageSec / 60}m ago"
                else -> " · ${ageSec / 3600}h ago"
            }
        } catch (_: Exception) {
            ""
        }
    }

    private fun updateNotification(title: String, body: String) {
        if (title == lastTitle && body == lastBody) return
        lastTitle = title
        lastBody = body
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.notify(NOTIFICATION_ID, buildNotification(title, body))
    }

    private fun ensureChannel() {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val existing = nm.getNotificationChannel(CHANNEL_ID)
        if (existing == null) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                CHANNEL_NAME,
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "Ongoing silent status showing AC load, solar voltage and production"
                setShowBadge(false)
                enableVibration(false)
                setSound(null, null)
            }
            nm.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(title: String, body: String): Notification {
        val launchIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val contentPending = PendingIntent.getActivity(
            this,
            0,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val stopIntent = Intent(this, KeravoltLiveService::class.java).apply {
            action = ACTION_STOP
        }
        val stopPending = PendingIntent.getService(
            this,
            1,
            stopIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setColor(Color.parseColor("#10B981"))
            .setContentTitle(title)
            .setContentText(body)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setShowWhen(true)
            .setContentIntent(contentPending)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .addAction(0, "Stop", stopPending)
            .build()
    }
}
