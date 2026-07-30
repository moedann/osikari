// ============================================================
// EventBridge.kt
// 【役割】Kotlin(Android)側 → Flutter(Dart)側へイベントを
//         リアルタイムで送るための橋渡しオブジェクト
//
// 【仕組み】
//   Flutter の EventChannel を使ってデータを送信する。
//   EventChannel.EventSink を eventSink 変数に保持し、
//   emit() を呼ぶことで Dart 側の Stream にデータが流れる。
//
// 【使い方】
//   EventBridge.emit(mapOf("appKey" to "youtube", "usageMs" to 3600000))
//   → Dart 側の usageEventsStream に上記 Map が届く
//
// 【注意】
//   @Volatile をつけることで、複数スレッドから同時アクセスされても
//   最新の値が正しく見えるようにしている。
// ============================================================

package com.hien.osikari

import io.flutter.plugin.common.EventChannel
import android.util.Log

// シングルトン(object)として定義 → アプリ全体で1つだけ存在する
object EventBridge {

    // Flutter 側の EventChannel と繋がるための「送信口」
    // null のときは Flutter がまだ準備できていない状態
    @Volatile
    var eventSink: EventChannel.EventSink? = null

    // Flutter 側へデータを送信する関数
    // event には Map や String など任意のオブジェクトを渡せる
    fun emit(event: Any) {
        try {
            // eventSink が null でなければ Flutter 側に送信する
            eventSink?.success(event)
        } catch (e: Exception) {
            // 送信に失敗してもアプリがクラッシュしないようにエラーをログに記録
            Log.w("EventBridge", "emit failed: $e")
        }
    }
}
