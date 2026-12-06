// ============================================================
// UsageAggregatorWorker.kt（UsageMonitorForegroundService クラスを含む）
// 【役割】アプリ使用時間を「1分ごとに」バックグラウンドで監視する常駐サービス
//
// 【仕組み】
//   Android のフォアグラウンドサービスとして動作する。
//   フォアグラウンドサービス = ステータスバーに通知を表示しながら
//   バックグラウンドで継続して動くサービス。
//   60秒ごとに使用時間を集計し、制限を超えたら警告を出す。
//
// 【UsageMonitorService.kt との違い】
//   UsageMonitorService.kt → WorkManager で定期実行（省電力だが遅延あり）
//   UsageAggregatorWorker.kt → フォアグラウンドサービスで常時実行（より正確）
//   両方が動いているが、主にこちらが実際の監視を担う。
//
// 【主要な監視対象アプリ】
//   - YouTube, Instagram, Twitter(X), TikTok
//   - カスタムアプリ（ユーザーが設定画面で追加したもの）
//
// 【制限超過時の動作】
//   - Android通知を送信
//   - OverlayService を起動してオーバーレイ警告を表示
//   - Flutter側（Dart）に showWarningOverlay メッセージを送信
// ============================================================

package com.hien.osikari

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.app.ActivityManager
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.util.Log
import androidx.core.app.NotificationCompat
import android.graphics.BitmapFactory
import androidx.core.app.NotificationManagerCompat

// フォアグラウンドサービス = 通知バーに表示しながらバックグラウンドで動くサービス
class UsageMonitorForegroundService : Service() {
    // 60秒ごとに使用時間をチェックするための Handler
    private val handler = Handler(Looper.getMainLooper())
    private val intervalMs: Long = 60_000L // チェック間隔: 1分（60000ミリ秒）
    // このサービス専用の設定保存場所
    private lateinit var sharedPreferences: SharedPreferences
    // Flutter側と共有する設定保存場所（"flutter." プレフィックスで保存される）
    private lateinit var flutterSharedPreferences: SharedPreferences

    // 型の不一致（ClassCastException）に対応した安全なInt読み込み
    private fun readIntCompat(prefs: SharedPreferences, key: String, defaultValue: Int): Int {
        return try {
            prefs.getInt(key, defaultValue)
        } catch (_: ClassCastException) {
            val raw = try { prefs.all[key] } catch (_: Exception) { null }
            when (raw) {
                is Int -> raw
                is Long -> {
                    if (raw > Int.MAX_VALUE) Int.MAX_VALUE else raw.toInt()
                }
                is Float -> raw.toInt()
                is Double -> raw.toInt()
                is String -> raw.toIntOrNull() ?: defaultValue
                else -> defaultValue
            }
        } catch (_: Exception) {
            defaultValue
        }
    }

    private fun readBoolCompat(prefs: SharedPreferences, key: String, defaultValue: Boolean): Boolean {
        return try {
            prefs.getBoolean(key, defaultValue)
        } catch (_: ClassCastException) {
            val raw = try { prefs.all[key] } catch (_: Exception) { null }
            when (raw) {
                is Boolean -> raw
                is String -> raw.equals("true", ignoreCase = true)
                is Int -> raw != 0
                is Long -> raw != 0L
                else -> defaultValue
            }
        } catch (_: Exception) {
            defaultValue
        }
    }

    private fun readBoolFromAny(keys: List<String>, defaultValue: Boolean = false): Boolean {
        for (key in keys) {
            val flutterRaw = try { flutterSharedPreferences.all[key] } catch (_: Exception) { null }
            if (flutterRaw != null) {
                return readBoolCompat(flutterSharedPreferences, key, defaultValue)
            }

            val appRaw = try { sharedPreferences.all[key] } catch (_: Exception) { null }
            if (appRaw != null) {
                return readBoolCompat(sharedPreferences, key, defaultValue)
            }
        }
        return defaultValue
    }

