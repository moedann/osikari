part of '../main.dart';

Future<TimeOfDay?> loadDailyResultNotificationTime() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final v = prefs.getString('daily_result_time');
    if (v == null || v.isEmpty) return null;
    final parts = v.split(':');
    if (parts.length != 2) return null;
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null) return null;
    return TimeOfDay(hour: h, minute: m);
  } catch (e) {
    debugPrint('loadDailyResultNotificationTime error: $e');
    return null;
  }
}

// 指定した時刻に毎日リザルト通知をスケジュールする。
// repeats: true で毎日繰り返し発火する OS 通知（アプリ終了中も動作）。
Future<void> scheduleDailyResultNotification(
  TimeOfDay time, {
  String? previewText,
}) async {
  try {
    // Ensure notification permission is granted (Android 13+ requires runtime permission)
    final allowed = await AwesomeNotifications().isNotificationAllowed();
    if (!allowed) {
      final req =
          await AwesomeNotifications().requestPermissionToSendNotifications();
      if (req != true) {
        debugPrint('Notification permission denied for daily schedule');
      }
    }

    // Resolve local timezone for scheduled notification accuracy
    String? timeZone;
    try {
      timeZone = await AwesomeNotifications().getLocalTimeZoneIdentifier();
    } catch (e) {
      debugPrint('getLocalTimeZoneIdentifier error: $e');
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'daily_result_time',
      '${time.hour}:${time.minute.toString().padLeft(2, '0')}',
    );

    // Cancel previous daily schedule to avoid duplicates
    try {
      await AwesomeNotifications().cancel(kDailyResultNotificationId);
    } catch (_) {}

    await AwesomeNotifications().createNotification(
      content: NotificationContent(
        id: kDailyResultNotificationId,
        channelKey: 'usage_channel',
        title: '今日のリザルトをチェック',
        body: previewText ?? '1日の振り返りを確認しよう',
        icon: 'resource://mipmap/ic_launcher',
        payload: const {'route': 'story'},
        notificationLayout: NotificationLayout.Default,
      ),
      schedule: NotificationCalendar(
        hour: time.hour,
        minute: time.minute,
        second: 0,
        repeats: true,
        allowWhileIdle: true,
        preciseAlarm: true,
        timeZone: timeZone,
      ),
    );
    debugPrint(
      'Scheduled daily result notification at ${time.hour}:${time.minute.toString().padLeft(2, '0')} tz=$timeZone',
    );
  } catch (e) {
    debugPrint('scheduleDailyResultNotification error: $e');
  }
}

