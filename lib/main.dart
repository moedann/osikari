// ============================================================
// main.dart
// 【役割】アプリの起動処理・グローバル関数・主要画面の定義を担う。
//
// 【このファイルの構成】（約1650行 + partファイル）
//   ① インポートとSharedPreferencesキー定数
//   ② 7日チャレンジ設定（モデルは models/cycle_config.dart）
//   ③ 通知関連の関数
//      - initNotifications()      : 通知チャンネルの初期化
//      - showNotification()       : 通知を1件送信
//      - showOverLimitNotification(): 制限超過通知（重複防止付き）
//   ④ キャラクター・好感度管理の関数
//      - loadSelectedCharacterId(): 選択中キャラIDを読む
//      - loadAffection()          : 好感度を読む
//      - changeAffection()        : 好感度を変更する
//      - changeAffectionForAllCharacters(): 全キャラに好感度を加算
//   ⑤ ログインボーナス管理
//      - claimLoginBonusIfAvailable(): 毎日ログインボーナスを付与
//   ⑥ 1日リセット時刻管理
//      - loadDayResetMinutes()    : リセット時刻（分）を読む
//      - saveDayResetMinutes()    : リセット時刻を保存する
//   ⑦ 週次好感度評価
//      - _runDailyAffectionEvaluationIfNeeded(): 毎日の評価
//   ⑧ 通知スケジュール
//      - scheduleBoundaryNotification(): リセット時刻に通知をスケジュール
//   ⑨ main() / MyApp / RootScreen
//      - main()       : アプリのエントリーポイント
//      - MyApp        : MaterialApp を設定する
//      - RootScreen   : タブナビゲーション付きのルート画面
//      - DailyResultPage: ホームタブのリザルト表示画面
//
// 【重要な設計方針】
//   - SharedPreferences のキーは先頭に "k" をつけた定数で管理
//   - Flutter と Kotlin の通信は MethodChannel / EventChannel を使用
//   - 警告オーバーレイは集約バッファで1.5秒デバウンス後に表示
// ============================================================

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui';
import 'package:awesome_notifications/awesome_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'pages/settings_page.dart';
import 'pages/time_settings_page.dart';
import 'pages/youtube_warning_page.dart';
import 'pages/result_story_page.dart';
import 'pages/mission_page.dart';
import 'pages/tutorial_page.dart';
import 'settings_detail_page.dart';
import 'app_notifiers.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:audioplayers/audioplayers.dart';
import 'characters/hisyo1_voice_data.dart';
import 'characters/hien_voice_data.dart';
import 'models/cycle_config.dart';
import 'models/daily_usage.dart';
import 'theme/app_colors.dart';
import 'pages/auth_gate.dart';

export 'models/cycle_config.dart';
export 'models/daily_usage.dart';
export 'widgets/app_limit_card.dart';
export 'pages/weekly_stats_page.dart';

part 'pages/daily_result_page.dart';
part 'pages/daily_home_redesign.dart';
part 'pages/root_screen.dart';
part 'pages/main_tabs.dart';
part 'pages/startup_splash.dart';
part 'pages/conversation_page.dart';
part 'services/notification_delivery.dart';
part 'services/notification_scheduling.dart';
part 'services/character_affection.dart';
part 'services/usage_data.dart';

// ═══════════════════════════════════════════════
// セクション①: 共通テーマ
// カラーパレットは theme/app_colors.dart で管理する。
// ═══════════════════════════════════════════════

// ═══════════════════════════════════════════════
// セクション②: 通知ID定数
// AwesomeNotifications で通知を管理するためのID番号
// ═══════════════════════════════════════════════
const int kDailyResultNotificationId = 9001; // 毎日のリザルト通知
const int kDailyBoundaryNotificationId = 9002; // リセット時刻に送る境界通知

// ═══════════════════════════════════════════════
// セクション③: 好感度の定数
// ═══════════════════════════════════════════════
const int kAffectionMin = 0; // 好感度の最小値
const int kAffectionMax = 100; // 好感度の最大値
const int kAffectionDefault = 50; // 好感度の初期値（週次リセット後も50）

// ═══════════════════════════════════════════════
// セクション④: デフォルトのリセット時刻
// ═══════════════════════════════════════════════
const int kDefaultDayResetHour = 0; // デフォルト: 午前0時
const int kDefaultDayResetMinutes = 0; // デフォルト: 0分

const bool kShowInitialOverLimitSubtitleOnLaunch = false;

// ═══════════════════════════════════════════════
// セクション⑤: SharedPreferences のキー定数
// データを保存・読み込みするときのキー文字列。
// 変更すると過去のデータが読めなくなるので注意。
// ═══════════════════════════════════════════════
const String kDayResetHourKey = 'day_reset_hour'; // 旧: リセット時（時間）
const String kDayResetMinutesKey = 'day_reset_minutes'; // 新: リセット時刻（分）
const String kTotalScreenLimitKey = 'total_screen_limit_minutes'; // スマホ全体の制限（分）
const String kTotalScreenAppKey = 'total_screen'; // 全体制限の appKey
// 使用時間調整用スナップショットキー（日付変更時の補正に使用）
const String kUsageAdjustLastNativeDateKey = 'usage_adjust_last_native_date';
const String kUsageAdjustLastRawSnapshotKey = 'usage_adjust_last_raw_snapshot';
const String kUsageAdjustCarryNativeDateKey = 'usage_adjust_carry_native_date';
const String kUsageAdjustCarrySnapshotKey = 'usage_adjust_carry_snapshot';
// 通知の連続送信を防ぐ閾値: 30分以上使用時間が増えたら次の通知を許可
const int kNotifyUsageThresholdMs =
    30 * 60 * 1000; // 30 minutes gap required between notifications

// ═══════════════════════════════════════════════
// セクション⑥: 好感度の週次リセット・日次評価 用キー
// 好感度は月曜日にリセット、毎日の評価で加算される
// ═══════════════════════════════════════════════
const String kAffectionWeeklyResetMondayKey =
    'affection_weekly_reset_monday'; // 最後にリセットした月曜日
const String kAffectionCycleResetStartKey =
    'affection_cycle_reset_start'; // 好感度をリセット済みの7日間チャレンジ開始日時
const String kAffectionWeeklyStreakCountKey =
    'affection_weekly_streak_count'; // 今週の連続達成日数
const String kAffectionWeeklyStreakWeekKey =
    'affection_weekly_streak_week_monday'; // ストリークを記録した週
const String kAffectionDailyEvalLastTodayKey =
    'affection_daily_eval_last_today'; // 最後に評価した論理日付
const String kAffectionLastDailyEvalDayKey =
    'affection_last_daily_eval_day'; // 最後に評価した日
const String kAffectionLastDailyPointsKey =
    'affection_last_daily_points'; // 最後の日次加算ポイント

// ═══════════════════════════════════════════════
// セクション⑦: 7日チャレンジ（サイクル測定）の設定キー
// ═══════════════════════════════════════════════
const String kCycleStartDateKey = 'cycle_v1_start_date'; // サイクル開始日
const String kCycleAppsJsonKey = 'cycle_v1_apps_json'; // 対象アプリのJSON
const String kCycleTotalLimitMinutesKey =
    'cycle_v1_total_limit_minutes'; // 合計制限時間

// アプリに登場するキャラクターIDの一覧（追加時はここに加える）
const List<String> kKnownCharacterIds = <String>[
  '星響',
  '飛燕',
  '秘書ちゃん',
  '天野 ゆら',
  '秘書１',
];

// ═══════════════════════════════════════════════
// グローバルキー: アプリのどこからでもナビゲーションや
// 特定の Widget にアクセスするための「名前札」
// ═══════════════════════════════════════════════
// 通知タップ → 画面遷移のために必要（Navigator は context なしでは使えないため）
final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
// RootScreen（タブナビ画面）の State にアクセスするためのキー
final GlobalKey rootScreenKey = GlobalKey();
// DailyResultPage の State に外部からアクセスするためのキー
final GlobalKey<_DailyResultPageState> _dailyResultPageKey =
    GlobalKey<_DailyResultPageState>();

// ═══════════════════════════════════════════════
// 警告オーバーレイの重複表示防止フラグ
// ═══════════════════════════════════════════════
bool _isWarningOverlayVisible = false; // 現在オーバーレイが表示中か
DateTime? _lastWarningOverlayAt; // 最後にオーバーレイを表示した時刻
const Duration kWarningOverlayDebounce = Duration(seconds: 5); // 5秒間は再表示しない
const Duration kTotalLimitCheckInterval = Duration(seconds: 30); // 全体制限チェック間隔
DateTime? _lastTotalLimitCheckAt; // 最後に全体制限をチェックした時刻