    private fun loadDayResetMinutesFromPrefs(): Int {
        val minuteKeys = listOf("day_reset_minutes", "flutter.day_reset_minutes")
        for (key in minuteKeys) {
            val flutterHas = try { flutterSharedPreferences.contains(key) } catch (_: Exception) { false }
            if (flutterHas) {
                return readIntCompat(flutterSharedPreferences, key, 0).coerceIn(0, 23 * 60 + 59)
            }

            val appHas = try { sharedPreferences.contains(key) } catch (_: Exception) { false }
            if (appHas) {
                return readIntCompat(sharedPreferences, key, 0).coerceIn(0, 23 * 60 + 59)
            }
        }

        val hourKeys = listOf("day_reset_hour", "flutter.day_reset_hour")
        for (key in hourKeys) {
            val flutterHas = try { flutterSharedPreferences.contains(key) } catch (_: Exception) { false }
            if (flutterHas) {
                return (readIntCompat(flutterSharedPreferences, key, 0).coerceIn(0, 23)) * 60
            }

            val appHas = try { sharedPreferences.contains(key) } catch (_: Exception) { false }
            if (appHas) {
                return (readIntCompat(sharedPreferences, key, 0).coerceIn(0, 23)) * 60
            }
        }

        return 0
    }

    private fun resolveLogicalDayStartTime(endTime: Long, resetMinutes: Int): Long {
        val clamped = resetMinutes.coerceIn(0, 23 * 60 + 59)
        val resetHour = clamped / 60
        val resetMinute = clamped % 60

        val calendar = java.util.Calendar.getInstance().apply {
            timeInMillis = endTime
            set(java.util.Calendar.SECOND, 0)
            set(java.util.Calendar.MILLISECOND, 0)
            set(java.util.Calendar.HOUR_OF_DAY, resetHour)
            set(java.util.Calendar.MINUTE, resetMinute)
        }

        if (endTime < calendar.timeInMillis) {
            calendar.add(java.util.Calendar.DAY_OF_MONTH, -1)
        }

        return calendar.timeInMillis
    }

    override fun onCreate() {
        super.onCreate()
        try {
            sharedPreferences = applicationContext.getSharedPreferences("app_preferences", Context.MODE_PRIVATE)
            flutterSharedPreferences = applicationContext.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            createNotificationChannel()
        } catch (e: Exception) {
            Log.e("UsageMonitorService", "onCreate 初期化で例外: $e")
            e.printStackTrace()
            // If initialization fails, stop the service to avoid crash loops
            try {
                stopSelf()
            } catch (_: Exception) {}
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            startForeground(1001, buildNotification("Screen Time is monitoring"))
            try {
                // mark service as running so callers can verify start success
                sharedPreferences.edit().putBoolean("foreground_service_running", true).apply()
            } catch (e: Exception) {
                Log.w("UsageMonitorService", "foreground_service_running フラグの書き込み失敗: $e")
            }
        } catch (e: Exception) {
            Log.e("UsageMonitorService", "startForeground に失敗しました: $e")
            e.printStackTrace()
            // Stop service gracefully to avoid crashing the whole app process
            try {
                sharedPreferences.edit().putBoolean("foreground_service_running", false).apply()
            } catch (_: Exception) {}
            stopSelf()
            return START_NOT_STICKY
        }

        try {
            handler.post(checkRunnable)
            Log.d("UsageMonitorService", "サービス開始: 1分ごとの集計を開始します")
        } catch (e: Exception) {
            Log.e("UsageMonitorService", "チェックルーチン開始に失敗: $e")
            e.printStackTrace()
            stopSelf()
            return START_NOT_STICKY
        }

        return START_STICKY
    }

    override fun onDestroy() {
        handler.removeCallbacks(checkRunnable)
        stopForeground(true)
        try {
            sharedPreferences.edit().putBoolean("foreground_service_running", false).apply()
        } catch (e: Exception) {
            Log.w("UsageMonitorService", "foreground_service_running フラグのクリア失敗: $e")
        }
        Log.d("UsageMonitorService", "サービス停止")
        super.onDestroy()
    }

