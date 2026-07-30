// ============================================================
// app_notifiers.dart
// 【役割】アプリ全体で共有する「状態変化の通知」を管理するファイル
//
// Flutter では画面(Widget)が別のところで起きた変更を知るために
// ValueNotifier という仕組みを使う。
//
// このファイルでは「キャラクターの立ち絵サイズや位置が変わった」
// ことをアプリ全体に知らせるための通知器を定義している。
// ============================================================

import 'package:flutter/foundation.dart';

// ─────────────────────────────────────────────
// characterAdjustmentsRevision
// キャラクターの立ち絵サイズ・位置などの「見た目設定」が
// 変更された回数を保持する通知器。
//
// 画面側はこの値を watch(監視)して、値が変わったら
// SharedPreferences から設定を再読み込みすればよい。
//
// 初期値は 0（起動直後は変更なし）。
// ─────────────────────────────────────────────
final ValueNotifier<int> characterAdjustmentsRevision = ValueNotifier<int>(0);

// ─────────────────────────────────────────────
// bumpCharacterAdjustmentsRevision()
// キャラクター設定が変わったときに呼ぶ関数。
// revision の値を 1 増やすことで、監視している画面に
// 「設定が変わったよ」と自動で知らせる。
//
// 呼び出し例:
//   bumpCharacterAdjustmentsRevision(); // 設定保存後に呼ぶ
// ─────────────────────────────────────────────
void bumpCharacterAdjustmentsRevision() {
  characterAdjustmentsRevision.value++;
}
