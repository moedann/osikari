// ============================================================
// UsageMonitorService.kt（UsageMonitorWorker クラスを含む）
// 【役割】各アプリの使用時間を定期的に集計し、制限を超えたら通知する
//
// 【仕組み】
//   Android WorkManager によって定期的に実行される CoroutineWorker。
//   UsageStatsManager（Android の使用統計API）を使って
//   YouTube・Instagram・Twitter・TikTok・カスタムアプリの
//   使用時間をミリ秒単位で計算する。
//
// 【使用時間の計算方法】
//   優先: イベントベース（FOREGROUND/BACKGROUND イベントの差分）
//   フォールバック: 集計統計（queryUsageStats）
//
// 【論理日付】
//   「1日の始まり」はユーザーが設定したリセット時刻（例: 午前4時）。
//   深夜0時ではなく、その時刻を1日の境界として扱う。
//
// 【SharedPreferences の構造】
//   - "app_preferences": このWorker用の設定
//   - "FlutterSharedPreferences": Flutter側と共有する設定（"flutter."プレフィックス）
//   Flutter からは "flutter.limit_youtube" のようなキーで読み書きされる。
// ============================================================

package com.hien.osikari

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.os.Build
import android.util.Log
import androidx.core.app.NotificationCompat
import android.graphics.BitmapFactory
import androidx.core.app.NotificationManagerCompat
import androidx.work.CoroutineWorker
import androidx.work.WorkerParameters
import java.util.*

