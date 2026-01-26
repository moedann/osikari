package com.example.flutter_application_5_new

import android.app.Activity
import android.content.Intent
import android.graphics.BitmapFactory
import android.os.Bundle
import android.util.Log
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.ImageView
import android.widget.TextView

class BlockActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Keep screen on and show over lock screen
        window.addFlags(
            WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
            WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON or
            WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
        )
        setContentView(R.layout.activity_block)

        val appName = intent.getStringExtra("appName") ?: "アプリ"
        val usageText = intent.getStringExtra("usageText") ?: ""
        val characterId = resolveCharacterId()

        val title = findViewById<TextView>(R.id.blockTitle)
        val body = findViewById<TextView>(R.id.blockBody)
        val btnOpen = findViewById<Button>(R.id.btnOpenApp)
        val btnClose = findViewById<Button>(R.id.btnClose)
        val characterImage = findViewById<ImageView>(R.id.characterImage)

        loadCharacterImage(characterId, characterImage)

        title.text = "利用時間オーバー"
        body.text = "$appName の利用時間が上限を超えました\n$usageText"

        btnOpen.setOnClickListener {
            val i = Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
                putExtra("from_notification", true)
                putExtra("appKey", intent.getStringExtra("appKey") ?: "")
                putExtra("appName", appName)
                putExtra("currentUsageMillis", intent.getLongExtra("currentUsageMillis", 0L))
                putExtra("limitMinutes", intent.getIntExtra("limitMinutes", 0))
                putExtra("characterId", characterId)
            }
            startActivity(i)
            finish()
        }

        btnClose.setOnClickListener {
            finish()
        }
    }

    private fun resolveCharacterId(): String {
        val intentId = intent.getStringExtra("characterId")
        if (!intentId.isNullOrEmpty() && intentId != "default") return intentId

        val prefsNames = listOf("FlutterSharedPreferences", "usage_prefs")
        for (name in prefsNames) {
            try {
                val p = getSharedPreferences(name, MODE_PRIVATE)
                val v1 = p.getString("flutter.selected_character", null)
                val v2 = p.getString("selected_character", null)
                val v = if (!v1.isNullOrEmpty()) v1 else v2
                if (!v.isNullOrEmpty()) return v
            } catch (e: Exception) {
                Log.w("BlockActivity", "failed to read prefs $name: $e")
            }
        }
        return "default"
    }

    private fun assetPathForCharacterId(id: String): String? {
        if (id.isEmpty() || id == "default") return null
        val lower = id.lowercase()
        if (lower.contains("夜雲") || lower.contains("yorugumo") || lower.contains("sora")) {
            return "assets/images/characters/yorugumo_sora.png"
        }
        if (lower.contains("琴野") || lower.contains("kotonoha") || lower.contains("胡兎")) {
            return "assets/images/characters/kotonoha_koto.png"
        }
        if (id.contains("秘書") || lower.contains("hisyo") || lower.contains("hisho")) {
            return "assets/images/characters/hisyo.png"
        }
        if (id == "飛燕" || lower.contains("飛燕") || lower.contains("hien")) {
            return "assets/images/characters/hien.png"
        }
        return null
    }

    private fun loadCharacterImage(characterId: String, imageView: ImageView?) {
        if (imageView == null) return
        val assetPath = assetPathForCharacterId(characterId)
        if (assetPath == null) {
            imageView.visibility = View.GONE
            return
        }
        try {
            assets.open("flutter_assets/$assetPath").use { stream ->
                val bmp = BitmapFactory.decodeStream(stream)
                if (bmp != null) {
                    imageView.setImageBitmap(bmp)
                    imageView.visibility = View.VISIBLE
                } else {
                    imageView.visibility = View.GONE
                }
            }
        } catch (e: Exception) {
            Log.w("BlockActivity", "Failed to load character asset: $assetPath for $characterId : $e")
            imageView.visibility = View.GONE
        }
    }
}
