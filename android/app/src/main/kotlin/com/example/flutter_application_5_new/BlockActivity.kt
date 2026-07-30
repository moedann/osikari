// ============================================================
// BlockActivity.kt
// 【役割】使用制限を超えたときに全画面で警告を表示する画面
//
// 【動作の流れ】
//   1. UsageMonitorForegroundService が使用時間の超過を検知
//   2. この BlockActivity を Intent で起動する
//   3. 全画面で「利用時間オーバー」の警告とキャラクター画像を表示
//   4. ユーザーが「アプリを開く」→ MainActivity へ戻る
//      ユーザーが「閉じる」→ この画面を閉じる
//
// 【特徴】
//   - ロック画面の上にも表示できる
//   - スリープ状態でも画面をオンにして表示する
// ============================================================

package com.hien.osikari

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

        // ロック画面の上に表示 / 画面をオンにする / 画面を消さない フラグを設定
        window.addFlags(
            WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or   // ロック画面の上に表示
            WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON or      // 画面をオン
            WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON         // 画面をオフにしない
        )

        // レイアウトファイル (res/layout/activity_block.xml) を表示
        setContentView(R.layout.activity_block)

        // Intent から渡された情報を取得する
        val appName = intent.getStringExtra("appName") ?: "アプリ"   // 超過したアプリ名
        val usageText = intent.getStringExtra("usageText") ?: ""       // 使用時間テキスト
        val characterId = resolveCharacterId()                          // 表示するキャラクターID

        // レイアウト内の View(部品)を取得する
        val title = findViewById<TextView>(R.id.blockTitle)             // タイトルテキスト
        val body = findViewById<TextView>(R.id.blockBody)               // 本文テキスト
        val btnOpen = findViewById<Button>(R.id.btnOpenApp)             // 「アプリを開く」ボタン
        val btnClose = findViewById<Button>(R.id.btnClose)              // 「閉じる」ボタン
        val characterImage = findViewById<ImageView>(R.id.characterImage) // キャラクター画像

        // キャラクター画像を読み込んで表示する
        loadCharacterImage(characterId, characterImage)

        // 警告メッセージを設定する
        title.text = "利用時間オーバー"
        body.text = "$appName の利用時間が上限を超えました\n$usageText"

        // 「アプリを開く」ボタン：MainActivity へ戻る
        btnOpen.setOnClickListener {
            val i = Intent(this, MainActivity::class.java).apply {
                // 既存の MainActivity を使い回す（新しく作らない）フラグ
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_CLEAR_TOP or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP
                // MainActivity に情報を渡す
                putExtra("from_notification", true)
                putExtra("appKey", intent.getStringExtra("appKey") ?: "")
                putExtra("appName", appName)
                putExtra("currentUsageMillis", intent.getLongExtra("currentUsageMillis", 0L))
                putExtra("limitMinutes", intent.getIntExtra("limitMinutes", 0))
                putExtra("characterId", characterId)
            }
            startActivity(i)
            finish() // この画面を閉じる
        }

        // 「閉じる」ボタン：この画面だけ閉じる
        btnClose.setOnClickListener {
            finish()
        }
    }

    // ─────────────────────────────────────────────
    // resolveCharacterId()
    // 表示するキャラクターIDを決定する。
    // 優先順位: Intent → FlutterSharedPreferences → デフォルト("default")
    // ─────────────────────────────────────────────
    private fun resolveCharacterId(): String {
        // Intent から直接 characterId が渡されている場合はそれを使う
        val intentId = intent.getStringExtra("characterId")
        if (!intentId.isNullOrEmpty() && intentId != "default") return intentId

        // SharedPreferences（Flutter 側と Android 側の両方）から読み込む
        val prefsNames = listOf("FlutterSharedPreferences", "usage_prefs")
        for (name in prefsNames) {
            try {
                val p = getSharedPreferences(name, MODE_PRIVATE)
                // Flutter の SharedPreferences は "flutter." というプレフィックスがつく
                val v1 = p.getString("flutter.selected_character", null)
                val v2 = p.getString("selected_character", null)
                val v = if (!v1.isNullOrEmpty()) v1 else v2
                if (!v.isNullOrEmpty()) return v
            } catch (e: Exception) {
                Log.w("BlockActivity", "failed to read prefs $name: $e")
            }
        }
        return "default" // どこにも保存されていなければデフォルト
    }

    // ─────────────────────────────────────────────
    // assetPathForCharacterId()
    // キャラクターIDから画像ファイルのパスを返す。
    // 該当しない場合は null を返す。
    // ─────────────────────────────────────────────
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

    // ─────────────────────────────────────────────
    // loadCharacterImage()
    // Flutter の assets フォルダからキャラクター画像を読み込んで ImageView に表示する。
    // 読み込みに失敗した場合は画像を非表示にする。
    // ─────────────────────────────────────────────
    private fun loadCharacterImage(characterId: String, imageView: ImageView?) {
        if (imageView == null) return
        val assetPath = assetPathForCharacterId(characterId)
        if (assetPath == null) {
            imageView.visibility = View.GONE // 画像なし → 非表示
            return
        }
        try {
            // Flutter の assets は "flutter_assets/" フォルダに入っている
            assets.open("flutter_assets/$assetPath").use { stream ->
                val bmp = BitmapFactory.decodeStream(stream)
                if (bmp != null) {
                    imageView.setImageBitmap(bmp)
                    imageView.visibility = View.VISIBLE // 表示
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
