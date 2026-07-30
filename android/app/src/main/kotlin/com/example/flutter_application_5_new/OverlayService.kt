// ============================================================
// OverlayService.kt
// 【役割】使用時間が制限を超えた時に「他のアプリの上に警告画面」を表示するサービス
//
// 【仕組み】
//   Android の WindowManager を使って、他のアプリが表示中でも
//   その上にオーバーレイ（重ね表示）で警告ウィンドウを出す。
//   「他のアプリの上に表示」権限（SYSTEM_ALERT_WINDOW）が必要。
//
// 【起動方法】
//   UsageMonitorForegroundService や MainActivity が
//   Intent で ACTION_SHOW_OVERLAY を送ることで起動する。
//
// 【連打防止】
//   短時間に複数の警告が来た場合、1.5秒間まとめて受け付けてから
//   1回だけ表示する（デバウンス処理）。
//   表示後5秒間は次の表示をスキップする（クールダウン）。
// ============================================================

package com.hien.osikari

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.graphics.BitmapFactory
import android.graphics.PixelFormat
import android.media.MediaPlayer
import java.io.File
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.util.Log
import android.view.LayoutInflater
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.ImageView
import android.widget.TextView

class OverlayService : Service() {
    // メインスレッドで遅延実行するための Handler
    private val handler = Handler(Looper.getMainLooper())
    // デバウンス用の Runnable（1.5秒後に実行される）
    private var debounceRunnable: Runnable? = null
    // 短時間に来た複数の警告をまとめるキュー
    private val pendingOverlays = mutableListOf<OverlayItem>()
    // 現在表示中のオーバーレイ View
    private var overlayView: View? = null
    // 画面上にウィンドウを追加するための WindowManager
    private var windowManager: WindowManager? = null
    // キャラクターの叱りボイスを再生する MediaPlayer
    private var voicePlayer: MediaPlayer? = null

    // このサービスはバインドしないので null を返す
    override fun onBind(intent: Intent?): IBinder? = null