// ═══════════════════════════════════════════════
// セクション⑧: 通知関連の関数
// AwesomeNotifications プラグインを使って通知を管理する。
// ═══════════════════════════════════════════════

// 通知システムを初期化する。main() から呼ばれる。
// チャンネル = 通知の種類（Android 8.0以上は必須）

// ═══════════════════════════════════════════════
// セクション⑩: コイン・ログインボーナス 用キー
// ログインボーナス = 毎日アプリを開くともらえる好感度ボーナス
// ═══════════════════════════════════════════════
const String kCoinsBalanceKey = 'coins_balance'; // コインの残高
const String kLoginBonusLastClaimedDayKey =
    'login_bonus_last_claimed_day'; // 最後にボーナスを受け取った日
const String kLoginBonusStreakKey = 'login_bonus_streak'; // 連続ログイン日数
const String kLoginBonusRewardsKey = 'login_bonus_rewards'; // ボーナス報酬テーブル（JSON）
const String kLoginBonusClaimedDatesKey =
    'login_bonus_claimed_dates'; // 受け取った日付の履歴

// デフォルトのログインボーナス報酬テーブル（7日分、各日 +1）。
List<int> _defaultLoginBonusRewards() => <int>[1, 1, 1, 1, 1, 1, 1];

// コインの残高を読み込む（現在は使用機能が限定的）。
Future<int> loadCoinsBalance() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(kCoinsBalanceKey) ?? 0;
  } catch (e) {
    debugPrint('loadCoinsBalance error: $e');
    return 0;
  }
}

// コインを delta 分増減させる（0未満にはならない）。戻り値は変化後の残高。
Future<int> addCoins(int delta) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final current = prefs.getInt(kCoinsBalanceKey) ?? 0;
    final next = max(0, current + delta);
    await prefs.setInt(kCoinsBalanceKey, next);
    return next;
  } catch (e) {
    debugPrint('addCoins error: $e');
    return 0;
  }
}

// "YYYY-MM-DD" 形式の文字列を DateTime に変換する。
// SharedPreferences のキーから日付を復元する際に使用。
DateTime _parseDateKeyLocal(String key) {
  final parts = key.split('-');
  if (parts.length != 3) return DateTime.now();
  final y = int.tryParse(parts[0]) ?? DateTime.now().year;
  final m = int.tryParse(parts[1]) ?? DateTime.now().month;
  final d = int.tryParse(parts[2]) ?? DateTime.now().day;
  return DateTime(y, m, d);
}

int _loginBonusRewardForStreakDay(int streakDay, List<int> rewards) {
  // 仕様変更: ログインボーナスは常に「好感度 +1」
  return 1;
}

Future<List<int>> loadLoginBonusRewards() async {
  // 仕様変更: 報酬テーブルは参照しない（常に +1）
  return _defaultLoginBonusRewards();
}

Future<void> saveLoginBonusRewards(List<int> rewards) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final cleaned = rewards.where((value) => value > 0).toList();
    await prefs.setString(
      kLoginBonusRewardsKey,
      jsonEncode(cleaned.isEmpty ? _defaultLoginBonusRewards() : cleaned),
    );
  } catch (e) {
    debugPrint('saveLoginBonusRewards error: $e');
  }
}

Future<List<String>> loadLoginBonusClaimedDates() async {
  try {
    final user = FirebaseAuth.instance.currentUser;
    if (user != null) {
      final snapshot = await _loginBonusDocument(user.uid).get();
      final dates = snapshot.data()?['claimedDates'];
      if (dates is List) {
        return dates.whereType<String>().toList();
      }
    }
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(kLoginBonusClaimedDatesKey) ?? <String>[];
  } catch (e) {
    debugPrint('loadLoginBonusClaimedDates error: $e');
    return <String>[];
  }
}

DocumentReference<Map<String, dynamic>> _loginBonusDocument(String uid) {
  return FirebaseFirestore.instance
      .collection('users')
      .doc(uid)
      .collection('gameState')
      .doc('loginBonus');
}

Future<({String? lastClaimedDay, int streak, List<String> claimedDates})>
_loadLoginBonusState() async {
  final user = FirebaseAuth.instance.currentUser;
  if (user != null) {
    final snapshot = await _loginBonusDocument(user.uid).get();
    final data = snapshot.data();
    if (data != null) {
      return (
        lastClaimedDay: data['lastClaimedDay'] as String?,
        streak: (data['streak'] as num?)?.toInt() ?? 0,
        claimedDates:
            (data['claimedDates'] as List?)?.whereType<String>().toList() ??
            <String>[],
      );
    }
  }

  // Firestoreへ移行する前の端末内データを初回状態として引き継ぐ。
  final prefs = await SharedPreferences.getInstance();
  return (
    lastClaimedDay: prefs.getString(kLoginBonusLastClaimedDayKey),
    streak: prefs.getInt(kLoginBonusStreakKey) ?? 0,
    claimedDates: prefs.getStringList(kLoginBonusClaimedDatesKey) ?? <String>[],
  );
}

Future<int> loadLoginBonusStreak() async {
  try {
    return (await _loadLoginBonusState()).streak;
  } catch (e) {
    debugPrint('loadLoginBonusStreak error: $e');
    return 0;
  }
}

// ログインボーナスをまだ受け取っていない場合のプレビュー情報。
// null が返った場合は「今日はすでに受け取り済み」を意味する。
class LoginBonusPreview {
  final String todayKey; // 論理日付キー ("YYYY-MM-DD")
  final int nextStreak; // 受け取ると何連続目になるか
  final int rewardAffection; // 付与される好感度ポイント

  const LoginBonusPreview({
    required this.todayKey,
    required this.nextStreak,
    required this.rewardAffection,
  });
}

// ログインボーナス受け取り後の結果情報。
class LoginBonusClaimResult {
  final String todayKey; // 論理日付キー
  final int streak; // 受け取り後の連続日数
  final int rewardAffection; // 付与された好感度ポイント
  final int currentAffection; // 付与後の現在好感度

  const LoginBonusClaimResult({
    required this.todayKey,
    required this.streak,
    required this.rewardAffection,
    required this.currentAffection,
  });
}

// 今日のログインボーナス情報を読み込む。
// まだ受け取っていない場合のみ LoginBonusPreview を返す（受け取り済みなら null）。
Future<LoginBonusPreview?> loadLoginBonusPreview() async {
  try {
    if (FirebaseAuth.instance.currentUser == null) return null;
    final state = await _loadLoginBonusState();
    final todayKey = await _getLogicalTodayString();
    final lastKey = state.lastClaimedDay;

    if (lastKey == todayKey) {
      return null;
    }

    final currentStreak = state.streak;
    int nextStreak = 1;
    if (lastKey != null && lastKey.isNotEmpty) {
      final todayDate = _parseDateKeyLocal(todayKey);
      final lastDate = _parseDateKeyLocal(lastKey);
      final diffDays = todayDate.difference(lastDate).inDays;
      nextStreak = diffDays == 1 ? (currentStreak + 1) : 1;
    }

    final rewards = await loadLoginBonusRewards();
    final reward = _loginBonusRewardForStreakDay(nextStreak, rewards);
    return LoginBonusPreview(
      todayKey: todayKey,
      nextStreak: nextStreak,
      rewardAffection: reward,
    );
  } catch (e) {
    debugPrint('loadLoginBonusPreview error: $e');
    return null;
  }
}