/// リセット時刻にリザルト通知を AwesomeNotifications でスケジュールする。
/// Timer と異なりアプリが閉じていても OS が発火する。
Future<void> scheduleBoundaryNotification(int resetMinutes) async {
  final tag = '[NOTIF_SCHEDULE]';
  final resetH = resetMinutes ~/ 60;
  final resetM = (resetMinutes % 60).toString().padLeft(2, '0');
  debugPrint('$tag 開始: リセット時刻=$resetH:$resetM');
  try {
    bool allowed = await AwesomeNotifications().isNotificationAllowed();
    debugPrint('$tag 通知権限=$allowed');
    if (!allowed) {
      allowed =
          await AwesomeNotifications().requestPermissionToSendNotifications() ==
          true;
      debugPrint('$tag 権限リクエスト後=$allowed');
      if (!allowed) {
        debugPrint('$tag [ERROR] 権限なし → スキップ');
        return;
      }
    }

    // 既存スケジュールが同じ時刻なら無駄にキャンセルしない（アプリ起動後に今日分を失うのを防ぐ）
    try {
      final pending = await AwesomeNotifications().listScheduledNotifications();
      final existing =
          pending
              .where((n) => n.content?.id == kDailyBoundaryNotificationId)
              .firstOrNull;
      if (existing?.schedule is NotificationCalendar) {
        final cal = existing!.schedule as NotificationCalendar;
        if (cal.hour == resetH && cal.minute == resetMinutes % 60) {
          debugPrint('$tag 既存スケジュールが正しいためスキップ: 毎日 $resetH:$resetM');
          return;
        }
      }
    } catch (e) {
      debugPrint('$tag 既存スケジュール確認エラー: $e');
    }

    await AwesomeNotifications().cancel(kDailyBoundaryNotificationId);
    debugPrint('$tag 既存スケジュール(ID=$kDailyBoundaryNotificationId)をキャンセルしました');

    String? timeZone;
    try {
      timeZone = await AwesomeNotifications().getLocalTimeZoneIdentifier();
      debugPrint('$tag タイムゾーン=$timeZone');
    } catch (e) {
      debugPrint('$tag タイムゾーン取得失敗: $e');
    }

    final charId = await loadSelectedCharacterId();
    debugPrint('$tag キャラID=$charId');

    await AwesomeNotifications().createNotification(
      content: NotificationContent(
        id: kDailyBoundaryNotificationId,
        channelKey: 'usage_channel',
        title: '今日のリザルトをチェック',
        body: '1日の振り返りをしましょう',
        icon: 'resource://mipmap/ic_launcher',
        payload: {'characterId': charId, 'route': 'story'},
        notificationLayout: NotificationLayout.Default,
        category: NotificationCategory.Alarm,
        wakeUpScreen: true,
        autoDismissible: false,
        displayOnForeground: true,
        displayOnBackground: true,
      ),
      schedule: NotificationCalendar(
        hour: resetH,
        minute: resetMinutes % 60,
        second: 0,
        repeats: true,
        allowWhileIdle: true,
        preciseAlarm: true,
        timeZone: timeZone,
      ),
    );
    debugPrint('$tag スケジュール登録完了: 毎日 $resetH:$resetM (tz=$timeZone)');
    // 次回発火が今日か明日かを明示
    {
      final now = DateTime.now();
      var nextFire = DateTime(
        now.year,
        now.month,
        now.day,
        resetH,
        resetMinutes % 60,
      );
      if (!nextFire.isAfter(now))
        nextFire = nextFire.add(const Duration(days: 1));
      final dayLabel = nextFire.day == now.day ? '【本日】' : '【明日以降】';
      debugPrint(
        '$tag $dayLabel OS通知発火予定: ${nextFire.toIso8601String()} (約${nextFire.difference(now).inMinutes}分後)',
      );
    }

    // スケジュール済み通知一覧を出力して登録確認
    try {
      final pending = await AwesomeNotifications().listScheduledNotifications();
      debugPrint('$tag スケジュール済み通知一覧(${pending.length}件):');
      for (final n in pending) {
        final c = n.content;
        final s = n.schedule;
        debugPrint('$tag   id=${c?.id} title="${c?.title}" schedule=$s');
      }
    } catch (e) {
      debugPrint('$tag スケジュール一覧取得失敗: $e');
    }

    // チャンネル権限確認
    final permList = await AwesomeNotifications().checkPermissionList(
      channelKey: 'usage_channel',
    );
    debugPrint('$tag チャンネル権限リスト=$permList');
    if (permList.isEmpty) {
      debugPrint('$tag [WARNING] usage_channel が無効の可能性あり');
    }

    // SCHEDULE_EXACT_ALARM 権限チェック（Android 12+ で必要）
    try {
      final preciseList = await AwesomeNotifications().checkPermissionList(
        channelKey: 'usage_channel',
        permissions: [NotificationPermission.PreciseAlarms],
      );
      final hasPrecise = preciseList.contains(
        NotificationPermission.PreciseAlarms,
      );
      debugPrint('$tag PreciseAlarms(SCHEDULE_EXACT_ALARM)=$hasPrecise');
      if (!hasPrecise) {
        debugPrint('$tag [WARNING] PreciseAlarms未付与 → 通知が最大10分遅延する可能性あり');
        debugPrint('$tag [INFO] アラームとリマインダー設定画面を開きます');
        try {
          await platform.invokeMethod('openExactAlarmSettings');
        } catch (e) {
          debugPrint('$tag openExactAlarmSettings エラー: $e');
        }
      }
    } catch (e) {
      debugPrint('$tag PreciseAlarms確認エラー: $e');
    }
  } catch (e) {
    debugPrint('$tag [ERROR] $e');
  }
}

/// 設定画面からリセット時刻が変更された時に呼ぶ。
/// OS通知スケジュールとアプリ内Timerを両方即時更新する。
Future<void> applyResetTimeChange(int newResetMinutes) async {
  final h = newResetMinutes ~/ 60;
  final m = (newResetMinutes % 60).toString().padLeft(2, '0');
  debugPrint('[NOTIF_SETTINGS] ★リセット時刻変更★ 新しい時刻=$h:$m');

  // OS スケジュール通知を更新
  await scheduleBoundaryNotification(newResetMinutes);

  // アプリが起動中ならアプリ内Timerも即時更新
  final state = _dailyResultPageKey.currentState;
  if (state != null) {
    await state.rescheduleBoundaryTimer(newResetMinutes);
    debugPrint('[NOTIF_SETTINGS] アプリ内Timer更新完了');
  } else {
    debugPrint('[NOTIF_SETTINGS] アプリ内Timerは非アクティブ（次回起動時に反映）');
  }
}

/// SCHEDULE_EXACT_ALARM権限が付与されているか確認する（Android 12+）。
Future<bool> checkExactAlarmPermission() async {
  try {
    final result = await platform.invokeMethod<bool>('hasExactAlarmPermission');
    return result ?? true;
  } catch (e) {
    debugPrint('[NOTIF_SCHEDULE] checkExactAlarmPermission エラー: $e');
    return true;
  }
}