    // サービスが Intent を受け取ったときに呼ばれる
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // Android 8.0以上はフォアグラウンドサービスとして通知を表示する必要がある
        ensureForeground()
        when (intent?.action) {
            // 警告オーバーレイを表示するアクション
            ACTION_SHOW_OVERLAY -> {
                val appName = intent.getStringExtra("appName") ?: "App"
                val currentUsageMillis = intent.getLongExtra("currentUsageMillis", 0L)
                val limitMinutes = intent.getIntExtra("limitMinutes", 60)
                val characterId = intent.getStringExtra("characterId") ?: "default"
                val message = intent.getStringExtra("message")
                val secondaryAction = intent.getStringExtra("secondaryAction")
                val primaryAction = intent.getStringExtra("primaryAction")
                // キューに追加して1.5秒後にまとめて表示
                enqueueOverlay(
                    appName,
                    currentUsageMillis,
                    limitMinutes,
                    characterId,
                    message,
                    secondaryAction,
                    primaryAction
                )
            }
            // オーバーレイを削除するアクション
            ACTION_REMOVE_OVERLAY -> {
                removeOverlayView()
                stopSelf()
            }
        }
        return START_NOT_STICKY // サービスが強制終了されても自動で再起動しない
    }

    // Android 8.0以上でフォアグラウンドサービス通知を作成する
    // （バックグラウンドサービスは制限されているため必要）
    private fun ensureForeground() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val channelId = "overlay_service_channel"
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val channel = NotificationChannel(channelId, "Overlay Service", NotificationManager.IMPORTANCE_MIN)
        channel.setShowBadge(false)
        nm.createNotificationChannel(channel)
        val notification = Notification.Builder(this, channelId)
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setContentTitle("Screen Time")
            .build()
        startForeground(FOREGROUND_NOTIF_ID, notification)
    }

    // 警告をキューに追加し、1.5秒後にまとめて表示する（デバウンス）
    private fun enqueueOverlay(
        appName: String,
        currentUsageMillis: Long,
        limitMinutes: Int,
        characterId: String,
        message: String?,
        secondaryAction: String?,
        primaryAction: String?
    ) {
        pendingOverlays.add(
            OverlayItem(
                appName,
                currentUsageMillis,
                limitMinutes,
                characterId,
                message,
                secondaryAction,
                primaryAction
            )
        )
        // 以前の遅延実行をキャンセルして、新しく1.5秒後に設定
        debounceRunnable?.let { handler.removeCallbacks(it) }
        debounceRunnable = Runnable { flushOverlayQueue() }
        handler.postDelayed(debounceRunnable!!, OVERLAY_DEBOUNCE_MS)
    }

    // キューに溜まった警告を処理して表示する
    private fun flushOverlayQueue() {
        if (pendingOverlays.isEmpty()) return

        val now = System.currentTimeMillis()
        // クールダウン中ならスキップ（連続表示を防ぐ）
        if (isOverlayVisible && (now - lastOverlayAt) < OVERLAY_VISIBLE_COOLDOWN_MS) {
            Log.d("OverlayService", "Skip flush: within cooldown window")
            pendingOverlays.clear()
            return
        }

        val items = pendingOverlays.toList()
        pendingOverlays.clear()

        // 最初のアプリを主として表示する
        val primary = items.first()
        val displayName = resolveCustomAppDisplayName(primary.appName)

        // 「他のアプリの上に表示」権限チェック
        val canDraw = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            android.provider.Settings.canDrawOverlays(this)
        } else {
            true
        }

        if (!canDraw) {
            // 権限がなければ MainActivity を起動してフォールバック
            Log.w("OverlayService", "SYSTEM_ALERT_WINDOW未許可。通常起動にフォールバック")
            launchActivityFallback(primary, displayName)
            stopSelf()
            return
        }

        try {
            showWindowManagerOverlay(primary, displayName)
            isOverlayVisible = true
            lastOverlayAt = System.currentTimeMillis()
            Log.d("OverlayService", "WindowManagerオーバーレイ表示: ${primary.appName}")
        } catch (e: Exception) {
            Log.e("OverlayService", "WindowManagerオーバーレイ失敗: $e")
            launchActivityFallback(primary, displayName)
            stopSelf()
        }
    }

    // WindowManager を使って他アプリの上にオーバーレイを表示する
    private fun showWindowManagerOverlay(primary: OverlayItem, displayName: String) {
        removeOverlayView() // 既存のオーバーレイがあれば先に削除

        val wm = getSystemService(Context.WINDOW_SERVICE) as WindowManager
        windowManager = wm

        // XML レイアウト (res/layout/overlay_warning.xml) を inflate（画面部品を生成）
        val view = LayoutInflater.from(this).inflate(R.layout.overlay_warning, null)

        val currentMinutes = (primary.currentUsageMillis / 60_000L).coerceAtLeast(0L)
        val limitMinutes = primary.limitMinutes.coerceAtLeast(0)
        val differenceMinutes = currentMinutes - limitMinutes

        view.findViewById<TextView>(R.id.app_title)?.text = "今日の$displayName"
        view.findViewById<TextView>(R.id.current_time)?.text =
            formatUsageDuration(currentMinutes)
        view.findViewById<TextView>(R.id.limit_time)?.text =
            "◎  目標：${formatUsageDuration(limitMinutes.toLong())}"
        view.findViewById<TextView>(R.id.over_time)?.apply {
            text = if (differenceMinutes >= 0) {
                "⚠  +${formatUsageDuration(differenceMinutes)}オーバー"
            } else {
                "あと${formatUsageDuration(-differenceMinutes)}"
            }
            setTextColor(
                if (differenceMinutes >= 0) {
                    android.graphics.Color.rgb(238, 88, 115)
                } else {
                    android.graphics.Color.rgb(66, 133, 99)
                }
            )
        }
        view.findViewById<TextView>(R.id.warning_message)?.text =
            primary.message?.takeIf { it.isNotBlank() }
                ?: if (differenceMinutes >= 0) {
                    "ねえ、そろそろ休憩しよ？"
                } else {
                    "目標まであと少し。一緒に無理なく続けようね"
                }
        view.findViewById<Button>(R.id.close_button)?.text =
            primary.secondaryAction?.takeIf { it.isNotBlank() } ?: "閉じる"
        view.findViewById<Button>(R.id.open_app_button)?.text =
            primary.primaryAction?.takeIf { it.isNotBlank() } ?: "アプリを開く"

        // subtitle を即座に表示（アニメーション初期値を上書き）
        view.findViewById<View>(R.id.subtitle_container)?.apply {
            alpha = 1f
            translationY = 0f
        }

        // キャラクター画像を読み込んで表示
        loadCharacterImage(primary.characterId, view.findViewById(R.id.character_image))

        // 「閉じる」ボタン：オーバーレイを消してサービスを停止
        view.findViewById<Button>(R.id.close_button)?.setOnClickListener {
            removeOverlayView()
            isOverlayVisible = false
            stopSelf()
        }

        // 「アプリを開く」ボタン：MainActivity を前面に出す
        view.findViewById<Button>(R.id.open_app_button)?.setOnClickListener {
            removeOverlayView()
            isOverlayVisible = false
            val intent = Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_CLEAR_TOP or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            try {
                startActivity(intent)
            } catch (e: Exception) {
                Log.e("OverlayService", "ホーム起動失敗: $e")
            }
            stopSelf()
        }

        val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O)
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        else
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE

        val params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.MATCH_PARENT,
            type,
            WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT
        )

        wm.addView(view, params)
        overlayView = view

        playWarningVoice(primary.characterId)
    }

    private fun formatUsageDuration(totalMinutes: Long): String {
        val safeMinutes = totalMinutes.coerceAtLeast(0L)
        val hours = safeMinutes / 60L
        val minutes = safeMinutes % 60L
        return when {
            hours == 0L -> "${minutes}分"
            minutes == 0L -> "${hours}時間"
            else -> "${hours}時間${minutes}分"
        }
    }

    private fun removeOverlayView() {
        val view = overlayView ?: return
        overlayView = null
        try {
            windowManager?.removeView(view)
        } catch (e: Exception) {
            Log.w("OverlayService", "removeView失敗: $e")
        }
    }

    private fun launchActivityFallback(primary: OverlayItem, displayName: String) {
        val intent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra("from_notification", true)
            putExtra("currentUsageMillis", primary.currentUsageMillis)
            putExtra("limitMinutes", primary.limitMinutes)
            putExtra("appKey", primary.appName)
            putExtra("appName", displayName)
            putExtra("characterId", primary.characterId)
        }
        try {
            startActivity(intent)
        } catch (e: Exception) {
            Log.e("OverlayService", "フォールバック起動失敗: $e")
        }
    }

    // ─────────────────────────────────────────────
    // loadCharacterImage()
    // キャラクター画像を Flutter の assets から読み込んで ImageView に表示する。
    // Flutter の assets はビルド時に APK 内の "flutter_assets/" フォルダに入る。
    // 日本語ファイル名はパーセントエンコードされる場合があるため、
    // 複数の候補パスを順番に試して最初に成功したものを使う。
    // ─────────────────────────────────────────────
    private fun loadCharacterImage(characterId: String, imageView: ImageView?) {
        if (imageView == null) return
        val assetPath = assetPathForCharacterId(characterId) ?: run {
            imageView.visibility = View.GONE
            return
        }

        val candidates = mutableListOf<String>()

        // 1. AssetManifest.json からファイル名で一致するキーを探す（最優先）
        //    AssetManifest.json には全アセットのパスが列挙されている
        try {
            val manifest = assets.open("flutter_assets/AssetManifest.json")
                .bufferedReader(Charsets.UTF_8).use { it.readText() }
            val obj = org.json.JSONObject(manifest)
            val fileName = assetPath.substringAfterLast("/")
            obj.keys().asSequence().forEach { key ->
                if (key.substringAfterLast("/") == fileName ||
                    android.net.Uri.decode(key.substringAfterLast("/")) == fileName) {
                    if (!candidates.contains(key)) candidates.add(0, key)
                    if (!key.startsWith("flutter_assets/") && !candidates.contains("flutter_assets/$key"))
                        candidates.add(1, "flutter_assets/$key")
                }
            }
        } catch (_: Exception) {}

        // 2. パーセントエンコードしたパス
        try {
            val encoded = android.net.Uri.encode(assetPath, "/")
            candidates.add("flutter_assets/$encoded")
        } catch (_: Exception) {}

        // 3. 生パス
        candidates.add("flutter_assets/$assetPath")

        var loaded = false
        for (path in candidates) {
            try {
                assets.open(path).use { stream ->
                    val bmp = BitmapFactory.decodeStream(stream)
                    if (bmp != null) {
                        imageView.setImageBitmap(bmp)
                        imageView.visibility = View.VISIBLE
                        loaded = true
                        Log.d("OverlayService", "キャラ画像読込成功: $path")
                    }
                }
                if (loaded) break
            } catch (_: Exception) {}
        }

        if (!loaded) {
            Log.w("OverlayService", "キャラ画像読込失敗(全候補試行済み): $assetPath candidates=$candidates")
            imageView.visibility = View.GONE
        }
    }

    private fun assetPathForCharacterId(id: String): String? {
        if (id.isEmpty() || id == "default") {
            return "assets/images/characters/hibiki.png"
        }
        val lower = id.lowercase()
        return when {
            id.contains("星響") || lower.contains("hibiki") ->
                "assets/images/characters/hibiki.png"
            lower.contains("夜雲") || lower.contains("yorugumo") || lower.contains("sora") ->
                "assets/images/characters/yorugumo_sora.png"
            lower.contains("琴野") || lower.contains("kotonoha") || lower.contains("胡兎") ->
                "assets/images/characters/kotonoha_koto.png"
            id == "秘書１" ->
                "assets/characters/秘書１/立ち絵/「推しかり」内立ち絵清書1(原寸)_20260510.png"
            id.contains("秘書") || lower.contains("hisyo") || lower.contains("hisho") ->
                "assets/images/characters/hisyo.png"
            id.contains("飛燕") || lower.contains("hien") ->
                "assets/images/characters/hien.png"
            id.contains("天野") || lower.contains("amno") || lower.contains("yura") ->
                "assets/images/characters/amno yura/amno yur No3.png"
            else -> "assets/images/characters/hibiki.png"
        }
    }

    private fun resolveCustomAppDisplayName(appKeyOrName: String): String {
        val defaultNames = mapOf(
            "youtube" to "YouTube",
            "instagram" to "Instagram",
            "twitter" to "X",
            "tiktok" to "TikTok"
        )
        defaultNames[appKeyOrName]?.let { return it }

        return try {
            val prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            var customAppsSet: Set<String>? = null
            try {
                customAppsSet = prefs.getStringSet("flutter.custom_apps", null)
                    ?: prefs.getStringSet("custom_apps", null)
            } catch (e: Exception) {
                Log.w("OverlayService", "getStringSet失敗: ${e.message}")
            }

            if (!customAppsSet.isNullOrEmpty()) {
                for (jsonStr in customAppsSet) {
                    val obj = org.json.JSONObject(jsonStr)
                    val id = obj.optString("id", null)
                    val name = obj.optString("name", null)
                    if ((id == appKeyOrName || name == appKeyOrName) && !name.isNullOrEmpty()) return name
                }
            } else {
                val rawValue = try {
                    prefs.getString("flutter.custom_apps", null) ?: prefs.getString("custom_apps", null)
                } catch (e: Exception) { null }

                if (!rawValue.isNullOrEmpty()) {
                    val jsonArrayString = if (rawValue.contains("!")) rawValue.substringAfter("!") else rawValue
                    val jsonArray = org.json.JSONArray(jsonArrayString)
                    for (i in 0 until jsonArray.length()) {
                        val obj = org.json.JSONObject(jsonArray.getString(i))
                        val id = obj.optString("id", null)
                        val name = obj.optString("name", null)
                        if ((id == appKeyOrName || name == appKeyOrName) && !name.isNullOrEmpty()) return name
                    }
                }
            }
            appKeyOrName
        } catch (e: Exception) {
            Log.w("OverlayService", "表示名解決エラー: ${e.message}")
            appKeyOrName
        }
    }

    override fun onDestroy() {
        removeOverlayView()
        try { voicePlayer?.stop() } catch (_: Exception) {}
        try { voicePlayer?.release() } catch (_: Exception) {}
        voicePlayer = null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            stopForeground(true)
        }
        super.onDestroy()
    }

    private fun voiceAssetForCharacterId(id: String): String? {
        if (id.isEmpty() || id == "default") return null
        val lower = id.lowercase()
        return when {
            id == "秘書１" -> listOf(
                "assets/characters/秘書１/ボイス/軽い叱り1.wav",
                "assets/characters/秘書１/ボイス/軽い叱り2.wav"
            ).random()
            id.contains("飛燕") || lower.contains("hien") -> "assets/audio/ひえんしかり.wav"
            id.contains("天野") || lower.contains("amno") || lower.contains("yura") ->
                "assets/audio/amno yura/amno叱り.wav"
            else -> null
        }
    }

    private fun playWarningVoice(characterId: String) {
        val assetPath = voiceAssetForCharacterId(characterId) ?: return
        Log.d("OverlayService", "playWarningVoice: characterId=$characterId assetPath=$assetPath")

        val candidates = mutableListOf<String>()

        // AssetManifest.json からファイル名で検索
        try {
            val manifest = assets.open("flutter_assets/AssetManifest.json")
                .bufferedReader(Charsets.UTF_8).use { it.readText() }
            val obj = org.json.JSONObject(manifest)
            val fileName = assetPath.substringAfterLast("/")
            obj.keys().asSequence().forEach { key ->
                val keyFile = android.net.Uri.decode(key.substringAfterLast("/"))
                if (keyFile == fileName) {
                    // 生キー
                    if (!candidates.contains(key)) candidates.add(key)
                    if (!key.startsWith("flutter_assets/")) candidates.add("flutter_assets/$key")
                    // パーセントエンコード版（APK内の実際のパス）
                    val encodedKey = android.net.Uri.encode(key, "/")
                    if (!candidates.contains(encodedKey)) candidates.add(encodedKey)
                    if (!encodedKey.startsWith("flutter_assets/")) candidates.add(0, "flutter_assets/$encodedKey")
                }
            }
        } catch (e: Exception) {
            Log.w("OverlayService", "AssetManifest読込失敗: $e")
        }

        // パーセントエンコードパス
        try {
            val encoded = android.net.Uri.encode(assetPath, "/")
            candidates.add("flutter_assets/$encoded")
        } catch (_: Exception) {}

        // 生パス
        candidates.add("flutter_assets/$assetPath")

        Log.d("OverlayService", "ボイス候補: $candidates")

        try { voicePlayer?.release() } catch (_: Exception) {}
        voicePlayer = null

        // openFd が圧縮アセットで使えないため InputStream → 一時ファイル経由で再生
        val cacheDir = File(cacheDir, "overlay_voice_cache").also { it.mkdirs() }

        for (path in candidates) {
            try {
                val tmpFile = File(cacheDir, path.substringAfterLast("/"))
                assets.open(path).use { input ->
                    tmpFile.outputStream().use { output -> input.copyTo(output) }
                }
                val player = MediaPlayer()
                player.setDataSource(tmpFile.absolutePath)
                player.setOnCompletionListener { it.release(); voicePlayer = null }
                player.prepare()
                player.start()
                voicePlayer = player
                Log.d("OverlayService", "ボイス再生成功: $path")
                break
            } catch (e: Exception) {
                Log.w("OverlayService", "ボイス再生失敗($path): $e")
            }
        }
    }

    // ─────────────────────────────────────────────
    // companion object: クラス全体で共有する定数・変数
    // ─────────────────────────────────────────────
    companion object {
        const val ACTION_SHOW_OVERLAY = "SHOW_OVERLAY"     // オーバーレイ表示アクション名
        const val ACTION_REMOVE_OVERLAY = "REMOVE_OVERLAY" // オーバーレイ削除アクション名
        private const val OVERLAY_DEBOUNCE_MS = 1_500L     // まとめる待機時間: 1.5秒
        private const val OVERLAY_VISIBLE_COOLDOWN_MS = 5_000L // 連続表示防止: 5秒
        private const val FOREGROUND_NOTIF_ID = 2001       // フォアグラウンド通知のID
        private var isOverlayVisible: Boolean = false      // 現在オーバーレイが表示中か
        private var lastOverlayAt: Long = 0L               // 最後にオーバーレイを表示した時刻
    }

    // 警告1件分のデータクラス
    private data class OverlayItem(
        val appName: String,
        val currentUsageMillis: Long,
        val limitMinutes: Int,
        val characterId: String,
        val message: String?,
        val secondaryAction: String?,
        val primaryAction: String?
    )
}