// ログインボーナスを受け取る（まだ受け取っていない場合のみ実行）。
// 受け取り済みや取得失敗の場合は null を返す。
Future<LoginBonusClaimResult?> claimLoginBonusIfAvailable() async {
  try {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return null;

    final todayKey = await _getLogicalTodayString();
    final legacyState = await _loadLoginBonusState();
    final rewards = await loadLoginBonusRewards();
    final document = _loginBonusDocument(user.uid);

    final claim = await FirebaseFirestore.instance
        .runTransaction<({int streak, int reward})?>((transaction) async {
          final snapshot = await transaction.get(document);
          final data = snapshot.data();
          final lastKey =
              data?['lastClaimedDay'] as String? ?? legacyState.lastClaimedDay;
          if (lastKey == todayKey) return null;

          final currentStreak =
              (data?['streak'] as num?)?.toInt() ?? legacyState.streak;
          var nextStreak = 1;
          if (lastKey != null && lastKey.isNotEmpty) {
            final todayDate = _parseDateKeyLocal(todayKey);
            final lastDate = _parseDateKeyLocal(lastKey);
            nextStreak =
                todayDate.difference(lastDate).inDays == 1
                    ? currentStreak + 1
                    : 1;
          }

          final reward = _loginBonusRewardForStreakDay(nextStreak, rewards);
          final claimedDates =
              (data?['claimedDates'] as List?)?.whereType<String>().toList() ??
              List<String>.from(legacyState.claimedDates);
          if (!claimedDates.contains(todayKey)) claimedDates.add(todayKey);
          if (claimedDates.length > 365) {
            claimedDates.removeRange(0, claimedDates.length - 365);
          }

          transaction.set(document, {
            'lastClaimedDay': todayKey,
            'streak': nextStreak,
            'claimedDates': claimedDates,
            'updatedAt': FieldValue.serverTimestamp(),
          });
          return (streak: nextStreak, reward: reward);
        });

    // 別端末が先に受け取っていた場合はトランザクションが null を返す。
    if (claim == null) return null;

    final currentAffection = await changeAffectionForAllCharacters(
      claim.reward,
    );

    // 古い画面・デバッグ機能との互換用ローカルキャッシュ。
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(kLoginBonusLastClaimedDayKey, todayKey);
    await prefs.setInt(kLoginBonusStreakKey, claim.streak);

    return LoginBonusClaimResult(
      todayKey: todayKey,
      streak: claim.streak,
      rewardAffection: claim.reward,
      currentAffection: currentAffection,
    );
  } catch (e) {
    debugPrint('claimLoginBonusIfAvailable error: $e');
    return null;
  }
}

// ═══════════════════════════════════════════════
// セクション⑪: 論理日付・週リセット・日次評価
// 「論理日」 = ユーザーが設定したリセット時刻を起点とした1日
// ═══════════════════════════════════════════════

// デイリーリセット時刻を「時」単位で読み込む（loadDayResetMinutes の上位互換）。
Future<int> loadDayResetHour() async {
  final minutes = await loadDayResetMinutes();
  return (minutes ~/ 60).clamp(0, 23);
}

// デイリーリセット時刻を「時」単位で保存する（分換算してから保存）。
Future<void> saveDayResetHour(int hour) async {
  await saveDayResetMinutes(hour.clamp(0, 23) * 60);
}

// デイリーリセット時刻を「分」単位（0〜1439）で読み込む。
// 旧バージョンの「時」単位キーが残っている場合は自動マイグレーションする。
Future<int> loadDayResetMinutes() async {
  try {
    final prefs = await SharedPreferences.getInstance();

    final storedMinutes = prefs.getInt(kDayResetMinutesKey);
    if (storedMinutes != null) {
      return storedMinutes.clamp(0, 23 * 60 + 59);
    }

    // Backward-compat migration: old hour key -> minutes.
    final hour = prefs.getInt(kDayResetHourKey) ?? kDefaultDayResetHour;
    final migratedMinutes = (hour.clamp(0, 23)) * 60;
    await prefs.setInt(kDayResetMinutesKey, migratedMinutes);
    return migratedMinutes;
  } catch (e) {
    debugPrint('loadDayResetMinutes error: $e');
    return kDefaultDayResetMinutes;
  }
}

// デイリーリセット時刻を「分」単位で保存する。
// 旧バージョンとの互換性のため「時」キーも同時に更新する。
Future<void> saveDayResetMinutes(int minutes) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final clamped = minutes.clamp(0, 23 * 60 + 59);
    await prefs.setInt(kDayResetMinutesKey, clamped);
    // Keep legacy key updated for native/older readers.
    await prefs.setInt(kDayResetHourKey, (clamped ~/ 60).clamp(0, 23));
  } catch (e) {
    debugPrint('saveDayResetMinutes error: $e');
  }
}

// 現在の「論理今日」を "YYYY-MM-DD" 文字列で返す。
// リセット時刻より前の時間帯は前日扱いになる（例: リセット4時→3時台は前日）。
Future<String> _getLogicalTodayString() async {
  final now = DateTime.now();
  final resetMinutes = await loadDayResetMinutes();
  final boundary = DateTime(
    now.year,
    now.month,
    now.day,
    resetMinutes ~/ 60,
    resetMinutes % 60,
  );
  final logicalDay =
      now.isBefore(boundary) ? now.subtract(const Duration(days: 1)) : now;
  return _formatDateKey(logicalDay);
}

// その週の月曜日0時0分の DateTime を返す（週単位の処理で週境界を求める）。
DateTime _startOfWeekMonday(DateTime dt) {
  final date = DateTime(dt.year, dt.month, dt.day);
  final diff = date.weekday - DateTime.monday; // 0..6
  return date.subtract(Duration(days: diff));
}

// 週次リセットと日次評価をまとめて実行するエントリポイント。
// アプリ起動時・復帰時に呼び出す。
Future<void> runAffectionWeeklyResetAndDailyEvaluationIfNeeded() async {
  await _applyCycleAffectionResetIfNeeded();
  await _runDailyAffectionEvaluationIfNeeded();
}

// 新しい7日間チャレンジの開始時に好感度を kAffectionDefault にリセットする。
// 同じ開始日時が保存済みなら何もしない（1チャレンジにつき1回のみ実行）。
Future<void> _applyCycleAffectionResetIfNeeded() async {
  try {
    final cycle = await loadCycleConfig();
    if (cycle == null || cycle.isExpired) return;

    final prefs = await SharedPreferences.getInstance();
    final cycleStartKey = cycle.startDate.toIso8601String();

    final lastApplied = prefs.getString(kAffectionCycleResetStartKey);
    if (lastApplied == cycleStartKey) return;

    await setAffectionForAllCharacters(kAffectionDefault);
    await prefs.setString(kAffectionCycleResetStartKey, cycleStartKey);
    await prefs.setString(kAffectionWeeklyStreakWeekKey, cycleStartKey);
    await prefs.setInt(kAffectionWeeklyStreakCountKey, 0);
  } catch (e) {
    debugPrint('_applyCycleAffectionResetIfNeeded error: $e');
  }
}

// ネイティブ（Android Kotlin）から「前日の合計使用時間（ミリ秒）」を取得する。
// getWeeklyUsageHistory は [日曜, 月曜, ..., 今日] の順の配列を返すため、
// 末尾から2番目が「前日」に相当する。
Future<int?> _loadYesterdayTotalUsageMsFromNative() async {
  try {
    final dynamic raw = await platform.invokeMethod('getWeeklyUsageHistory');
    if (raw is! List) return null;
    final list =
        raw
            .map<int>(
              (e) =>
                  (e is int)
                      ? e
                      : (e is double
                          ? e.toInt()
                          : int.tryParse(e.toString()) ?? 0),
            )
            .toList();
    if (list.length < 2) return null;
    return list[list.length - 2];
  } catch (e) {
    debugPrint('_loadYesterdayTotalUsageMsFromNative error: $e');
    return null;
  }
}

// ネイティブから「前日のアプリ別使用時間」リストを取得する。
// 好感度の日次評価（上位3アプリが制限を守れたか）に使用する。
Future<List<Map<String, dynamic>>> _loadYesterdayTopAppsFromNative() async {
  try {
    final dynamic raw = await platform.invokeMethod('getWeeklyUsageSummary');
    if (raw is! Map) return const [];
    final map = Map<String, dynamic>.from(raw);
    final days = map['days'];
    if (days is! List || days.length < 2) return const [];
    final dynamic y = days[days.length - 2];
    if (y is! Map) return const [];
    final yMap = Map<String, dynamic>.from(y);
    final apps = yMap['apps'];
    if (apps is! List) return const [];
    return apps
        .whereType<Map>()
        .map<Map<String, dynamic>>(
          (m) => m.map<String, dynamic>((k, v) => MapEntry(k.toString(), v)),
        )
        .toList();
  } catch (e) {
    debugPrint('_loadYesterdayTopAppsFromNative error: $e');
    return const [];
  }
}

// 1つでもアプリ制限（limit_*）が設定されているかを確認する。
// 制限設定がないユーザーには「制限達成ボーナス」を加算しない。
bool _isLimitSettingUser(SharedPreferences prefs) {
  try {
    return prefs.getKeys().any(
      (k) => k.startsWith('limit_') && (prefs.getInt(k) ?? 0) > 0,
    );
  } catch (_) {
    return false;
  }
}

