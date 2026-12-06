// ============================================================
// MainActivity.kt
// 【役割】Flutterアプリのメイン画面。Flutter と Android ネイティブの「橋渡し役」
//
// 【重要な概念】
//   MethodChannel  = Flutter(Dart) ↔ Android(Kotlin) で1回の関数呼び出しをする仕組み
//   EventChannel   = Android(Kotlin) → Flutter(Dart) へデータをリアルタイムで流す仕組み
//
// 【MethodChannel で提供しているコマンド一覧】（Flutter側から呼ばれる）
//   setCustomApps          : カスタムアプリ設定を保存する
//   getTopAppsWithMeta     : 使用時間上位アプリの一覧を返す
//   getUsageStats          : アプリ使用統計を返す
//   getTodayUsageMap       : 今日の各アプリ使用時間を返す
//   startMonitoring        : フォアグラウンドサービスを開始する
//   stopMonitoring         : フォアグラウンドサービスを停止する
//   isMonitoringRunning    : サービスが動いているか確認する
//   requestUsageAccess     : 使用統計の権限設定画面を開く
//   requestOverlayPermission: オーバーレイ権限設定画面を開く
//   nativePlayBgm          : BGMをネイティブ側で再生する
//   nativeStopBgm          : BGMを停止する
//   nativePlayEffect       : 効果音を再生する
//   flutterReady           : Flutter起動完了を通知する（保留通知を処理）
//   ...その他多数
//
// 【パッケージ名】
//   com.hien.osikari（AndroidManifest.xml で設定）
// ============================================================

package com.hien.osikari

import android.content.Intent
import android.provider.Settings
import android.os.Bundle
import android.os.Build
import android.content.Context
import android.app.PendingIntent
import android.util.Log
import android.app.NotificationManager
import android.app.NotificationChannel
import androidx.core.app.NotificationCompat
import io.flutter.FlutterInjector
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.EventChannel
import android.app.AppOpsManager
import android.os.Process
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.net.Uri
import java.io.File
import java.io.FileNotFoundException
import java.text.Normalizer
import java.util.*
import java.util.concurrent.TimeUnit

// FlutterActivity を継承 = Flutter の画面をホストする Android Activity
class MainActivity : FlutterActivity() {
    // MethodChannel の名前（Dart側と合わせる必要がある）
    private val CHANNEL = "com.example.usage_stats"
    // 使用時間計算ロジックのバージョン管理文字列（デバッグ用）
    private val TOTAL_USAGE_CALC_VERSION = "v2026-03-25-hybrid-1"
    // Flutter ↔ Android 間の関数呼び出しチャネル
    private lateinit var methodChannel: MethodChannel
    // 「パッケージが見つからない」ログの重複を防ぐキャッシュ
    private val missingPackageLogCache = mutableSetOf<String>()
    // アプリ起動直後で methodChannel がまだ準備できていないときに
    // 通知タップ情報を一時保存しておく変数（コールドスタート対応）
    private var pendingNotification: Map<String, Any?>? = null
    // BGM（バックグラウンドミュージック）を再生する MediaPlayer
    private var nativeBgmPlayer: MediaPlayer? = null
    // 現在再生中のBGMアセットパス（二重再生防止用）
    private var currentNativeBgmAsset: String? = null
    // 効果音を同時再生するための MediaPlayer セット
    private val activeEffectPlayers = mutableSetOf<MediaPlayer>()
    // 音声ファイルをキャッシュするマップ（高速再生のため）
    private val nativeAudioCache = mutableMapOf<String, File>()
    // AssetManifest.json のキー一覧キャッシュ（毎回読まないように）
    private var cachedFlutterAssetManifestKeys: Set<String>? = null

