import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dart:async';
import 'dart:convert';
import 'package:awesome_notifications/awesome_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'pages/settings_page.dart';
import 'pages/youtube_warning_page.dart';
import 'pages/result_story_page.dart';
import 'pages/tutorial_page.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:audioplayers/audioplayers.dart';

// --- カラーパレット ---
const Color kPrimaryColor = Color(0xFF0F172A); // deep slate
const Color kAccentColor = Color(0xFFFF6B6B); // coral accent
const Color kCardColor = Color(0x99FFFFFF); // 60% opacity
const Color kTrackColor = Color(0xFFE6EEF6); // progress track
const Color kScaffoldBg = Color(0xFFF4F6F8);
const int kDailyResultNotificationId = 9001;
const int kAffectionMin = 0;
const int kAffectionMax = 100;
const int kAffectionDefault = 50;
const int kNotifyUsageThresholdMs =
    30 * 60 * 1000; // 30 minutes gap required between notifications

/// --- 追加: グローバル Navigator / RootScreen キー（通知から遷移するため） ---
final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
final GlobalKey rootScreenKey = GlobalKey();

// 警告オーバーレイの連続表示を防ぐためのフラグとタイムスタンプ
bool _isWarningOverlayVisible = false;
DateTime? _lastWarningOverlayAt;
const Duration kWarningOverlayDebounce = Duration(seconds: 5);

Future<void> initNotifications() async {
  // Android チャネル作成
  await AwesomeNotifications().initialize('resource://mipmap/ic_launcher', [
    NotificationChannel(
      channelKey: 'usage_channel',
      channelName: 'Usage Notifications',
      channelDescription: '使用制限通知',
      importance: NotificationImportance.High,
      channelShowBadge: true,
    ),
  ], debug: false);

  // Set listeners using the newer Awesome Notifications API (streams replaced by static/global methods)
  try {
    AwesomeNotifications().setListeners(
      onActionReceivedMethod: NotificationController.onActionReceivedMethod,
      onNotificationCreatedMethod:
          NotificationController.onNotificationCreatedMethod,
      onNotificationDisplayedMethod:
          NotificationController.onNotificationDisplayedMethod,
      onDismissActionReceivedMethod:
          NotificationController.onDismissActionReceivedMethod,
    );
  } catch (e) {
    debugPrint('notification action handler setup error: $e');
  }
}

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
      'Skipping notification for $appKey: usage increase < 30 minutes (current: $currentUsageMillis ms)',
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
    debugPrint('Sent aggregated over-limit notification: $body');
  } catch (e) {
    debugPrint('showAggregatedOverLimitNotification error: $e');
  }
}

Future<String> loadSelectedCharacterId() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('selected_character') ?? 'default';
  } catch (e) {
    debugPrint('loadSelectedCharacterId error: $e');
    return 'default';
  }
}

int _clampAffection(int v) => v.clamp(kAffectionMin, kAffectionMax);

String getCharacterDisplayName(String characterId) {
  switch (characterId) {
    case '星響':
      return '星響';
    case '琴野葉 胡兎':
      return '琴野葉 胡兎';
    case '飛燕':
      return '飛燕';
    case '秘書ちゃん':
      return '秘書ちゃん';
    default:
      return characterId;
  }
}

Future<int> loadAffection(String characterId) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt('affection_$characterId') ?? kAffectionDefault;
  } catch (e) {
    debugPrint('loadAffection error: $e');
    return kAffectionDefault;
  }
}

Future<int> changeAffection(String characterId, int delta) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final current = prefs.getInt('affection_$characterId') ?? kAffectionDefault;
    final next = _clampAffection(current + delta);
    await prefs.setInt('affection_$characterId', next);
    return next;
  } catch (e) {
    debugPrint('changeAffection error: $e');
    return kAffectionDefault;
  }
}

// Get today's date string (YYYY-MM-DD)
String _getTodayString() {
  final now = DateTime.now();
  return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
}

// Check if we should send an over-limit notification
// Returns true if usage has increased since last notification or if it's a new day
Future<bool> shouldSendOverLimitNotification(
  String appKey,
  int currentUsageMillis,
) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final today = _getTodayString();
    final lastNotificationDate = prefs.getString(
      'last_notification_date_$appKey',
    );

    // If it's a new day, reset and allow notification
    if (lastNotificationDate != today) {
      return true;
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

// Record that a notification was sent for an app
Future<void> recordNotificationSent(
  String appKey,
  int currentUsageMillis,
) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final today = _getTodayString();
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
int _calcAffectionDelta(List<DailyUsageEntry> entries) {
  if (entries.isEmpty) return 0;
  final totalLimitMs = entries.fold<int>(
    0,
    (p, e) => p + (e.limitMinutes * 60000),
  );
  if (totalLimitMs == 0) return 0;
  final totalUsageMs = entries.fold<int>(0, (p, e) => p + e.usageMs);
  final overCount =
      entries.where((e) => e.usageMs > e.limitMinutes * 60000).length;
  final usageRatio = totalUsageMs / totalLimitMs;

  if (overCount == 0 && usageRatio <= 0.7) return 3; // しっかり守れた
  if (overCount <= 1 && usageRatio <= 1.0) return 1; // ほぼ守れた
  if (overCount >= 2 || usageRatio > 1.2) return -3; // だいぶオーバー
  return -1; // すこしオーバー
}

// Check if a new day has started and update affection if needed
Future<void> _checkAndUpdateDailyAffection(
  String characterId,
  List<DailyUsageEntry> entries,
) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final today = _getTodayString();
    final lastDate = prefs.getString('last_result_date_$characterId');

    // Only update if it's a new day
    if (lastDate != today) {
      // Calculate delta based on today's usage
      final delta = _calcAffectionDelta(entries);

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

// Load yesterday's affection delta
Future<int> loadLastAffectionDelta(String characterId) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt('last_affection_delta_$characterId') ?? 0;
  } catch (e) {
    debugPrint('loadLastAffectionDelta error: $e');
    return 0;
  }
}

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