// パッケージ名を SharedPreferences の制限キー名（limit_*）に変換する。
// 例: "com.google.android.youtube" → "youtube"
// カスタムアプリはパッケージ名をそのままキーとして使用する。
String _affectionLimitKeyForPackageName(String packageName) {
  switch (packageName) {
    case 'com.google.android.youtube':
      return 'youtube';
    case 'com.instagram.android':
      return 'instagram';
    case 'com.twitter.android':
      return 'twitter';
    case 'com.ss.android.ugc.tiktok':
    case 'com.ss.android.ugc.trill':
    case 'com.zhiliaoapp.musically':
    case 'com.bytedance.android.tiktok':
    case 'com.ss.android.tiktok':
      return 'tiktok';
    default:
      // カスタムアプリは packageName をそのままキーとして扱う（id=packageName の想定）
      return packageName;
  }
}

// 上位3アプリが制限時間を守れたかを計算してボーナスポイントを返す（最大3点）。
// 制限設定がないアプリはボーナス対象外。制限設定ユーザーでない場合は常に0。
int _calcTop3AppsBonus(
  SharedPreferences prefs,
  List<Map<String, dynamic>> topApps,
) {
  if (!_isLimitSettingUser(prefs)) return 0;

  int bonus = 0;
  for (final app in topApps.take(3)) {
    final pkg = (app['packageName'] ?? '').toString();
    if (pkg.isEmpty) continue;
    final usageMsRaw = app['usageMs'];
    final usageMs =
        (usageMsRaw is int)
            ? usageMsRaw
            : (usageMsRaw is double
                ? usageMsRaw.toInt()
                : int.tryParse(usageMsRaw?.toString() ?? '') ?? 0);

    final appKey = _affectionLimitKeyForPackageName(pkg);
    final limitMinutes = prefs.getInt('limit_$appKey');
    if (limitMinutes == null || limitMinutes <= 0) {
      // 個別制限が無いアプリは達成判定不可
      continue;
    }
    final limitMs = limitMinutes * 60000;
    if (usageMs <= limitMs) bonus += 1;
  }
  return bonus.clamp(0, 3);
}

// 7日間チャレンジ（CycleConfig）のアプリ別達成ボーナスを計算する（最大3点）。
// cycle.apps に登録された各アプリが制限を守れたかを判定する。
int _calcCycleAppsBonus(List<Map<String, dynamic>> topApps, CycleConfig cycle) {
  final usageByPkg = <String, int>{};
  for (final app in topApps) {
    final pkg = (app['packageName'] ?? '').toString();
    final raw = app['usageMs'];
    final ms =
        (raw is int)
            ? raw
            : (raw is double
                ? raw.toInt()
                : int.tryParse(raw?.toString() ?? '') ?? 0);
    if (pkg.isNotEmpty) usageByPkg[pkg] = ms;
  }
  int bonus = 0;
  for (final app in cycle.apps) {
    final usageMs = usageByPkg[app.packageName] ?? 0;
    final limitMs = app.limitMinutes * 60000;
    if (limitMs > 0 && usageMs <= limitMs) bonus += 1;
  }
  return bonus.clamp(0, 3);
}

// 7日間チャレンジ設定を SharedPreferences から読み込む。
// 設定が不完全またはエラーの場合は null を返す。
Future<CycleConfig?> loadCycleConfig() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final startStr = prefs.getString(kCycleStartDateKey);
    final appsJson = prefs.getString(kCycleAppsJsonKey);
    final totalLimit = prefs.getInt(kCycleTotalLimitMinutesKey);
    if (startStr == null || appsJson == null || totalLimit == null) return null;
    final startDate = DateTime.tryParse(startStr);
    if (startDate == null) return null;
    final List<dynamic> raw = jsonDecode(appsJson) as List<dynamic>;
    final apps =
        raw
            .whereType<Map<String, dynamic>>()
            .map(CycleAppConfig.fromJson)
            .toList();
    return CycleConfig(
      startDate: startDate,
      totalLimitMinutes: totalLimit,
      apps: apps,
    );
  } catch (e) {
    debugPrint('loadCycleConfig error: $e');
    return null;
  }
}

// 7日間チャレンジ設定を SharedPreferences に保存する。
Future<void> saveCycleConfig(CycleConfig config) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final cycleStartKey = config.startDate.toIso8601String();
    await prefs.setString(
      kCycleStartDateKey,
      cycleStartKey,
    );
    await prefs.setInt(kCycleTotalLimitMinutesKey, config.totalLimitMinutes);
    await prefs.setString(
      kCycleAppsJsonKey,
      jsonEncode(config.apps.map((a) => a.toJson()).toList()),
    );

    // 新しいチャレンジを開始した瞬間に、全キャラクターの好感度と
    // チャレンジ内の連続達成日数を初期化する。
    if (prefs.getString(kAffectionCycleResetStartKey) != cycleStartKey) {
      await setAffectionForAllCharacters(kAffectionDefault);
      await prefs.setString(kAffectionCycleResetStartKey, cycleStartKey);
      await prefs.setString(kAffectionWeeklyStreakWeekKey, cycleStartKey);
      await prefs.setInt(kAffectionWeeklyStreakCountKey, 0);
    }
  } catch (e) {
    debugPrint('saveCycleConfig error: $e');
  }
}

// 7日間チャレンジ設定を削除する（チャレンジ終了・キャンセル時）。
Future<void> clearCycleConfig() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(kCycleStartDateKey);
    await prefs.remove(kCycleAppsJsonKey);
    await prefs.remove(kCycleTotalLimitMinutesKey);
  } catch (e) {
    debugPrint('clearCycleConfig error: $e');
  }
}

// セットアップ（チュートリアル・設定）画面で表示する「よく使うアプリ」リストをネイティブから取得する。
// days: 集計対象の日数、limit: 最大件数。
Future<List<Map<String, dynamic>>> loadTopAppsForSetup({
  int days = 7,
  int limit = 5,
}) async {
  try {
    final dynamic raw = await platform.invokeMethod('getTopAppsWithMeta', {
      'days': days,
      'limit': limit,
    });
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map<Map<String, dynamic>>(
          (m) => m.map<String, dynamic>((k, v) => MapEntry(k.toString(), v)),
        )
        .toList();
  } catch (e) {
    debugPrint('loadTopAppsForSetup error: $e');
    return const [];
  }
}

// 日次好感度評価の同時実行を防ぐロックフラグ。
// アプリ復帰とタイマーが同時に評価を呼び出した場合の競合を防ぐ。
bool _affectionEvalLock = false;

