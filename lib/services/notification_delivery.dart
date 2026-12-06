part of '../main.dart';

Future<void> initNotifications() async {
  // Android 通知チャンネルを作成（アプリアイコンをランチャーアイコンに設定）
  await AwesomeNotifications().initialize('resource://mipmap/ic_launcher', [
    NotificationChannel(
      channelKey: 'usage_channel',
      channelName: 'Usage Notifications',
      channelDescription: '使用制限通知',
      importance: NotificationImportance.High,
      channelShowBadge: true,
    ),
  ], debug: kDebugMode);

  // await が必要: 登録完了前に通知が届いてもハンドルできるようにする
  await AwesomeNotifications().setListeners(
    onActionReceivedMethod: NotificationController.onActionReceivedMethod,
    onNotificationCreatedMethod:
        NotificationController.onNotificationCreatedMethod,
    onNotificationDisplayedMethod:
        NotificationController.onNotificationDisplayedMethod,
    onDismissActionReceivedMethod:
        NotificationController.onDismissActionReceivedMethod,
  );

  debugPrint('initNotifications: done');
}

// 汎用の通知を1件送信する。
// payload = 通知タップ時に渡されるデータ（キャラID、ルートなど）
Future<void> showNotification(
  String title,
  String body, {
  String? payload,
  String? imageUrl,
}) async {
  final Map<String, String> pl = {
    'characterId': payload ?? 'default',
    'route': 'story',
  };
  if (imageUrl != null) pl['imageUrl'] = imageUrl;

  await AwesomeNotifications().createNotification(
    content: NotificationContent(
      id: DateTime.now().millisecondsSinceEpoch.remainder(100000),
      channelKey: 'usage_channel',
      title: title,
      body: body,
      // Use the plugin-supported 'icon' property and reference the mipmap resource
      icon: 'resource://mipmap/ic_launcher',
      payload: pl,
      notificationLayout: NotificationLayout.Default,
    ),
  );
}

// Show notification with usage-based condition check
// Only sends notification if usage has increased since last notification
Future<void> showOverLimitNotification(
  String title,
  String body,
  String appKey,
  int currentUsageMillis, {
  String? payload,
  String? imageUrl,
}) async {
  // Check if we should send the notification
  final shouldSend = await shouldSendOverLimitNotification(
    appKey,
    currentUsageMillis,
  );

  if (!shouldSend) {
    debugPrint(
      'Skipping notification for $appKey: already sent today or usage increase < 30 min (current: $currentUsageMillis ms)',
    );
    return;
  }

  // Send the notification
  final Map<String, String> pl = {
    'characterId': payload ?? 'default',
    'appKey': appKey,
    'currentUsageMillis': currentUsageMillis.toString(),
  };
  if (imageUrl != null) pl['imageUrl'] = imageUrl;

  await AwesomeNotifications().createNotification(
    content: NotificationContent(
      id: DateTime.now().millisecondsSinceEpoch.remainder(100000),
      channelKey: 'usage_channel',
      title: title,
      body: body,
      icon: 'resource://mipmap/ic_launcher',
      payload: pl,
      notificationLayout: NotificationLayout.Default,
    ),
  );

  // Record that we sent the notification
  await recordNotificationSent(appKey, currentUsageMillis);
  debugPrint(
    'Sent over-limit notification for $appKey at $currentUsageMillis ms',
  );
}

// Send a single aggregated over-limit notification for multiple apps
Future<void> showAggregatedOverLimitNotification(
  List<Map<String, dynamic>> items, {
  String? payload,
}) async {
  try {
    if (items.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();

    // Release/profile: send at most once per logical day
    if (!kDebugMode) {
      final today = await _getLogicalTodayString();
      final lastSentDate = prefs.getString('last_notification_date__batch');
      if (lastSentDate == today) {
        debugPrint(
          'Skipping aggregated over-limit notification: already sent today',
        );
        return;
      }
    }
    // Resolve display names for up to 3 apps to show in body
    final names = <String>[];
    for (final it in items.take(3)) {
      final String key = (it['appKey'] ?? '').toString();
      final String name = await resolveAppDisplayName(key, prefs: prefs);
      if (name.isNotEmpty) names.add(name);
    }
    final count = items.length;
    final title = '複数アプリが制限を超えました';
    String body;
    if (names.isEmpty) {
      body = '$count 件のアプリで上限超過';
    } else if (count <= 3) {
      body = names.join('・');
    } else {
      body = '${names.join('・')} 他${count - names.length}件';
    }

    final pl = {
      'characterId': payload ?? 'default',
      'route': 'story',
      'overLimitCount': count.toString(),
    };

    await AwesomeNotifications().createNotification(
      content: NotificationContent(
        id: DateTime.now().millisecondsSinceEpoch.remainder(100000),
        channelKey: 'usage_channel',
        title: title,
        body: body,
        icon: 'resource://mipmap/ic_launcher',
        payload: pl,
        notificationLayout: NotificationLayout.Default,
      ),
    );

    if (!kDebugMode) {
      final today = await _getLogicalTodayString();
      await prefs.setString('last_notification_date__batch', today);
    }
    debugPrint('Sent aggregated over-limit notification: $body');
  } catch (e) {
    debugPrint('showAggregatedOverLimitNotification error: $e');
  }
}

// ═══════════════════════════════════════════════
// セクション⑨: キャラクター・好感度の管理関数
// ═══════════════════════════════════════════════