    private val checkRunnable = object : Runnable {
        override fun run() {
            try {
                performCheck()
            } catch (e: SecurityException) {
                Log.e("UsageMonitorService", "チェック中に SecurityException: $e")
                e.printStackTrace()
                try {
                    stopSelf()
                } catch (_: Exception) {}
                return
            } catch (e: Exception) {
                Log.w("UsageMonitorService", "チェック中にエラー: $e")
                e.printStackTrace()
            }

            try {
                handler.postDelayed(this, intervalMs)
            } catch (e: Exception) {
                Log.e("UsageMonitorService", "handler.postDelayed に失敗: $e")
                e.printStackTrace()
                try {
                    stopSelf()
                } catch (_: Exception) {}
            }
        }
    }

    private fun performCheck() {
        // Load default target packages
        // TikTok は複数パッケージ版に対応
        val defaultTargetPackages = mapOf(
            "youtube" to "com.google.android.youtube",
            "instagram" to "com.instagram.android",
            "twitter" to "com.twitter.android",
            "tiktok" to "com.ss.android.ugc.tiktok" // Primary TikTok package
        )
        
        // Load custom apps from FlutterSharedPreferences
        val customTargetPackages = loadCustomAppsFromPreferences()
        
        // Combine default and custom apps using toMutableMap to support both
        val targetPackages = (defaultTargetPackages + customTargetPackages).toMutableMap()

        val usageMap = getUsageMapForPackages(targetPackages)
        for ((k, v) in usageMap) {
            val toSave = if (v > Int.MAX_VALUE) Int.MAX_VALUE else v.toInt()
            sharedPreferences.edit().putInt("lastRecordedUsageTime_$k", toSave).apply()
            flutterSharedPreferences.edit().putInt("lastRecordedUsageTime_$k", toSave).apply()
            Log.d("UsageMonitorService", "保存: lastRecordedUsageTime_$k = $toSave ms")
            // Emit event to Flutter if listening
            try {
                val map = mapOf("appKey" to k, "usageMs" to toSave)
                EventBridge.emit(map)
            } catch (e: Exception) {
                Log.w("UsageMonitorService", "emit failed: $e")
            }
        }

        val displayNames = mapOf(
            "youtube" to "YouTube",
            "instagram" to "Instagram",
            "twitter" to "X",
            "tiktok" to "TikTok"
        )

        for ((appKey, pkg) in targetPackages) {
            val usage = usageMap[appKey] ?: 0L
            // Read per-app limit from FlutterSharedPreferences first (keys are prefixed with 'flutter.')
            // Fallback order: flutter.limit_<appKey> -> plain limit_<appKey> -> legacy limitMinutes_<appKey> -> global limitMinutes -> 60
            val limit = try {
                val flutterLimit = readIntCompat(flutterSharedPreferences, "flutter.limit_$appKey", -1)
                val plainFlutterLimit = readIntCompat(flutterSharedPreferences, "limit_$appKey", -1)
                val appPrefsLimit = readIntCompat(sharedPreferences, "limit_$appKey", -1)
                val legacyLimit = readIntCompat(sharedPreferences, "limitMinutes_$appKey", -1)
                val globalLimit = readIntCompat(sharedPreferences, "limitMinutes", 60)
                when {
                    flutterLimit >= 0 -> flutterLimit
                    plainFlutterLimit >= 0 -> plainFlutterLimit
                    appPrefsLimit >= 0 -> appPrefsLimit
                    legacyLimit >= 0 -> legacyLimit
                    else -> globalLimit
                }
            } catch (e: Exception) {
                60
            }
            val limitMs = limit * 60 * 1000L
            val appName = resolveAppDisplayName(appKey)
            val canOverlay = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                android.provider.Settings.canDrawOverlays(applicationContext)
            } else {
                true
            }
            val appInForeground = isAppInForeground()
            // Option 2 behavior: when user is in other apps, prefer native system overlay.
            val shouldUseSystemOverlay = canOverlay && !appInForeground

            Log.d(
                "UsageMonitorService",
                "limit check: app=$appKey usageMs=$usage limitMin=$limit limitMs=$limitMs canOverlay=$canOverlay appInForeground=$appInForeground shouldUseSystemOverlay=$shouldUseSystemOverlay"
            )

            if (usage > limitMs) {
                val lastKey = "lastNotificationTime_$appKey"
                val lastNotified = try { sharedPreferences.getLong(lastKey, 0L) } catch (e: Exception) { 0L }
                val now = System.currentTimeMillis()
                val logicalDayStart = resolveLogicalDayStartTime(now, loadDayResetMinutesFromPrefs())

                // ハードモード（オーバーレイ）をチェック
                val hardModeEnabled = readBoolFromAny(
                    listOf(
                        "hard_mode_enabled",
                        "flutter.hard_mode_enabled"
                    ),
                    false
                )

                val shouldNotify = lastNotified < logicalDayStart

                if (shouldNotify) {
                    Log.d(
                        "UsageMonitorService",
                        "overlay decision: app=$appKey canOverlay=$canOverlay appInForeground=$appInForeground shouldUseSystemOverlay=$shouldUseSystemOverlay hardMode=$hardModeEnabled"
                    )

                    if (shouldUseSystemOverlay) {
                        Log.d("UsageMonitorService", "他アプリ表示中: システムオーバーレイを起動 - $appKey")
                        try {
                            launchBlockScreen(appKey, appName, usage, limit)
                        } catch (e: Exception) {
                            Log.w("UsageMonitorService", "オーバーレイ起動失敗。通常通知へフォールバック: $e")
                            sendNotification(appKey, appName, usage, limit, hardModeEnabled)
                        }
                    } else if (hardModeEnabled) {
                        Log.d("UsageMonitorService", "ハードモード: 警告画面を直接起動 - $appKey")
                        try {
                            launchBlockScreen(appKey, appName, usage, limit)
                        } catch (e: Exception) {
                            Log.w("UsageMonitorService", "警告画面起動失敗: $e")
                            sendNotification(appKey, appName, usage, limit, hardModeEnabled)
                        }
                    } else {
                        // 通常モード: 通知のみ送信
                        sendNotification(appKey, appName, usage, limit, hardModeEnabled)
                    }

                    try { sharedPreferences.edit().putLong(lastKey, now).apply() } catch (_: Exception) {}
                } else {
                    Log.d("UsageMonitorService", "通知スキップ: $appKey は本日通知済み")
                }
            } else {
                Log.d("UsageMonitorService", "limit not exceeded: app=$appKey usageMs=$usage limitMs=$limitMs")
            }
        }
    }

    private fun resolveAppDisplayName(appKey: String): String {
        val defaultNames = mapOf(
            "youtube" to "YouTube",
            "instagram" to "Instagram",
            "twitter" to "X",
            "tiktok" to "TikTok"
        )
        defaultNames[appKey]?.let { return it }

        try {
            // StringSet形式で読む（Flutter shared_preferences はStringSetで保存することがある）
            var customAppsSet: Set<String>? = null
            try {
                customAppsSet = flutterSharedPreferences.getStringSet("flutter.custom_apps", null)
                    ?: flutterSharedPreferences.getStringSet("custom_apps", null)
            } catch (_: Exception) {}

            if (!customAppsSet.isNullOrEmpty()) {
                for (jsonStr in customAppsSet) {
                    val obj = org.json.JSONObject(jsonStr)
                    val id = obj.optString("id", null)
                    val name = obj.optString("name", null)
                    if (id == appKey && !name.isNullOrEmpty()) {
                        Log.d("UsageMonitorService", "カスタムアプリ表示名解決(StringSet): $appKey -> $name")
                        return name
                    }
                }
            } else {
                // String形式フォールバック
                var rawValue: String? = null
                try {
                    rawValue = flutterSharedPreferences.getString("flutter.custom_apps", null)
                        ?: flutterSharedPreferences.getString("custom_apps", null)
                } catch (_: Exception) {}

                if (!rawValue.isNullOrEmpty()) {
                    val jsonArrayString = if (rawValue.contains("!")) rawValue.substringAfter("!") else rawValue
                    val jsonArray = org.json.JSONArray(jsonArrayString)
                    for (i in 0 until jsonArray.length()) {
                        val obj = org.json.JSONObject(jsonArray.getString(i))
                        val id = obj.optString("id", null)
                        val name = obj.optString("name", null)
                        if (id == appKey && !name.isNullOrEmpty()) {
                            Log.d("UsageMonitorService", "カスタムアプリ表示名解決(String): $appKey -> $name")
                            return name
                        }
                    }
                }
            }
        } catch (e: Exception) {
            Log.w("UsageMonitorService", "カスタムアプリ表示名解決エラー: ${e.message}")
        }

        return appKey
    }

    private fun launchBlockScreen(appKey: String, appName: String, usageMs: Long, limitMinutes: Int) {
        val characterId = resolveSelectedCharacter() ?: "default"
        
        // オーバーレイサービスを起動
        val intent = Intent(applicationContext, OverlayService::class.java).apply {
            action = OverlayService.ACTION_SHOW_OVERLAY
            putExtra("appKey", appKey)
            putExtra("appName", appName)
            putExtra("currentUsageMillis", usageMs)
            putExtra("limitMinutes", limitMinutes)
            putExtra("characterId", characterId)
        }
        
        try {
            applicationContext.startService(intent)
            Log.d("UsageMonitorService", "オーバーレイサービス起動: $appName")
        } catch (e: Exception) {
            Log.e("UsageMonitorService", "オーバーレイサービス起動エラー: $e")
        }
    }

    private fun resolveSelectedCharacter(): String? {
        val prefsNames = listOf("FlutterSharedPreferences", "usage_prefs")
        for (name in prefsNames) {
            try {
                val p = applicationContext.getSharedPreferences(name, Context.MODE_PRIVATE)
                val v1 = p.getString("flutter.selected_character", null)
                val v2 = p.getString("selected_character", null)
                val v = if (!v1.isNullOrEmpty()) v1 else v2
                if (!v.isNullOrEmpty()) return v
            } catch (e: Exception) {
                Log.w("UsageMonitorService", "resolveSelectedCharacter failed for $name: $e")
            }
        }
        return null
    }

    private fun loadCustomAppsFromPreferences(): Map<String, String> {
        val result = mutableMapOf<String, String>()
        try {
            Log.d("UsageMonitorService", "=== loadCustomAppsFromPreferences START ===")
            
            // Try StringSet first (safely)
            var customAppsSet: Set<String>? = null
            try {
                customAppsSet = flutterSharedPreferences.getStringSet("flutter.custom_apps", null)
                    ?: flutterSharedPreferences.getStringSet("custom_apps", null)
            } catch (e: Exception) {
                Log.w("UsageMonitorService", "getStringSet failed: ${e.message}")
            }
            
            if (customAppsSet != null && customAppsSet.isNotEmpty()) {
                Log.d("UsageMonitorService", "カスタムアプリ読み込み開始(StringSet): ${customAppsSet.size}件")
                for (jsonStr in customAppsSet) {
                    try {
                        Log.d("UsageMonitorService", "Parsing JSON: $jsonStr")
                        val jsonObj = org.json.JSONObject(jsonStr)
                        val id = jsonObj.optString("id", null)
                        val packageName = jsonObj.optString("package", id)
                        Log.d("UsageMonitorService", "Extracted id: $id, package: $packageName")
                        
                        if (id != null && id.isNotEmpty() && packageName != null && packageName.isNotEmpty()) {
                            result[id] = packageName
                            Log.d("UsageMonitorService", "カスタムアプリ読み込み成功: id=$id, package=$packageName")
                        }
                    } catch (e: Exception) {
                        Log.w("UsageMonitorService", "JSON解析エラー: ${e.message}")
                    }
                }
            } else {
                // Fallback: Try String format (older Flutter shared_preferences or direct SharedPreferences)
                Log.d("UsageMonitorService", "StringSet失敗、String形式でフォールバック")
                try {
                    var rawValue: String? = null
                    try {
                        rawValue = flutterSharedPreferences.getString("flutter.custom_apps", null)
                            ?: flutterSharedPreferences.getString("custom_apps", null)
                    } catch (e: Exception) {
                        Log.w("UsageMonitorService", "getString failed: ${e.message}")
                    }
                    
                    if (rawValue != null && rawValue.isNotEmpty()) {
                        Log.d("UsageMonitorService", "String形式取得: $rawValue")
                        
                        // Flutter encodes lists with a prefix like "VGhpcyBpcyB0aGUgcHJlZml4IGZvciBhIGxpc3Qu![...]"
                        val jsonArrayString = if (rawValue.contains("!")) {
                            rawValue.substringAfter("!")
                        } else {
                            rawValue
                        }
                        
                        Log.d("UsageMonitorService", "カスタムアプリ読み込み開始(String): JSON配列形式")
                        val jsonArray = org.json.JSONArray(jsonArrayString)
                        for (i in 0 until jsonArray.length()) {
                            try {
                                val jsonStr = jsonArray.getString(i)
                                Log.d("UsageMonitorService", "Parsing JSON: $jsonStr")
                                val jsonObj = org.json.JSONObject(jsonStr)
                                val id = jsonObj.optString("id", null)
                                val packageName = jsonObj.optString("package", id)
                                Log.d("UsageMonitorService", "Extracted id: $id, package: $packageName")
                                
                                if (id != null && id.isNotEmpty() && packageName != null && packageName.isNotEmpty()) {
                                    result[id] = packageName
                                    Log.d("UsageMonitorService", "カスタムアプリ読み込み成功: id=$id, package=$packageName")
                                }
                            } catch (e: Exception) {
                                Log.w("UsageMonitorService", "JSON解析エラー: ${e.message}")
                            }
                        }
                    } else {
                        Log.d("UsageMonitorService", "カスタムアプリが登録されていません")
                    }
                } catch (e: Exception) {
                    Log.w("UsageMonitorService", "String形式のフォールバック失敗: ${e.message}")
                }
            }
            
            Log.d("UsageMonitorService", "=== loadCustomAppsFromPreferences END: ${result.size}件読み込み ===")
        } catch (e: Exception) {
            Log.w("UsageMonitorService", "カスタムアプリの読み込み例外: ${e.message}")
            e.printStackTrace()
        }
        return result
    }

    private fun isAppInForeground(): Boolean {
        return try {
            val prefForeground = try {
                sharedPreferences.getBoolean("app_in_foreground", false)
            } catch (_: Exception) {
                false
            }
            if (prefForeground) return true

            val am = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
            val running = am.runningAppProcesses ?: return false
            running.any { p ->
                p.processName == packageName &&
                    p.importance == ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND
            }
        } catch (e: Exception) {
            Log.w("UsageMonitorService", "isAppInForeground check failed: $e")
            false
        }
    }

    // copy of event-based aggregation used in worker
    private fun getUsageMapForPackages(pkgs: Map<String, String>): Map<String, Long> {
        val usageStatsManager = applicationContext.getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
        val endTime = System.currentTimeMillis()
        val resetMinutes = loadDayResetMinutesFromPrefs()
        val startTime = resolveLogicalDayStartTime(endTime, resetMinutes)

        val result = mutableMapOf<String, Long>()
        
        // TikTok alternate packages mapping
        val tiktokAlternates = setOf(
            "com.ss.android.ugc.tiktok",
            "com.ss.android.ugc.trill",
            "com.zhiliaoapp.musically",
            "com.bytedance.android.tiktok",
            "com.ss.android.tiktok"
        )
        
        try {
            val events = usageStatsManager.queryEvents(startTime, endTime)
            var event = android.app.usage.UsageEvents.Event()
            val lastForegroundStart = mutableMapOf<String, Long>()
            val totals = mutableMapOf<String, Long>()

            while (events.hasNextEvent()) {
                events.getNextEvent(event)
                val pkgName = event.packageName ?: continue
                val matchedEntry = pkgs.entries.find { it.value == pkgName }
                    ?: if (pkgName in tiktokAlternates) pkgs.entries.find { it.key == "tiktok" } else null
                val key = matchedEntry?.key ?: continue
                
                when (event.eventType) {
                    android.app.usage.UsageEvents.Event.MOVE_TO_FOREGROUND -> {
                        lastForegroundStart[key] = event.timeStamp
                    }
                    android.app.usage.UsageEvents.Event.MOVE_TO_BACKGROUND -> {
                        val last = lastForegroundStart[key] ?: -1L
                        if (last != -1L) {
                            val delta = event.timeStamp - last
                            totals[key] = (totals[key] ?: 0L) + delta
                            lastForegroundStart.remove(key)
                        }
                    }
                }
            }

            for ((k, v) in lastForegroundStart) {
                val extra = endTime - v
                totals[k] = (totals[k] ?: 0L) + extra
            }

            for ((key, pkg) in pkgs) {
                val total = totals[key] ?: 0L
                if (total > 0L) {
                    result[key] = total
                    val m = total / 60000
                    val s = (total % 60000) / 1000
                    Log.d("UsageMonitorService", "イベント集計: $key ($pkg) = ${total}ms (${m}分${s}秒)")
                }
            }
        } catch (e: Exception) {
            Log.w("UsageMonitorService", "イベント集計に失敗: $e")
        }

        val aggregatedStats = usageStatsManager.queryAndAggregateUsageStats(startTime, endTime)
        for ((key, pkg) in pkgs) {
            val already = result[key] ?: 0L
            var stat = aggregatedStats[pkg]
            var aggTotal = stat?.totalTimeInForeground ?: 0L
            
            // TikTok特別処理：プライマリパッケージが見つからない場合は代替パッケージを検索
            if (key == "tiktok" && aggTotal == 0L) {
                val tiktokAlternates = listOf(
                    "com.ss.android.ugc.trill",
                    "com.ss.android.ugc.tiktok",
                    "com.zhiliaoapp.musically",
                    "com.bytedance.android.tiktok",
                    "com.ss.android.tiktok"
                )
                for (altPkg in tiktokAlternates) {
                    val altStat = aggregatedStats[altPkg]
                    if (altStat != null && altStat.totalTimeInForeground > 0L) {
                        aggTotal = altStat.totalTimeInForeground
                        Log.d("UsageMonitorService", "TikTok自動検出(aggregated): $altPkg = ${aggTotal}ms")
                        break
                    }
                }
            }
            
            // Prefer the more complete (larger) value between event-based totals and aggregated totals
            val total = if (aggTotal > already) aggTotal else already
            result[key] = total
            val m = total / 60000
            val s = (total % 60000) / 1000
            Log.d("UsageMonitorService", "集計(merged): $key ($pkg) = ${total}ms (${m}分${s}秒)")
        }

        return result
    }

    private fun sendNotification(appKey: String, appName: String, currentUsageMillis: Long, limitMinutes: Int, hardModeEnabled: Boolean = false) {
    Log.d("UsageMonitorService", "sendNotification called: appKey=$appKey appName=$appName usage=${currentUsageMillis} limit=$limitMinutes hardMode=$hardModeEnabled")
        // prepare vars in outer scope so they can be used after the try block
        var selectedCharacter: String? = null
        var notifyTitle: String = ""
        var notifyBody: String = ""
        var largeIconResId: Int? = null
        try {
            // Try Flutter's SharedPreferences first (plugin stores keys with 'flutter.' prefix), then fallback to our own prefs
            val prefsNames = listOf("FlutterSharedPreferences", "usage_prefs")
            for (name in prefsNames) {
                val p = applicationContext.getSharedPreferences(name, Context.MODE_PRIVATE)
                // Flutter shared_preferences stores keys with a 'flutter.' prefix
                val v1 = p.getString("flutter.selected_character", null)
                val v2 = p.getString("selected_character", null)
                val v = if (!v1.isNullOrEmpty()) v1 else v2
                if (!v.isNullOrEmpty()) {
                    selectedCharacter = v
                    break
                }
            }
            // Use the saved selectedCharacter directly as display name
            notifyBody = "この通知をタップしてメッセージを聞こう"
            largeIconResId = null

            val display = if (!selectedCharacter.isNullOrEmpty()) selectedCharacter else "誰か"
            val finalTitle = "${display}からメッセージが来ているよ！"
            notifyTitle = finalTitle

            // Intentionally do not post here. We post exactly one notification below,
            // with content intent attached, to avoid non-clickable duplicates.
        } catch (e: Exception) {
            Log.e("UsageMonitorWorker", "sendNotification failed: $e")
        }
        val channelId = "usage_channel"
        val notificationManager = applicationContext.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(channelId, "Usage Notifications", NotificationManager.IMPORTANCE_HIGH)
            notificationManager.createNotificationChannel(channel)
        }

            val intent = Intent(applicationContext, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra("from_notification", true)
            putExtra("currentUsageMillis", currentUsageMillis)
            putExtra("limitMinutes", limitMinutes)
            putExtra("appKey", appKey)
            putExtra("appName", appName)
                putExtra("characterId", selectedCharacter ?: "default")
        }
        val pendingIntentFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val pendingIntent = PendingIntent.getActivity(applicationContext, appKey.hashCode(), intent, pendingIntentFlags)

        val minutes = currentUsageMillis / 60000
        val seconds = (currentUsageMillis % 60000) / 1000
        val usageText = "${minutes}分${seconds}秒"
        val notification = NotificationCompat.Builder(applicationContext, channelId)
            .setSmallIcon(android.R.drawable.ic_dialog_alert)
            .setContentTitle(notifyTitle)
            .setContentText(notifyBody)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setCategory(NotificationCompat.CATEGORY_ALARM)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            // ハードモード有効時のみフルスクリーンインテントを使用
            .setFullScreenIntent(pendingIntent, hardModeEnabled)
            .setContentIntent(pendingIntent)
            .setAutoCancel(true)
            .build()

        notificationManager.notify(appKey.hashCode(), notification)
        // ハードモード時は明示的に起動も試行（端末設定によりブロックされる場合あり）
        if (hardModeEnabled) {
            try {
                intent.addFlags(Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
                applicationContext.startActivity(intent)
                Log.d("UsageMonitorService", "🔥 ハードモード: startActivity を実行")
            } catch (e: Exception) {
                Log.w("UsageMonitorService", "startActivity 失敗: $e")
            }
        }
        if (hardModeEnabled) {
            Log.d("UsageMonitorService", "🔥 ハードモード: フルスクリーン通知を表示 - $appKey")
        }
    }

    private fun buildNotification(text: String) =
        NotificationCompat.Builder(this, "usage_channel")
            .setContentTitle("Screen Time")
            .setContentText(text)
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setOngoing(true)
            .build()

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            // High importance is required for fullscreen/heads-up alerts
            val channel = NotificationChannel("usage_channel", "Usage Notifications", NotificationManager.IMPORTANCE_HIGH)
            val nm = getSystemService(NotificationManager::class.java)
            nm.createNotificationChannel(channel)
        }
    }

    override fun onBind(intent: Intent?): IBinder? {
        return null
    }
}