Future<void> _runDailyAffectionEvaluationIfNeeded() async {
  if (_affectionEvalLock) return;
  _affectionEvalLock = true;
  try {
    final prefs = await SharedPreferences.getInstance();
    final todayKey = await _getLogicalTodayString();
    final lastProcessedTodayKey = prefs.getString(
      kAffectionDailyEvalLastTodayKey,
    );
    if (lastProcessedTodayKey == todayKey) return;

    // 初回は「加点なし」で基準点を確定させる（既存データへ突然の加点を避ける）
    if (lastProcessedTodayKey == null || lastProcessedTodayKey.isEmpty) {
      await prefs.setString(kAffectionDailyEvalLastTodayKey, todayKey);
      return;
    }

    // 前日（論理日付）を評価する
    final evalDayDate = _parseDateKeyLocal(
      todayKey,
    ).subtract(const Duration(days: 1));

    final cycleConfig = await loadCycleConfig();
    final activeCycle =
        cycleConfig != null && !cycleConfig.isExpired ? cycleConfig : null;

    // チャレンジ中は、その7日間に含まれる日だけを評価する。
    // 未設定時は従来どおり月曜始まりの週内で評価する。
    late final String currentPeriodKey;
    if (activeCycle != null) {
      final cycleStart = DateTime(
        activeCycle.startDate.year,
        activeCycle.startDate.month,
        activeCycle.startDate.day,
      );
      final cycleEnd = cycleStart.add(
        const Duration(days: kCycleDurationDays),
      );
      if (evalDayDate.isBefore(cycleStart) || !evalDayDate.isBefore(cycleEnd)) {
        await prefs.setString(kAffectionDailyEvalLastTodayKey, todayKey);
        return;
      }
      currentPeriodKey = activeCycle.startDate.toIso8601String();
    } else {
      currentPeriodKey = _formatDateKey(_startOfWeekMonday(DateTime.now()));
      final evalWeekKey = _formatDateKey(_startOfWeekMonday(evalDayDate));
      if (evalWeekKey != currentPeriodKey) {
        await prefs.setString(kAffectionDailyEvalLastTodayKey, todayKey);
        return;
      }
    }

    final totalLimitMinutes = prefs.getInt(kTotalScreenLimitKey) ?? 180;
    final yesterdayTotalUsageMs = await _loadYesterdayTotalUsageMsFromNative();
    if (yesterdayTotalUsageMs == null) {
      // 取得できない環境では評価しない（重複防止キーも更新しない）
      return;
    }

    final totalKept = yesterdayTotalUsageMs <= totalLimitMinutes * 60000;

    // 連続達成（週内）
    final storedWeekKey = prefs.getString(kAffectionWeeklyStreakWeekKey);
    int streak = prefs.getInt(kAffectionWeeklyStreakCountKey) ?? 0;
    if (storedWeekKey != currentPeriodKey) {
      streak = 0;
      await prefs.setString(kAffectionWeeklyStreakWeekKey, currentPeriodKey);
    }

    if (totalKept) {
      streak = min(7, streak + 1);
    } else {
      streak = 0;
    }
    await prefs.setInt(kAffectionWeeklyStreakCountKey, streak);

    final base = totalKept ? 7 : 0;
    final additional = totalKept ? (streak - 1).clamp(0, 6) : 0;

    // 上位3アプリ達成（サイクル設定または個別制限設定ユーザー向け）
    final topApps = await _loadYesterdayTopAppsFromNative();
    int appBonus;
    if (activeCycle != null) {
      appBonus = _calcCycleAppsBonus(topApps, activeCycle);
    } else {
      if (cycleConfig != null) await clearCycleConfig();
      appBonus = _calcTop3AppsBonus(prefs, topApps);
    }

    final points = (base + additional + appBonus).clamp(0, 16);

    await changeAffectionForAllCharacters(points);
    await prefs.setString(
      kAffectionLastDailyEvalDayKey,
      _formatDateKey(evalDayDate),
    );
    await prefs.setInt(kAffectionLastDailyPointsKey, points);
    await prefs.setString(kAffectionDailyEvalLastTodayKey, todayKey);
  } catch (e) {
    debugPrint('_runDailyAffectionEvaluationIfNeeded error: $e');
  } finally {
    _affectionEvalLock = false;
  }
}

// ═══════════════════════════════════════════════
// セクション⑫: 通知スケジュール・通知ルーティング
// OS通知（AwesomeNotifications）と過剰使用通知の管理
// ═══════════════════════════════════════════════

// 制限超過通知を送るべきかを判定する。
// リリース版: 同一アプリに対し1日1回のみ通知（重複防止）。
// デバッグ版: 30分ごとに再通知（テスト用）。
Future<bool> shouldSendOverLimitNotification(
  String appKey,
  int currentUsageMillis,
) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final today = await _getLogicalTodayString();
    final lastNotificationDate = prefs.getString(
      'last_notification_date_$appKey',
    );

    // If it's a new day, reset and allow notification
    if (lastNotificationDate != today) {
      return true;
    }

    // Non-debug mode: already notified once today for this app.
    if (!kDebugMode) {
      return false;
    }

    // Check if usage has increased since last notification
    final lastNotifiedUsage =
        prefs.getInt('last_notification_usage_$appKey') ?? 0;

    // If no previous notification for today, allow sending
    if (lastNotifiedUsage == 0) return true;

    // Only send notification if usage increased by at least 30 minutes since last notification
    return currentUsageMillis >= lastNotifiedUsage + kNotifyUsageThresholdMs;
  } catch (e) {
    debugPrint('shouldSendOverLimitNotification error: $e');
    // On error, allow notification to be safe
    return true;
  }
}

// 通知送信済みを記録する（日付 + 使用時間を保存して重複通知を防ぐ）。
Future<void> recordNotificationSent(
  String appKey,
  int currentUsageMillis,
) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final today = await _getLogicalTodayString();
    await prefs.setString('last_notification_date_$appKey', today);
    await prefs.setInt('last_notification_usage_$appKey', currentUsageMillis);
    debugPrint(
      'Recorded notification for $appKey: $currentUsageMillis ms on $today',
    );
  } catch (e) {
    debugPrint('recordNotificationSent error: $e');
  }
}

// Calculate affection delta based on daily usage
/// 好感度の変動を計算する
/// デフォルト：50%
/// - アプリの約束を守れたら：+5%
/// - アプリの約束を守れなかったら：-3%
/// - スマホ全体の使用時間の約束を守れたら：+8%
int _calcAffectionDelta(
  List<DailyUsageEntry> entries,
  int totalScreenLimitMinutes,
) {
  int delta = 0;

  if (entries.isEmpty) {
    // エントリがない場合、全体の約束を守れたと判定
    return 8;
  }

  // 各アプリごとに約束を守れたかチェック
  for (final entry in entries) {
    final limitMs = entry.limitMinutes * 60000;
    if (entry.usageMs <= limitMs) {
      delta += 5; // アプリの約束を守れた
    } else {
      delta -= 3; // アプリの約束を守れなかった
    }
  }

  // スマホ全体の使用時間の約束を守れたかチェック
  final totalUsageMs = entries.fold<int>(0, (p, e) => p + e.usageMs);
  final totalLimitMs = totalScreenLimitMinutes * 60000;

  if (totalUsageMs <= totalLimitMs) {
    delta += 8; // スマホ全体の約束を守れた
  }

  return delta;
}

// 新しい論理日になった場合に好感度を更新する（日付変化チェック付き）。
// 同じ論理日にすでに更新済みなら何もしない（二重更新防止）。
Future<void> _checkAndUpdateDailyAffection(
  String characterId,
  List<DailyUsageEntry> entries,
  int totalScreenLimitMinutes,
) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final today = await _getLogicalTodayString();
    final lastDate = prefs.getString('last_result_date_$characterId');

    // Only update if it's a new day
    if (lastDate != today) {
      // Calculate delta based on today's usage
      final delta = _calcAffectionDelta(entries, totalScreenLimitMinutes);

      // Save the delta for yesterday display
      if (lastDate != null) {
        await prefs.setInt('last_affection_delta_$characterId', delta);
      }

      // Update affection with today's delta
      await changeAffection(characterId, delta);

      // Save today's date
      await prefs.setString('last_result_date_$characterId', today);
    }
  } catch (e) {
    debugPrint('_checkAndUpdateDailyAffection error: $e');
  }
}

// 前日の好感度変動値を読み込む（リザルト表示に使用）。
Future<int> loadLastAffectionDelta(String characterId) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt('last_affection_delta_$characterId') ?? 0;
  } catch (e) {
    debugPrint('loadLastAffectionDelta error: $e');
    return 0;
  }
}

// ユーザーが設定した「デイリーリザルト通知時刻」を読み込む（未設定の場合は null）。
void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp();
  await initNotifications();
  // Bind native EventChannel to Dart stream
  _bindNativeEventChannel();
  // Bind native MethodChannel handlers (notification taps)
  _bindNativeMethodChannel();
  // Tell native side that Flutter has set up method handlers and is ready to receive pending notifications
  try {
    await platform.invokeMethod('flutterReady');
  } catch (e) {
    debugPrint('flutterReady invocation failed: $e');
  }
  // アクティブなサイクルアプリを custom_apps へ移行（修正前に作成されたサイクル対応）
  await _migrateCycleAppsToCustomApps();
  // 起動時にカスタムアプリ設定をネイティブへ同期
  try {
    await syncCustomAppsToNative();
  } catch (e) {
    debugPrint('initial syncCustomAppsToNative failed: $e');
  }
  runApp(const MyApp());

  // UI 起動後に通知権限をリクエスト（Activity が必要なため runApp 後に実行）
  WidgetsBinding.instance.addPostFrameCallback((_) async {
    try {
      final allowed = await AwesomeNotifications().isNotificationAllowed();
      debugPrint('main: notification allowed=$allowed');
      if (!allowed) {
        await AwesomeNotifications().requestPermissionToSendNotifications();
      }
    } catch (e) {
      debugPrint('main: notification permission request error: $e');
    }
  });
}

// ═══════════════════════════════════════════════
// セクション⑬: ネイティブ通信チャネル・使用量オーバーレイ
// MethodChannel / EventChannel でAndroid側と通信し、
// 使用制限超過時にFlutter側でダイアログを表示する
// ═══════════════════════════════════════════════