Future<void> scheduleDailyResultNotification(
  TimeOfDay time, {
  String? previewText,
}) async {
  try {
    // Ensure notification permission is granted (Android 13+ requires runtime permission)
    final allowed = await AwesomeNotifications().isNotificationAllowed();
    if (!allowed) {
      final req = await AwesomeNotifications().requestPermissionToSendNotifications();
      if (req != true) {
        debugPrint('scheduleDailyResultNotification: permission denied');
        return;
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
        payload: const {'route': 'daily_result'},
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
    debugPrint('Scheduled daily result notification at ${time.hour}:${time.minute.toString().padLeft(2, '0')} tz=$timeZone');
  } catch (e) {
    debugPrint('scheduleDailyResultNotification error: $e');
  }
}

/// Notification controller: static callbacks required by awesome_notifications
class NotificationController {
  @pragma('vm:entry-point')
  static Future<void> onNotificationCreatedMethod(
    ReceivedNotification receivedNotification,
  ) async {
    // Optional: handle when notification is created
    debugPrint('Notification created: ${receivedNotification.toMap()}');
  }

  @pragma('vm:entry-point')
  static Future<void> onNotificationDisplayedMethod(
    ReceivedNotification receivedNotification,
  ) async {
    // Optional: handle when notification is displayed
    debugPrint('Notification displayed: ${receivedNotification.toMap()}');
  }

  @pragma('vm:entry-point')
  static Future<void> onDismissActionReceivedMethod(
    ReceivedAction receivedAction,
  ) async {
    // Optional: handle dismiss actions
    debugPrint('Notification dismissed: ${receivedAction.toMap()}');
  }

  @pragma('vm:entry-point')
  static Future<void> onActionReceivedMethod(
    ReceivedAction receivedAction,
  ) async {
    try {
      final Map<String, String> pl = Map<String, String>.from(
        receivedAction.payload ?? {},
      );
      final String? payloadId = pl['characterId'];
      final String? imageUrl = pl['imageUrl'];
      final String? appKey = pl['appKey'];
      final String? route = pl['route'];
      final int? currentUsage =
          pl['currentUsageMillis'] != null
              ? int.tryParse(pl['currentUsageMillis']!)
              : null;

      // Daily result notification routes straight to the result screen
      if (pl['route'] == 'daily_result') {
        navigatorKey.currentState?.push(
          MaterialPageRoute(builder: (_) => const DailyResultPage()),
        );
        return;
      }

      // Story route: open story view first
      if (route == 'story') {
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

// main() の起動前に初期化を呼ぶ（既に main() がある場合は該当箇所に await initNotifications() を追加してください）
void main() async {
  WidgetsFlutterBinding.ensureInitialized();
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
  // 起動時にカスタムアプリ設定をネイティブへ同期
  try {
    await syncCustomAppsToNative();
  } catch (e) {
    debugPrint('initial syncCustomAppsToNative failed: $e');
  }
  runApp(const MyApp());
}

const platform = MethodChannel('com.example.usage_stats');
final EventChannel _eventsChannel = EventChannel(
  'com.example.usage_stats/events',
);

// Single-event stream where each event is a Map<String, dynamic> containing appKey and usageMs
final StreamController<Map<String, dynamic>> _usageEventController =
    StreamController.broadcast();

Stream<Map<String, dynamic>> get usageEventsStream =>
    _usageEventController.stream;

// フォールバック用: 単発の超過通知は使用しない（オーバーレイシステムに統一）

// --- 警告オーバーレイの集約バッファ ---
final List<Map<String, dynamic>> _overlayBuffer = [];
Timer? _overlayBufferTimer;

void _enqueueOverlay(Map<String, dynamic> item) {
  _overlayBuffer.add(item);
  _overlayBufferTimer?.cancel();
  // 1.5秒で集約して1回だけ表示（近接イベントをまとめる）
  _overlayBufferTimer = Timer(const Duration(milliseconds: 1500), _flushOverlayBuffer);
}

Future<void> _flushOverlayBuffer() async {
  try {
    if (navigatorKey.currentContext == null) return;
    // すでに表示中、または直近のデバウンス内ならスキップ
    final now = DateTime.now();
    if (_isWarningOverlayVisible) return;
    if (_lastWarningOverlayAt != null &&
        now.difference(_lastWarningOverlayAt!) < kWarningOverlayDebounce) {
      return;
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

    final characterImagePath = await _getSelectedCharacterAssetPath(prefs);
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
    YouTubeWarningPage.show(
      navigatorKey.currentContext!,
      characterImagePath: characterImagePath,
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
      },
    );
  } catch (e) {
    debugPrint('_flushOverlayBuffer error: $e');
  }
}

Future<String?> _getSelectedCharacterAssetPath(SharedPreferences prefs) async {
  try {
    final savedChar = prefs.getString('selected_character') ?? 'default';
    final lower = savedChar.toLowerCase();
    if (savedChar.contains('飛燕') || lower.contains('hien')) {
      return 'assets/images/characters/hien.png';
    } else if (savedChar.contains('琴野') || lower.contains('kotonoha') || savedChar.contains('胡兎')) {
      return 'assets/images/characters/kotonoha_koto.png';
    } else if (savedChar.contains('秘書') || lower.contains('hisyo') || lower.contains('hisho')) {
      return 'assets/images/characters/hisyo.png';
    } else if (savedChar.contains('星響') || lower.contains('hibiki')) {
      return 'assets/images/characters/hibiki.png';
    }
    return null;
  } catch (_) {
    return null;
  }
}

void _bindNativeEventChannel() {
  _eventsChannel.receiveBroadcastStream().listen(
    (dynamic event) {
      try {
        final map = Map<String, dynamic>.from(event as Map);
        _usageEventController.add(map);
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
            if ((resolvedName == null || resolvedName.isEmpty) && key != null && key.isNotEmpty) {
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
        final String? imageUrl = args['imageUrl'] as String?;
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
                appName ?? (appKey != null ? await resolveAppDisplayName(appKey, prefs: prefs) : 'アプリ');

            // Check if hard mode is enabled
            final hardModeEnabled =
                prefs.getBool('flutter.hard_mode_enabled') ?? false;

            if (hardModeEnabled && resolvedName.isNotEmpty && limitMinutes != null) {
              // ハードモード有効: 警告ページを表示（集約に委譲）
              debugPrint('Dart: Hard mode enabled, enqueue warning for aggregation');
              final keyForOverlay = appKey ?? '';
              final usageForOverlay = currentUsage ?? 0;
              final limitForOverlay = limitMinutes;
              _enqueueOverlay({
                'appKey': keyForOverlay,
                'appName': resolvedName,
                'currentUsageMillis': usageForOverlay,
                'limitMinutes': limitForOverlay,
              });
            } else {
              // 通常モードまたは超過情報なし: 会話ページに遷移
              debugPrint('Dart: navigating to ConversationPage for $target');
              // Ensure tab selection (switch to conversation tab)
              (rootScreenKey.currentState as dynamic)?.switchToConversation();
              navigatorKey.currentState?.push(
                MaterialPageRoute(
                  builder:
                      (_) => ConversationPage(
                        characterId: target,
                        imageUrl: imageUrl,
                        overLimitAppName: resolvedName,
                        overLimitAppKey: appKey,
                        currentUsageMillis: currentUsage,
                        limitMinutes: limitMinutes,
                      ),
                ),
              );
            }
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
        final normalized = items
            .whereType<Map>()
            .map((m) => {
                  'appKey': (m['appKey'] ?? m['id'] ?? '').toString(),
                  'currentUsageMillis': (m['currentUsageMillis'] is int)
                      ? m['currentUsageMillis']
                      : (m['currentUsageMillis'] is double)
                          ? (m['currentUsageMillis'] as double).toInt()
                          : int.tryParse('${m['currentUsageMillis'] ?? 0}') ?? 0,
                  'limitMinutes': (m['limitMinutes'] is int)
                      ? m['limitMinutes']
                      : (m['limitMinutes'] is double)
                          ? (m['limitMinutes'] as double).toInt()
                          : int.tryParse('${m['limitMinutes'] ?? 0}') ?? 0,
                })
            .toList();
        final payloadId = await loadSelectedCharacterId();
        await showAggregatedOverLimitNotification(normalized, payload: payloadId);
      } catch (e) {
        debugPrint('notifyOverLimitBatch handler error: $e');
      }
    }
    // 単発の超過通知（フォールバック集約用）。短時間に複数来た場合はまとめて送る。
    else if (call.method == 'notifyOverLimit') {
      try {
        final Map<dynamic, dynamic> m = (call.arguments as Map<dynamic, dynamic>? ?? {});
        final item = {
          'appKey': (m['appKey'] ?? m['id'] ?? '').toString(),
          'currentUsageMillis': (m['currentUsageMillis'] is int)
              ? m['currentUsageMillis']
              : (m['currentUsageMillis'] is double)
                  ? (m['currentUsageMillis'] as double).toInt()
                  : int.tryParse('${m['currentUsageMillis'] ?? 0}') ?? 0,
          'limitMinutes': (m['limitMinutes'] is int)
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

Future<bool> requestUsageAccess() async {
  try {
    final res = await platform.invokeMethod<bool>('requestUsageAccess');
    return res == true;
  } catch (e) {
    debugPrint('requestUsageAccess error: $e');
    return false;
  }
}

Future<bool> isMonitoringRunning() async {
  try {
    final res = await platform.invokeMethod<bool>('isMonitoringRunning');
    return res == true;
  } catch (e) {
    debugPrint('isMonitoringRunning error: $e');
    return false;
  }
}

class AppLimitCard extends StatefulWidget {
  final String appName;
  final IconData icon;
  final int currentUsageMillis;
  final int minMinutes;
  final int maxMinutes;
  final int minutes;
  final ValueChanged<int> onChanged;

  const AppLimitCard({
    super.key,
    required this.appName,
    required this.icon,
    required this.currentUsageMillis,
    required this.minMinutes,
    required this.maxMinutes,
    required this.minutes,
    required this.onChanged,
  });

  @override
  State<AppLimitCard> createState() => _AppLimitCardState();
}

class _AppLimitCardState extends State<AppLimitCard> {
  double _knobPos = 0.0; // 0..1

  @override
  void initState() {
    super.initState();
    _knobPos =
        (widget.minutes - widget.minMinutes) /
        (widget.maxMinutes - widget.minMinutes);
  }

  void _updateFromDx(Offset localPosition, double width) {
    double nx = (localPosition.dx / width).clamp(0.0, 1.0);
    setState(() {
      _knobPos = nx;
      final raw =
          widget.minMinutes +
          (_knobPos * (widget.maxMinutes - widget.minMinutes));
      final minutes =
          (((raw / 10).round()) * 10)
              .clamp(widget.minMinutes, widget.maxMinutes)
              .toInt();
      widget.onChanged(minutes);
    });
  }

  @override
  void didUpdateWidget(covariant AppLimitCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    _knobPos =
        (widget.minutes - widget.minMinutes) /
        (widget.maxMinutes - widget.minMinutes);
  }

  @override
  Widget build(BuildContext context) {
    String formatMillis(int ms) {
      final minutes = ms ~/ 60000;
      final seconds = (ms % 60000) ~/ 1000;
      return '$minutes分$seconds秒';
    }

    return Card(
      color: kCardColor,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(widget.icon, size: 28, color: kPrimaryColor),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    widget.appName,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                Text(
                  '${widget.currentUsageMillis ~/ 60000}分',
                  style: const TextStyle(color: Colors.black54),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    formatMillis(widget.currentUsageMillis),
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '残り ${formatMillis((widget.minutes * 60 * 1000 - widget.currentUsageMillis).clamp(0, widget.minutes * 60 * 1000))}',
                    style: const TextStyle(color: Colors.black54),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                final knobX = _knobPos * width;
                return GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onPanDown: (e) => _updateFromDx(e.localPosition, width),
                  onPanUpdate: (e) => _updateFromDx(e.localPosition, width),
                  child: Stack(
                    alignment: Alignment.centerLeft,
                    children: [
                      Container(
                        height: 10,
                        width: double.infinity,
                        decoration: BoxDecoration(
                          color: kTrackColor,
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                      FractionallySizedBox(
                        widthFactor: _knobPos,
                        child: Container(
                          height: 10,
                          decoration: BoxDecoration(
                            color: kAccentColor,
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ),
                      ),
                      Positioned(
                        left: (knobX - 12).clamp(0.0, width - 24),
                        child: Container(
                          width: 24,
                          height: 24,
                          decoration: BoxDecoration(
                            color: kPrimaryColor,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.black12),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black12,
                                blurRadius: 6,
                                offset: Offset(0, 3),
                              ),
                            ],
                          ),
                          child: const Center(
                            child: Icon(
                              Icons.drag_handle,
                              size: 12,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('制限: ${widget.minutes} 分'),
                Text(
                  '${widget.minMinutes}分 - ${widget.maxMinutes}分',
                  style: const TextStyle(color: Colors.black45),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _DailyAppMeta {
  final String id;
  final String name;
  final IconData icon;
  final int defaultLimitMinutes;
  const _DailyAppMeta({
    required this.id,
    required this.name,
    required this.icon,
    required this.defaultLimitMinutes,
  });
}

class DailyUsageEntry {
  // ignore: library_private_types_in_public_api
  final _DailyAppMeta meta;
  final int usageMs;
  final int limitMinutes;

  const DailyUsageEntry({
    required this.meta,
    required this.usageMs,
    required this.limitMinutes,
  });

  double get progress =>
      limitMinutes == 0 ? 0 : (usageMs / (limitMinutes * 60000)).clamp(0, 2.0);
  Duration get usageDuration => Duration(milliseconds: usageMs);
}

const List<_DailyAppMeta> _kDailyApps = [
  _DailyAppMeta(
    id: 'youtube',
    name: 'YouTube',
    icon: Icons.play_circle_fill,
    defaultLimitMinutes: 180,
  ),
  _DailyAppMeta(
    id: 'instagram',
    name: 'Instagram',
    icon: Icons.camera_alt,
    defaultLimitMinutes: 60,
  ),
  _DailyAppMeta(
    id: 'twitter',
    name: 'Twitter',
    icon: Icons.chat_bubble_outline,
    defaultLimitMinutes: 60,
  ),
  _DailyAppMeta(
    id: 'tiktok',
    name: 'TikTok',
    icon: Icons.music_note,
    defaultLimitMinutes: 60,
  ),
];

Future<Map<String, int>> _fetchUsageSnapshot() async {
  try {
    final dynamic map = await platform.invokeMethod(
      'getLastRecordedUsageTimes',
    );
    if (map is Map) {
      return Map<String, int>.fromEntries(
        map.entries.map(
          (e) => MapEntry(
            e.key.toString(),
            (e.value is int)
                ? e.value as int
                : int.tryParse(e.value.toString()) ?? 0,
          ),
        ),
      );
    }
    final dynamic val = await platform.invokeMethod('getLastRecordedUsageTime');
    if (val is int) {
      return {'youtube': val};
    }
  } catch (e) {
    debugPrint('fetchUsageSnapshot error: $e');
  }
  return {};
}

Future<List<_DailyAppMeta>> _loadCustomApps(SharedPreferences prefs) async {
  final list = prefs.getStringList('custom_apps') ?? [];
  final result = <_DailyAppMeta>[];
  for (final s in list) {
    try {
      final map = json.decode(s) as Map<String, dynamic>;
      // ID はパッケージ名を想定。古い保存形式でも id を使用。
      final String id = (map['id'] ?? map['package'] ?? '').toString();
      final String name = (map['name'] ?? id).toString();
      result.add(_DailyAppMeta(
        id: id,
        name: name,
        icon: Icons.apps,
        defaultLimitMinutes: (map['limit'] as int?) ?? 60,
      ));
    } catch (e) {
      debugPrint('loadCustomApps decode error: $e');
    }
  }
  return result;
}

// ネイティブ側へカスタムアプリ一覧を同期（setCustomApps 実装がある場合）
Future<void> syncCustomAppsToNative() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList('custom_apps') ?? [];
    final apps = <Map<String, dynamic>>[];
    for (final s in list) {
      try {
        final map = json.decode(s) as Map<String, dynamic>;
        final item = <String, dynamic>{
          'id': map['id'],
          'name': map['name'],
          'limit': map['limit'] ?? 60,
        };
        if (map.containsKey('package')) item['package'] = map['package'];
        apps.add(item);
      } catch (e) {
        debugPrint('syncCustomAppsToNative decode error: $e');
      }
    }
    await platform.invokeMethod('setCustomApps', {'apps': apps});
    debugPrint('Synced custom apps to native: ${apps.length} items');
  } catch (e) {
    debugPrint('syncCustomAppsToNative error: $e');
  }
}

Future<List<DailyUsageEntry>> loadDailyUsageEntries() async {
  final usage = await _fetchUsageSnapshot();
  final prefs = await SharedPreferences.getInstance();

  // Load custom apps and combine with default apps
  final customApps = await _loadCustomApps(prefs);
  final allApps = [..._kDailyApps, ...customApps];

  return allApps.map((meta) {
    final limit = prefs.getInt('limit_${meta.id}') ?? meta.defaultLimitMinutes;
    final ms = usage[meta.id] ?? 0;
    return DailyUsageEntry(meta: meta, usageMs: ms, limitMinutes: limit);
  }).toList();
}

Future<String> resolveAppDisplayName(String appKey, {SharedPreferences? prefs}) async {
  if (appKey.isEmpty) return 'アプリ';
  final defaultMeta = _kDailyApps.firstWhere(
    (m) => m.id == appKey,
    orElse: () => const _DailyAppMeta(id: '', name: '', icon: Icons.apps, defaultLimitMinutes: 0),
  );
  if (defaultMeta.id.isNotEmpty) return defaultMeta.name;

  final p = prefs ?? await SharedPreferences.getInstance();
  final custom = await _loadCustomApps(p);
  final found = custom.firstWhere(
    (m) => m.id == appKey,
    orElse: () => const _DailyAppMeta(id: '', name: '', icon: Icons.apps, defaultLimitMinutes: 0),
  );
  if (found.id.isNotEmpty) return found.name;
  return appKey;
}

class DailyResultPage extends StatefulWidget {
  const DailyResultPage({super.key});

  @override
  State<DailyResultPage> createState() => _DailyResultPageState();
}

class _DailyResultPageState extends State<DailyResultPage> {
  bool _loading = true;
  List<DailyUsageEntry> _entries = const [];
  TimeOfDay? _scheduledTime;
  String _characterId = 'default';
  int _affection = kAffectionDefault;
  int _yesterdayDelta = 0;
  StreamSubscription<Map<String, dynamic>>? _usageSub;

  @override
  void initState() {
    super.initState();
    _load();
    _subscribeUsageEvents();
  }

  void _subscribeUsageEvents() {
    _usageSub = usageEventsStream.listen((event) async {
      try {
        final String? appKey = event['appKey'] as String?;
        final int? usageMs =
            (event['usageMs'] is int)
                ? event['usageMs'] as int
                : (event['usageMs'] is double
                    ? (event['usageMs'] as double).toInt()
                    : null);
        if (appKey == null || usageMs == null) return;
        if (!mounted) return;

        // 既存エントリ更新または新規アプリを追加
        final idx = _entries.indexWhere((e) => e.meta.id == appKey);
        if (idx != -1) {
          setState(() {
            final e = _entries[idx];
            final updated = DailyUsageEntry(
              meta: e.meta,
              usageMs: usageMs,
              limitMinutes: e.limitMinutes,
            );
            final list = List<DailyUsageEntry>.from(_entries);
            list[idx] = updated;
            _entries = list;
          });
        } else {
          try {
            final prefs = await SharedPreferences.getInstance();
            final resolvedName = await resolveAppDisplayName(appKey, prefs: prefs);
            final limit = prefs.getInt('limit_$appKey') ?? 60;
            if (!mounted) return;
            setState(() {
              final newEntry = DailyUsageEntry(
                meta: _DailyAppMeta(
                  id: appKey,
                  name: resolvedName,
                  icon: Icons.apps,
                  defaultLimitMinutes: limit,
                ),
                usageMs: usageMs,
                limitMinutes: limit,
              );
              _entries = [..._entries, newEntry];
            });
          } catch (e) {
            debugPrint('usageEventsStream new app error: $e');
          }
        }
      } catch (e) {
        debugPrint('usageEventsStream update error: $e');
      }
    });
  }

  @override
  void dispose() {
    _usageSub?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final entries = await loadDailyUsageEntries();
    final time = await loadDailyResultNotificationTime();
    final charId = await loadSelectedCharacterId();

    // Check if it's a new day and update affection accordingly
    await _checkAndUpdateDailyAffection(charId, entries);

    // Load current affection (after potential update)
    final affection = await loadAffection(charId);

    // Load yesterday's delta
    final yesterdayDelta = await loadLastAffectionDelta(charId);

    if (!mounted) return;
    setState(() {
      _entries = entries;
      _scheduledTime = time;
      _characterId = charId;
      _affection = affection;
      _yesterdayDelta = yesterdayDelta;
      _loading = false;
    });
  }

  int get _totalMs => _entries.fold(0, (p, e) => p + e.usageMs);

  String _formatDuration(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60);
    return h > 0 ? '${h}時間${m}分' : '${m}分';
  }

  Future<void> _pickTime() async {
    final now = TimeOfDay.now();
    final initial = _scheduledTime ?? now;
    final picked = await showTimePicker(
      context: context,
      initialTime: initial,
      builder:
          (ctx, child) => MediaQuery(
            data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true),
            child: child!,
          ),
    );
    if (picked != null) {
      await scheduleDailyResultNotification(
        picked,
        previewText: '今日の利用時間を振り返りましょう',
      );
      if (!mounted) return;
      setState(() => _scheduledTime = picked);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('毎日のリザルト通知を ${picked.format(context)} に設定しました')),
      );
    }
  }

  Future<void> _sendNow() async {
    await AwesomeNotifications().createNotification(
      content: NotificationContent(
        id: DateTime.now().millisecondsSinceEpoch.remainder(100000),
        channelKey: 'usage_channel',
        title: '今日のリザルト',
        body: '1日の振り返りを確認しよう',
        icon: 'resource://mipmap/ic_launcher',
        payload: const {'route': 'daily_result'},
      ),
    );
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('テスト通知を送信しました')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body:
          _loading
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    GestureDetector(
                      onTap: () async {
                        final result = await Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const ResultStoryPage(),
                          ),
                        );
                        if (result == 'open_total') {
                          // Show previous detailed total view
                          if (!mounted) return;
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => WeeklyStatsPage(entries: _entries),
                            ),
                          );
                        }
                      },
                      child: Card(
                        color: Colors.white.withOpacity(0.60),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                '今日の合計',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 16,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                _formatDuration(
                                  Duration(milliseconds: _totalMs),
                                ),
                                style: const TextStyle(
                                  fontSize: 28,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text('${_entries.length}件のアプリを集計'),
                              const SizedBox(height: 8),
                              const Text(
                                'タップで詳細を表示',
                                style: TextStyle(
                                  color: Colors.black45,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Card(
                      color: Colors.white.withOpacity(0.60),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              '好感度',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              getCharacterDisplayName(_characterId),
                              style: const TextStyle(
                                fontSize: 14,
                                color: Colors.black54,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(
                                  child: LinearProgressIndicator(
                                    value: _affection / kAffectionMax,
                                    minHeight: 10,
                                    backgroundColor: kTrackColor,
                                    valueColor:
                                        const AlwaysStoppedAnimation<Color>(
                                          kAccentColor,
                                        ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Text('$_affection'),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Card(
                      color: Colors.white.withOpacity(0.60),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              '昨日のリザルト',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              getCharacterDisplayName(_characterId),
                              style: const TextStyle(
                                fontSize: 14,
                                color: Colors.black54,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: kCardColor,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  const Text(
                                    '好感度変化',
                                    style: TextStyle(color: Colors.black54),
                                  ),
                                  Text(
                                    _yesterdayDelta == 0
                                        ? '変化なし'
                                        : (_yesterdayDelta > 0
                                            ? '+$_yesterdayDelta'
                                            : '$_yesterdayDelta'),
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 16,
                                      color:
                                          _yesterdayDelta >= 0
                                              ? Colors.green
                                              : kAccentColor,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    ..._entries.map((e) => _DailyUsageCard(entry: e)).toList(),
                    const SizedBox(height: 12),
                    Card(
                      color: Colors.white.withOpacity(0.60),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'リザルト通知の時間',
                              style: TextStyle(fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  _scheduledTime != null
                                      ? _scheduledTime!.format(context)
                                      : '未設定',
                                ),
                                TextButton.icon(
                                  onPressed: _pickTime,
                                  icon: const Icon(Icons.schedule),
                                  label: const Text('時間を変更'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            ElevatedButton.icon(
                              onPressed: _sendNow,
                              icon: const Icon(Icons.notifications_active),
                              label: const Text('今すぐテスト通知'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
    );
  }
}

/// 週間統計ページ
class WeeklyStatsPage extends StatefulWidget {
  final List<DailyUsageEntry> entries;
  const WeeklyStatsPage({super.key, required this.entries});

  @override
  State<WeeklyStatsPage> createState() => _WeeklyStatsPageState();
}

class _WeeklyStatsPageState extends State<WeeklyStatsPage> {
  String _formatDuration(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60);
    return h > 0 ? '${h}時間${m}分' : '${m}分';
  }

  bool _isTimeKept(DailyUsageEntry entry) {
    return entry.usageMs <= entry.limitMinutes * 60000;
  }

  @override
  Widget build(BuildContext context) {
    final totalUsageMs = widget.entries.fold<int>(0, (p, e) => p + e.usageMs);
    final keptCount = widget.entries.where((e) => _isTimeKept(e)).length;

    return Scaffold(
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // 1週間の統計サマリー
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '1週間の統計',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '合計利用時間',
                            style: TextStyle(color: Colors.black54),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _formatDuration(
                              Duration(milliseconds: totalUsageMs),
                            ),
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          const Text(
                            '時間管理',
                            style: TextStyle(color: Colors.black54),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '$keptCount/${widget.entries.length}件達成',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                              color:
                                  keptCount == widget.entries.length
                                      ? Colors.green
                                      : kAccentColor,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // アプリごとの詳細
          const Text(
            'アプリごとの利用状況',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
          const SizedBox(height: 12),
          ...widget.entries.map((entry) {
            final kept = _isTimeKept(entry);
            final usage = Duration(milliseconds: entry.usageMs);
            return Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              CircleAvatar(
                                backgroundColor: kPrimaryColor,
                                child: Icon(
                                  entry.meta.icon,
                                  color: Colors.white,
                                  size: 20,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      entry.meta.name,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      '制限: ${entry.limitMinutes}分',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: Colors.black45,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              kept ? '達成' : 'オーバー',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: kept ? Colors.green : kAccentColor,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${usage.inMinutes}分使用',
                              style: const TextStyle(
                                fontSize: 12,
                                color: Colors.black54,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    LinearProgressIndicator(
                      value: (entry.usageMs / (entry.limitMinutes * 60000))
                          .clamp(0.0, 1.0),
                      minHeight: 6,
                      backgroundColor: kTrackColor,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        kept ? Colors.green : kAccentColor,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }).toList(),
        ],
      ),
    );
  }
}

class _DailyUsageCard extends StatelessWidget {
  final DailyUsageEntry entry;
  const _DailyUsageCard({required this.entry});

  @override
  Widget build(BuildContext context) {
    final used = entry.usageDuration;
    final limit = Duration(minutes: entry.limitMinutes);
    final over = used > limit;
    final percent = entry.progress.clamp(0.0, 1.5);

    return Card(
      color: Colors.white.withOpacity(0.60),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: kPrimaryColor,
                  child: Icon(entry.meta.icon, color: Colors.white),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    entry.meta.name,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                Text('${entry.limitMinutes}分'),
              ],
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: percent > 1.0 ? 1.0 : percent,
              minHeight: 8,
              backgroundColor: kTrackColor,
              valueColor: AlwaysStoppedAnimation<Color>(
                over ? kAccentColor : kPrimaryColor,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '利用 ${used.inMinutes}分 / 制限 ${entry.limitMinutes}分',
              style: TextStyle(color: over ? kAccentColor : Colors.black54),
            ),
          ],
        ),
      ),
    );
  }
}

/// --- 追加: RootScreen（ボトムナビ） ---
class RootScreen extends StatefulWidget {
  const RootScreen({super.key});
  @override
  State<RootScreen> createState() => _RootScreenState();
}

class _RootScreenState extends State<RootScreen> {
  // 0: ホーム, 1: 会話, 2: 制限設定, 3: キャラ, 4: ストア
  int _selectedIndex = 0; // ホーム（リザルト）を初期表示

  // HomePage は既存の制限設定 UI（ファイル内で定義済み）を使う
  late final List<Widget> _pages = <Widget>[
    const DailyResultPage(),
    TutorialPage(
      onOpenSettings: switchToSettings,
      onOpenCharacters: switchToCharacters,
    ),
    const ConversationTab(),
    SettingsPage(),
    const PlaceholderCharactersTab(),
    const PlaceholderStoreTab(),
  ];

  void _onTap(int index) => setState(() => _selectedIndex = index);

  // 外部から呼べるようにタブ切り替えメソッドを公開
  void switchToCharacters() {
    setState(() {
      _selectedIndex = 4;
    });
  }

  // Ensure we can switch to the Conversation tab programmatically
  void switchToConversation() {
    setState(() {
      _selectedIndex = 2;
    });
  }

  // チュートリアルから設定画面に移動するメソッド
  void switchToSettings() {
    setState(() {
      _selectedIndex = 3;
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _checkUsagePermission(),
    );
  }

  Future<void> _checkUsagePermission() async {
    try {
      final bool has =
          await platform.invokeMethod<bool>('hasUsagePermission') ?? false;
      debugPrint('hasUsagePermission: $has');
      if (!has && mounted) {
        // show a snackbar so the user immediately notices the missing permission
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('使用履歴アクセスが未許可です。設定を開んでください')),
        );
        _promptForUsagePermission();
      } else if (has && mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('使用履歴アクセスが許可されています')));
      }
    } catch (e) {
      debugPrint('checkUsagePermission error: $e');
    }
  }

  void _promptForUsagePermission() {
    showDialog(
      context: context,
      builder:
          (ctx) => AlertDialog(
            title: const Text('権限が必要です'),
            content: const Text('アプリの使用状況アクセス許可が必要です。設定画面を開きますか？'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('あとで'),
              ),
              TextButton(
                onPressed: () async {
                  Navigator.of(ctx).pop();
                  await requestUsageAccess();
                },
                child: const Text('設定を開く'),
              ),
            ],
          ),
    );
  }

  void _showDebugSheet() async {
    String displayTitle = 'デバッグ通知を送信';
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString('selected_character');
      if (saved != null && saved.isNotEmpty)
        displayTitle = '$savedからメッセージが来ているよ！';
    } catch (_) {}

    if (!mounted) return;

    showModalBottomSheet(
      context: context,
      builder: (ctx) {
        return SafeArea(
          child: Wrap(
            children: [
              ListTile(
                leading: const Icon(Icons.notifications_active),
                title: Text(displayTitle),
                subtitle: const Text('payload: char_001'),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  String payloadId = 'default';
                  try {
                    final prefs = await SharedPreferences.getInstance();
                    final saved = prefs.getString('selected_character');
                    if (saved != null && saved.isNotEmpty) payloadId = saved;
                  } catch (_) {}

                  final String displayName = payloadId;
                  final String body = 'この通知をタップしてメッセージを聞こう';
                  await showNotification(
                    '$displayNameからメッセージが来ているよ！',
                    body,
                    payload: payloadId,
                  );
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('デバッグ通知を送信しました')),
                    );
                  }
                },
              ),
              ListTile(
                leading: const Icon(Icons.open_in_new),
                title: const Text('キャラクター詳細へ直接遷移'),
                subtitle: const Text('char_001 を表示'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  // タブをキャラに切替して詳細ページを push
                  setState(() => _selectedIndex = 4);
                  Future.delayed(Duration.zero, () {
                    navigatorKey.currentState?.push(
                      MaterialPageRoute(
                        builder:
                            (_) => const CharacterDetailPage(
                              characterId: 'char_001',
                            ),
                      ),
                    );
                  });
                },
              ),
              ListTile(
                leading: const Icon(Icons.lock_open),
                title: const Text('Usage 権限を要求'),
                subtitle: const Text('端末の使用状況アクセス許可を開きます'),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  final ok = await requestUsageAccess();
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(ok ? '設定画面を開きました' : '設定画面を開けませんでした'),
                      ),
                    );
                  }
                },
              ),
              ListTile(
                leading: const Icon(Icons.play_arrow),
                title: const Text('常時監視を開始'),
                subtitle: const Text('フォアグラウンドサービスでイベントを受け取ります'),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  final ok = await startContinuousMonitoring(intervalMs: 5000);
                  if (mounted)
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(ok ? '監視を開始しました' : '監視の開始に失敗しました'),
                      ),
                    );
                },
              ),
              ListTile(
                leading: const Icon(Icons.stop),
                title: const Text('常時監視を停止'),
                subtitle: const Text('フォアグラウンドサービスを停止します'),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  final ok = await stopContinuousMonitoring();
                  if (mounted)
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(ok ? '監視を停止しました' : '監視の停止に失敗しました'),
                      ),
                    );
                },
              ),
              ListTile(
                leading: const Icon(Icons.schedule),
                title: const Text('15分ごとの集計をスケジュール'),
                subtitle: const Text('WorkManager を使って 15 分ごとに集計します'),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  final ok = await schedulePeriodicAggregation();
                  if (mounted)
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(ok ? '集計をスケジュールしました' : 'スケジュールに失敗しました'),
                      ),
                    );
                },
              ),
              ListTile(
                leading: const Icon(Icons.timer),
                title: const Text('[テスト] 20秒後に会話タブへ遷移'),
                subtitle: const Text('他のアプリを開いても遷移します'),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('20秒後に会話タブへ遷移します（他のアプリを開いてみてください）'),
                    ),
                  );
                  // 20秒後に会話タブへ強制遷移
                  Timer(const Duration(seconds: 20), () async {
                    if (mounted) {
                      try {
                        // アプリをフォアグラウンドに戻す
                        await platform
                            .invokeMethod('bringToForeground')
                            .catchError((e) {
                              debugPrint(
                                'bringToForeground failed (this is normal on first run): $e',
                              );
                              return null;
                            });
                        switchToConversation();
                        navigatorKey.currentState?.push(
                          MaterialPageRoute(
                            builder:
                                (_) => const ConversationPage(
                                  characterId: 'default',
                                ),
                          ),
                        );
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('画面を遷移しました')),
                        );
                      } catch (e) {
                        debugPrint('Test transition error: $e');
                        // フォアグラウンド処理失敗時も遷移は実行
                        switchToConversation();
                        navigatorKey.currentState?.push(
                          MaterialPageRoute(
                            builder:
                                (_) => const ConversationPage(
                                  characterId: 'default',
                                ),
                          ),
                        );
                      }
                    }
                  });
                },
              ),
              ListTile(
                leading: const Icon(Icons.close),
                title: const Text('閉じる'),
                onTap: () => Navigator.of(ctx).pop(),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          image: DecorationImage(
            image: AssetImage('assets/images/characters/osihaikei.png'),
            fit: BoxFit.cover,
          ),
        ),
        child: SafeArea(
          child: _selectedIndex >= _pages.length 
              ? Center(
                  child: Text('Error: Invalid index $_selectedIndex of ${_pages.length} pages'),
                )
              : IndexedStack(index: _selectedIndex, children: _pages),
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        onDestinationSelected: _onTap,
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), label: 'ホーム'),
          NavigationDestination(
            icon: Icon(Icons.school_outlined),
            label: 'チュートリアル',
          ),
          NavigationDestination(
            icon: Icon(Icons.chat_bubble_outline),
            label: '会話',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            label: '制限設定',
          ),
          NavigationDestination(icon: Icon(Icons.person_outline), label: 'キャラ'),
          NavigationDestination(
            icon: Icon(Icons.storefront_outlined),
            label: 'ストア',
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _showDebugSheet,
        tooltip: 'デバッグ',
        child: const Icon(Icons.bug_report),
      ),
    );
  }
}

/// シンプルなプレースホルダ（必要なら中身を置き換えてください）
class PlaceholderHomeTab extends StatelessWidget {
  const PlaceholderHomeTab({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Text(
          'ホームコンテンツをここに追加します',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      ),
    );
  }
}

class PlaceholderCharactersTab extends StatelessWidget {
  const PlaceholderCharactersTab({super.key});

  static const List<Map<String, String>> _characters = [
    {'id': '星響', 'name': '星響', 'subtitle': '夜空に憧れる少女ひびき'},
    {'id': '琴野葉 胡兎', 'name': '琴野葉 胡兎', 'subtitle': '元気いっぱいな女の子'},
    {'id': '飛燕', 'name': '飛燕', 'subtitle': '推しかりを造りし者'},
    {'id': '秘書ちゃん', 'name': '秘書ちゃん', 'subtitle': 'クールな秘書'},
    // 追加キャラをここに入れられます
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: ListView.separated(
        padding: const EdgeInsets.all(12),
        itemCount: _characters.length,
        separatorBuilder: (_, __) => const SizedBox(height: 8),
        itemBuilder: (context, index) {
          final char = _characters[index];
          return Card(
            child: ListTile(
              leading: CircleAvatar(
                // ネットワーク画像が失敗する可能性があるため、頭文字で表示
                child: Text(char['name']!.substring(0, 1)),
              ),
              title: Text(char['name'] ?? ''),
              subtitle: Text(char['subtitle'] ?? ''),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder:
                        (_) => CharacterDetailPage(characterId: char['id']!),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}

class PlaceholderStoreTab extends StatelessWidget {
  const PlaceholderStoreTab({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Text(
          'ストア画面をここに実装します',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      ),
    );
  }
}

/// 会話タブ: 簡易な会話一覧を表示し、タップで ConversationPage を開く
class ConversationTab extends StatelessWidget {
  const ConversationTab({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Card(
            color: Colors.white.withOpacity(0.60),
            child: ListTile(
              leading: const CircleAvatar(child: Text('胡')),
              title: const Text('琴野葉 胡兎'),
              subtitle: const Text(''),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder:
                        (_) => const ConversationPage(characterId: '琴野葉 胡兎'),
                  ),
                );
              },
            ),
          ),
          Card(
            color: Colors.white.withOpacity(0.60),
            child: ListTile(
              leading: const CircleAvatar(child: Text('響')),
              title: const Text('星響'),
              subtitle: const Text('夜空に憧れる少女ひびき'),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const ConversationPage(characterId: '星響'),
                  ),
                );
              },
            ),
          ),
          Card(
            color: Colors.white.withOpacity(0.60),
            child: ListTile(
              leading: const CircleAvatar(child: Text('飛')),
              title: const Text('飛燕'),
              subtitle: const Text('風が呼んでいる'),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const ConversationPage(characterId: '飛燕'),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// --- 追加: キャラクター詳細ページ（通知で遷移） ---
class CharacterDetailPage extends StatelessWidget {
  final String characterId;
  final String? imageUrl;

  const CharacterDetailPage({
    super.key,
    required this.characterId,
    this.imageUrl,
  });

  @override
  Widget build(BuildContext context) {
    final resolvedImageUrl =
        imageUrl ??
        'https://via.placeholder.com/600x600.png?text=${Uri.encodeComponent("キャラ:$characterId")}';
    return Scaffold(
      appBar: AppBar(title: const Text('キャラ詳細')),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Builder(
                builder: (context) {
                  // Determine if we should show the bundled asset for this character
                  final img = imageUrl;
                  final bool isYorugumoId =
                      characterId == '星響' ||
                      characterId == 'hibiki' ||
                      characterId == 'hibiki';
                  if (isYorugumoId) {
                    return Image.asset(
                      'assets/images/characters/hibiki.png',
                      width: double.infinity,
                      height: 360,
                      fit: BoxFit.contain,
                      errorBuilder:
                          (context, error, stackTrace) => Container(
                            width: double.infinity,
                            height: 360,
                            color: Colors.grey.shade200,
                            child: const Center(
                              child: Icon(
                                Icons.broken_image,
                                size: 64,
                                color: Colors.black45,
                              ),
                            ),
                          ),
                    );
                  }

                  // 新キャラ: 琴野葉 胡兎 のバンドル画像を優先表示
                  final bool isKotonoha =
                      characterId == '琴野葉 胡兎' ||
                      characterId == 'kotonoha_koto' ||
                      characterId == 'kotonoha-koto';
                  if (isKotonoha) {
                    return Image.asset(
                      'assets/images/characters/kotonoha_koto.png',
                      width: double.infinity,
                      height: 360,
                      fit: BoxFit.contain,
                      errorBuilder:
                          (context, error, stackTrace) => Container(
                            width: double.infinity,
                            height: 360,
                            color: Colors.grey.shade200,
                            child: const Center(
                              child: Icon(
                                Icons.broken_image,
                                size: 64,
                                color: Colors.black45,
                              ),
                            ),
                          ),
                    );
                  }

                  // 新キャラ: 秘書ちゃん のバンドル画像を優先表示
                  final bool isHisho =
                      characterId == '秘書ちゃん' ||
                      characterId.toLowerCase().contains('hisyo') ||
                      characterId.toLowerCase().contains('hisho');
                  if (isHisho) {
                    return Image.asset(
                      'assets/images/characters/hisyo.png',
                      width: double.infinity,
                      height: 360,
                      fit: BoxFit.contain,
                      errorBuilder:
                          (context, error, stackTrace) => Container(
                            width: double.infinity,
                            height: 360,
                            color: Colors.grey.shade200,
                            child: const Center(
                              child: Icon(
                                Icons.broken_image,
                                size: 64,
                                color: Colors.black45,
                              ),
                            ),
                          ),
                    );
                  }

                  // 新キャラ: 飛燕 のバンドル画像を優先表示
                  final bool isHien =
                      characterId == '飛燕' ||
                      characterId.toLowerCase().contains('飛燕') ||
                      characterId.toLowerCase().contains('hien');
                  if (isHien) {
                    return Image.asset(
                      'assets/images/characters/hien.png',
                      width: double.infinity,
                      height: 360,
                      fit: BoxFit.contain,
                      errorBuilder:
                          (context, error, stackTrace) => Container(
                            width: double.infinity,
                            height: 360,
                            color: Colors.grey.shade200,
                            child: const Center(
                              child: Icon(
                                Icons.broken_image,
                                size: 64,
                                color: Colors.black45,
                              ),
                            ),
                          ),
                    );
                  }

                  if (img != null && img.startsWith('asset://')) {
                    final assetPath = img.substring('asset://'.length);
                    return Image.asset(
                      assetPath,
                      width: double.infinity,
                      height: 360,
                      fit: BoxFit.contain,
                      errorBuilder:
                          (context, error, stackTrace) => Container(
                            width: double.infinity,
                            height: 360,
                            color: Colors.grey.shade200,
                            child: const Center(
                              child: Icon(
                                Icons.broken_image,
                                size: 64,
                                color: Colors.black45,
                              ),
                            ),
                          ),
                    );
                  }

                  return Image.network(
                    resolvedImageUrl,
                    width: double.infinity,
                    height: 360,
                    fit: BoxFit.contain,
                    // ネットワークや DNS エラーで例外が発生してもクラッシュしないようフォールバックを表示する
                    errorBuilder: (
                      BuildContext context,
                      Object error,
                      StackTrace? stackTrace,
                    ) {
                      // ログとしてエラー内容を出力（デバッグ用）
                      debugPrint('Image.network error: $error');
                      return Container(
                        width: double.infinity,
                        height: 360,
                        color: Colors.grey.shade200,
                        child: const Center(
                          child: Icon(
                            Icons.broken_image,
                            size: 64,
                            color: Colors.black45,
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
            const SizedBox(height: 12),

            // （注）小さい二次表示は削除しました。メイン画像のみを表示します。
            Text(
              'Name : $characterId',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: () async {
                try {
                  final prefs = await SharedPreferences.getInstance();
                  await prefs.setString('selected_character', characterId);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('このキャラを既定に設定しました')),
                    );
                  }
                } catch (e) {
                  debugPrint('prefs error: $e');
                }
              },
              child: const Text('このキャラに設定'),
            ),
            const SizedBox(height: 8),
            ElevatedButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('閉じる'),
            ),
          ],
        ),
      ),
    );
  }
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Usage Stats Checker',
      navigatorKey: navigatorKey, // 追加: グローバルナビゲータキーを指定
      theme: ThemeData(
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
      home: RootScreen(key: rootScreenKey),
    );
  }
}

/// 互換性ラッパー: 既存テストや参照で HomePage を使っている場合に備えた簡易実装。
/// 実際の「制限設定」画面は pages/settings_page.dart の SettingsPage を使う想定です。
class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    // SettingsPage がある前提。もし SettingsPage のコンストラクタが const なら const を付けても可。
    return SettingsPage();
  }
}

/// 簡易会話ページ: 通知からの遷移先として使用
class ConversationPage extends StatefulWidget {
  final String characterId;
  final String? imageUrl;
  // Over-limit info passed from notification (optional)
  final String? overLimitAppName;
  final String? overLimitAppKey;
  final int? currentUsageMillis;
  final int? limitMinutes;

  const ConversationPage({
    super.key,
    required this.characterId,
    this.imageUrl,
    this.overLimitAppName,
    this.overLimitAppKey,
    this.currentUsageMillis,
    this.limitMinutes,
  });

  @override
  State<ConversationPage> createState() => _ConversationPageState();
}

class _ConversationPageState extends State<ConversationPage> {
  final List<String> _messages = [];
  // TTS for character voice (used for 飛燕)
  // Note: flutter_tts package must be added to pubspec.yaml
  FlutterTts? _flutterTts;
  bool _hasSpokenOverLimit = false;
  final AudioPlayer _audioPlayer = AudioPlayer();
  bool _hasPlayedHienAudio = false;

  Future<Map<String, String?>> _loadSelected() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString('selected_character');
      // Prefer the explicit characterId passed to this page. Only fall back to saved default when
      // the passed characterId is missing or set to the placeholder 'default'.
      final bool hasExplicit =
          widget.characterId.isNotEmpty && widget.characterId != 'default';
      final String display =
          hasExplicit
              ? widget.characterId
              : ((saved != null && saved.isNotEmpty)
                  ? saved
                  : widget.characterId);
      final String? asset = _assetForId(display);
      return {'name': display, 'asset': asset};
    } catch (_) {
      final String display = widget.characterId;
      return {'name': display, 'asset': _assetForId(display)};
    }
  }

  String? _assetForId(String id) {
    final lower = id.toLowerCase();
    if (lower.contains('夜雲') ||
        lower.contains('yorugumo') ||
        lower.contains('sora')) {
      return 'assets/images/characters/yorugumo_sora.png';
    }
    if (lower.contains('琴野') ||
        lower.contains('kotonoha') ||
        lower.contains('胡兎')) {
      return 'assets/images/characters/kotonoha_koto.png';
    }
    if (id.contains('秘書') ||
        lower.contains('hisyo') ||
        lower.contains('hisho')) {
      return 'assets/images/characters/hisyo.png';
    }
    if (id == '飛燕' || lower.contains('飛燕') || lower.contains('hien')) {
      return 'assets/images/characters/hien.png';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, String?>>(
      future: _loadSelected(),
      builder: (context, snap) {
        final data = snap.data;
        final asset = data != null ? data['asset'] : null;
        return Scaffold(
          body: Padding(
            padding: EdgeInsets.only(
              top: MediaQuery.of(context).size.height * 0.05,
            ),
            child: Column(
              children: [
                // If over-limit info is present, show a character-specific banner
                if (widget.overLimitAppName != null &&
                    widget.limitMinutes != null)
                  Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: Card(
                      color: Colors.yellow.shade100,
                      child: Padding(
                        padding: const EdgeInsets.all(12.0),
                        child: Builder(
                          builder: (context) {
                            final msg = _overLimitMessage(
                              widget.characterId,
                              widget.overLimitAppName!,
                              widget.overLimitAppKey,
                              widget.currentUsageMillis,
                              widget.limitMinutes!,
                            );
                            // If this is Hien (飛燕) and we haven't played the audio yet, try asset playback first
                            WidgetsBinding.instance.addPostFrameCallback((
                              _,
                            ) async {
                              final bool isHien =
                                  (widget.characterId.contains('飛燕') ||
                                      widget.characterId.toLowerCase().contains(
                                        'hien',
                                      ));
                              if (isHien && !_hasPlayedHienAudio) {
                                try {
                                  // Attempt to maximize playback volume from the app side.
                                  // Note: most audio APIs clamp volume to 0.0..1.0 (device/system max).
                                  // To get louder than the system maximum you'd need to preprocess the
                                  // audio file (increase amplitude) or change device volume via native APIs.
                                  try {
                                    await _audioPlayer.setVolume(
                                      1.0,
                                    ); // max application-side volume
                                  } catch (e) {
                                    // ignore if setVolume isn't supported on the platform/version
                                    debugPrint(
                                      'setVolume failed or unsupported: $e',
                                    );
                                  }

                                  // Asset path registered in pubspec: assets/audio/hien_over_limit.wav
                                  await _audioPlayer.play(
                                    AssetSource('audio/hien_over_limit.wav'),
                                  );
                                  _hasPlayedHienAudio = true;
                                } catch (e) {
                                  debugPrint(
                                    'Audio playback failed, falling back to TTS: $e',
                                  );
                                  // Fallback to TTS
                                  if (!_hasSpokenOverLimit) {
                                    try {
                                      _flutterTts ??= FlutterTts();
                                      await _flutterTts?.setLanguage('ja-JP');
                                      await _flutterTts?.setSpeechRate(0.9);
                                      // Make TTS as loud as possible (0.0..1.0)
                                      try {
                                        await _flutterTts?.setVolume(1.0);
                                      } catch (e) {
                                        debugPrint('TTS setVolume failed: $e');
                                      }
                                      await _flutterTts?.speak(msg);
                                      _hasSpokenOverLimit = true;
                                    } catch (e) {
                                      debugPrint('TTS speak error: $e');
                                    }
                                  }
                                }
                              }
                            });

                            return Text(
                              msg,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),

                if (asset != null)
                  Padding(
                    padding: const EdgeInsets.all(12.0),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: SizedBox(
                        width: double.infinity,
                        height: 260,
                        child: Center(
                          child: Image.asset(
                            asset,
                            width: double.infinity,
                            height: 260,
                            fit: BoxFit.contain,
                            errorBuilder:
                                (context, error, stackTrace) => Container(
                                  width: double.infinity,
                                  height: 260,
                                  color: Colors.grey.shade200,
                                  child: const Center(
                                    child: Icon(
                                      Icons.broken_image,
                                      size: 48,
                                      color: Colors.black45,
                                    ),
                                  ),
                                ),
                          ),
                        ),
                      ),
                    ),
                  ),

                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: _messages.length,
                    itemBuilder: (context, i) {
                      final m = _messages[i];
                      return Align(
                        alignment: Alignment.centerLeft,
                        child: Card(
                          child: Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Text(m),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  String _overLimitMessage(
    String characterId,
    String appName,
    String? appKey,
    int? currentUsage,
    int limitMinutes,
  ) {
    // Customize messages per character
    if (characterId.contains('夜雲') ||
        characterId.toLowerCase().contains('yorugumo')) {
      return '$appName の制限が超えているよ。ちょっと休もうか？';
    }
    if (characterId.contains('琴野') || characterId.contains('胡兎')) {
      return '$appName の時間オーバーだよ！今すぐ気をつけてね';
    }
    if (characterId.contains('飛燕') ||
        characterId.toLowerCase().contains('hien')) {
      return '$appName の制限を超えてるじゃないすかぁ。';
    }
    // Default message
    return '$appName の制限が超えています（上限 $limitMinutes 分）。';
  }

  @override
  void dispose() {
    try {
      _audioPlayer.stop();
      _audioPlayer.dispose();
    } catch (_) {}
    try {
      _flutterTts?.stop();
    } catch (_) {}
    super.dispose();
  }
}
