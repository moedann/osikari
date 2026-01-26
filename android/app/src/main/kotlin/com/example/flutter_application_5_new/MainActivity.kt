package com.example.flutter_application_5_new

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
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.EventChannel
import android.app.AppOpsManager
import android.os.Process
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import java.util.concurrent.TimeUnit

class MainActivity : FlutterActivity() {
    private val CHANNEL = "com.example.usage_stats"
    private lateinit var methodChannel: MethodChannel
    // Store notification payload if the engine/methodChannel isn't ready yet (cold start)
    private var pendingNotification: Map<String, Any?>? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)

        // Set up EventChannel for streaming usage events to Flutter
        val eventsChannel = EventChannel(flutterEngine.dartExecutor.binaryMessenger, "com.example.usage_stats/events")
        eventsChannel.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                EventBridge.eventSink = events
            }

            override fun onCancel(arguments: Any?) {
                EventBridge.eventSink = null
            }
        })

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
                    WorkManager.getInstance(applicationContext).enqueue(workRequest)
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
                        // デフォルトアプリのキー
                        val defaultKeys = listOf("youtube", "instagram", "twitter", "tiktok")
                        val map = HashMap<String, Int>()
                        
                        // デバッグ: 全てのPreferencesキーをログ出力
                        Log.d("MainActivity", "=== All Preferences Keys ===")
                        prefs.all.forEach { (key, value) ->
                            if (key.startsWith("lastRecordedUsageTime_")) {
                                Log.d("MainActivity", "Found key: $key = $value")
                            }
                        }
                        
                        // デフォルトアプリのusage取得
                        for (k in defaultKeys) {
                            val keyName = "lastRecordedUsageTime_$k"
                            val v = try {
                                prefs.getInt(keyName, 0)
                            } catch (e: ClassCastException) {
                                val longVal = try { prefs.getLong(keyName, 0L) } catch (e2: Exception) { 0L }
                                if (longVal > Int.MAX_VALUE) Int.MAX_VALUE else longVal.toInt()
                            }
                            map[k] = v
                            Log.d("MainActivity", "Default app: $k = $v ms")
                        }
                        
                        // カスタムアプリのusageも取得
                        try {
                            val flutterPrefs = applicationContext.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                            
                            // Try StringSet first (safely)
                            var customAppsSet: Set<String>? = null
                            try {
                                customAppsSet = flutterPrefs.getStringSet("flutter.custom_apps", null)
                                    ?: flutterPrefs.getStringSet("custom_apps", null)
                            } catch (e: Exception) {
                                Log.w("MainActivity", "getStringSet failed: ${e.message}")
                            }
                            
                            if (customAppsSet != null && customAppsSet.isNotEmpty()) {
                                Log.d("MainActivity", "Custom apps count: ${customAppsSet.size}")
                                for (jsonStr in customAppsSet) {
                                    try {
                                        val jsonObj = org.json.JSONObject(jsonStr)
                                        val id = jsonObj.optString("id", null)
                                        
                                        if (id != null && id.isNotEmpty()) {
                                            val keyName = "lastRecordedUsageTime_$id"
                                            val v = try {
                                                prefs.getInt(keyName, 0)
                                            } catch (e: ClassCastException) {
                                                val longVal = try { prefs.getLong(keyName, 0L) } catch (e2: Exception) { 0L }
                                                if (longVal > Int.MAX_VALUE) Int.MAX_VALUE else longVal.toInt()
                                            }
                                            map[id] = v
                                            Log.d("MainActivity", "Custom app: $id = $v ms")
                                        }
                                    } catch (e: Exception) {
                                        Log.w("MainActivity", "カスタムアプリのusage取得エラー: ${e.message}")
                                    }
                                }
                            } else {
                                // Fallback: Try String format
                                var rawValue: String? = null
                                try {
                                    rawValue = flutterPrefs.getString("flutter.custom_apps", null)
                                        ?: flutterPrefs.getString("custom_apps", null)
                                } catch (e: Exception) {
                                    Log.w("MainActivity", "getString failed: ${e.message}")
                                }
                                
                                if (rawValue != null && rawValue.isNotEmpty()) {
                                    val jsonArrayString = if (rawValue.contains("!")) {
                                        rawValue.substringAfter("!")
                                    } else {
                                        rawValue
                                    }
                                    Log.d("MainActivity", "Custom apps (String format): $jsonArrayString")
                                    val jsonArray = org.json.JSONArray(jsonArrayString)
                                    for (i in 0 until jsonArray.length()) {
                                        try {
                                            val jsonStr = jsonArray.getString(i)
                                            val jsonObj = org.json.JSONObject(jsonStr)
                                            val id = jsonObj.optString("id", null)
                                            
                                            if (id != null && id.isNotEmpty()) {
                                                val keyName = "lastRecordedUsageTime_$id"
                                                val v = try {
                                                    prefs.getInt(keyName, 0)
                                                } catch (e: ClassCastException) {
                                                    val longVal = try { prefs.getLong(keyName, 0L) } catch (e2: Exception) { 0L }
                                                    if (longVal > Int.MAX_VALUE) Int.MAX_VALUE else longVal.toInt()
                                                }
                                                map[id] = v
                                                Log.d("MainActivity", "Custom app: $id = $v ms")
                                            }
                                        } catch (e: Exception) {
                                            Log.w("MainActivity", "カスタムアプリのusage取得エラー: ${e.message}")
                                        }
                                    }
                                }
                            }
                        } catch (e: Exception) {
                            Log.w("MainActivity", "カスタムアプリ一覧の読み込みエラー: ${e.message}")
                        }
                        
                        Log.d("MainActivity", "Final map size: ${map.size}, contents: $map")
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

                "updateCooldown" -> {
                    try {
                        val cooldown = call.argument<Int>("cooldownMinutes") ?: 30
                        val appKey = call.argument<String>("appKey") ?: "youtube"
                        val prefs = applicationContext.getSharedPreferences("app_preferences", Context.MODE_PRIVATE)
                        prefs.edit().putInt("notifyCooldownMinutes_$appKey", cooldown).apply()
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
                        WorkManager.getInstance(applicationContext).enqueue(workRequest)
                        result.success(null)
                    } catch (e: Exception) {
                        e.printStackTrace()
                        result.error("schedule_failed", e.message ?: "unknown", null)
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

                // Return installed launchable apps (id, name, package) for the Flutter add-dialog
                "getInstalledApps" -> {
                    try {
                        val pm = applicationContext.packageManager
                        val intent = Intent(Intent.ACTION_MAIN, null).apply { addCategory(Intent.CATEGORY_LAUNCHER) }
                        val apps = pm.queryIntentActivities(intent, 0).map { ri ->
                            mapOf(
                                "id" to ri.activityInfo.packageName,
                                "package" to ri.activityInfo.packageName,
                                "name" to (ri.loadLabel(pm)?.toString() ?: ri.activityInfo.packageName)
                            )
                        }
                        result.success(apps)
                    } catch (e: Exception) {
                        result.error("apps_error", e.message, null)
                    }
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

    private fun postDebugFullscreenNotification() {
        val channelId = "usage_channel"
        val nm = applicationContext.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val ch = NotificationChannel(channelId, "Usage Notifications", NotificationManager.IMPORTANCE_HIGH)
            nm.createNotificationChannel(ch)
        }

        val intent = Intent(applicationContext, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT
            putExtra("from_notification", true)
            putExtra("appKey", "debug")
            putExtra("appName", "Debug")
            putExtra("currentUsageMillis", 0L)
            putExtra("limitMinutes", 0)
            putExtra("characterId", "default")
        }
        val pendingFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S)
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE else PendingIntent.FLAG_UPDATE_CURRENT
        val pi = PendingIntent.getActivity(applicationContext, 777777, intent, pendingFlags)

        val notification = NotificationCompat.Builder(applicationContext, channelId)
            .setSmallIcon(android.R.drawable.ic_dialog_alert)
            .setContentTitle("デバッグ: フルスクリーン通知テスト")
            .setContentText("ハードモード相当の前面表示をテストします")
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setCategory(NotificationCompat.CATEGORY_ALARM)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setFullScreenIntent(pi, true)
            .setContentIntent(pi)
            .setAutoCancel(true)
            .build()

        nm.notify(777777, notification)

        try {
            startActivity(intent)
            Log.d("MainActivity", "debugTestOverlay: startActivity invoked")
        } catch (e: Exception) {
            Log.w("MainActivity", "debugTestOverlay: startActivity failed: $e")
        }
    }
}
