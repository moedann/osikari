// ============================================================
// BootReceiver.kt
// 【役割】端末の再起動を検知して、監視サービスを自動で再起動する
//
// 【なぜ必要か】
//   Android はアプリを閉じると、バックグラウンドサービスも止まることがある。
//   特に端末を再起動すると、実行中だったサービスはすべて停止する。
//   このクラスは「端末が起動完了した」というイベントを受け取り、
//   UsageMonitorForegroundService（使用時間監視サービス）を再起動する。
//
// 【AndroidManifest.xml での設定】
//   <uses-permission android:name="android.permission.RECEIVE_BOOT_COMPLETED" />
//   <receiver android:name=".BootReceiver" ...>
//     <intent-filter>
//       <action android:name="android.intent.action.BOOT_COMPLETED" />
//     </intent-filter>
//   </receiver>
// ============================================================

package com.hien.osikari

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log

// BroadcastReceiver = Android のブロードキャスト（一斉通知）を受け取るクラス
class BootReceiver : BroadcastReceiver() {

    // onReceive: システムからブロードキャストが届いた時に呼ばれる
    override fun onReceive(context: Context, intent: Intent) {
        // BOOT_COMPLETED 以外のブロードキャストは無視する
        if (intent.action != Intent.ACTION_BOOT_COMPLETED) return
        Log.d("BootReceiver", "端末再起動を検出。フォアグラウンドサービスを再起動します")

        // SharedPreferences からサービスが前回動いていたか確認する
        // SharedPreferences = アプリの設定を保存する小さなデータベース
        val prefs = context.getSharedPreferences("app_preferences", Context.MODE_PRIVATE)
        val wasRunning = prefs.getBoolean("foreground_service_running", false)

        // 前回サービスが起動していなかった場合は再起動しない
        if (!wasRunning) {
            Log.d("BootReceiver", "前回サービスが起動していなかったためスキップ")
            return
        }

        // UsageMonitorForegroundService を起動する Intent を作成
        val serviceIntent = Intent(context, UsageMonitorForegroundService::class.java)

        // Android 8.0(API 26)以上ではフォアグラウンドサービスとして起動が必要
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            context.startForegroundService(serviceIntent)
        } else {
            context.startService(serviceIntent)
        }
        Log.d("BootReceiver", "フォアグラウンドサービス再起動完了")
    }
}