// WorkManager によって定期実行されるバックグラウンドワーカー
// CoroutineWorker = Kotlin コルーチン（非同期処理）に対応したWorker
class UsageMonitorWorker(appContext: Context, workerParams: WorkerParameters) :
    CoroutineWorker(appContext, workerParams) {

    // このWorker専用の設定ファイル（通知済みフラグなどを保存）
    private val sharedPreferences: SharedPreferences =
        applicationContext.getSharedPreferences("app_preferences", Context.MODE_PRIVATE)
    // Flutter の SharedPreferences と同じファイル名にも書き込む（Flutter 側が読み取るため）
    private val flutterSharedPreferences: SharedPreferences =
        applicationContext.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)

    // ─────────────────────────────────────────────
    // readIntCompat()
    // SharedPreferences から Int 値を安全に読み込む。
    // 古いバージョンで Long や Float として保存された値にも対応する互換処理。
    // ─────────────────────────────────────────────
    private fun readIntCompat(prefs: SharedPreferences, key: String, defaultValue: Int): Int {
        return try {
            prefs.getInt(key, defaultValue)
        } catch (_: ClassCastException) {
            val raw = try { prefs.all[key] } catch (_: Exception) { null }
            when (raw) {
                is Int -> raw
                is Long -> if (raw > Int.MAX_VALUE) Int.MAX_VALUE else raw.toInt()
                is Float -> raw.toInt()
                is Double -> raw.toInt()
                is String -> raw.toIntOrNull() ?: defaultValue
                else -> defaultValue
            }
        } catch (_: Exception) {
            defaultValue
        }
    }

    // ─────────────────────────────────────────────
    // loadDayResetMinutesFromPrefs()
    // 「1日のリセット時刻」を分単位で読み込む（例: 午前4時=240分）。
    // Flutter側と Android側の両方の SharedPreferences を確認する。
    // ─────────────────────────────────────────────
    private fun loadDayResetMinutesFromPrefs(): Int {
        val minuteKeys = listOf("day_reset_minutes", "flutter.day_reset_minutes")
        for (key in minuteKeys) {
            val flutterHas = try { flutterSharedPreferences.contains(key) } catch (_: Exception) { false }
            if (flutterHas) return readIntCompat(flutterSharedPreferences, key, 0).coerceIn(0, 23 * 60 + 59)

            val appHas = try { sharedPreferences.contains(key) } catch (_: Exception) { false }
            if (appHas) return readIntCompat(sharedPreferences, key, 0).coerceIn(0, 23 * 60 + 59)
        }

        val hourKeys = listOf("day_reset_hour", "flutter.day_reset_hour")
        for (key in hourKeys) {
            val flutterHas = try { flutterSharedPreferences.contains(key) } catch (_: Exception) { false }
            if (flutterHas) return (readIntCompat(flutterSharedPreferences, key, 0).coerceIn(0, 23)) * 60

            val appHas = try { sharedPreferences.contains(key) } catch (_: Exception) { false }
            if (appHas) return (readIntCompat(sharedPreferences, key, 0).coerceIn(0, 23)) * 60
        }

        return 0
    }

    // ─────────────────────────────────────────────
    // resolveLogicalDayStartTime()
    // 「今日の論理的な開始時刻（ミリ秒）」を計算する。
    // 例: リセット時刻=午前4時 の場合、
    //   - 午前4時以降 → 今日の午前4時
    //   - 午前4時未満 → 昨日の午前4時
    // ─────────────────────────────────────────────
    private fun resolveLogicalDayStartTime(endTime: Long, resetMinutes: Int): Long {
        val clamped = resetMinutes.coerceIn(0, 23 * 60 + 59)
        val resetHour = clamped / 60
        val resetMinute = clamped % 60

        val calendar = Calendar.getInstance().apply {
            timeInMillis = endTime
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
            set(Calendar.HOUR_OF_DAY, resetHour)
            set(Calendar.MINUTE, resetMinute)
        }
        if (endTime < calendar.timeInMillis) {
            calendar.add(Calendar.DAY_OF_MONTH, -1)
        }
        return calendar.timeInMillis
    }

    private fun getLogicalDayKey(now: Long): String {
        val resetMinutes = loadDayResetMinutesFromPrefs()
        val boundary = resolveLogicalDayStartTime(now, resetMinutes)
        return java.text.SimpleDateFormat("yyyyMMdd", Locale.getDefault())
            .format(Date(boundary))
    }

    override suspend fun doWork(): Result {
        Log.d("UsageMonitorWorker", "doWork() が呼び出されました") // ← ログ追加（確認用）
        // 日付が変わった場合に既通知フラグを自動でリセットする
        val todayKey = getLogicalDayKey(System.currentTimeMillis())
        val lastRunDay = try {
            sharedPreferences.getString("lastRunDay", "") ?: ""
        } catch (e: Exception) {
            ""
        }
        if (lastRunDay != todayKey) {
            Log.d("UsageMonitorWorker", "日付が変わったため notified をリセットします: $lastRunDay -> $todayKey")
            sharedPreferences.edit().putBoolean("notified", false).putString("lastRunDay", todayKey).apply()
        }

        // Prefer per-app limit key for youtube; fall back to old global key
        val limitMinutes = try {
            sharedPreferences.getInt("limitMinutes_youtube", sharedPreferences.getInt("limitMinutes", 60))
        } catch (e: Exception) {
            sharedPreferences.getInt("limitMinutes", 60)
        }
        Log.d("UsageMonitorWorker", "YouTube 用の設定された制限時間: $limitMinutes 分")
        val limitMilliseconds = limitMinutes * 60 * 1000L // ミリ秒に変換


        Log.d("UsageMonitorWorker", "保存された設定制限時間: $limitMinutes 分 ($limitMilliseconds ミリ秒)")

        // 集計したいアプリとパッケージ名のマップ
        // TikTok は複数パッケージ版に対応
        val defaultTargetPackages = mapOf(
            "youtube" to "com.google.android.youtube",
            "instagram" to "com.instagram.android",
            "twitter" to "com.twitter.android",
            "tiktok" to "com.ss.android.ugc.tiktok" // Primary TikTok package (also try others)
        )
        
        // Mapping for alternate TikTok packages (all point to the same key)
        val tiktokAlternatePackages = setOf(
            "com.ss.android.ugc.tiktok",
            "com.zhiliaoapp.musically",
            "com.bytedance.android.tiktok",
            "com.ss.android.tiktok"
        )
        
        // Load custom apps from FlutterSharedPreferences
        val customTargetPackages = loadCustomAppsFromPreferences()
        
        // Combine default and custom apps
        val targetPackages = (defaultTargetPackages + customTargetPackages).toMutableMap()

        // 各アプリの使用時間を集計して SharedPreferences に保存
        val usageMap = getUsageMapForPackages(targetPackages)
        for ((k, v) in usageMap) {
            // Keep previous non-zero value when new sample is zero to avoid wiping history on sparse usage
            val existing = try {
                maxOf(
                    sharedPreferences.getInt("lastRecordedUsageTime_$k", -1),
                    flutterSharedPreferences.getInt("lastRecordedUsageTime_$k", -1)
                )
            } catch (_: Exception) { -1 }

            val toSave = when {
                v > Int.MAX_VALUE -> Int.MAX_VALUE
                v > 0L -> v.toInt()
                existing > 0 -> existing
                else -> 0
            }

            // write to our worker prefs
            sharedPreferences.edit().putInt("lastRecordedUsageTime_$k", toSave).apply()
            // also write to Flutter's prefs so Flutter SharedPreferences.getInstance() can read it
            flutterSharedPreferences.edit().putInt("lastRecordedUsageTime_$k", toSave).apply()
            Log.d("UsageMonitorWorker", "保存: lastRecordedUsageTime_$k = $toSave ms (raw=$v existing=$existing)")
        }

        // 各アプリごとに閾値判定し、必要なら通知を送る
        // 表示用アプリ名マップ（必要ならローカライズを追加）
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
                val flutterLimit = try { flutterSharedPreferences.getInt("flutter.limit_$appKey", -1) } catch (_: Exception) { -1 }
                val plainFlutterLimit = try { flutterSharedPreferences.getInt("limit_$appKey", -1) } catch (_: Exception) { -1 }
                val appPrefsLimit = try { sharedPreferences.getInt("limit_$appKey", -1) } catch (_: Exception) { -1 }
                val legacyLimit = try { sharedPreferences.getInt("limitMinutes_$appKey", -1) } catch (_: Exception) { -1 }
                val globalLimit = try { sharedPreferences.getInt("limitMinutes", 60) } catch (_: Exception) { 60 }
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
            Log.d("UsageMonitorWorker", "チェック: $appKey 使用=${usage}ms 設定=${limit}分")

            if (usage > limitMs) {
                val lastKey = "lastNotificationTime_$appKey"
                val lastNotified = try { sharedPreferences.getLong(lastKey, 0L) } catch (e: Exception) { 0L }
                val logicalDayStart = resolveLogicalDayStartTime(System.currentTimeMillis(), loadDayResetMinutesFromPrefs())
                if (lastNotified < logicalDayStart) {
                    Log.d("UsageMonitorWorker", "通知を送信: $appKey が制限を超過しました (本日未通知)")
                    val appName = resolveAppDisplayName(appKey)
                    sendNotification(appKey, appName, usage, limit)
                    try { sharedPreferences.edit().putLong(lastKey, System.currentTimeMillis()).apply() } catch (_: Exception) {}
                } else {
                    Log.d("UsageMonitorWorker", "通知スキップ: $appKey は本日通知済み")
                }
            }
        }

        val youtubeUsageTime = getYoutubeUsageTime()
        // YouTube専用のキーを使う（既存の全体用キーと混同しないため）
        val previousUsageTime = try {
            sharedPreferences.getInt("lastRecordedYoutubeUsageTime", 0)
        } catch (e: ClassCastException) {
            // 既に long として保存されている可能性があるため、フォールバックで取得
            val longVal = try {
                sharedPreferences.getLong("lastRecordedYoutubeUsageTime", sharedPreferences.getLong("lastRecordedUsageTime", 0L))
            } catch (e2: ClassCastException) {
                sharedPreferences.getLong("lastRecordedUsageTime", 0L)
            }
            if (longVal > Int.MAX_VALUE) Int.MAX_VALUE else longVal.toInt()
        }
    // use per-app notified flag to avoid other app changes affecting youtube
    val wasNotified = sharedPreferences.getBoolean("notified_youtube", false)

        Log.d(
            "UsageMonitorWorker",
            "現在の使用時間: $youtubeUsageTime ms, 前回記録: ${previousUsageTime} ms, 設定上限: $limitMilliseconds ms, 既通知: $wasNotified"
        )

        // 現在の集計値を新しい YouTube 専用キーに常に保存し、古いキーは削除して混同を避ける
        val toSave = if (youtubeUsageTime > Int.MAX_VALUE.toLong()) Int.MAX_VALUE else youtubeUsageTime.toInt()
        // Save to both preference stores so Flutter can read values
        sharedPreferences.edit()
            .putInt("lastRecordedYoutubeUsageTime", toSave)
            .putInt("lastRecordedUsageTime_youtube", toSave)
            .remove("lastRecordedUsageTime")
            .apply()
        flutterSharedPreferences.edit()
            .putInt("lastRecordedYoutubeUsageTime", toSave)
            .putInt("lastRecordedUsageTime_youtube", toSave)
            .remove("lastRecordedUsageTime")
            .apply()

        return Result.success()
    }

    private fun getYoutubeUsageTime(): Long {
        val usageStatsManager =
            applicationContext.getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
        val endTime = System.currentTimeMillis()
        val resetMinutes = loadDayResetMinutesFromPrefs()
        val startTime = resolveLogicalDayStartTime(endTime, resetMinutes)

        // まずイベントベースで計算してみる（より正確）
        try {
            val events = usageStatsManager.queryEvents(startTime, endTime)
            var event = android.app.usage.UsageEvents.Event()
            var totalForeground: Long = 0L
            var lastForegroundStart: Long = -1L

            while (events.hasNextEvent()) {
                events.getNextEvent(event)
                val pkg = event.packageName
                if (pkg != null && pkg.contains("youtube", ignoreCase = true)) {
                    when (event.eventType) {
                        android.app.usage.UsageEvents.Event.MOVE_TO_FOREGROUND -> {
                            lastForegroundStart = event.timeStamp
                        }
                        android.app.usage.UsageEvents.Event.MOVE_TO_BACKGROUND -> {
                            if (lastForegroundStart != -1L) {
                                totalForeground += (event.timeStamp - lastForegroundStart)
                                lastForegroundStart = -1L
                            }
                        }
                    }
                }
            }

            // もし現在もフォアグラウンドなら現在時刻まで加算
            if (lastForegroundStart != -1L) {
                totalForeground += (endTime - lastForegroundStart)
            }

            if (totalForeground > 0L) {
                val minutes = totalForeground / 60000
                val seconds = (totalForeground % 60000) / 1000
                Log.d("UsageMonitorWorker", "イベントベース: YouTube 使用時間 = ${minutes}分${seconds}秒 ($totalForeground ms)")
                return totalForeground
            }
        } catch (e: Exception) {
            Log.w("UsageMonitorWorker", "イベントベースの集計に失敗: $e")
        }

        // フォールバック: aggregated stats を使用（既存の実装）
        val aggregatedStats = usageStatsManager.queryAndAggregateUsageStats(startTime, endTime)

        // デバッグ: 全パッケージの集計結果をログ出力
        Log.d("UsageMonitorWorker", "--- Aggregated UsageStats (${aggregatedStats.size} packages) ---")
        for ((pkg, stat) in aggregatedStats) {
            val t = stat?.totalTimeInForeground ?: 0L
            val m = t / 60000
            val s = (t % 60000) / 1000
            Log.d("UsageMonitorWorker", "pkg=$pkg time=${t}ms (${m}分${s}秒)")
        }

        val ytStat = aggregatedStats["com.google.android.youtube"]
        val totalTime = ytStat?.totalTimeInForeground ?: 0L

        // デバッグ用に分単位でログ出力
        val minutes = totalTime / 60000
        val seconds = (totalTime % 60000) / 1000
        Log.d("UsageMonitorWorker", "集計期間: ${Date(startTime)} - ${Date(endTime)}, YouTube: ${minutes}分${seconds}秒 ($totalTime ms)")

        return totalTime
    }

    private fun resolveAppDisplayName(appKey: String): String {
        // Default apps mapping
        val defaultNames = mapOf(
            "youtube" to "YouTube",
            "instagram" to "Instagram",
            "twitter" to "X",
            "tiktok" to "TikTok"
        )
        
        // Check if it's a default app
        if (defaultNames.containsKey(appKey)) {
            return defaultNames[appKey]!!
        }
        
        // Try to resolve as custom app from SharedPreferences
        try {
            // Try StringSet first (safely)
            var customAppsSet: Set<String>? = null
            try {
                customAppsSet = flutterSharedPreferences.getStringSet("flutter.custom_apps", null)
                    ?: flutterSharedPreferences.getStringSet("custom_apps", null)
            } catch (e: Exception) {
                Log.w("UsageMonitorWorker", "getStringSet failed: ${e.message}")
            }
            
            if (customAppsSet != null && customAppsSet.isNotEmpty()) {
                for (jsonStr in customAppsSet) {
                    val jsonObj = org.json.JSONObject(jsonStr)
                    val id = jsonObj.optString("id", null)
                    val name = jsonObj.optString("name", null)
                    
                    if (id == appKey && name != null && name.isNotEmpty()) {
                        Log.d("UsageMonitorWorker", "カスタムアプリ表示名解決: $appKey -> $name (StringSet)")
                        return name
                    }
                }
            } else {
                // Fallback: Try String format
                var rawValue: String? = null
                try {
                    rawValue = flutterSharedPreferences.getString("flutter.custom_apps", null)
                        ?: flutterSharedPreferences.getString("custom_apps", null)
                } catch (e: Exception) {
                    Log.w("UsageMonitorWorker", "getString failed: ${e.message}")
                }
                
                if (rawValue != null && rawValue.isNotEmpty()) {
                    val jsonArrayString = if (rawValue.contains("!")) {
                        rawValue.substringAfter("!")
                    } else {
                        rawValue
                    }
                    
                    val jsonArray = org.json.JSONArray(jsonArrayString)
                    for (i in 0 until jsonArray.length()) {
                        val jsonObj = org.json.JSONObject(jsonArray.getString(i))
                        val id = jsonObj.optString("id", null)
                        val name = jsonObj.optString("name", null)
                        
                        if (id == appKey && name != null && name.isNotEmpty()) {
                            Log.d("UsageMonitorWorker", "カスタムアプリ表示名解決: $appKey -> $name (String)")
                            return name
                        }
                    }
                }
            }
        } catch (e: Exception) {
            Log.w("UsageMonitorWorker", "カスタムアプリ表示名解決エラー: ${e.message}")
        }
        
        // Fallback to appKey itself
        return appKey
    }

    // 指定されたパッケージ群について aggregated stats から使用時間を抽出して返す
    private fun getUsageMapForPackages(pkgs: Map<String, String>): Map<String, Long> {
        val usageStatsManager =
            applicationContext.getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
        val endTime = System.currentTimeMillis()
        val resetMinutes = loadDayResetMinutesFromPrefs()
        val startTime = resolveLogicalDayStartTime(endTime, resetMinutes)

        // Initialize result with all app keys set to 0L
        val result = pkgs.keys.associateWith { 0L }.toMutableMap()

        // TikTok alternate packages mapping
        val tiktokAlternates = setOf(
            "com.ss.android.ugc.tiktok",
            "com.ss.android.ugc.trill",
            "com.zhiliaoapp.musically",
            "com.bytedance.android.tiktok",
            "com.ss.android.tiktok"
        )

        // Try event-based aggregation first (more accurate)
        try {
            val events = usageStatsManager.queryEvents(startTime, endTime)
            var event = android.app.usage.UsageEvents.Event()
            val lastForegroundStart = mutableMapOf<String, Long>()
            val totals = mutableMapOf<String, Long>()

            while (events.hasNextEvent()) {
                events.getNextEvent(event)
                val pkgName = event.packageName ?: continue
                // find matching key for this package name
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

            // if some apps are still in foreground, add time until endTime
            for ((k, v) in lastForegroundStart) {
                val extra = endTime - v
                totals[k] = (totals[k] ?: 0L) + extra
            }

            // populate result
            for ((key, pkg) in pkgs) {
                val total = totals[key] ?: 0L
                if (total > 0L) {
                    result[key] = total
                    val m = total / 60000
                    val s = (total % 60000) / 1000
                    Log.d("UsageMonitorWorker", "イベント集計: $key ($pkg) = ${total}ms (${m}分${s}秒)")
                }
            }
        } catch (e: Exception) {
            Log.w("UsageMonitorWorker", "イベントベースの集計に失敗 (fallback): $e")
        }

        // Fallback / supplement with aggregated stats for apps with zero or missing event results
        val aggregatedStats = usageStatsManager.queryAndAggregateUsageStats(startTime, endTime)
        
        // TikTokの自動検出: aggregatedStatsから直接TikTok関連パッケージを探す
        var tiktokFound = false
        for ((key, pkg) in pkgs) {
            if (key == "tiktok") {
                val already = result[key] ?: 0L
                if (already == 0L) {
                    // TikTokの通常パッケージをチェック
                    var stat = aggregatedStats[pkg]
                    if (stat == null) {
                        // TikTok代替パッケージを自動検出（複数のバリアント対応）
                        for ((pkgName, stats) in aggregatedStats) {
                            if (pkgName.contains("tiktok", ignoreCase = true) ||
                                pkgName.contains("musically", ignoreCase = true) ||
                                pkgName.contains("bytedance", ignoreCase = true) ||
                                pkgName.contains("ugc", ignoreCase = true) ||  // UGC関連パッケージ
                                pkgName == "com.ss.android.ugc.tiktok" ||
                                pkgName == "com.ss.android.ugc.trill" ||  // TikTok別パッケージ
                                pkgName == "com.zhiliaoapp.musically" ||
                                pkgName == "com.bytedance.android.tiktok" ||
                                pkgName == "com.ss.android.tiktok") {
                                stat = stats
                                Log.d("UsageMonitorWorker", "TikTok自動検出: $pkgName = ${stats.totalTimeInForeground}ms")
                                tiktokFound = true
                                break
                            }
                        }
                    }
                    
                    val total = stat?.totalTimeInForeground ?: 0L
                    result[key] = total
                    val m = total / 60000
                    val s = (total % 60000) / 1000
                    Log.d("UsageMonitorWorker", "集計(fallback): $key ($pkg) = ${total}ms (${m}分${s}秒)")
                }
                continue
            }
        }
        
        // 他のアプリは通常通り
        for ((key, pkg) in pkgs) {
            if (key == "tiktok") continue  // TikTokは既に処理済み
            
            val already = result[key] ?: 0L
            if (already > 0L) continue
            
            var stat = aggregatedStats[pkg]
            val total = stat?.totalTimeInForeground ?: 0L
            result[key] = total
            val m = total / 60000
            val s = (total % 60000) / 1000
            Log.d("UsageMonitorWorker", "集計(fallback): $key ($pkg) = ${total}ms (${m}分${s}秒)")
        }

        return result
    }

    // 通知を送信（通知タップでアプリを開き、使用時間をメッセージに含める）
    private fun sendNotification(appKey: String, appName: String, currentUsageMillis: Long, limitMinutes: Int) {
        Log.d("UsageMonitorWorker", "sendNotification called: appKey=$appKey appName=$appName usage=${currentUsageMillis} limit=$limitMinutes")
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
                val v1 = p.getString("flutter.selected_character", null)
                val v2 = p.getString("selected_character", null)
                val v = if (!v1.isNullOrEmpty()) v1 else v2
                if (!v.isNullOrEmpty()) {
                    selectedCharacter = v
                    break
                }
            }
            notifyBody = "この通知をタップしてメッセージを聞こう"
            val display = if (!selectedCharacter.isNullOrEmpty()) selectedCharacter else "誰か"
            notifyTitle = "${display}からメッセージが来ているよ！"
        } catch (e: Exception) {
            Log.e("UsageMonitorWorker", "sendNotification log prep failed: $e")
        }
        val channelId = "usage_channel"
        val notificationManager =
            applicationContext.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                channelId,
                "Usage Notifications",
                NotificationManager.IMPORTANCE_HIGH
            )
            notificationManager.createNotificationChannel(channel)
        }

        // アプリを開く Intent / PendingIntent（通知タップで情報を渡す）
        val intent = Intent(applicationContext, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK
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
        val pendingIntent = PendingIntent.getActivity(applicationContext, 0, intent, pendingIntentFlags)

        // 使用時間を分・秒で整形
        val minutes = currentUsageMillis / 60000
        val seconds = (currentUsageMillis % 60000) / 1000
        val usageText = "${minutes}分${seconds}秒"
        val notification = NotificationCompat.Builder(applicationContext, channelId)
            .setSmallIcon(android.R.drawable.ic_dialog_alert)
            .setContentTitle(notifyTitle)
            .setContentText(notifyBody)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setContentIntent(pendingIntent)
            .setAutoCancel(true)
            .build()

    notificationManager.notify(appKey.hashCode(), notification)
    }

    private fun loadCustomAppsFromPreferences(): Map<String, String> {
        val result = mutableMapOf<String, String>()
        try {
            Log.d("UsageMonitorWorker", "=== loadCustomAppsFromPreferences START ===")
            
            // Flutter shared_preferences stores List<String> with 'flutter.' prefix internally.
            // Format: "<base64_prefix>![<json_array>]"
            var rawValue: String? = null
            try {
                rawValue = flutterSharedPreferences.getString("flutter.custom_apps", null)
                    ?: flutterSharedPreferences.getString("custom_apps", null)
            } catch (e: Exception) {
                Log.w("UsageMonitorWorker", "getString failed: ${e.message}")
            }
            Log.d("UsageMonitorWorker", "getString('flutter.custom_apps' or 'custom_apps') returned: $rawValue")
            
            if (rawValue != null && rawValue.isNotEmpty()) {
                try {
                    // Flutter encodes lists with a prefix like "VGhpcyBpcyB0aGUgcHJlZml4IGZvciBhIGxpc3Qu![...]"
                    // Split by "!" and take the part after it
                    val jsonArrayString = if (rawValue.contains("!")) {
                        rawValue.substringAfter("!")
                    } else {
                        rawValue
                    }
                    Log.d("UsageMonitorWorker", "Extracted JSON array string: $jsonArrayString")
                    
                    // Parse as JSON array
                    val jsonArray = org.json.JSONArray(jsonArrayString)
                    Log.d("UsageMonitorWorker", "カスタムアプリ読み込み開始: ${jsonArray.length()}件")
                    for (i in 0 until jsonArray.length()) {
                        try {
                            val jsonStr = jsonArray.getString(i)
                            Log.d("UsageMonitorWorker", "Parsing JSON: $jsonStr")
                            val jsonObj = org.json.JSONObject(jsonStr)
                            val id = jsonObj.optString("id", null)
                            val name = jsonObj.optString("name", null)
                            val packageName = jsonObj.optString("package", id) // package フィールドを優先、なければ id を使用
                            Log.d("UsageMonitorWorker", "Extracted id: $id, name: $name, package: $packageName")
                            
                            if (id != null && id.isNotEmpty() && packageName != null && packageName.isNotEmpty()) {
                                result[id] = packageName  // id -> packageName のマッピング（重要！）
                                Log.d("UsageMonitorWorker", "カスタムアプリ読み込み成功: id=$id, name=$name, package=$packageName")
                            }
                        } catch (e: Exception) {
                            Log.w("UsageMonitorWorker", "JSON解析エラー: ${e.message}")
                        }
                    }
                } catch (e: Exception) {
                    Log.w("UsageMonitorWorker", "JSON配列の解析エラー: ${e.message}")
                }
            } else {
                Log.d("UsageMonitorWorker", "カスタムアプリが登録されていません (rawValue is null or empty)")
            }
            
            Log.d("UsageMonitorWorker", "=== loadCustomAppsFromPreferences END: ${result.size}件読み込み ===")
        } catch (e: Exception) {
            Log.w("UsageMonitorWorker", "カスタムアプリの読み込み例外: ${e.message}")
            e.printStackTrace()
        }
        return result
    }
}
