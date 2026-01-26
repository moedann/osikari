package com.example.flutter_application_5_new

import android.app.Service
import android.content.Context
import android.content.Intent
import android.graphics.PixelFormat
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.util.Log
import android.view.Gravity
import android.view.LayoutInflater
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.ImageView
import android.widget.TextView
import java.util.LinkedHashSet

class OverlayService : Service() {
    private var windowManager: WindowManager? = null
    private var overlayView: View? = null
    private val handler = Handler(Looper.getMainLooper())
    private var debounceRunnable: Runnable? = null
    private val pendingOverlays = mutableListOf<OverlayItem>()

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_SHOW_OVERLAY -> {
                val appName = intent.getStringExtra("appName") ?: "App"
                val currentUsageMillis = intent.getLongExtra("currentUsageMillis", 0L)
                val limitMinutes = intent.getIntExtra("limitMinutes", 60)
                val characterId = intent.getStringExtra("characterId") ?: "default"
                enqueueOverlay(appName, currentUsageMillis, limitMinutes, characterId)
            }
            ACTION_REMOVE_OVERLAY -> {
                removeOverlay()
                stopSelf()
            }
        }
        return START_NOT_STICKY
    }

    private fun enqueueOverlay(appName: String, currentUsageMillis: Long, limitMinutes: Int, characterId: String) {
        pendingOverlays.add(OverlayItem(appName, currentUsageMillis, limitMinutes, characterId))
        debounceRunnable?.let { handler.removeCallbacks(it) }
        debounceRunnable = Runnable { flushOverlayQueue() }
        handler.postDelayed(debounceRunnable!!, OVERLAY_DEBOUNCE_MS)
    }

    private fun flushOverlayQueue() {
        if (pendingOverlays.isEmpty()) return

        val now = System.currentTimeMillis()
        if (isOverlayVisible && (now - lastOverlayAt) < OVERLAY_VISIBLE_COOLDOWN_MS) {
            Log.d("OverlayService", "Skip flush: overlay already visible or within debounce window")
            pendingOverlays.clear()
            return
        }

        val items = pendingOverlays.toList()
        pendingOverlays.clear()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            if (!android.provider.Settings.canDrawOverlays(this)) {
                Log.e("OverlayService", "Overlay permission not granted")
                stopSelf()
                return
            }
        }

        windowManager = getSystemService(Context.WINDOW_SERVICE) as WindowManager

        val inflater = getSystemService(Context.LAYOUT_INFLATER_SERVICE) as LayoutInflater
        overlayView = inflater.inflate(R.layout.overlay_warning, null)

        val params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.MATCH_PARENT,
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
            } else {
                WindowManager.LayoutParams.TYPE_PHONE
            },
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                    WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
                    WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.TRANSLUCENT
        )
        params.gravity = Gravity.CENTER

        val nameSet = LinkedHashSet<String>()
        for (item in items) {
            val resolved = resolveCustomAppDisplayName(item.appName)
            if (resolved.isNotEmpty()) nameSet.add(resolved)
            if (nameSet.size >= 3) break
        }
        val names = nameSet.toList()

        val warningMessage = when (names.size) {
            0 -> "アプリ\n使い過ぎです"
            1 -> "${names[0]}\n使い過ぎです"
            2 -> "${names[0]}と\n${names[1]}が\n時間をこえたよ"
            else -> {
                val main = names.take(2).joinToString(separator = "と\n")
                val extra = " 他${items.size - names.size}件"
                "$main$extra\nが時間をこえたよ"
            }
        }

        val primary = items.first()
        setupOverlayContent(
            overlayView!!,
            warningMessage,
            primary.currentUsageMillis,
            primary.limitMinutes,
            primary.characterId
        )

        try {
            windowManager?.addView(overlayView, params)
            isOverlayVisible = true
            lastOverlayAt = System.currentTimeMillis()
            Log.d("OverlayService", "Overlay shown: $warningMessage")
        } catch (e: Exception) {
            Log.e("OverlayService", "Overlay error: $e")
            stopSelf()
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
            
            // Try StringSet first (safely)
            var customAppsSet: Set<String>? = null
            try {
                customAppsSet = prefs.getStringSet("flutter.custom_apps", null)
                    ?: prefs.getStringSet("custom_apps", null)
            } catch (e: Exception) {
                Log.w("OverlayService", "getStringSet failed: ${e.message}")
            }
            
            if (!customAppsSet.isNullOrEmpty()) {
                for (jsonStr in customAppsSet) {
                    val jsonObj = org.json.JSONObject(jsonStr)
                    val id = jsonObj.optString("id", null)
                    val name = jsonObj.optString("name", null)
                    if ((id == appKeyOrName || name == appKeyOrName) && !name.isNullOrEmpty()) {
                        return name
                    }
                }
            } else {
                // Fallback: Try String format
                var rawValue: String? = null
                try {
                    rawValue = prefs.getString("flutter.custom_apps", null)
                        ?: prefs.getString("custom_apps", null)
                } catch (e: Exception) {
                    Log.w("OverlayService", "getString failed: ${e.message}")
                }

                if (!rawValue.isNullOrEmpty()) {
                    val jsonArrayString = if (rawValue.contains("!")) rawValue.substringAfter("!") else rawValue
                    val jsonArray = org.json.JSONArray(jsonArrayString)
                    for (i in 0 until jsonArray.length()) {
                        val jsonObj = org.json.JSONObject(jsonArray.getString(i))
                        val id = jsonObj.optString("id", null)
                        val name = jsonObj.optString("name", null)
                        if ((id == appKeyOrName || name == appKeyOrName) && !name.isNullOrEmpty()) {
                            return name
                        }
                    }
                }
            }
            appKeyOrName
        } catch (e: Exception) {
            Log.w("OverlayService", "Resolve name error: ${e.message}")
            appKeyOrName
        }
    }

    private fun setupOverlayContent(view: View, warningMessage: String, currentUsageMillis: Long, limitMinutes: Int, characterId: String) {
        val messageText = view.findViewById<TextView>(R.id.warning_message)
        val characterImage = view.findViewById<ImageView>(R.id.character_image)
        val closeButton = view.findViewById<Button>(R.id.close_button)
        val openAppButton = view.findViewById<Button>(R.id.open_app_button)

        messageText?.text = warningMessage

        val cid = characterId.lowercase()
        val imageResId = when {
            cid.contains("飛燕") || cid.contains("hien") -> R.drawable.hien
            cid.contains("琴野") || cid.contains("kotonoha") || cid.contains("胡兎") || cid.contains("koto") -> R.drawable.kotonoha_koto
            cid.contains("秘書") || cid.contains("hisyo") || cid.contains("hisho") -> R.drawable.hisyo
            cid.contains("星響") || cid.contains("hibiki") -> R.drawable.hibiki
            else -> null
        }

        if (imageResId != null) {
            characterImage?.setImageResource(imageResId)
        } else {
            characterImage?.setImageResource(android.R.drawable.ic_menu_gallery)
        }

        closeButton?.setOnClickListener {
            removeOverlay()
            stopSelf()
        }

        openAppButton?.setOnClickListener {
            removeOverlay()
            val intent = Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            startActivity(intent)
            stopSelf()
        }
    }

    private fun removeOverlay() {
        try {
            if (overlayView != null && windowManager != null) {
                windowManager?.removeView(overlayView)
                overlayView = null
            }
        } catch (e: Exception) {
            Log.e("OverlayService", "Overlay remove error: $e")
        } finally {
            isOverlayVisible = false
            lastOverlayAt = System.currentTimeMillis()
        }
    }

    override fun onDestroy() {
        super.onDestroy()
        removeOverlay()
    }

    companion object {
        const val ACTION_SHOW_OVERLAY = "SHOW_OVERLAY"
        const val ACTION_REMOVE_OVERLAY = "REMOVE_OVERLAY"
        private const val OVERLAY_DEBOUNCE_MS = 1_500L
        private const val OVERLAY_VISIBLE_COOLDOWN_MS = 5_000L
        private var isOverlayVisible: Boolean = false
        private var lastOverlayAt: Long = 0L
    }

    private data class OverlayItem(
        val appName: String,
        val currentUsageMillis: Long,
        val limitMinutes: Int,
        val characterId: String
    )
}