// Android ↔ Flutter の双方向メソッド呼び出しチャネル
const platform = MethodChannel('com.example.usage_stats');
// Android → Flutter へのリアルタイムイベント受信チャネル
final EventChannel _eventsChannel = EventChannel(
  'com.example.usage_stats/events',
);

// Android から受け取った使用量イベントをアプリ内全体で購読できる broadcast ストリーム。
// イベントは {'appKey': '...', 'usageMs': 1234} の形式。
final StreamController<Map<String, dynamic>> _usageEventController =
    StreamController.broadcast();

Stream<Map<String, dynamic>> get usageEventsStream =>
    _usageEventController.stream;

// フォールバック用: 単発の超過通知は使用しない（オーバーレイシステムに統一）

// --- 警告オーバーレイの集約バッファ ---
// 短時間に複数アプリが超過した場合にまとめて1回のダイアログで表示するため、
// バッファに溜めてから 1.5秒後にまとめてフラッシュする（デバウンスパターン）。
final List<Map<String, dynamic>> _overlayBuffer = [];
Timer? _overlayBufferTimer;
// 天野ゆらキャラ専用の叱りボイス再生用プレイヤー
final AudioPlayer _overlayWarningVoicePlayer = AudioPlayer();
const String kAmnoOverlayWarningVoiceAsset = 'audio/amno yura/amno叱り.wav';

// 天野ゆらキャラIDかどうかを判定する（IDは日本語・英字表記両対応）。
bool _isAmanoYuraId(String id) {
  final lower = id.toLowerCase();
  return id.contains('天野') ||
      id.contains('ゆら') ||
      (lower.contains('amno') && lower.contains('yura'));
}

// 天野ゆらキャラを使用中の場合に叱りボイスを再生する。
Future<void> _playOverlayWarningVoiceForCharacter(String id) async {
  if (!_isAmanoYuraId(id)) return;
  try {
    await _overlayWarningVoicePlayer.stop();
    await _overlayWarningVoicePlayer.play(
      AssetSource(kAmnoOverlayWarningVoiceAsset),
    );
  } catch (e) {
    debugPrint('play overlay warning voice error: $e');
  }
}

// 警告オーバーレイの表示リクエストをバッファに追加し、1.5秒後にまとめて表示する。
// 複数のアプリが同時に超過した場合に1回のダイアログにまとめることができる。
void _enqueueOverlay(Map<String, dynamic> item) {
  _overlayBuffer.add(item);
  _overlayBufferTimer?.cancel();
  // 1.5秒で集約して1回だけ表示（近接イベントをまとめる）
  _overlayBufferTimer = Timer(
    const Duration(milliseconds: 1500),
    _flushOverlayBuffer,
  );
}

// バッファに溜まった超過アプリ情報をまとめてダイアログ表示する。
// force: true の場合はデバウンス・クールダウンをバイパスして強制表示（デバッグ用）。
Future<void> _flushOverlayBuffer({bool force = false}) async {
  try {
    if (navigatorKey.currentContext == null) return;
    // すでに表示中、または直近のデバウンス内ならスキップ
    final now = DateTime.now();
    if (!force) {
      if (_isWarningOverlayVisible) return;
      if (_lastWarningOverlayAt != null &&
          now.difference(_lastWarningOverlayAt!) < kWarningOverlayDebounce) {
        return;
      }
    }

    final items = List<Map<String, dynamic>>.from(_overlayBuffer);
    _overlayBuffer.clear();
    _overlayBufferTimer = null;
    if (items.isEmpty) return;

    final prefs = await SharedPreferences.getInstance();
    // 表示名を重複なしで解決（最大3件）。appName が来ていれば優先。
    final Map<String, String> nameMap = {};
    for (final it in items) {
      final key = (it['appKey'] ?? '').toString();
      final providedName = (it['appName'] ?? '').toString();
      String resolvedName = '';
      if (providedName.isNotEmpty) {
        resolvedName = providedName;
      } else if (key.isNotEmpty) {
        resolvedName = await resolveAppDisplayName(key, prefs: prefs);
      }
      if (resolvedName.isNotEmpty && !nameMap.containsValue(resolvedName)) {
        nameMap[key] = resolvedName;
        if (nameMap.length >= 3) break;
      }
    }
    final List<String> names = nameMap.values.toList();

    final selectedCharacterId =
        prefs.getString('selected_character') ?? 'default';
    final characterImagePath = await _getSelectedCharacterAssetPath(prefs);
    final overlayLayout = _overlayCharacterLayoutForCharacter(
      selectedCharacterId,
    );
    final count = items.length;
    final List<String> nameList = names.toList();
    final String warningMessage;
    if (nameList.length <= 1) {
      // 単一アプリ
      final singleName = nameList.isNotEmpty ? nameList.first : 'アプリ';
      warningMessage = '$singleName\n使い過ぎ思います';
    } else {
      // 複数アプリ: 「DMM TVと YouTubeが時間を超えたよ」形式
      if (nameList.length == 2) {
        warningMessage = '${nameList[0]}と\n${nameList[1]}が\n時間をこえたよ';
      } else {
        // 3個以上
        final main = nameList.take(2).join('と\n');
        final extra = ' 他${count - nameList.length}件';
        warningMessage = '$main$extra\nが時間をこえたよ';
      }
    }

    _isWarningOverlayVisible = true;
    _lastWarningOverlayAt = DateTime.now();
    unawaited(_playOverlayWarningVoiceForCharacter(selectedCharacterId));
    YouTubeWarningPage.show(
      navigatorKey.currentContext!,
      characterImagePath: characterImagePath,
      characterScale: overlayLayout.scale,
      characterOffset: overlayLayout.offset,
      warningMessage: warningMessage,
      appName: nameList.length == 1 ? nameList.first : null,
      onDismiss: () {
        _isWarningOverlayVisible = false;
        _lastWarningOverlayAt = DateTime.now();
        if (navigatorKey.currentContext != null) {
          Navigator.of(navigatorKey.currentContext!, rootNavigator: true).pop();
        }
      },
      onOpenApp: () {
        _isWarningOverlayVisible = false;
        _lastWarningOverlayAt = DateTime.now();
        if (navigatorKey.currentContext != null) {
          Navigator.of(navigatorKey.currentContext!, rootNavigator: true).pop();
        }
        unawaited(platform.invokeMethod('bringToForeground'));
        WidgetsBinding.instance.addPostFrameCallback((_) {
          (rootScreenKey.currentState as dynamic).switchToConversation();
        });
      },
    );
  } catch (e) {
    debugPrint('_flushOverlayBuffer error: $e');
  }
}

// 警告ダイアログ内のキャラクター表示レイアウト（拡大率・位置オフセット）を保持するクラス。
class _OverlayCharacterLayout {
  final double scale; // キャラクター画像の拡大率
  final Offset offset; // キャラクター画像の位置調整オフセット

  const _OverlayCharacterLayout({required this.scale, required this.offset});
}

// キャラクターIDに応じた警告ダイアログ内レイアウトを返す。
// キャラクターごとに画像サイズや位置が異なるため個別調整している。
_OverlayCharacterLayout _overlayCharacterLayoutForCharacter(String id) {
  final lower = id.toLowerCase();
  if (id.contains('天野') ||
      id.contains('ゆら') ||
      (lower.contains('amno') && lower.contains('yura'))) {
    return const _OverlayCharacterLayout(scale: 1.50, offset: Offset(0, 28));
  }
  if (id.contains('飛燕') || lower.contains('hien')) {
    return const _OverlayCharacterLayout(scale: 1.3, offset: Offset(0, 8));
  }
  if (id == '秘書１') {
    return const _OverlayCharacterLayout(scale: 1.3, offset: Offset(0, 80));
  }
  if (id.contains('秘書') || lower.contains('hisyo') || lower.contains('hisho')) {
    return const _OverlayCharacterLayout(scale: 1.3, offset: Offset(0, 80));
  }
  return const _OverlayCharacterLayout(scale: 1.3, offset: Offset.zero);
}

// デバッグ用: 警告ダイアログを強制表示する（設定画面のデバッグボタンから呼び出す）。
Future<void> triggerDebugWarningOverlay({
  String appKey = 'debug_overlay',
  String appName = 'デバッグ通知',
}) async {
  _overlayBuffer.clear();
  _overlayBufferTimer?.cancel();
  _overlayBufferTimer = null;
  _enqueueOverlay({
    'appKey': appKey,
    'appName': appName,
    'currentUsageMillis': 61 * 60 * 1000,
    'limitMinutes': 60,
  });
  await _flushOverlayBuffer(force: true);
}