    // Flutter エンジンを設定する。ここで MethodChannel と EventChannel を登録する。
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // MethodChannel を作成（Dart と Kotlin が "com.example.usage_stats" で通信）
        methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)

        // EventChannel を作成（Kotlin から Dart へリアルタイムでデータを流す）
        val eventsChannel = EventChannel(flutterEngine.dartExecutor.binaryMessenger, "com.example.usage_stats/events")
        eventsChannel.setStreamHandler(object : EventChannel.StreamHandler {
            // Flutter がイベントを listen し始めたとき
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                EventBridge.eventSink = events // EventBridge に送信口を渡す
            }
            // Flutter が listen を止めたとき
            override fun onCancel(arguments: Any?) {
                EventBridge.eventSink = null
            }
        })

        // Flutter 側から呼ばれたメソッドを処理するハンドラを登録
        methodChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                // Flutter側から送られたカスタムアプリ一覧をSharedPreferencesへ保存
                "setCustomApps" -> {
                    try {
                        val args = call.arguments as? Map<*, *>
                        val apps = args?.get("apps") as? List<*>
                        val set = mutableSetOf<String>()
                        if (apps != null) {
                            for (item in apps) {
                                try {
                                    val m = item as Map<*, *>
                                    val obj = org.json.JSONObject()
                                    val id = m["id"]?.toString()
                                    val name = m["name"]?.toString()
                                    val limit = m["limit"]
                                    val pkg = m["package"]?.toString()
                                    if (!id.isNullOrEmpty()) obj.put("id", id)
                                    if (!name.isNullOrEmpty()) obj.put("name", name)
                                    if (limit is Number) obj.put("limit", limit.toInt())
                                    if (!pkg.isNullOrEmpty()) obj.put("package", pkg)
                                    set.add(obj.toString())
                                } catch (e: Exception) {
                                    android.util.Log.w("MainActivity", "setCustomApps: invalid entry: $e")
                                }
                            }
                        }

                        // FlutterSharedPreferencesに 'flutter.custom_apps' とフォールバック 'custom_apps' を保存
                        val flutterPrefs = applicationContext.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                        flutterPrefs.edit()
                            .putStringSet("flutter.custom_apps", set)
                            .putStringSet("custom_apps", set)
                            .apply()

                        // ミラーとしてアプリ側Preferencesにも保持
                        val prefs = applicationContext.getSharedPreferences("app_preferences", Context.MODE_PRIVATE)
                        prefs.edit().putStringSet("custom_apps", set).apply()

                        result.success(true)
                    } catch (e: Exception) {
                        e.printStackTrace()
                        result.error("set_custom_apps_failed", e.message ?: "unknown", null)
                    }
                }
                "startBackgroundWork" -> {
                    println("startBackgroundWorkが呼び出されました")
                    val workRequest = PeriodicWorkRequestBuilder<UsageMonitorWorker>(15, TimeUnit.MINUTES).build()
                    WorkManager.getInstance(applicationContext).enqueueUniquePeriodicWork(
                        "UsageMonitorWorker",
                        androidx.work.ExistingPeriodicWorkPolicy.KEEP,
                        workRequest
                    )
                    result.success(null)
                }

                "startForegroundMonitoring" -> {
                    // Delegate to shared implementation
                    startForegroundMonitoringInternal(result)
                }

                "stopForegroundMonitoring" -> {
                    try {
                        val intent = Intent(applicationContext, UsageMonitorForegroundService::class.java)
                        applicationContext.stopService(intent)
                        Thread {
                            val prefs = applicationContext.getSharedPreferences("app_preferences", Context.MODE_PRIVATE)
                            var attempts = 0
                            var running = true
                            while (attempts < 15) {
                                try { running = prefs.getBoolean("foreground_service_running", false) } catch (_: Exception) { running = false }
                                if (!running) break
                                attempts++
                                try { Thread.sleep(200) } catch (_: InterruptedException) {}
                            }
                            // Always succeed - service stop was requested
                            runOnUiThread { result.success(null) }
                        }.start()
                    } catch (e: Exception) {
                        e.printStackTrace()
                        result.success(null) // Still succeed - stop was attempted
                    }
                }

                "openUsageAccessSettings" -> {
                    openUsageAccessSettings()
                    result.success(null)
                }

                "hasUsagePermission" -> {
                    try {
                        val appOps = getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
                        val mode = appOps.checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), packageName)
                        val granted = mode == AppOpsManager.MODE_ALLOWED
                        result.success(granted)
                    } catch (e: Exception) {
                        e.printStackTrace()
                        result.error("check_failed", e.message ?: "error", null)
                    }
                }

                "requestUsageAccess" -> {
                    try { openUsageAccessSettings(); result.success(true) } catch (e: Exception) { e.printStackTrace(); result.error("open_failed", e.message ?: "error", null) }

                // startMonitoring / stopMonitoring re-use startForegroundMonitoring/stopForegroundMonitoring logic
                }

                "hasOverlayPermission" -> {
                    try {
                        val hasPermission = hasOverlayPermission()
                        result.success(hasPermission)
                    } catch (e: Exception) {
                        e.printStackTrace()
                        result.error("check_failed", e.message ?: "error", null)
                    }
                }

                "requestOverlayPermission" -> {
                    try {
                        openOverlayPermissionSettings()
                        result.success(true)
                    } catch (e: Exception) {
                        e.printStackTrace()
                        result.error("open_failed", e.message ?: "error", null)
                    }
                }

                "hasExactAlarmPermission" -> {
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                            val am = getSystemService(Context.ALARM_SERVICE) as android.app.AlarmManager
                            result.success(am.canScheduleExactAlarms())
                        } else {
                            result.success(true)
                        }
                    } catch (e: Exception) {
                        e.printStackTrace()
                        result.error("check_failed", e.message ?: "error", null)
                    }
                }

                "openExactAlarmSettings" -> {
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                            val intent = Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM).apply {
                                data = android.net.Uri.parse("package:$packageName")
                            }
                            startActivity(intent)
                        }
                        result.success(null)
                    } catch (e: Exception) {
                        e.printStackTrace()
                        result.error("open_failed", e.message ?: "error", null)
                    }
                }

                "startMonitoring" -> {
                    // public alias for starting the foreground monitoring service
                    startForegroundMonitoringInternal(result)
                }

                "stopMonitoring" -> {
                    stopForegroundMonitoringInternal(result)
                }

                "isMonitoringRunning" -> {
                    try {
                        val prefs = applicationContext.getSharedPreferences("app_preferences", Context.MODE_PRIVATE)
                        val running = prefs.getBoolean("foreground_service_running", false)
                        result.success(running)
                    } catch (e: Exception) {
                        e.printStackTrace()
                        result.error("check_failed", e.message ?: "error", null)
                    }
                }

                "getLastRecordedUsageTimes" -> {
                    try {
                        val prefs = applicationContext.getSharedPreferences("app_preferences", Context.MODE_PRIVATE)
                        val flutterPrefs = applicationContext.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                        val defaultKeys = listOf("youtube", "instagram", "twitter", "tiktok")
                        val map = HashMap<String, Int>()

                        // キャッシュからデフォルトアプリを読む
                        for (k in defaultKeys) {
                            val keyName = "lastRecordedUsageTime_$k"
                            val v = try {
                                prefs.getInt(keyName, 0)
                            } catch (e: ClassCastException) {
                                val lv = try { prefs.getLong(keyName, 0L) } catch (_: Exception) { 0L }
                                if (lv > Int.MAX_VALUE) Int.MAX_VALUE else lv.toInt()
                            }
                            map[k] = v
                        }

                        // キャッシュからカスタムアプリを読む
                        val customPackages = mutableMapOf<String, String>() // id -> packageName
                        try {
                            var customAppsSet: Set<String>? = null
                            try {
                                customAppsSet = flutterPrefs.getStringSet("flutter.custom_apps", null)
                                    ?: flutterPrefs.getStringSet("custom_apps", null)
                            } catch (_: Exception) {}

                            val jsonStrings = if (customAppsSet != null && customAppsSet.isNotEmpty()) {
                                customAppsSet.toList()
                            } else {
                                val raw = try {
                                    flutterPrefs.getString("flutter.custom_apps", null)
                                        ?: flutterPrefs.getString("custom_apps", null)
                                } catch (_: Exception) { null }
                                if (raw != null && raw.isNotEmpty()) {
                                    val jsonArr = raw.substringAfter("!")
                                    (0 until org.json.JSONArray(jsonArr).length()).map { org.json.JSONArray(jsonArr).getString(it) }
                                } else emptyList()
                            }

                            for (jsonStr in jsonStrings) {
                                try {
                                    val obj = org.json.JSONObject(jsonStr)
                                    val id = obj.optString("id", null) ?: continue
                                    val pkg = obj.optString("package", id)
                                    if (id.isNotEmpty()) {
                                        customPackages[id] = pkg
                                        val keyName = "lastRecordedUsageTime_$id"
                                        val v = try {
                                            prefs.getInt(keyName, 0)
                                        } catch (e: ClassCastException) {
                                            val lv = try { prefs.getLong(keyName, 0L) } catch (_: Exception) { 0L }
                                            if (lv > Int.MAX_VALUE) Int.MAX_VALUE else lv.toInt()
                                        }
                                        map[id] = v
                                    }
                                } catch (_: Exception) {}
                            }
                        } catch (e: Exception) {
                            Log.w("MainActivity", "カスタムアプリ一覧の読み込みエラー: ${e.message}")
                        }

                        val defaultPackages = mapOf(
                            "youtube" to "com.google.android.youtube",
                            "instagram" to "com.instagram.android",
                            "twitter" to "com.twitter.android",
                            "tiktok" to "com.ss.android.ugc.tiktok"
                        )
                        val appsToQueryLive = mutableMapOf<String, String>()
                        appsToQueryLive.putAll(defaultPackages)
                        appsToQueryLive.putAll(customPackages)
                        if (appsToQueryLive.isNotEmpty()) {
                            Log.d("MainActivity", "getLastRecordedUsageTimes: querying live for ${appsToQueryLive.keys}")
                            val liveMap = queryLiveUsageForPackages(appsToQueryLive)
                            for ((k, v) in liveMap) {
                                if (v > 0) {
                                    map[k] = v
                                    prefs.edit().putInt("lastRecordedUsageTime_$k", v).apply()
                                    flutterPrefs.edit().putInt("lastRecordedUsageTime_$k", v).apply()
                                } else if (customPackages.containsKey(k)) {
                                    // カスタムアプリでliveが0ならキャッシュも0にリセット
                                    map[k] = 0
                                }
                            }
                            Log.d("MainActivity", "Live query result: $liveMap")
                        }

                        Log.d("MainActivity", "getLastRecordedUsageTimes result: $map")
                        result.success(map)
                    } catch (e: Exception) {
                        e.printStackTrace()
                        result.error("read_failed", e.message ?: "error", null)
                    }
                }

                "getLastRecordedUsageTime" -> {
                    try {
                        val prefs = applicationContext.getSharedPreferences("app_preferences", Context.MODE_PRIVATE)
                        val value = try { prefs.getInt("lastRecordedYoutubeUsageTime", prefs.getInt("lastRecordedUsageTime", 0)) } catch (e: ClassCastException) {
                            val longVal = try { prefs.getLong("lastRecordedYoutubeUsageTime", prefs.getLong("lastRecordedUsageTime", 0L)) } catch (e2: Exception) { 0L }
                            if (longVal > Int.MAX_VALUE) Int.MAX_VALUE else longVal.toInt()
                        }
                        result.success(value)
                    } catch (e: Exception) {
                        e.printStackTrace()
                        result.error("read_failed", e.message ?: "error", null)
                    }
                }

                "getTodayTotalUsageTime" -> {
                    try {
                        val value = getTodayTotalUsageTime()
                        val safeValue = if (value > Int.MAX_VALUE) Int.MAX_VALUE else value.toInt()
                        Log.d("MainActivity", "getTodayTotalUsageTime result=${value}ms safeResult=${safeValue}ms")
                        result.success(safeValue)
                    } catch (e: Exception) {
                        e.printStackTrace()
                        Log.e("MainActivity", "getTodayTotalUsageTime failed", e)
                        result.error("read_failed", e.message ?: "error", null)
                    }
                }

                "getWeeklyUsageHistory" -> {
                    try {
                        val weeklyData = getWeeklyUsageHistory()
                        Log.d("MainActivity", "getWeeklyUsageHistory result=$weeklyData")
                        result.success(weeklyData)
                    } catch (e: Exception) {
                        e.printStackTrace()
                        Log.e("MainActivity", "getWeeklyUsageHistory failed", e)
                        result.error("read_failed", e.message ?: "error", null)
                    }
                }

                "getTodayTotalUsageBreakdown" -> {
                    try {
                        result.success(getTodayTotalUsageBreakdown())
                    } catch (e: Exception) {
                        e.printStackTrace()
                        Log.e("MainActivity", "getTodayTotalUsageBreakdown failed", e)
                        result.error("read_failed", e.message ?: "error", null)
                    }
                }

                "getWeeklyUsageSummary" -> {
                    try {
                        result.success(getWeeklyUsageSummary())
                    } catch (e: Exception) {
                        e.printStackTrace()
                        Log.e("MainActivity", "getWeeklyUsageSummary failed", e)
                        result.error("read_failed", e.message ?: "error", null)
                    }
                }

                "getTopAppsLastSixMonths" -> {
                    Thread {
                        try {
                            val items = getTopAppsLastMonths(monthsBack = 6, limit = 5)
                            runOnUiThread { result.success(items) }
                        } catch (e: Exception) {
                            Log.e("MainActivity", "getTopAppsLastSixMonths failed", e)
                            runOnUiThread {
                                result.error(
                                    "read_failed",
                                    e.message ?: "error",
                                    null
                                )
                            }
                        }
                    }.start()
                }

                "updateLimit" -> {
                    try {
                        val limit = call.argument<Int>("limitMinutes") ?: 60
                        val appKey = call.argument<String>("appKey") ?: "youtube"
                        val prefs = applicationContext.getSharedPreferences("app_preferences", Context.MODE_PRIVATE)
                        prefs.edit().putInt("limitMinutes_$appKey", limit).apply()
                        if (appKey == "youtube") {
                            prefs.edit().putInt("limitMinutes", limit).putBoolean("notified", false).apply()
                        } else {
                            prefs.edit().putBoolean("notified", false).apply()
                        }
                        result.success(null)
                    } catch (e: Exception) {
                        e.printStackTrace()
                        result.error("save_failed", e.message ?: "error", null)
                    }
                }

                "acknowledgeNotification" -> {
                    try {
                        val prefs = applicationContext.getSharedPreferences("app_preferences", Context.MODE_PRIVATE)
                        prefs.edit().putBoolean("notified", true).apply()
                        result.success(null)
                    } catch (e: Exception) {
                        e.printStackTrace()
                        result.error("save_failed", e.message ?: "error", null)
                    }
                }

                "clearAcknowledgement" -> {
                    try {
                        val prefs = applicationContext.getSharedPreferences("app_preferences", Context.MODE_PRIVATE)
                        prefs.edit().putBoolean("notified", false).apply()
                        result.success(null)
                    } catch (e: Exception) {
                        e.printStackTrace()
                        result.error("save_failed", e.message ?: "error", null)
                    }
                }

                "schedulePeriodicAggregation" -> {
                    try {
                        val workRequest = PeriodicWorkRequestBuilder<UsageMonitorWorker>(15, TimeUnit.MINUTES).build()
                        WorkManager.getInstance(applicationContext).enqueueUniquePeriodicWork(
                            "UsageMonitorWorker",
                            androidx.work.ExistingPeriodicWorkPolicy.KEEP,
                            workRequest
                        )
                        result.success(null)
                    } catch (e: Exception) {
                        e.printStackTrace()
                        result.error("schedule_failed", e.message ?: "unknown", null)
                    }
                }

                "cancelPeriodicAggregation" -> {
                    try {
                        WorkManager.getInstance(applicationContext).cancelUniqueWork("UsageMonitorWorker")
                        result.success(null)
                    } catch (e: Exception) {
                        e.printStackTrace()
                        result.error("cancel_failed", e.message ?: "unknown", null)
                    }
                }

                "bringToForeground" -> {
                    try {
                        val intent = Intent(applicationContext, MainActivity::class.java).apply {
                            flags = Intent.FLAG_ACTIVITY_REORDER_TO_FRONT or Intent.FLAG_ACTIVITY_NEW_TASK
                        }
                        applicationContext.startActivity(intent)
                        result.success(null)
                    } catch (e: Exception) {
                        e.printStackTrace()
                        result.error("bring_to_foreground_failed", e.message ?: "unknown", null)
                    }
                }

                "requestNotificationPermission" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        try {
                            val permission = android.Manifest.permission.POST_NOTIFICATIONS
                            if (checkSelfPermission(permission) == android.content.pm.PackageManager.PERMISSION_GRANTED) {
                                result.success(true)
                            } else {
                                requestPermissions(arrayOf(permission), 1001)
                                result.success(true)
                            }
                        } catch (e: Exception) {
                            e.printStackTrace()
                            result.error("permission_request_failed", e.message ?: "unknown", null)
                        }
                    } else {
                        result.success(true)
                    }
                }

                "nativePlayBgm" -> {
                    try {
                        val asset = call.argument<String>("asset") ?: "audio/アトリエと電脳世界.mp3"
                        val volume = (call.argument<Double>("volume") ?: 0.35).toFloat()
                        playNativeBgm(asset, volume)
                        result.success(true)
                    } catch (e: Exception) {
                        e.printStackTrace()
                        result.error("native_bgm_play_failed", e.message ?: "unknown", null)
                    }
                }

                "nativeStopBgm" -> {
                    try {
                        stopNativeBgm()
                        result.success(true)
                    } catch (e: Exception) {
                        e.printStackTrace()
                        result.error("native_bgm_stop_failed", e.message ?: "unknown", null)
                    }
                }

                "nativePlayEffect" -> {
                    try {
                        val asset = call.argument<String>("asset") ?: return@setMethodCallHandler result.error("missing_asset", "asset is required", null)
                        val volume = (call.argument<Double>("volume") ?: 1.0).toFloat()
                        val gainMb = call.argument<Int>("gainMb") ?: 0
                        playNativeEffect(asset, volume, gainMb)
                        result.success(true)
                    } catch (e: Exception) {
                        e.printStackTrace()
                        result.error("native_effect_play_failed", e.message ?: "unknown", null)
                    }
                }

                // BGM音量を即時反映
                "nativeSetBgmVolume" -> {
                    try {
                        val volume = (call.argument<Double>("volume") ?: 1.0).toFloat().coerceIn(0f, 1f)
                        nativeBgmPlayer?.setVolume(volume, volume)
                        Log.d("MainActivity", "nativeSetBgmVolume: set volume to $volume")
                        result.success(true)
                    } catch (e: Exception) {
                        e.printStackTrace()
                        result.error("native_set_bgm_volume_failed", e.message ?: "unknown", null)
                    }
                }

                // Return installed launchable apps (id, name, package) for the Flutter add-dialog
                "getInstalledApps" -> {
                    Thread {
                        try {
                            val pm = applicationContext.packageManager
                            val intent = Intent(Intent.ACTION_MAIN, null).apply { addCategory(Intent.CATEGORY_LAUNCHER) }
                            val apps = pm.queryIntentActivities(intent, 0)
                                .sortedBy { it.loadLabel(pm)?.toString()?.lowercase() ?: "" }
                                .map { ri ->
                                    val iconBase64: String? = try {
                                        val drawable = ri.loadIcon(pm)
                                        val bmp = drawableToBitmap(drawable, 144)
                                        val baos = java.io.ByteArrayOutputStream()
                                        bmp.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, baos)
                                        bmp.recycle()
                                        android.util.Base64.encodeToString(baos.toByteArray(), android.util.Base64.NO_WRAP)
                                    } catch (_: Exception) { null }
                                    buildMap<String, Any> {
                                        put("id", ri.activityInfo.packageName)
                                        put("package", ri.activityInfo.packageName)
                                        put("name", ri.loadLabel(pm)?.toString() ?: ri.activityInfo.packageName)
                                        if (iconBase64 != null) put("icon", iconBase64)
                                    }
                                }
                            runOnUiThread { result.success(apps) }
                        } catch (e: Exception) {
                            runOnUiThread { result.error("apps_error", e.message, null) }
                        }
                    }.start()
                }

                // Optional: suggest top/recents; empty list for now
                "getSuggestedApps" -> {
                    result.success(emptyList<Map<String, Any>>())
                }

                // Called by Dart when it has registered its MethodChannel handler and is ready to receive pending notifications
                "flutterReady" -> {
                    try {
                        val pending = pendingNotification
                        if (pending != null) {
                            android.util.Log.d("MainActivity", "flutterReady: delivering pending notification: $pending")
                            methodChannel.invokeMethod("notificationTapped", pending)
                            pendingNotification = null
                        }
                        result.success(null)
                    } catch (e: Exception) {
                        e.printStackTrace()
                        result.error("deliver_failed", e.message ?: "error", null)
                    }
                }

                // Debug: post a full-screen notification and try to bring app to front
                "debugTestOverlayNotification" -> {
                    try {
                        postDebugFullscreenNotification()
                        result.success(true)
                    } catch (e: Exception) {
                        e.printStackTrace()
                        result.error("debug_notification_failed", e.message ?: "unknown", null)
                    }
                }

                // Debug: send a real over-limit notification (tapping shows InAppWarningOverlayPage)
                "debugSendOverLimitNotification" -> {
                    try {
                        val appKey = call.argument<String>("appKey") ?: "youtube"
                        val appName = call.argument<String>("appName") ?: "YouTube"
                        val usageMs = (call.argument<Any>("usageMs") as? Number)?.toLong() ?: (90L * 60 * 1000L)
                        val limitMinutes = call.argument<Int>("limitMinutes") ?: 60
                        postOverLimitNotification(appKey, appName, usageMs, limitMinutes)
                        result.success(true)
                    } catch (e: Exception) {
                        e.printStackTrace()
                        result.error("debug_over_limit_notif_failed", e.message ?: "unknown", null)
                    }
                }

                // Close the activity (for warning overlay mode)
                "finishActivity" -> {
                    try {
                        finish()
                        result.success(true)
                    } catch (e: Exception) {
                        e.printStackTrace()
                        result.error("finish_failed", e.message ?: "error", null)
                    }
                }

                "getTopAppsWithMeta" -> {
                    Thread {
                        try {
                            val days = call.argument<Int>("days") ?: 7
                            val limit = call.argument<Int>("limit") ?: 5
                            val items = getTopAppsForDays(daysBack = days, limit = limit)
                            runOnUiThread { result.success(items) }
                        } catch (e: Exception) {
                            Log.e("MainActivity", "getTopAppsWithMeta failed", e)
                            runOnUiThread { result.error("read_failed", e.message ?: "error", null) }
                        }
                    }.start()
                }

                else -> result.notImplemented()
            }
        }

        // If a notification launched the Activity before the methodChannel was ready, deliver it now
        try {
            val pending = pendingNotification
            if (pending != null) {
                android.util.Log.d("MainActivity", "Delivering pending notification to Flutter: $pending")
                methodChannel.invokeMethod("notificationTapped", pending)
                pendingNotification = null
            }
        } catch (e: Exception) {
            e.printStackTrace()
        }
    }

    // Shared implementation to start the foreground monitoring service and wait for confirmation
    private fun startForegroundMonitoringInternal(result: MethodChannel.Result) {
        try {
            // Immediately mark as running to ensure UI syncs correctly
            val prefs = applicationContext.getSharedPreferences("app_preferences", Context.MODE_PRIVATE)
            prefs.edit().putBoolean("foreground_service_running", true).apply()
            Log.d("MainActivity", "foreground_service_running フラグを即座に true に設定")
            
            val intent = Intent(applicationContext, UsageMonitorForegroundService::class.java)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                applicationContext.startForegroundService(intent)
            } else {
                applicationContext.startService(intent)
            }
            // Service started immediately
            result.success(true)
        } catch (e: Exception) {
            e.printStackTrace()
            Log.e("MainActivity", "startForegroundMonitoringInternal 例外: $e")
            try {
                val prefs = applicationContext.getSharedPreferences("app_preferences", Context.MODE_PRIVATE)
                prefs.edit().putBoolean("foreground_service_running", false).apply()
            } catch (_: Exception) {}
            result.error("service_start_failed", e.message ?: "unknown", null)
        }
    }

    private fun getTodayTotalUsageTime(): Long {
        val usageStatsManager = applicationContext.getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
        val packageManager = applicationContext.packageManager
        val includeCache = mutableMapOf<String, Boolean>()
        val endTime = System.currentTimeMillis()
        val resetMinutes = loadDayResetMinutes()
        val startTime = resolveLogicalDayStartTime(endTime, resetMinutes)

        val usagePermissionGranted = try {
            val appOps = getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
            val mode = appOps.checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), packageName)
            mode == AppOpsManager.MODE_ALLOWED
        } catch (e: Exception) {
            Log.w("MainActivity", "Failed to check usage permission inside getTodayTotalUsageTime", e)
            false
        }

        Log.d(
            "MainActivity",
            "getTodayTotalUsageTime[$TOTAL_USAGE_CALC_VERSION] start=${java.util.Date(startTime)} end=${java.util.Date(endTime)} resetMinutes=$resetMinutes permission=$usagePermissionGranted"
        )

        var aggregatedTotal = 0L
        var aggregatedBroadTotal = 0L
        try {
            val aggregatedStats = usageStatsManager.queryAndAggregateUsageStats(startTime, endTime)
            Log.d("MainActivity", "Aggregated usage package count=${aggregatedStats.size}")
            val topPackages = aggregatedStats.entries
                .map { it.key to it.value.totalTimeInForeground }
                .filter { it.second > 0L }
                .sortedByDescending { it.second }
                .take(8)
                .joinToString { "${it.first}=${it.second}ms" }
            Log.d("MainActivity", "Aggregated top packages=${if (topPackages.isEmpty()) "<empty>" else topPackages}")

            var skippedSelf = 0
            var skippedNoLauncher = 0
            var skippedZero = 0
            var skippedExcludedPackage = 0
            for ((pkg, stat) in aggregatedStats) {
                val total = stat.totalTimeInForeground
                if (total <= 0L) {
                    skippedZero++
                    continue
                }
                if (pkg == packageName) {
                    skippedSelf++
                    continue
                }
                if (isAlwaysExcludedPackage(pkg)) {
                    skippedExcludedPackage++
                    continue
                }
                aggregatedBroadTotal += total
                if (!shouldIncludeInTotalUsage(pkg, packageManager, includeCache)) {
                    skippedNoLauncher++
                    continue
                }
                aggregatedTotal += total
            }
            Log.d(
                "MainActivity",
                "Aggregated filtered total=${aggregatedTotal}ms skippedZero=$skippedZero skippedSelf=$skippedSelf skippedNoLauncher=$skippedNoLauncher skippedExcludedPackage=$skippedExcludedPackage"
            )
            if (aggregatedTotal <= 0L && aggregatedBroadTotal > 0L) {
                Log.w(
                    "MainActivity",
                    "Aggregated filtered total is 0. Fallback to broad total=${aggregatedBroadTotal}ms"
                )
            }
        } catch (e: Exception) {
            Log.w("MainActivity", "queryAndAggregateUsageStats failed", e)
        }

        val events = usageStatsManager.queryEvents(startTime, endTime)
        val event = UsageEvents.Event()
        var totalForegroundFiltered = 0L
        var currentForegroundStartFiltered = -1L
        var currentForegroundPackageFiltered: String? = null
        var totalForegroundBroad = 0L
        var currentForegroundStartBroad = -1L
        var currentForegroundPackageBroad: String? = null
        var screenInteractiveTotal = 0L
        var screenInteractiveStart = -1L
        var interactiveEventCount = 0
        var eventCount = 0
        var matchedForegroundEventsFiltered = 0
        var matchedForegroundEventsBroad = 0
        val packageTransitions = mutableListOf<String>()

        while (events.hasNextEvent()) {
            events.getNextEvent(event)
            eventCount++

            when (event.eventType) {
                UsageEvents.Event.SCREEN_INTERACTIVE -> {
                    interactiveEventCount++
                    if (screenInteractiveStart == -1L) {
                        screenInteractiveStart = event.timeStamp
                    }
                }
                UsageEvents.Event.SCREEN_NON_INTERACTIVE -> {
                    interactiveEventCount++
                    if (screenInteractiveStart != -1L) {
                        screenInteractiveTotal += (event.timeStamp - screenInteractiveStart).coerceAtLeast(0L)
                        screenInteractiveStart = -1L
                    }
                }
            }

            val pkg = event.packageName ?: continue
            if (pkg == packageName) continue

            val includeBroad = !isAlwaysExcludedPackage(pkg)
            val includeFiltered = includeBroad && shouldIncludeInTotalUsage(pkg, packageManager, includeCache)

            when (event.eventType) {
                UsageEvents.Event.ACTIVITY_RESUMED,
                UsageEvents.Event.MOVE_TO_FOREGROUND -> {
                    // Any foreground transition ends the previous visible segment.
                    if (currentForegroundStartBroad != -1L) {
                        totalForegroundBroad += (event.timeStamp - currentForegroundStartBroad).coerceAtLeast(0L)
                    }
                    if (includeBroad) {
                        matchedForegroundEventsBroad++
                        currentForegroundStartBroad = event.timeStamp
                        currentForegroundPackageBroad = pkg
                    } else {
                        currentForegroundStartBroad = -1L
                        currentForegroundPackageBroad = null
                    }

                    if (currentForegroundStartFiltered != -1L) {
                        totalForegroundFiltered += (event.timeStamp - currentForegroundStartFiltered).coerceAtLeast(0L)
                    }
                    if (includeFiltered) {
                        matchedForegroundEventsFiltered++
                        currentForegroundStartFiltered = event.timeStamp
                        currentForegroundPackageFiltered = pkg
                    } else {
                        currentForegroundStartFiltered = -1L
                        currentForegroundPackageFiltered = null
                    }

                    if (packageTransitions.size < 12) {
                        packageTransitions.add("FG:${event.packageName}@${event.timeStamp}")
                    }
                }
                UsageEvents.Event.ACTIVITY_PAUSED,
                UsageEvents.Event.MOVE_TO_BACKGROUND -> {
                    if (currentForegroundPackageBroad == pkg && currentForegroundStartBroad != -1L) {
                        totalForegroundBroad += (event.timeStamp - currentForegroundStartBroad).coerceAtLeast(0L)
                        currentForegroundStartBroad = -1L
                        currentForegroundPackageBroad = null
                    }

                    if (currentForegroundPackageFiltered == pkg && currentForegroundStartFiltered != -1L) {
                        totalForegroundFiltered += (event.timeStamp - currentForegroundStartFiltered).coerceAtLeast(0L)
                        currentForegroundStartFiltered = -1L
                        currentForegroundPackageFiltered = null
                        if (packageTransitions.size < 12) {
                            packageTransitions.add("BG:${event.packageName}@${event.timeStamp}")
                        }
                    }
                }
            }
        }

        if (currentForegroundStartBroad != -1L) {
            totalForegroundBroad += (endTime - currentForegroundStartBroad).coerceAtLeast(0L)
        }
        if (currentForegroundStartFiltered != -1L) {
            totalForegroundFiltered += (endTime - currentForegroundStartFiltered).coerceAtLeast(0L)
        }
        if (screenInteractiveStart != -1L) {
            screenInteractiveTotal += (endTime - screenInteractiveStart).coerceAtLeast(0L)
        }

        if (totalForegroundFiltered <= 0L && totalForegroundBroad > 0L) {
            Log.w(
                "MainActivity",
                "Events filtered total is 0. Fallback to broad total=${totalForegroundBroad}ms"
            )
        }

        val aggregatedCandidate = if (aggregatedTotal > 0L) aggregatedTotal else aggregatedBroadTotal
        val eventsCandidate = if (totalForegroundFiltered > 0L) totalForegroundFiltered else totalForegroundBroad

        Log.d(
            "MainActivity",
            "Screen interactive total=${screenInteractiveTotal}ms interactiveEvents=$interactiveEventCount activeSession=${screenInteractiveStart != -1L}"
        )

        Log.d(
            "MainActivity",
            "Events filtered=${totalForegroundFiltered}ms broad=${totalForegroundBroad}ms eventCount=$eventCount filteredForegroundEvents=$matchedForegroundEventsFiltered broadForegroundEvents=$matchedForegroundEventsBroad openPackageFiltered=${currentForegroundPackageFiltered ?: "<none>"} openPackageBroad=${currentForegroundPackageBroad ?: "<none>"}"
        )
        Log.d(
            "MainActivity",
            "Events fallback sample transitions=${if (packageTransitions.isEmpty()) "<empty>" else packageTransitions.joinToString()}"
        )

        val hybridCandidate = if (eventsCandidate > 0L && aggregatedCandidate > 0L) {
            ((eventsCandidate + aggregatedCandidate) / 2L).coerceAtLeast(0L)
        } else {
            0L
        }

        val selectedTotal = when {
            hybridCandidate > 0L -> hybridCandidate
            eventsCandidate > 0L -> eventsCandidate
            aggregatedCandidate > 0L -> aggregatedCandidate
            else -> screenInteractiveTotal
        }
        val selectedSource = when {
            hybridCandidate > 0L -> "hybrid"
            eventsCandidate > 0L -> "events"
            aggregatedCandidate > 0L -> "aggregated"
            screenInteractiveTotal > 0L -> "screen_interactive"
            else -> "empty"
        }

        Log.d(
            "MainActivity",
            "Today total device usage[$TOTAL_USAGE_CALC_VERSION] selected=${selectedTotal}ms source=$selectedSource hybrid=${hybridCandidate}ms screenInteractive=${screenInteractiveTotal}ms eventsFiltered=${totalForegroundFiltered}ms eventsBroad=${totalForegroundBroad}ms aggregatedFiltered=${aggregatedTotal}ms aggregatedBroad=${aggregatedBroadTotal}ms"
        )

        return selectedTotal

    }

    private fun getTodayTotalUsageBreakdown(): List<Map<String, Any>> {
        val usageStatsManager = applicationContext.getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
        val packageManager = applicationContext.packageManager
        val includeCache = mutableMapOf<String, Boolean>()
        val endTime = System.currentTimeMillis()
        val resetMinutes = loadDayResetMinutes()
        val startTime = resolveLogicalDayStartTime(endTime, resetMinutes)
        val aggregatedStats = usageStatsManager.queryAndAggregateUsageStats(startTime, endTime)

        val items = aggregatedStats.entries
            .asSequence()
            .mapNotNull { entry ->
                val pkg = entry.key
                val total = entry.value.totalTimeInForeground
                if (total <= 0L) return@mapNotNull null
                if (!shouldIncludeInTotalUsage(pkg, packageManager, includeCache)) return@mapNotNull null

                val label = try {
                    val appInfo = packageManager.getApplicationInfo(pkg, 0)
                    packageManager.getApplicationLabel(appInfo).toString()
                } catch (_: Exception) {
                    pkg
                }

                mapOf(
                    "packageName" to pkg,
                    "label" to label,
                    "usageMs" to total,
                )
            }
            .sortedByDescending { (it["usageMs"] as Long) }
            .take(10)
            .toList()

        Log.d("MainActivity", "Today total breakdown top=${items.joinToString()}")
        return items
    }

    private fun getWeeklyUsageSummary(): Map<String, Any> {
        val usageStatsManager = applicationContext.getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
        val packageManager = applicationContext.packageManager
        val includeCache = mutableMapOf<String, Boolean>()

        val now = System.currentTimeMillis()
    val resetMinutes = loadDayResetMinutes()
    val todayStart = resolveLogicalDayStartTime(now, resetMinutes)

        val dayList = mutableListOf<Map<String, Any>>()
        val weeklyAppTotals = mutableMapOf<String, Long>()
        val weeklyAppLabels = mutableMapOf<String, String>()

        for (offset in 6 downTo 0) {
            val dayStartCal = java.util.Calendar.getInstance().apply {
                timeInMillis = todayStart
                add(java.util.Calendar.DAY_OF_MONTH, -offset)
            }
            val dayStart = dayStartCal.timeInMillis
            val dayEnd = if (offset == 0) {
                now
            } else {
                java.util.Calendar.getInstance().apply {
                    timeInMillis = dayStart
                    add(java.util.Calendar.DAY_OF_MONTH, 1)
                }.timeInMillis
            }

            val aggregatedStats = usageStatsManager.queryAndAggregateUsageStats(dayStart, dayEnd)
            var totalUsage = 0L

            val appItems = aggregatedStats.entries
                .asSequence()
                .mapNotNull { entry ->
                    val pkg = entry.key
                    val usage = entry.value.totalTimeInForeground
                    if (usage <= 0L) return@mapNotNull null
                    if (!shouldIncludeInTotalUsage(pkg, packageManager, includeCache)) return@mapNotNull null

                    val label = try {
                        val appInfo = packageManager.getApplicationInfo(pkg, 0)
                        packageManager.getApplicationLabel(appInfo).toString()
                    } catch (_: Exception) {
                        pkg
                    }

                    totalUsage += usage
                    weeklyAppTotals[pkg] = (weeklyAppTotals[pkg] ?: 0L) + usage
                    if (!weeklyAppLabels.containsKey(pkg)) {
                        weeklyAppLabels[pkg] = label
                    }

                    mapOf<String, Any>(
                        "packageName" to pkg,
                        "label" to label,
                        "usageMs" to usage
                    )
                }
                .sortedByDescending { (it["usageMs"] as Long) }
                .take(8)
                .toList()

            val dateText = java.text.SimpleDateFormat("MM/dd", java.util.Locale.JAPAN)
                .format(java.util.Date(dayStart))

            dayList.add(
                mapOf(
                    "date" to dateText,
                    "startMs" to dayStart,
                    "endMs" to dayEnd,
                    "totalUsageMs" to totalUsage,
                    "apps" to appItems
                )
            )
        }

        val appTotals = weeklyAppTotals.entries
            .map { entry ->
                mapOf<String, Any>(
                    "packageName" to entry.key,
                    "label" to (weeklyAppLabels[entry.key] ?: entry.key),
                    "usageMs" to entry.value
                )
            }
            .sortedByDescending { (it["usageMs"] as Long) }
            .take(12)

        return mapOf(
            "days" to dayList,
            "appTotals" to appTotals,
            "resetMinutes" to resetMinutes
        )
    }

    private fun getTopAppsLastMonths(monthsBack: Int, limit: Int): List<Map<String, Any>> {
        val usageStatsManager = applicationContext.getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
        val packageManager = applicationContext.packageManager
        val includeCache = mutableMapOf<String, Boolean>()

        val endTime = System.currentTimeMillis()
        val startTime = java.util.Calendar.getInstance().apply {
            timeInMillis = endTime
            add(java.util.Calendar.MONTH, -monthsBack)
        }.timeInMillis
        val rangeMs = (endTime - startTime).coerceAtLeast(0L)

        if (rangeMs <= 0L) return emptyList()

        val aggregatedStats = try {
            usageStatsManager.queryAndAggregateUsageStats(startTime, endTime)
        } catch (e: Exception) {
            Log.w("MainActivity", "getTopAppsLastMonths aggregated query failed", e)
            return emptyList()
        }

        val items = aggregatedStats.entries
            .asSequence()
            .mapNotNull { entry ->
                val pkg = entry.key
                val totalRaw = entry.value.totalTimeInForeground
                if (totalRaw <= 0L) return@mapNotNull null
                if (pkg == packageName) return@mapNotNull null
                if (isAlwaysExcludedPackage(pkg)) return@mapNotNull null
                if (!shouldIncludeInTotalUsage(pkg, packageManager, includeCache)) return@mapNotNull null

                val total = totalRaw.coerceIn(0L, rangeMs)
                if (total <= 0L) return@mapNotNull null

                val label = try {
                    val appInfo = packageManager.getApplicationInfo(pkg, 0)
                    packageManager.getApplicationLabel(appInfo).toString()
                } catch (_: Exception) {
                    pkg
                }

                mapOf(
                    "packageName" to pkg,
                    "label" to label,
                    "usageMs" to total,
                )
            }
            .sortedByDescending { (it["usageMs"] as Long) }
            .take(limit.coerceAtLeast(0))
            .toList()

        Log.d(
            "MainActivity",
            "getTopAppsLastMonths monthsBack=$monthsBack start=${java.util.Date(startTime)} end=${java.util.Date(endTime)} top=${items.joinToString()}"
        )
        return items
    }

    private fun drawableToBitmap(drawable: android.graphics.drawable.Drawable, size: Int): android.graphics.Bitmap {
        if (drawable is android.graphics.drawable.BitmapDrawable && drawable.bitmap != null) {
            return android.graphics.Bitmap.createScaledBitmap(drawable.bitmap, size, size, true)
        }
        val bmp = android.graphics.Bitmap.createBitmap(size, size, android.graphics.Bitmap.Config.ARGB_8888)
        val canvas = android.graphics.Canvas(bmp)
        drawable.setBounds(0, 0, size, size)
        drawable.draw(canvas)
        return bmp
    }

    private fun getTopAppsForDays(daysBack: Int, limit: Int): List<Map<String, Any>> {
        val usageStatsManager = applicationContext.getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
        val packageManager = applicationContext.packageManager
        val includeCache = mutableMapOf<String, Boolean>()
        val endTime = System.currentTimeMillis()
        val startTime = java.util.Calendar.getInstance().apply {
            timeInMillis = endTime
            add(java.util.Calendar.DAY_OF_YEAR, -daysBack)
        }.timeInMillis
        val rangeMs = (endTime - startTime).coerceAtLeast(1L)
        val aggregatedStats = try {
            usageStatsManager.queryAndAggregateUsageStats(startTime, endTime)
        } catch (e: Exception) {
            Log.w("MainActivity", "getTopAppsForDays query failed", e)
            return emptyList()
        }
        return aggregatedStats.entries
            .asSequence()
            .mapNotNull { entry ->
                val pkg = entry.key
                val total = entry.value.totalTimeInForeground
                if (total <= 0L) return@mapNotNull null
                if (pkg == packageName) return@mapNotNull null
                if (isAlwaysExcludedPackage(pkg)) return@mapNotNull null
                if (!shouldIncludeInTotalUsage(pkg, packageManager, includeCache)) return@mapNotNull null
                val label = try {
                    packageManager.getApplicationLabel(packageManager.getApplicationInfo(pkg, 0)).toString()
                } catch (_: Exception) { pkg }
                mapOf("packageName" to pkg, "label" to label, "usageMs" to total.coerceIn(0L, rangeMs))
            }
            .sortedByDescending { (it["usageMs"] as Long) }
            .take(limit.coerceAtLeast(0))
            .toList()
    }

    private fun loadDayResetMinutes(): Int {
        val prefsList = listOf(
            applicationContext.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE),
            applicationContext.getSharedPreferences("app_preferences", Context.MODE_PRIVATE)
        )
        val minuteKeys = listOf("flutter.day_reset_minutes", "day_reset_minutes")

        for (prefs in prefsList) {
            for (key in minuteKeys) {
                try {
                    if (prefs.contains(key)) {
                        return prefs.getInt(key, 0).coerceIn(0, 23 * 60 + 59)
                    }
                } catch (_: Exception) {
                }

                try {
                    val rawValue = prefs.getString(key, null)
                    val parsed = rawValue?.toIntOrNull()
                    if (parsed != null) {
                        return parsed.coerceIn(0, 23 * 60 + 59)
                    }
                } catch (_: Exception) {
                }
            }
        }

        val hourKeys = listOf("flutter.day_reset_hour", "day_reset_hour")

        for (prefs in prefsList) {
            for (key in hourKeys) {
                try {
                    if (prefs.contains(key)) {
                        return (prefs.getInt(key, 0).coerceIn(0, 23)) * 60
                    }
                } catch (_: Exception) {
                }

                try {
                    val rawValue = prefs.getString(key, null)
                    val parsed = rawValue?.toIntOrNull()
                    if (parsed != null) {
                        return (parsed.coerceIn(0, 23)) * 60
                    }
                } catch (_: Exception) {
                }
            }
        }

        return 0
    }

    private fun calculateUsageForRangeHybrid(
        startTime: Long,
        endTime: Long,
        usageStatsManager: UsageStatsManager,
        packageManager: PackageManager,
        includeCache: MutableMap<String, Boolean>,
        logPrefix: String,
        preferEventsOnly: Boolean = false,
        preferAggregatedOnly: Boolean = false
    ): Long {
        var aggregatedTotal = 0L
        var aggregatedBroadTotal = 0L
        try {
            val aggregatedStats = usageStatsManager.queryAndAggregateUsageStats(startTime, endTime)
            for ((pkg, stat) in aggregatedStats) {
                val total = stat.totalTimeInForeground
                if (total <= 0L) continue
                if (pkg == packageName) continue
                if (isAlwaysExcludedPackage(pkg)) continue
                aggregatedBroadTotal += total
                if (!shouldIncludeInTotalUsage(pkg, packageManager, includeCache)) continue
                aggregatedTotal += total
            }
        } catch (e: Exception) {
            Log.w("MainActivity", "$logPrefix aggregated query failed", e)
        }

        val events = usageStatsManager.queryEvents(startTime, endTime)
        val event = UsageEvents.Event()
        var totalForegroundFiltered = 0L
        var currentForegroundStartFiltered = -1L
        var currentForegroundPackageFiltered: String? = null
        var totalForegroundBroad = 0L
        var currentForegroundStartBroad = -1L
        var currentForegroundPackageBroad: String? = null

        while (events.hasNextEvent()) {
            events.getNextEvent(event)
            val pkg = event.packageName ?: continue
            if (pkg == packageName) continue

            val includeBroad = !isAlwaysExcludedPackage(pkg)
            val includeFiltered = includeBroad && shouldIncludeInTotalUsage(pkg, packageManager, includeCache)

            when (event.eventType) {
                UsageEvents.Event.ACTIVITY_RESUMED,
                UsageEvents.Event.MOVE_TO_FOREGROUND -> {
                    if (currentForegroundStartBroad != -1L) {
                        totalForegroundBroad += (event.timeStamp - currentForegroundStartBroad).coerceAtLeast(0L)
                    }
                    if (includeBroad) {
                        currentForegroundStartBroad = event.timeStamp
                        currentForegroundPackageBroad = pkg
                    } else {
                        currentForegroundStartBroad = -1L
                        currentForegroundPackageBroad = null
                    }

                    if (currentForegroundStartFiltered != -1L) {
                        totalForegroundFiltered += (event.timeStamp - currentForegroundStartFiltered).coerceAtLeast(0L)
                    }
                    if (includeFiltered) {
                        currentForegroundStartFiltered = event.timeStamp
                        currentForegroundPackageFiltered = pkg
                    } else {
                        currentForegroundStartFiltered = -1L
                        currentForegroundPackageFiltered = null
                    }
                }
                UsageEvents.Event.ACTIVITY_PAUSED,
                UsageEvents.Event.MOVE_TO_BACKGROUND -> {
                    if (currentForegroundPackageBroad == pkg && currentForegroundStartBroad != -1L) {
                        totalForegroundBroad += (event.timeStamp - currentForegroundStartBroad).coerceAtLeast(0L)
                        currentForegroundStartBroad = -1L
                        currentForegroundPackageBroad = null
                    }

                    if (currentForegroundPackageFiltered == pkg && currentForegroundStartFiltered != -1L) {
                        totalForegroundFiltered += (event.timeStamp - currentForegroundStartFiltered).coerceAtLeast(0L)
                        currentForegroundStartFiltered = -1L
                        currentForegroundPackageFiltered = null
                    }
                }
            }
        }

        if (currentForegroundStartBroad != -1L) {
            totalForegroundBroad += (endTime - currentForegroundStartBroad).coerceAtLeast(0L)
        }
        if (currentForegroundStartFiltered != -1L) {
            totalForegroundFiltered += (endTime - currentForegroundStartFiltered).coerceAtLeast(0L)
        }

        val aggregatedCandidate = if (aggregatedTotal > 0L) aggregatedTotal else aggregatedBroadTotal
        val eventsCandidate = if (totalForegroundFiltered > 0L) totalForegroundFiltered else totalForegroundBroad
        val rangeMs = (endTime - startTime).coerceAtLeast(0L)
        val aggregatedReliableUpperBound = (rangeMs * 105L) / 100L
        val aggregatedReliable = aggregatedCandidate in 1..aggregatedReliableUpperBound
        val effectiveAggregatedCandidate = if (aggregatedReliable) aggregatedCandidate else 0L

        if (!aggregatedReliable && aggregatedCandidate > 0L) {
            Log.w(
                "MainActivity",
                "$logPrefix aggregated candidate looks invalid for range: aggregated=${aggregatedCandidate}ms range=${rangeMs}ms. Fallback to events-first."
            )
        }

        val hybridCandidate = if (eventsCandidate > 0L && effectiveAggregatedCandidate > 0L) {
            ((eventsCandidate + effectiveAggregatedCandidate) / 2L).coerceAtLeast(0L)
        } else {
            0L
        }

        val selectedTotalRaw = if (preferEventsOnly) {
            when {
                eventsCandidate > 0L -> eventsCandidate
                hybridCandidate > 0L -> hybridCandidate
                effectiveAggregatedCandidate > 0L -> effectiveAggregatedCandidate
                else -> 0L
            }
        } else if (preferAggregatedOnly) {
            when {
                effectiveAggregatedCandidate > 0L -> effectiveAggregatedCandidate
                hybridCandidate > 0L -> hybridCandidate
                eventsCandidate > 0L -> eventsCandidate
                else -> 0L
            }
        } else {
            when {
                hybridCandidate > 0L -> hybridCandidate
                eventsCandidate > 0L -> eventsCandidate
                effectiveAggregatedCandidate > 0L -> effectiveAggregatedCandidate
                else -> 0L
            }
        }
        val selectedTotal = selectedTotalRaw.coerceIn(0L, rangeMs)
        val selectedSource = if (preferEventsOnly) {
            when {
                eventsCandidate > 0L -> "events_strict"
                hybridCandidate > 0L -> "hybrid_fallback"
                effectiveAggregatedCandidate > 0L -> "aggregated_fallback"
                else -> "empty"
            }
        } else if (preferAggregatedOnly) {
            when {
                effectiveAggregatedCandidate > 0L -> "aggregated_strict"
                hybridCandidate > 0L -> "hybrid_fallback"
                eventsCandidate > 0L -> "events_fallback"
                else -> "empty"
            }
        } else {
            when {
                hybridCandidate > 0L -> "hybrid"
                eventsCandidate > 0L -> "events"
                effectiveAggregatedCandidate > 0L -> "aggregated"
                else -> "empty"
            }
        }

        if (selectedTotal != selectedTotalRaw) {
            Log.w(
                "MainActivity",
                "$logPrefix selected total was clamped to range: raw=${selectedTotalRaw}ms clamped=${selectedTotal}ms range=${rangeMs}ms"
            )
        }

        Log.d(
            "MainActivity",
            "$logPrefix selected=${selectedTotal}ms source=$selectedSource preferEventsOnly=$preferEventsOnly preferAggregatedOnly=$preferAggregatedOnly eventsFiltered=${totalForegroundFiltered}ms eventsBroad=${totalForegroundBroad}ms aggregatedFiltered=${aggregatedTotal}ms aggregatedBroad=${aggregatedBroadTotal}ms"
        )

        return selectedTotal.coerceAtLeast(0L)
    }

    private fun getWeeklyUsageHistory(): List<Long> {
        val usageStatsManager = applicationContext.getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
        val packageManager = applicationContext.packageManager
        val includeCache = mutableMapOf<String, Boolean>()
        val resetMinutes = loadDayResetMinutes()
        val now = System.currentTimeMillis()
        val todayStart = resolveLogicalDayStartTime(now, resetMinutes)
        val oneDayMs = 24 * 60 * 60 * 1000L
        val result = mutableListOf<Long>()

        // 過去6日 + 今日 = 7日間
        for (daysBack in 6 downTo 0) {
            val dayStart = todayStart - (daysBack * oneDayMs)
            val dayEnd = if (daysBack == 0) now else dayStart + oneDayMs
            val spanMs = dayEnd - dayStart

            Log.d("MainActivity", "=== Day $daysBack ===")
            Log.d("MainActivity", "dayStart=$dayStart, dayEnd=$dayEnd, spanMs=$spanMs")

            val dayTotal = try {
                calculateUsageForRangeHybrid(
                    startTime = dayStart,
                    endTime = dayEnd,
                    usageStatsManager = usageStatsManager,
                    packageManager = packageManager,
                    includeCache = includeCache,
                    logPrefix = "Weekly day=$daysBack",
                    // Historical days are closest to Settings when event-derived totals are prioritized.
                    preferEventsOnly = daysBack > 0,
                    // Current day tends to match Settings better with aggregated totals.
                    preferAggregatedOnly = daysBack == 0
                )
            } catch (e: Exception) {
                Log.w("MainActivity", "getWeeklyUsageHistory day calculation failed for day $daysBack", e)
                0L
            }

            val dayHours = (dayTotal / 3600000.0)
            Log.d("MainActivity", "Day $daysBack result: dayTotal=$dayTotal ms = ${String.format("%.2f", dayHours)}h")
            result.add(dayTotal)
        }

        Log.d("MainActivity", "getWeeklyUsageHistory result=$result (${result.size} days)")
        return result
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

    private fun isAlwaysExcludedPackage(pkg: String): Boolean {
        return pkg == "android" ||
            pkg == "com.android.systemui" ||
            pkg == "com.google.android.permissioncontroller" ||
            pkg == "com.android.permissioncontroller"
    }

    private fun shouldIncludeInTotalUsage(
        pkg: String,
        packageManager: PackageManager,
        includeCache: MutableMap<String, Boolean>? = null
    ): Boolean {
        if (pkg == packageName || isAlwaysExcludedPackage(pkg)) {
            return false
        }

        includeCache?.get(pkg)?.let { return it }

        val include = try {
            val appInfo = packageManager.getApplicationInfo(pkg, 0)
            val hasLauncherIntent = packageManager.getLaunchIntentForPackage(pkg) != null
            val isSystemApp =
                (appInfo.flags and ApplicationInfo.FLAG_SYSTEM) != 0 ||
                    (appInfo.flags and ApplicationInfo.FLAG_UPDATED_SYSTEM_APP) != 0

            hasLauncherIntent || !isSystemApp
        } catch (_: PackageManager.NameNotFoundException) {
            // Some package names from usage events can disappear between query and lookup.
            if (missingPackageLogCache.add(pkg)) {
                Log.i("MainActivity", "Exclude missing package from total usage: $pkg")
            }
            false
        } catch (e: Exception) {
            Log.w("MainActivity", "shouldIncludeInTotalUsage failed for $pkg", e)
            false
        }

        includeCache?.set(pkg, include)
        return include
    }

    // Shared implementation to stop the foreground monitoring service and wait for confirmation
    private fun stopForegroundMonitoringInternal(result: MethodChannel.Result) {
        try {
            // Immediately mark as not running to ensure UI syncs correctly
            val prefs = applicationContext.getSharedPreferences("app_preferences", Context.MODE_PRIVATE)
            prefs.edit().putBoolean("foreground_service_running", false).apply()
            Log.d("MainActivity", "foreground_service_running フラグを即座に false に設定")
            
            val intent = Intent(applicationContext, UsageMonitorForegroundService::class.java)
            applicationContext.stopService(intent)
            Log.d("MainActivity", "Service 停止リクエスト送信")
            
            // Confirm service has stopped
            Thread {
                val prefs = applicationContext.getSharedPreferences("app_preferences", Context.MODE_PRIVATE)
                var attempts = 0
                while (attempts < 15) {
                    try { 
                        val running = prefs.getBoolean("foreground_service_running", false)
                        Log.d("MainActivity", "Service 停止確認 attempt=$attempts, running=$running")
                        if (!running) break
                    } catch (_: Exception) { }
                    attempts++
                    try { Thread.sleep(200) } catch (_: InterruptedException) {}
                }
                Log.d("MainActivity", "Service 停止確認完了 (attempts=$attempts)")
                // Always succeed - service stop was requested
                runOnUiThread { result.success(true) }
            }.start()
        } catch (e: Exception) {
            e.printStackTrace()
            Log.e("MainActivity", "stopForegroundMonitoringInternal 例外: $e")
            try {
                val prefs = applicationContext.getSharedPreferences("app_preferences", Context.MODE_PRIVATE)
                prefs.edit().putBoolean("foreground_service_running", false).apply()
            } catch (_: Exception) {}
            result.success(true) // Still succeed - stop was attempted
        }
    }

    // 使用履歴へのアクセス設定を開くメソッド
    private fun openUsageAccessSettings() {
        val intent = Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS)
        startActivity(intent)
    }

    // 他のアプリの上に表示するパーミッションがあるかチェック
    private fun hasOverlayPermission(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            android.provider.Settings.canDrawOverlays(applicationContext)
        } else {
            true
        }
    }

    // 他のアプリの上に表示するパーミッション設定画面を開く
    private fun openOverlayPermissionSettings() {
        val intent = Intent(
            Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
            android.net.Uri.parse("package:$packageName")
        )
        startActivity(intent)
    }

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        // Check if this is a warning overlay launch
        if (intent?.getBooleanExtra("show_warning_overlay", false) == true) {
            setTheme(R.style.TransparentTheme)
        }
        super.onCreate(savedInstanceState)
        // 通知から起動された場合、Flutter 側に情報を渡す
        handleNotificationIntent(intent)
    }

    override fun onDestroy() {
        stopNativeBgm()
        synchronized(activeEffectPlayers) {
            activeEffectPlayers.toList().forEach {
                try {
                    it.stop()
                } catch (_: Exception) {}
                try {
                    it.release()
                } catch (_: Exception) {}
            }
            activeEffectPlayers.clear()
        }
        super.onDestroy()
    }

    private fun playNativeBgm(assetPath: String, volume: Float) {
        val normalizedVolume = volume.coerceIn(0f, 1f)

        if (nativeBgmPlayer == null) {
            nativeBgmPlayer = MediaPlayer()
        }

        val player = nativeBgmPlayer ?: return
        try {
            player.reset()
            player.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build()
            )
            val audioFile = resolveFlutterAssetToFile(assetPath)
            player.setDataSource(audioFile.absolutePath)
            player.isLooping = true
            player.setVolume(normalizedVolume, normalizedVolume)
            player.prepare()
            player.start()
            currentNativeBgmAsset = assetPath
            Log.d("MainActivity", "playNativeBgm started asset=$assetPath volume=$normalizedVolume")
        } catch (e: Exception) {
            Log.e("MainActivity", "playNativeBgm failed for $assetPath", e)
            stopNativeBgm()
        }
    }

    private fun stopNativeBgm() {
        val player = nativeBgmPlayer ?: return
        try {
            player.stop()
        } catch (_: Exception) {
        }
        try {
            player.reset()
        } catch (_: Exception) {
        }
        try {
            player.release()
        } catch (_: Exception) {
        }
        nativeBgmPlayer = null
        currentNativeBgmAsset = null
    }

    private fun playNativeEffect(assetPath: String, volume: Float, gainMb: Int = 0) {
        val normalizedVolume = volume.coerceIn(0f, 1f)
        val effectPlayer = MediaPlayer()
        synchronized(activeEffectPlayers) {
            activeEffectPlayers.add(effectPlayer)
        }
        try {
            effectPlayer.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
            )
            val audioFile = resolveFlutterAssetToFile(assetPath)
            effectPlayer.setDataSource(audioFile.absolutePath)
            effectPlayer.isLooping = false
            effectPlayer.setVolume(normalizedVolume, normalizedVolume)
            effectPlayer.setOnCompletionListener { player ->
                synchronized(activeEffectPlayers) {
                    activeEffectPlayers.remove(player)
                }
                try { player.stop() } catch (_: Exception) {}
                try { player.release() } catch (_: Exception) {}
            }
            effectPlayer.setOnErrorListener { player, _, _ ->
                synchronized(activeEffectPlayers) {
                    activeEffectPlayers.remove(player)
                }
                try { player.stop() } catch (_: Exception) {}
                try { player.release() } catch (_: Exception) {}
                true
            }
            effectPlayer.prepare()
            if (gainMb > 0) {
                try {
                    val enhancer = android.media.audiofx.LoudnessEnhancer(effectPlayer.audioSessionId)
                    enhancer.setTargetGain(gainMb)
                    enhancer.enabled = true
                } catch (e: Exception) {
                    Log.w("MainActivity", "LoudnessEnhancer not available: ${e.message}")
                }
            }
            effectPlayer.start()
            Log.d("MainActivity", "playNativeEffect started asset=$assetPath volume=$normalizedVolume gainMb=$gainMb")
        } catch (e: Exception) {
            synchronized(activeEffectPlayers) {
                activeEffectPlayers.remove(effectPlayer)
            }
            try { effectPlayer.stop() } catch (_: Exception) {}
            try { effectPlayer.release() } catch (_: Exception) {}
            Log.e("MainActivity", "playNativeEffect failed for $assetPath", e)
        }
    }

    private fun resolveFlutterAssetToFile(assetPath: String): File {
        val rawPath = assetPath.removePrefix("/")
        val normalized = if (rawPath.startsWith("assets/")) rawPath else "assets/$rawPath"
        nativeAudioCache[normalized]?.let { cached ->
            if (cached.exists() && cached.length() > 0L) return cached
        }

        val candidatePaths = linkedSetOf<String>()
        addAssetOpenCandidates(candidatePaths, normalized)
        addAssetOpenCandidates(candidatePaths, rawPath)

        try {
            val loader = FlutterInjector.instance().flutterLoader()
            addAssetOpenCandidates(candidatePaths, loader.getLookupKeyForAsset(normalized))
            addAssetOpenCandidates(candidatePaths, loader.getLookupKeyForAsset(rawPath))
        } catch (e: Exception) {
            Log.w("MainActivity", "resolveFlutterAssetToFile: lookupKey fallback failed for $assetPath: $e")
        }

        val manifestKeys = getFlutterAssetManifestKeys()
        if (manifestKeys.isNotEmpty()) {
            val wantedNormalized = setOf(normalized, rawPath).map { normalizeAssetPath(it) }.toSet()
            manifestKeys.forEach { key ->
                if (normalizeAssetPath(key) in wantedNormalized) {
                    addAssetOpenCandidates(candidatePaths, key)
                }
            }
        }

        val cacheDirFile = File(cacheDir, "native_audio_cache")
        if (!cacheDirFile.exists()) {
            cacheDirFile.mkdirs()
        }
        val cacheName = normalized.hashCode().toString() + "_" + File(normalized).name
        val outFile = File(cacheDirFile, cacheName)

        var loaded = false
        for (path in candidatePaths) {
            try {
                assets.open(path).use { input ->
                    outFile.outputStream().use { output ->
                        input.copyTo(output)
                    }
                }
                loaded = true
                break
            } catch (_: Exception) {
                // try next candidate path
            }
        }

        if (!loaded) {
            throw FileNotFoundException("Asset not found in flutter_assets. tried=$candidatePaths")
        }

        nativeAudioCache[normalized] = outFile
        return outFile
    }

    private fun addAssetOpenCandidates(candidates: MutableSet<String>, key: String?) {
        val clean = key?.trim()?.removePrefix("/") ?: return
        if (clean.isEmpty()) return
        candidates.add(clean)
        if (!clean.startsWith("flutter_assets/")) {
            candidates.add("flutter_assets/$clean")
        }

        // In APK, non-ASCII and spaces are stored percent-encoded.
        val encoded = Uri.encode(clean, "/")
        if (encoded.isNotEmpty()) {
            candidates.add(encoded)
            if (!encoded.startsWith("flutter_assets/")) {
                candidates.add("flutter_assets/$encoded")
            }
        }
    }

    private fun normalizeAssetPath(path: String): String {
        return Normalizer.normalize(path.trim().removePrefix("/"), Normalizer.Form.NFC)
    }

    private fun getFlutterAssetManifestKeys(): Set<String> {
        cachedFlutterAssetManifestKeys?.let { return it }
        return try {
            val content = assets.open("flutter_assets/AssetManifest.json")
                .bufferedReader(Charsets.UTF_8)
                .use { it.readText() }
            val keys = org.json.JSONObject(content).keys().asSequence().toSet()
            cachedFlutterAssetManifestKeys = keys
            keys
        } catch (e: Exception) {
            Log.w("MainActivity", "Failed to read AssetManifest.json: $e")
            emptySet()
        }
    }

    override fun onResume() {
        super.onResume()
        setAppForegroundState(true)
    }

    override fun onPause() {
        stopNativeBgm()
        setAppForegroundState(false)
        super.onPause()
    }

    override fun onStop() {
        stopNativeBgm()
        setAppForegroundState(false)
        super.onStop()
    }

    private fun setAppForegroundState(isForeground: Boolean) {
        try {
            val prefs = applicationContext.getSharedPreferences("app_preferences", Context.MODE_PRIVATE)
            prefs.edit().putBoolean("app_in_foreground", isForeground).apply()
            Log.d("MainActivity", "app_in_foreground=$isForeground")
        } catch (e: Exception) {
            Log.w("MainActivity", "setAppForegroundState failed: $e")
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleNotificationIntent(intent)
    }

    private fun handleNotificationIntent(intent: android.content.Intent?) {
        intent ?: return
        
        // Check for warning overlay mode (hard mode)
        if (intent.getBooleanExtra("show_warning_overlay", false)) {
            // Log the incoming intent extras for debugging
            try {
                val extras = intent.extras
                Log.d("MainActivity", "handleWarningOverlay: received intent extras: $extras")
            } catch (e: Exception) {
                Log.w("MainActivity", "handleWarningOverlay: failed to dump extras: $e")
            }

            val currentUsage = intent.getLongExtra("currentUsageMillis", 0L)
            val limit = intent.getIntExtra("limitMinutes", 0)
            val appKey = intent.getStringExtra("appKey") ?: "youtube"
            val appName = intent.getStringExtra("appName") ?: "YouTube"
            val characterId = intent.getStringExtra("characterId") ?: "default"
            val payload = mapOf<String, Any?>(
                "show_warning_overlay" to true,
                "currentUsageMillis" to currentUsage,
                "limitMinutes" to limit,
                "appKey" to appKey,
                "appName" to appName,
                "characterId" to characterId
            )

            Log.d("MainActivity", "handleWarningOverlay: constructed payload: $payload")
            if (this::methodChannel.isInitialized) {
                try {
                    Log.d("MainActivity", "handleWarningOverlay: invoking MethodChannel.showWarningOverlay")
                    methodChannel.invokeMethod("showWarningOverlay", payload)
                    Log.d("MainActivity", "handleWarningOverlay: invokeMethod completed")
                } catch (e: Exception) {
                    Log.e("MainActivity", "handleWarningOverlay: invokeMethod failed: $e")
                    pendingNotification = payload
                    Log.d("MainActivity", "handleWarningOverlay: saved payload to pendingNotification due to error")
                }
            } else {
                pendingNotification = payload
                Log.d("MainActivity", "handleWarningOverlay: MethodChannel not initialized, queued to pendingNotification")
            }
            return
        }
        
        if (intent.getBooleanExtra("from_notification", false)) {
            // Log the incoming intent extras for debugging
            try {
                val extras = intent.extras
                Log.d("MainActivity", "handleNotificationIntent: received intent extras: $extras")
            } catch (e: Exception) {
                Log.w("MainActivity", "handleNotificationIntent: failed to dump extras: $e")
            }

            val currentUsage = intent.getLongExtra("currentUsageMillis", 0L)
            val limit = intent.getIntExtra("limitMinutes", 0)
            val appKey = intent.getStringExtra("appKey") ?: "youtube"
            val appName = intent.getStringExtra("appName") ?: "YouTube"
            val characterId = intent.getStringExtra("characterId") ?: "default"
            val payload = mapOf<String, Any?>(
                "currentUsageMillis" to currentUsage,
                "limitMinutes" to limit,
                "appKey" to appKey,
                "appName" to appName,
                "characterId" to characterId
            )

            Log.d("MainActivity", "handleNotificationIntent: constructed payload: $payload")
            if (this::methodChannel.isInitialized) {
                try {
                    Log.d("MainActivity", "handleNotificationIntent: invoking MethodChannel.notificationTapped")
                    methodChannel.invokeMethod("notificationTapped", payload)
                    Log.d("MainActivity", "handleNotificationIntent: invokeMethod completed")
                } catch (e: Exception) {
                    Log.e("MainActivity", "handleNotificationIntent: invokeMethod failed: $e")
                    pendingNotification = payload
                    Log.d("MainActivity", "handleNotificationIntent: saved payload to pendingNotification due to error")
                }
            } else {
                pendingNotification = payload
                Log.d("MainActivity", "handleNotificationIntent: MethodChannel not initialized, queued to pendingNotification")
            }
        }
    }

    private fun queryLiveUsageForPackages(packages: Map<String, String>): Map<String, Int> {
        val result = mutableMapOf<String, Int>()
        try {
            val usageStatsManager = applicationContext.getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
            val endTime = System.currentTimeMillis()
            val resetMinutes = loadDayResetMinutes()
            val startTime = resolveLogicalDayStartTime(endTime, resetMinutes)

            val tiktokAlternates = setOf(
                "com.ss.android.ugc.tiktok", "com.ss.android.ugc.trill",
                "com.zhiliaoapp.musically", "com.bytedance.android.tiktok", "com.ss.android.tiktok"
            )

            // イベントベースで集計（より正確）
            val totals = mutableMapOf<String, Long>()
            val lastStart = mutableMapOf<String, Long>()
            try {
                val events = usageStatsManager.queryEvents(startTime, endTime)
                val event = UsageEvents.Event()
                while (events.hasNextEvent()) {
                    events.getNextEvent(event)
                    val pkgName = event.packageName ?: continue
                    val key: String = packages.entries.find { it.value == pkgName }?.key
                        ?: (if (pkgName in tiktokAlternates) packages.entries.find { it.key == "tiktok" }?.key else null)
                        ?: continue
                    when (event.eventType) {
                        UsageEvents.Event.MOVE_TO_FOREGROUND -> lastStart[key] = event.timeStamp
                        UsageEvents.Event.MOVE_TO_BACKGROUND -> {
                            val s = lastStart.remove(key) ?: continue
                            totals[key] = (totals[key] ?: 0L) + (event.timeStamp - s)
                        }
                    }
                }
                for ((k, s) in lastStart) {
                    totals[k] = (totals[k] ?: 0L) + (endTime - s)
                }
            } catch (e: Exception) {
                Log.w("MainActivity", "queryLiveUsage events failed: $e")
            }

            // aggregated stats でマージ（フォールバック）
            val aggregated = usageStatsManager.queryAndAggregateUsageStats(startTime, endTime)
            for ((key, pkg) in packages) {
                val fromEvents = totals[key] ?: 0L
                var fromAgg = aggregated[pkg]?.totalTimeInForeground ?: 0L
                if (key == "tiktok" && fromAgg == 0L) {
                    for (altPkg in tiktokAlternates) {
                        val t = aggregated[altPkg]?.totalTimeInForeground ?: 0L
                        if (t > 0L) { fromAgg = t; break }
                    }
                }
                // eventsベースを優先（集計期間が正確）。eventsが0の場合のみaggにフォールバック
                val best = if (fromEvents > 0L) fromEvents else fromAgg
                val safe = if (best > Int.MAX_VALUE) Int.MAX_VALUE else best.toInt()
                result[key] = safe
                Log.d("MainActivity", "queryLiveUsage: $key events=${fromEvents}ms agg=${fromAgg}ms best=${best}ms")
            }
        } catch (e: Exception) {
            Log.e("MainActivity", "queryLiveUsageForPackages failed: $e")
        }
        return result
    }

    private fun postDebugFullscreenNotification() {
        // 選択中キャラクターを取得
        var selectedCharacter = "default"
        try {
            val p = applicationContext.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val v1 = p.getString("flutter.selected_character", null)
            val v2 = p.getString("selected_character", null)
            val v = if (!v1.isNullOrEmpty()) v1 else v2
            if (!v.isNullOrEmpty()) selectedCharacter = v
        } catch (_: Exception) {}

        // OverlayService を起動（本番と同じパス: WindowManagerオーバーレイ）
        val canOverlay = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M)
            android.provider.Settings.canDrawOverlays(applicationContext) else true

        Log.d("MainActivity", "debugTestOverlay: canDrawOverlays=$canOverlay")

        if (canOverlay) {
            val overlayIntent = Intent(applicationContext, OverlayService::class.java).apply {
                action = OverlayService.ACTION_SHOW_OVERLAY
                putExtra("appKey", "debug")
                putExtra("appName", "デバッグ")
                putExtra("currentUsageMillis", 90L * 60 * 1000L)
                putExtra("limitMinutes", 60)
                putExtra("characterId", selectedCharacter)
            }
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    applicationContext.startForegroundService(overlayIntent)
                } else {
                    applicationContext.startService(overlayIntent)
                }
                Log.d("MainActivity", "debugTestOverlay: OverlayService 起動成功 character=$selectedCharacter")
            } catch (e: Exception) {
                Log.w("MainActivity", "debugTestOverlay: OverlayService 起動失敗: $e")
            }
        } else {
            Log.w("MainActivity", "debugTestOverlay: オーバーレイ権限なし。通知のみ送信")
            val channelId = "usage_channel"
            val nm = applicationContext.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val ch = NotificationChannel(channelId, "Usage Notifications", NotificationManager.IMPORTANCE_HIGH)
                nm.createNotificationChannel(ch)
            }
            val intent = Intent(applicationContext, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
                putExtra("from_notification", true)
                putExtra("appKey", "debug")
                putExtra("appName", "デバッグ")
                putExtra("currentUsageMillis", 90L * 60 * 1000L)
                putExtra("limitMinutes", 60)
                putExtra("characterId", selectedCharacter)
            }
            val pendingFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S)
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE else PendingIntent.FLAG_UPDATE_CURRENT
            val pi = PendingIntent.getActivity(applicationContext, 777777, intent, pendingFlags)
            val notification = NotificationCompat.Builder(applicationContext, channelId)
                .setSmallIcon(android.R.drawable.ic_dialog_alert)
                .setContentTitle("デバッグ: オーバーレイテスト")
                .setContentText("タップしてメッセージを見る")
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setContentIntent(pi)
                .setAutoCancel(true)
                .build()
            nm.notify(777777, notification)
        }
    }

    private fun postOverLimitNotification(appKey: String, appName: String, usageMs: Long, limitMinutes: Int) {
        val channelId = "usage_channel"
        val nm = applicationContext.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val ch = NotificationChannel(channelId, "Usage Notifications", NotificationManager.IMPORTANCE_HIGH)
            nm.createNotificationChannel(ch)
        }

        var selectedCharacter: String? = null
        try {
            val p = applicationContext.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val v1 = p.getString("flutter.selected_character", null)
            val v2 = p.getString("selected_character", null)
            selectedCharacter = if (!v1.isNullOrEmpty()) v1 else v2
        } catch (_: Exception) {}

        val display = if (!selectedCharacter.isNullOrEmpty()) selectedCharacter else "誰か"
        val notifyTitle = "${display}からメッセージが来ているよ！"
        val notifyBody = "この通知をタップしてメッセージを聞こう"

        val intent = Intent(applicationContext, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra("from_notification", true)
            putExtra("currentUsageMillis", usageMs)
            putExtra("limitMinutes", limitMinutes)
            putExtra("appKey", appKey)
            putExtra("appName", appName)
            putExtra("characterId", selectedCharacter ?: "default")
        }
        val pendingFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S)
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE else PendingIntent.FLAG_UPDATE_CURRENT
        val pi = PendingIntent.getActivity(applicationContext, appKey.hashCode() + 88000, intent, pendingFlags)

        val notification = NotificationCompat.Builder(applicationContext, channelId)
            .setSmallIcon(android.R.drawable.ic_dialog_alert)
            .setContentTitle(notifyTitle)
            .setContentText(notifyBody)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setContentIntent(pi)
            .setAutoCancel(true)
            .build()

        nm.notify(appKey.hashCode() + 88000, notification)
        Log.d("MainActivity", "postOverLimitNotification: sent appKey=$appKey appName=$appName usageMs=$usageMs limitMin=$limitMinutes")
    }
}