/// アラームとリマインダー設定画面を開く（Android 12+）。
Future<void> openExactAlarmSettings() async {
  try {
    await platform.invokeMethod('openExactAlarmSettings');
  } catch (e) {
    debugPrint('[NOTIF_SCHEDULE] openExactAlarmSettings エラー: $e');
  }
}

// AwesomeNotifications が要求するコールバッククラス。
// 通知の作成・表示・消去・タップのイベントをそれぞれ処理する。
// @pragma('vm:entry-point') は AOT コンパイル時にメソッドが削除されないようにするアノテーション。
class NotificationController {
  @pragma('vm:entry-point')
  static Future<void> onNotificationCreatedMethod(
    ReceivedNotification receivedNotification,
  ) async {
    debugPrint(
      '[NOTIF_CREATE] id=${receivedNotification.id} title="${receivedNotification.title}" channel=${receivedNotification.channelKey}',
    );
  }

  @pragma('vm:entry-point')
  static Future<void> onNotificationDisplayedMethod(
    ReceivedNotification receivedNotification,
  ) async {
    debugPrint(
      '[NOTIF_DISPLAY] ★通知が画面に表示されました★ id=${receivedNotification.id} title="${receivedNotification.title}"',
    );
  }

  @pragma('vm:entry-point')
  static Future<void> onDismissActionReceivedMethod(
    ReceivedAction receivedAction,
  ) async {
    debugPrint(
      '[NOTIF_DISMISS] 通知が消去されました id=${receivedAction.id} title="${receivedAction.title}"',
    );
  }

  @pragma('vm:entry-point')
  static Future<void> onActionReceivedMethod(
    ReceivedAction receivedAction,
  ) async {
    try {
      final Map<String, String> pl = Map<String, String>.from(
        receivedAction.payload ?? {},
      );
      debugPrint(
        '[NOTIF_TAP] ★通知がタップされました★ id=${receivedAction.id} title="${receivedAction.title}" payload=$pl',
      );
      final String? payloadId = pl['characterId'];
      final String? imageUrl = pl['imageUrl'];
      final String? appKey = pl['appKey'];
      final String? route = pl['route'];
      final int? currentUsage =
          pl['currentUsageMillis'] != null
              ? int.tryParse(pl['currentUsageMillis']!)
              : null;

      // Daily result notification: show home and trigger the same behavior as tapping result button
      if (pl['route'] == 'daily_result') {
        debugPrint('[NOTIF_TAP] route=daily_result → DailyResultPage へ遷移');
        final root = rootScreenKey.currentState;
        if (root != null) {
          (root as dynamic).showDailyResultFromNotification();
        } else {
          navigatorKey.currentState?.push(
            MaterialPageRoute(
              builder:
                  (_) => const DailyResultPage(autoTriggerResultOnStart: true),
            ),
          );
        }
        return;
      }

      // Story route: open story view first
      if (route == 'story') {
        debugPrint('[NOTIF_TAP] route=story → ResultStoryPage へ遷移');
        navigatorKey.currentState?.push(
          MaterialPageRoute(builder: (_) => const ResultStoryPage()),
        );
        return;
      }

      // If no characterId provided in the notification, fall back to user-selected character
      String targetId = payloadId ?? 'default';
      if (payloadId == null || payloadId == 'default') {
        try {
          final prefs = await SharedPreferences.getInstance();
          final saved = prefs.getString('selected_character');
          if (saved != null && saved.isNotEmpty) targetId = saved;
        } catch (_) {
          // ignore errors reading prefs
        }
      }

      // Switch to characters tab if possible and navigate to detail
      (rootScreenKey.currentState as dynamic)?.switchToConversation();
      // Use navigatorKey to push a new page (may run from background, so null-check)
      if (appKey != null) {
        try {
          final prefs = await SharedPreferences.getInstance();
          final limit = prefs.getInt('limit_$appKey');
          final appName = await resolveAppDisplayName(appKey, prefs: prefs);
          navigatorKey.currentState?.push(
            MaterialPageRoute(
              builder:
                  (_) => ConversationPage(
                    characterId: targetId,
                    imageUrl: imageUrl,
                    overLimitAppName: appName,
                    overLimitAppKey: appKey,
                    currentUsageMillis: currentUsage,
                    limitMinutes: limit,
                  ),
            ),
          );
        } catch (_) {
          navigatorKey.currentState?.push(
            MaterialPageRoute(
              builder:
                  (_) => ConversationPage(
                    characterId: targetId,
                    imageUrl: imageUrl,
                  ),
            ),
          );
        }
      } else {
        navigatorKey.currentState?.push(
          MaterialPageRoute(
            builder:
                (_) =>
                    ConversationPage(characterId: targetId, imageUrl: imageUrl),
          ),
        );
      }
    } catch (e) {
      debugPrint('onActionReceivedMethod error: $e');
    }
  }
}