// 現在選択中のキャラクターの立ち絵アセットパスを返す。
// キャラIDの文字列から対応する画像ファイルパスへのマッピング。
Future<String?> _getSelectedCharacterAssetPath(SharedPreferences prefs) async {
  try {
    final savedChar = prefs.getString('selected_character') ?? 'default';
    final lower = savedChar.toLowerCase();
    if (savedChar.contains('飛燕') || lower.contains('hien')) {
      return 'assets/images/characters/hien.png';
    } else if (savedChar.contains('琴野') ||
        lower.contains('kotonoha') ||
        savedChar.contains('胡兎')) {
      return 'assets/images/characters/kotonoha_koto.png';
    } else if (savedChar == '秘書１') {
      return 'assets/characters/秘書１/立ち絵/「推しかり」内立ち絵清書1(原寸)_20260510.png';
    } else if (savedChar.contains('秘書') ||
        lower.contains('hisyo') ||
        lower.contains('hisho')) {
      return 'assets/images/characters/hisyo.png';
    } else if (savedChar.contains('星響') || lower.contains('hibiki')) {
      return 'assets/images/characters/hibiki.png';
    } else if (savedChar.contains('天野') ||
        savedChar.contains('ゆら') ||
        (lower.contains('amno') && lower.contains('yura'))) {
      return 'assets/images/characters/amno yura/amno yur No3.png';
    }
    return null;
  } catch (_) {
    return null;
  }
}

// スマホ全体の使用時間が設定した上限を超えた場合に通知を表示する。
// kTotalLimitCheckInterval（5分）以内の連続呼び出しはスキップしてバッテリーを節約する。
Future<void> _checkAndNotifyTotalScreenLimit() async {
  try {
    final now = DateTime.now();
    if (_lastTotalLimitCheckAt != null &&
        now.difference(_lastTotalLimitCheckAt!) < kTotalLimitCheckInterval) {
      return;
    }
    _lastTotalLimitCheckAt = now;

    final prefs = await SharedPreferences.getInstance();
    final limitMinutes = prefs.getInt(kTotalScreenLimitKey);
    if (limitMinutes == null || limitMinutes <= 0) return;

    final usage = await _fetchUsageSnapshot();
    if (usage.isEmpty) return;

    final totalUsageMs = usage.values.fold<int>(0, (sum, ms) => sum + ms);
    final totalLimitMs = limitMinutes * 60000;
    if (totalUsageMs <= totalLimitMs) return;

    final overMinutes = ((totalUsageMs - totalLimitMs) / 60000).ceil();
    final payloadId = await loadSelectedCharacterId();

    await showOverLimitNotification(
      'スマホ全体の使用時間が上限を超えました',
      '全体使用時間が上限を$overMinutes分超えています',
      kTotalScreenAppKey,
      totalUsageMs,
      payload: payloadId,
    );
  } catch (e) {
    debugPrint('_checkAndNotifyTotalScreenLimit error: $e');
  }
}

// Android EventChannel のストリームをDartで受信し始める。
// 受信したイベントを _usageEventController に流すことで、
// アプリ内の usageEventsStream を購読するウィジェットに配信する。
void _bindNativeEventChannel() {
  _eventsChannel.receiveBroadcastStream().listen(
    (dynamic event) {
      try {
        final map = Map<String, dynamic>.from(event as Map);
        _usageEventController.add(map);
        unawaited(_checkAndNotifyTotalScreenLimit());
        debugPrint('usage event: $map');
      } catch (e) {
        debugPrint('failed to parse usage event: $e');
      }
    },
    onError: (e) {
      debugPrint('event channel error: $e');
    },
  );
}

// Android側からのメソッドコール（showWarningOverlay / notificationTapped 等）を処理する。
// MethodChannel は双方向通信で、ここでは Android → Dart 方向の受信ハンドラを設定する。
void _bindNativeMethodChannel() {
  // Handle incoming method calls from native (e.g., notification taps, warning overlays)
  platform.setMethodCallHandler((call) async {
    if (call.method == 'showWarningOverlay') {
      try {
        debugPrint(
          'Dart: received showWarningOverlay method call, args=${call.arguments}',
        );
        final Map args = call.arguments as Map<dynamic, dynamic>;
        final String? characterId = args['characterId'] as String?;
        final String? appName = args['appName'] as String?;
        final String? appKey = args['appKey'] as String?;
        final int? currentUsage =
            (args['currentUsageMillis'] is int)
                ? args['currentUsageMillis'] as int
                : (args['currentUsageMillis'] is double
                    ? (args['currentUsageMillis'] as double).toInt()
                    : null);
        final int? limitMinutes =
            (args['limitMinutes'] is int)
                ? args['limitMinutes'] as int
                : (args['limitMinutes'] is double
                    ? (args['limitMinutes'] as double).toInt()
                    : null);

        String target = characterId ?? 'default';

        // If native didn't provide a characterId, try SharedPreferences fallback
        if (target == 'default') {
          try {
            final prefs = await SharedPreferences.getInstance();
            final saved = prefs.getString('selected_character');
            if (saved != null && saved.isNotEmpty) target = saved;
          } catch (_) {}
        }

        // Helper to enqueue warning overlay for aggregation
        Future<void> doShowWarning() async {
          try {
            final key = appKey ?? (args['id'] as String?);
            final usageForOverlay = currentUsage ?? 0;
            final limitForOverlay = limitMinutes ?? 0;

            // Resolve display name from custom apps when native did not provide one
            String? resolvedName = appName;
            if ((resolvedName == null || resolvedName.isEmpty) &&
                key != null &&
                key.isNotEmpty) {
              try {
                final prefs = await SharedPreferences.getInstance();
                resolvedName = await resolveAppDisplayName(key, prefs: prefs);
              } catch (_) {}
            }

            _enqueueOverlay({
              'appKey': key ?? '',
              'appName': resolvedName,
              'currentUsageMillis': usageForOverlay,
              'limitMinutes': limitForOverlay,
            });
          } catch (e) {
            debugPrint('Dart: doShowWarning enqueue error: $e');
          }
        }

        // If navigator not ready yet, schedule a post-frame callback
        if (navigatorKey.currentState == null) {
          debugPrint(
            'Dart: navigator not ready yet, scheduling post-frame warning display',
          );
          WidgetsBinding.instance.addPostFrameCallback((_) {
            debugPrint('Dart: Post-frame callback executing');
            Future.delayed(const Duration(milliseconds: 200), () {
              debugPrint('Dart: Delayed execution - calling doShowWarning');
              doShowWarning();
            });
          });
        } else {
          debugPrint('Dart: Navigator ready, enqueue warning for aggregation');
          doShowWarning();
        }
      } catch (e) {
        debugPrint('showWarningOverlay handler error: $e');
      }
    } else if (call.method == 'notificationTapped') {
      try {
        debugPrint(
          'Dart: received notificationTapped method call, args=${call.arguments}',
        );
        final Map args = call.arguments as Map<dynamic, dynamic>;
        final String? characterId = args['characterId'] as String?;
        final String? appName = args['appName'] as String?;
        final String? appKey = args['appKey'] as String?;
        final int? currentUsage =
            (args['currentUsageMillis'] is int)
                ? args['currentUsageMillis'] as int
                : (args['currentUsageMillis'] is double
                    ? (args['currentUsageMillis'] as double).toInt()
                    : null);
        final int? limitMinutes =
            (args['limitMinutes'] is int)
                ? args['limitMinutes'] as int
                : (args['limitMinutes'] is double
                    ? (args['limitMinutes'] as double).toInt()
                    : null);

        String target = characterId ?? 'default';

        // If native didn't provide a characterId, try SharedPreferences fallback
        if (target == 'default') {
          try {
            final prefs = await SharedPreferences.getInstance();
            final saved = prefs.getString('selected_character');
            if (saved != null && saved.isNotEmpty) target = saved;
          } catch (_) {}
        }

        // Helper to perform navigation; may be invoked immediately or deferred
        Future<void> doNavigate() async {
          try {
            final prefs = await SharedPreferences.getInstance();
            final resolvedName =
                appName ??
                (appKey != null
                    ? await resolveAppDisplayName(appKey, prefs: prefs)
                    : 'アプリ');

            final isDebugOverlayPayload =
                (appKey?.toLowerCase() == 'debug') ||
                (resolvedName.toLowerCase() == 'debug');

            if (isDebugOverlayPayload) {
              debugPrint(
                'Dart: debug notification payload detected, showing overlay instead of navigation',
              );
              _enqueueOverlay({
                'appKey': appKey ?? 'debug_overlay',
                'appName': resolvedName.isNotEmpty ? resolvedName : 'デバッグ通知',
                'currentUsageMillis': (currentUsage ?? 61 * 60 * 1000),
                'limitMinutes':
                    (limitMinutes != null && limitMinutes > 0)
                        ? limitMinutes
                        : 60,
              });
              await _flushOverlayBuffer(force: true);
              return;
            }

            final warningName = resolvedName.isNotEmpty ? resolvedName : 'アプリ';
            final warningMessage = '$warningNameの設定時間を越えました';
            final characterPath = await _getSelectedCharacterAssetPath(prefs);
            final overlayLayout = _overlayCharacterLayoutForCharacter(target);

            debugPrint('Dart: navigating to in-app warning page for $target');
            navigatorKey.currentState?.push(
              MaterialPageRoute(
                builder:
                    (_) => InAppWarningOverlayPage(
                      characterImagePath: characterPath,
                      characterId: target,
                      characterScale: overlayLayout.scale,
                      characterOffset: overlayLayout.offset,
                      warningMessage: warningMessage,
                    ),
              ),
            );
          } catch (e) {
            debugPrint('Dart: doNavigate error: $e');
          }
        }

        // If navigator not ready yet, schedule a post-frame callback to retry once UI is built
        if (navigatorKey.currentState == null) {
          debugPrint(
            'Dart: navigator not ready yet, scheduling post-frame navigation',
          );
          WidgetsBinding.instance.addPostFrameCallback((_) {
            // Small delay to ensure MaterialApp/navigator is attached
            Future.delayed(const Duration(milliseconds: 50), () {
              doNavigate();
            });
          });
        } else {
          doNavigate();
        }
      } catch (e) {
        debugPrint('notificationTapped handler error: $e');
      }
    }
    // Aggregated over-limit notification from native (expects a list of items)
    else if (call.method == 'notifyOverLimitBatch') {
      try {
        final List<dynamic> items = (call.arguments as List<dynamic>? ?? []);
        final normalized =
            items
                .whereType<Map>()
                .map(
                  (m) => {
                    'appKey': (m['appKey'] ?? m['id'] ?? '').toString(),
                    'currentUsageMillis':
                        (m['currentUsageMillis'] is int)
                            ? m['currentUsageMillis']
                            : (m['currentUsageMillis'] is double)
                            ? (m['currentUsageMillis'] as double).toInt()
                            : int.tryParse('${m['currentUsageMillis'] ?? 0}') ??
                                0,
                    'limitMinutes':
                        (m['limitMinutes'] is int)
                            ? m['limitMinutes']
                            : (m['limitMinutes'] is double)
                            ? (m['limitMinutes'] as double).toInt()
                            : int.tryParse('${m['limitMinutes'] ?? 0}') ?? 0,
                  },
                )
                .toList();
        final payloadId = await loadSelectedCharacterId();
        await showAggregatedOverLimitNotification(
          normalized,
          payload: payloadId,
        );
      } catch (e) {
        debugPrint('notifyOverLimitBatch handler error: $e');
      }
    }
    // 単発の超過通知（フォールバック集約用）。短時間に複数来た場合はまとめて送る。
    else if (call.method == 'notifyOverLimit') {
      try {
        final Map<dynamic, dynamic> m =
            (call.arguments as Map<dynamic, dynamic>? ?? {});
        final item = {
          'appKey': (m['appKey'] ?? m['id'] ?? '').toString(),
          'currentUsageMillis':
              (m['currentUsageMillis'] is int)
                  ? m['currentUsageMillis']
                  : (m['currentUsageMillis'] is double)
                  ? (m['currentUsageMillis'] as double).toInt()
                  : int.tryParse('${m['currentUsageMillis'] ?? 0}') ?? 0,
          'limitMinutes':
              (m['limitMinutes'] is int)
                  ? m['limitMinutes']
                  : (m['limitMinutes'] is double)
                  ? (m['limitMinutes'] as double).toInt()
                  : int.tryParse('${m['limitMinutes'] ?? 0}') ?? 0,
        };
        _enqueueOverlay(item);
      } catch (e) {
        debugPrint('notifyOverLimit handler error: $e');
      }
    }
  });
}

// WorkManager の定期集計（UsageAggregatorWorker）をスケジュールする。
// モニタリング開始時に呼び出す。
Future<bool> schedulePeriodicAggregation() async {
  try {
    final res = await platform.invokeMethod<bool>(
      'schedulePeriodicAggregation',
    );
    return res == true;
  } catch (e) {
    debugPrint('schedulePeriodicAggregation error: $e');
    return false;
  }
}

// WorkManager の定期集計をキャンセルする（モニタリング停止時）。
Future<bool> cancelPeriodicAggregation() async {
  try {
    await platform.invokeMethod('cancelPeriodicAggregation');
    return true;
  } catch (e) {
    debugPrint('cancelPeriodicAggregation error: $e');
    return false;
  }
}

// UsageMonitorForegroundService（フォアグラウンドサービス）を起動してリアルタイム監視を開始する。
// intervalMs: 監視ループの間隔（デフォルト5秒ごとにチェック）。
Future<bool> startContinuousMonitoring({int intervalMs = 5000}) async {
  try {
    final res = await platform.invokeMethod<bool>('startMonitoring', {
      'intervalMs': intervalMs,
    });
    debugPrint('startContinuousMonitoring result: $res');
    return res == true;
  } catch (e) {
    debugPrint('startContinuousMonitoring error: $e');
    debugPrint('startContinuousMonitoring stack: ${StackTrace.current}');
    return false;
  }
}

Future<bool> stopContinuousMonitoring() async {
  try {
    final res = await platform.invokeMethod<bool>('stopMonitoring');
    return res == true;
  } catch (e) {
    debugPrint('stopContinuousMonitoring error: $e');
    return false;
  }
}

// Android の「使用状況へのアクセス」権限設定画面を開く。
// この権限がないと UsageStatsManager でアプリ使用時間を取得できない。
Future<bool> requestUsageAccess() async {
  try {
    final res = await platform.invokeMethod<bool>('requestUsageAccess');
    return res == true;
  } catch (e) {
    debugPrint('requestUsageAccess error: $e');
    return false;
  }
}

// フォアグラウンドサービス（UsageMonitorForegroundService）が動作中かを確認する。
Future<bool> isMonitoringRunning() async {
  try {
    final res = await platform.invokeMethod<bool>('isMonitoringRunning');
    return res == true;
  } catch (e) {
    debugPrint('isMonitoringRunning error: $e');
    return false;
  }
}

// ═══════════════════════════════════════════════
// セクション⑭: ウィジェットクラス群
// ここからはFlutterのUIウィジェット定義
// ═══════════════════════════════════════════════

// アプリ別使用制限をスライダーで設定するカード型ウィジェット。
// 現在の使用時間と制限時間を表示し、スライダーで制限分数を変更できる。
// アプリのメタ情報（ID、表示名、アイコン、デフォルト制限分数）を保持するクラス。
// デフォルトアプリのパッケージ名（custom_apps 追加対象から除外）
// アプリのルートウィジェット。テーマと起動画面を設定する。
class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Usage Stats Checker',
      navigatorKey: navigatorKey, // 追加: グローバルナビゲータキーを指定
      theme: ThemeData(
        //フォント関連の設定をしてる？
        fontFamily: 'Corporate-Logo-Bold-ver3',
        colorScheme: ColorScheme.fromSeed(
          seedColor: kAccentColor,
          primary: kPrimaryColor,
          secondary: kAccentColor,
        ),
        scaffoldBackgroundColor: Colors.transparent,
        appBarTheme: const AppBarTheme(
          backgroundColor: kPrimaryColor,
          foregroundColor: Colors.white,
          elevation: 0,
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: kAccentColor,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
            elevation: 0,
          ),
        ),
        textTheme: const TextTheme(
          bodyMedium: TextStyle(color: Colors.black87),
        ),
      ),
      // 変更: RootScreen を global key 付きで表示する
      home: const AuthGate(authenticatedChild: _StartupSplashGate()),
    );
  }
}
