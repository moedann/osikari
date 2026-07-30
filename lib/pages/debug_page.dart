import 'dart:async';

import 'package:awesome_notifications/awesome_notifications.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../main.dart'
    show
        usageEventsStream,
        isMonitoringRunning,
        startContinuousMonitoring,
        stopContinuousMonitoring,
        scheduleDailyResultNotification,
        scheduleBoundaryNotification,
        clearCycleConfig,
        loadDailyResultNotificationTime,
        rootScreenKey;
import 'result_story_page.dart';

class DebugPage extends StatefulWidget {
  const DebugPage({super.key});

  @override
  State<DebugPage> createState() => _DebugPageState();
}

class _DebugPageState extends State<DebugPage> {
  static const _platform = MethodChannel('com.example.usage_stats');

  bool _monitoring = false;
  bool _debugModeEnabled = false;
  bool _hasOverlayPermission = false;
  TimeOfDay? _dailyResultTime;
  final List<String> _eventLog = [];
  StreamSubscription<Map<String, dynamic>>? _eventsSub;
  Timer? _overlayScheduleTimer;
  bool _overlayScheduled = false;

  bool _chartLoading = true;
  String? _chartError;
  List<_DayUsage> _days = const [];
  List<_AppUsage> _appTotals = const [];

  @override
  void initState() {
    super.initState();
    _loadDebugMode();
    _checkOverlayPermission();
    _refreshMonitoringStatus();
    _loadDailyResultTime();
    _loadWeeklyChart();
    _eventsSub = usageEventsStream.listen((map) {
      final appKey = map['appKey'] as String? ?? 'unknown';
      final usageMs = map['usageMs'] ?? 0;
      if (!mounted) return;
      setState(() {
        _eventLog.insert(0, '$appKey: ${usageMs}ms');
        if (_eventLog.length > 50) _eventLog.removeLast();
      });
    }, onError: (e) => debugPrint('debug event stream error: $e'));
  }

  @override
  void dispose() {
    _eventsSub?.cancel();
    _overlayScheduleTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadDebugMode() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) {
      setState(() {
        _debugModeEnabled = prefs.getBool('debug_mode_enabled') ?? false;
      });
    }
  }

  Future<void> _setDebugMode(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('debug_mode_enabled', enabled);
    if (mounted) {
      setState(() => _debugModeEnabled = enabled);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            enabled ? '🐛 デバッグモード: 有効（クールダウンなし）' : '🐛 デバッグモード: 無効',
          ),
          backgroundColor: enabled ? Colors.red : Colors.green,
        ),
      );
    }
  }

  Future<void> _checkOverlayPermission() async {
    try {
      final has = await _platform.invokeMethod('hasOverlayPermission');
      if (mounted) setState(() => _hasOverlayPermission = has == true);
    } catch (_) {}
  }

  Future<void> _openOverlayPermissionSettings() async {
    try {
      await _platform.invokeMethod('requestOverlayPermission');
      await Future.delayed(const Duration(milliseconds: 500));
      await _checkOverlayPermission();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('設定画面を開けませんでした: $e')));
      }
    }
  }

  Future<void> _openUsageAccessSettings() async {
    try {
      await _platform.invokeMethod('requestUsageAccess');
    } catch (_) {}
  }

  Future<void> _refreshMonitoringStatus() async {
    try {
      final running = await isMonitoringRunning();
      if (mounted) setState(() => _monitoring = running);
    } catch (_) {
      if (mounted) setState(() => _monitoring = false);
    }
  }

  Future<void> _startMonitoring() async {
    try {
      final ok = await startContinuousMonitoring(intervalMs: 60000);
      await _refreshMonitoringStatus();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ok ? '常時監視を開始しました' : '常時監視の開始に失敗しました')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('監視開始に失敗: $e')));
      }
    }
  }

  Future<void> _stopMonitoring() async {
    try {
      final ok = await stopContinuousMonitoring();
      await Future.delayed(const Duration(milliseconds: 500));
      await _refreshMonitoringStatus();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ok ? '常時監視を停止しました' : '常時監視の停止に失敗しました')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('監視停止に失敗: $e')));
      }
    }
  }

  Future<void> _scheduleAggregation() async {
    try {
      await _platform.invokeMethod('scheduleAggregationWorker');
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('15分ごとの集計をスケジュールしました')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('スケジュール失敗: $e')));
      }
    }
  }

  Future<void> _sendDebugOverlayTest() async {
    try {
      await _platform.invokeMethod('requestNotificationPermission');
    } catch (_) {}
    try {
      await _platform.invokeMethod('debugTestOverlayNotification');
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('デバッグ: オーバーレイ通知を送信しました')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('通知送信失敗: $e')));
      }
    }
  }

  Future<void> _sendOverLimitNotification({
    String appKey = 'youtube',
    String appName = 'YouTube',
    int usageMinutes = 90,
    int limitMinutes = 60,
  }) async {
    try {
      await _platform.invokeMethod('requestNotificationPermission');
    } catch (_) {}
    try {
      await _platform.invokeMethod('debugSendOverLimitNotification', {
        'appKey': appKey,
        'appName': appName,
        'usageMs': usageMinutes * 60 * 1000,
        'limitMinutes': limitMinutes,
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '「$appNameの設定時間を越えました」通知を送信しました\n通知バーからタップして確認してください',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('通知送信失敗: $e')));
      }
    }
  }

  void _scheduleOverlayIn1Min() {
    _overlayScheduleTimer?.cancel();
    setState(() => _overlayScheduled = true);
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('1分後にオーバーレイ通知を送ります')));
    }
    _overlayScheduleTimer = Timer(const Duration(minutes: 1), () async {
      await _sendDebugOverlayTest();
      if (mounted) setState(() => _overlayScheduled = false);
    });
  }

  void _cancelScheduledOverlay() {
    _overlayScheduleTimer?.cancel();
    _overlayScheduleTimer = null;
    if (mounted) {
      setState(() => _overlayScheduled = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('オーバーレイ通知の予約をキャンセルしました')));
    }
  }

  Future<void> _clearAcknowledgement() async {
    try {
      await _platform.invokeMethod('clearAcknowledgement');
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('通知リセットを要求しました')));
      }
    } catch (_) {}
  }

  Future<void> _loadDailyResultTime() async {
    try {
      final t = await loadDailyResultNotificationTime();
      if (mounted) setState(() => _dailyResultTime = t);
    } catch (_) {}
  }

  Future<void> _pickDailyResultTime() async {
    final initial = _dailyResultTime ?? TimeOfDay.now();
    final picked = await showTimePicker(
      context: context,
      initialTime: initial,
      builder:
          (ctx, child) => MediaQuery(
            data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true),
            child: child!,
          ),
    );
    if (picked != null && mounted) {
      await scheduleDailyResultNotification(
        picked,
        previewText: '今日の利用時間を振り返りましょう',
      );
      setState(() => _dailyResultTime = picked);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('リザルト通知を ${picked.format(context)} に設定しました')),
        );
      }
    }
  }

  Future<void> _loadWeeklyChart() async {
    setState(() {
      _chartLoading = true;
      _chartError = null;
    });
    try {
      final dynamic raw = await _platform.invokeMethod('getWeeklyUsageSummary');
      if (raw is! Map) throw StateError('weekly summary is not a map');
      final days =
          ((raw['days'] as List?) ?? [])
              .whereType<Map>()
              .map(_DayUsage.fromMap)
              .toList();
      final appTotals =
          ((raw['appTotals'] as List?) ?? [])
              .whereType<Map>()
              .map(_AppUsage.fromMap)
              .toList();
      if (!mounted) return;
      setState(() {
        _days = days;
        _appTotals = appTotals;
        _chartLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _chartError = e.toString();
        _chartLoading = false;
      });
    }
  }

  // ────────────────── UI BUILD ──────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4F6F8),
      appBar: AppBar(
        title: const Text('デバッグ'),
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: () {
              _refreshMonitoringStatus();
              _loadWeeklyChart();
            },
            tooltip: '再読み込み',
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          _buildSection(
            title: 'リザルト画面テスト',
            icon: Icons.article_outlined,
            color: Colors.purple,
            child: _buildResultTestSection(),
          ),
          const SizedBox(height: 12),
          _buildSection(
            title: 'ログインボーナス',
            icon: Icons.card_giftcard,
            color: Colors.amber[800]!,
            child: _buildLoginBonusSection(),
          ),
          const SizedBox(height: 12),
          _buildSection(
            title: '通知テスト',
            icon: Icons.notifications_active,
            color: Colors.red,
            child: _buildNotificationSection(),
          ),
          const SizedBox(height: 12),
          _buildSection(
            title: 'システム',
            icon: Icons.settings_outlined,
            color: Colors.blueGrey,
            child: _buildSystemSection(),
          ),
          const SizedBox(height: 12),
          _buildSection(
            title: 'データ確認（週次グラフ）',
            icon: Icons.bar_chart,
            color: Colors.blue,
            child: _buildWeeklyChartSection(),
          ),
          const SizedBox(height: 12),
          _buildSection(
            title: 'ライブイベントログ',
            icon: Icons.stream,
            color: Colors.teal,
            child: _buildEventLogSection(),
          ),
          const SizedBox(height: 20),
        ],
      ),
    );
  }

  Widget _buildSection({
    required String title,
    required IconData icon,
    required Color color,
    required Widget child,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.black12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
            child: Row(
              children: [
                Icon(icon, size: 18, color: color),
                const SizedBox(width: 8),
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: color,
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Padding(padding: const EdgeInsets.all(12), child: child),
        ],
      ),
    );
  }

  // ─── リザルト画面テスト ───

  Widget _buildResultTestSection() {
    const scenarios = [
      _ResultScenario(
        label: '最上級テスト',
        description: 'アプリ3達成 + 時間達成\n→ 最上級のお褒めボイス',
        keptCount: 3,
        isOverTotal: false,
        color: Color(0xFF6366F1),
        icon: Icons.star,
      ),
      _ResultScenario(
        label: 'お褒めテスト A',
        description: 'アプリ3達成 + 時間超過\n→ お褒めボイス',
        keptCount: 3,
        isOverTotal: true,
        color: Color(0xFF22C55E),
        icon: Icons.thumb_up,
      ),
      _ResultScenario(
        label: 'お褒めテスト B',
        description: 'アプリ未達成 + 時間達成\n→ お褒めボイス',
        keptCount: 0,
        isOverTotal: false,
        color: Color(0xFF10B981),
        icon: Icons.thumb_up_outlined,
      ),
      _ResultScenario(
        label: '叱りテスト',
        description: 'アプリ未達成 + 時間超過\n→ 叱りボイス',
        keptCount: 0,
        isOverTotal: true,
        color: Color(0xFFEF4444),
        icon: Icons.thumb_down,
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          '秘書１キャラクターが選択されている場合、対応するボイスが流れます。',
          style: TextStyle(fontSize: 12, color: Colors.black54),
        ),
        const SizedBox(height: 12),
        ...scenarios.map(
          (s) => Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: ElevatedButton.icon(
              icon: Icon(s.icon, size: 20),
              label: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    s.label,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  Text(s.description, style: const TextStyle(fontSize: 11)),
                ],
              ),
              onPressed:
                  () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder:
                          (_) => ResultStoryPage(
                            debugKeptCount: s.keptCount,
                            debugIsOverTotal: s.isOverTotal,
                          ),
                    ),
                  ),
              style: ElevatedButton.styleFrom(
                backgroundColor: s.color,
                foregroundColor: Colors.white,
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ─── ログインボーナス ───

  Widget _buildLoginBonusSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'ログインボーナスダイアログを強制表示します。',
          style: TextStyle(fontSize: 12, color: Colors.black54),
        ),
        const SizedBox(height: 10),
        _debugButton(
          icon: Icons.card_giftcard,
          label: 'ログボを受け取る',
          color: Colors.amber[800]!,
          onPressed: () async {
            final rootState = rootScreenKey.currentState as dynamic;
            if (rootState != null) {
              await rootState.showStampCard();
            } else if (mounted) {
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(const SnackBar(content: Text('ホーム画面が起動していません')));
            }
          },
        ),
      ],
    );
  }

  // ─── 通知テスト ───

  Widget _buildNotificationSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // デバッグモード toggle
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Colors.red[50],
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: Colors.red[300]!),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '🐛 デバッグモード',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: Colors.red,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'クールダウン無しで即座に通知をテスト',
                      style: TextStyle(fontSize: 11, color: Colors.grey),
                    ),
                  ],
                ),
              ),
              Switch(
                value: _debugModeEnabled,
                onChanged: _setDebugMode,
                activeColor: Colors.red,
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        // オーバーレイ許可ステータス
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: _hasOverlayPermission ? Colors.green[50] : Colors.orange[50],
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: _hasOverlayPermission ? Colors.green : Colors.orange,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _hasOverlayPermission
                          ? '他アプリ上のオーバーレイ: 許可済み'
                          : '他アプリ上のオーバーレイ: 未許可',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color:
                            _hasOverlayPermission
                                ? Colors.green[800]
                                : Colors.orange[800],
                      ),
                    ),
                    if (!_hasOverlayPermission)
                      const Text(
                        '他のアプリ使用中でも表示するには許可が必要です',
                        style: TextStyle(fontSize: 11, color: Colors.grey),
                      ),
                  ],
                ),
              ),
              if (!_hasOverlayPermission)
                TextButton(
                  onPressed: _openOverlayPermissionSettings,
                  child: const Text('許可する'),
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _debugButton(
          icon: Icons.notification_important,
          label: 'オーバーレイ通知を送る',
          color: Colors.red,
          onPressed: _sendDebugOverlayTest,
        ),
        const SizedBox(height: 8),
        if (_overlayScheduled)
          Row(
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.red[100],
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.hourglass_top,
                        size: 20,
                        color: Colors.red,
                      ),
                      const SizedBox(width: 8),
                      const Text(
                        '1分後にオーバーレイ通知 (予約中...)',
                        style: TextStyle(
                          color: Colors.red,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                icon: const Icon(Icons.cancel, color: Colors.red),
                tooltip: 'キャンセル',
                onPressed: _cancelScheduledOverlay,
              ),
            ],
          )
        else
          _debugButton(
            icon: Icons.alarm,
            label: '1分後にオーバーレイ通知を送る',
            color: Colors.red[700]!,
            onPressed: _scheduleOverlayIn1Min,
          ),
        const SizedBox(height: 8),
        _debugButton(
          icon: Icons.timer_off,
          label: '制限超過通知を送る (YouTube 90分/上限60分)',
          color: Colors.deepPurple,
          onPressed: _sendOverLimitNotification,
        ),
        const SizedBox(height: 8),
        _debugButton(
          icon: Icons.notifications_active,
          label: '即時通知を送る',
          color: Colors.orange,
          onPressed: () async {
            try {
              await AwesomeNotifications().createNotification(
                content: NotificationContent(
                  id: 9999,
                  channelKey: 'usage_channel',
                  title: '★テスト通知★',
                  body: 'この通知が届いていれば通知は正常に機能しています',
                  payload: const {'route': 'story'},
                  notificationLayout: NotificationLayout.Default,
                  displayOnForeground: true,
                  displayOnBackground: true,
                ),
              );
              if (mounted) {
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(const SnackBar(content: Text('即時通知を送信しました')));
              }
            } catch (e) {
              if (mounted) {
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(SnackBar(content: Text('通知エラー: $e')));
              }
            }
          },
        ),
        const SizedBox(height: 8),
        _debugButton(
          icon: Icons.alarm,
          label: '1分後に通知を送る',
          color: Colors.blue,
          onPressed: () async {
            try {
              await scheduleBoundaryNotification(
                DateTime.now().hour * 60 + DateTime.now().minute + 1,
              );
              if (mounted) {
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(const SnackBar(content: Text('1分後に通知が届きます')));
              }
            } catch (e) {
              if (mounted) {
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(SnackBar(content: Text('エラー: $e')));
              }
            }
          },
        ),
        const SizedBox(height: 8),
        _debugButton(
          icon: Icons.loop,
          label: '7日サイクルをリセット',
          color: Colors.deepOrange,
          onPressed: () async {
            await clearCycleConfig();
            if (mounted) {
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(const SnackBar(content: Text('7日サイクルをリセットしました')));
            }
          },
        ),
        const SizedBox(height: 8),
        _debugButton(
          icon: Icons.notifications_off,
          label: '通知リセット (クールダウン解除)',
          color: Colors.blueGrey,
          onPressed: _clearAcknowledgement,
        ),
        const SizedBox(height: 10),
        // リザルト通知時間
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Colors.grey[50],
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: Colors.grey[300]!),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'リザルト通知の時間',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  Text(
                    _dailyResultTime != null
                        ? _dailyResultTime!.format(context)
                        : '未設定',
                    style: const TextStyle(fontSize: 16),
                  ),
                ],
              ),
              TextButton.icon(
                onPressed: _pickDailyResultTime,
                icon: const Icon(Icons.access_time),
                label: const Text('設定'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ─── システム ───

  Widget _buildSystemSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 監視ステータス
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: Colors.grey[100],
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.visibility,
                    size: 18,
                    color: _monitoring ? Colors.green : Colors.grey,
                  ),
                  const SizedBox(width: 8),
                  Text(_monitoring ? '常時監視: 実行中' : '常時監視: 停止中'),
                ],
              ),
              IconButton(
                icon: const Icon(Icons.refresh, size: 18),
                onPressed: _refreshMonitoringStatus,
                tooltip: '状態を更新',
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        _debugButton(
          icon: _monitoring ? Icons.stop : Icons.play_arrow,
          label: _monitoring ? '常時監視を停止' : '常時監視を開始',
          color: _monitoring ? Colors.grey : Colors.blueGrey[800]!,
          onPressed: _monitoring ? _stopMonitoring : _startMonitoring,
        ),
        const SizedBox(height: 8),
        _debugButton(
          icon: Icons.schedule,
          label: '15分ごとの集計をスケジュール',
          color: Colors.blueGrey[800]!,
          onPressed: _scheduleAggregation,
        ),
        const SizedBox(height: 8),
        _debugButton(
          icon: Icons.lock_open,
          label: '使用履歴アクセスを開く',
          color: Colors.blueGrey,
          onPressed: _openUsageAccessSettings,
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: _hasOverlayPermission ? Colors.green[50] : Colors.orange[50],
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: _hasOverlayPermission ? Colors.green : Colors.orange,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(
                    _hasOverlayPermission ? Icons.check_circle : Icons.warning,
                    color: _hasOverlayPermission ? Colors.green : Colors.orange,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    _hasOverlayPermission ? 'オーバーレイ権限: あり' : 'オーバーレイ権限: なし',
                    style: TextStyle(
                      color:
                          _hasOverlayPermission
                              ? Colors.green[800]
                              : Colors.orange[800],
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
              TextButton(
                onPressed: _openOverlayPermissionSettings,
                child: const Text('設定'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ─── 週次グラフ ───

  Widget _buildWeeklyChartSection() {
    if (_chartLoading) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(16),
          child: CircularProgressIndicator(),
        ),
      );
    }
    if (_chartError != null) {
      return Text(
        '読み込みエラー: $_chartError',
        style: const TextStyle(color: Colors.red),
      );
    }
    return Column(
      children: [
        _SectionCard(
          title: 'スマホ全体の使用時間（過去7日）',
          child: _WeeklyTotalBarChart(
            days: _days,
            formatDuration: _formatDuration,
          ),
        ),
        const SizedBox(height: 10),
        _SectionCard(
          title: 'アプリ別の使用時間（過去7日 合計）',
          child: _WeeklyAppBarChart(
            appTotals: _appTotals,
            formatDuration: _formatDuration,
          ),
        ),
      ],
    );
  }

  // ─── ライブログ ───

  Widget _buildEventLogSection() {
    return SizedBox(
      height: 160,
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'イベント数:',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              Row(
                children: [
                  Text('${_eventLog.length}'),
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: () => setState(() => _eventLog.clear()),
                    child: const Text('クリア'),
                  ),
                ],
              ),
            ],
          ),
          const Divider(height: 1),
          Expanded(
            child:
                _eventLog.isEmpty
                    ? const Center(
                      child: Text(
                        'イベントはまだありません',
                        style: TextStyle(color: Colors.black38),
                      ),
                    )
                    : ListView.builder(
                      itemCount: _eventLog.length,
                      itemBuilder:
                          (_, i) => Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: 2,
                              horizontal: 4,
                            ),
                            child: Text(
                              _eventLog[i],
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                    ),
          ),
        ],
      ),
    );
  }

  // ─── Helper ───

  Widget _debugButton({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onPressed,
  }) {
    return ElevatedButton.icon(
      icon: Icon(icon),
      label: Text(label),
      onPressed: onPressed,
      style: ElevatedButton.styleFrom(
        backgroundColor: color,
        foregroundColor: Colors.white,
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );
  }

  String _formatDuration(int ms) {
    final minutes = ms ~/ 60000;
    final hours = minutes ~/ 60;
    final remMinutes = minutes % 60;
    return '${hours}h ${remMinutes}m';
  }
}

// ─── Result Scenario data class ───

class _ResultScenario {
  final String label;
  final String description;
  final int keptCount;
  final bool isOverTotal;
  final Color color;
  final IconData icon;

  const _ResultScenario({
    required this.label,
    required this.description,
    required this.keptCount,
    required this.isOverTotal,
    required this.color,
    required this.icon,
  });
}

// ─── Weekly Chart widgets (inlined from debug2_page.dart) ───

class _SectionCard extends StatelessWidget {
  final String title;
  final Widget child;
  const _SectionCard({required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.grey[50],
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.black12),
      ),
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }
}

class _WeeklyTotalBarChart extends StatelessWidget {
  final List<_DayUsage> days;
  final String Function(int ms) formatDuration;
  const _WeeklyTotalBarChart({
    required this.days,
    required this.formatDuration,
  });

  @override
  Widget build(BuildContext context) {
    if (days.isEmpty) return const Text('データがありません');
    final maxMs = days
        .map((d) => d.totalUsageMs)
        .fold<int>(0, (a, b) => a > b ? a : b);
    final safeMax = maxMs <= 0 ? 1 : maxMs;
    return Column(
      children: [
        SizedBox(
          height: 150,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children:
                days.map((d) {
                  final ratio = d.totalUsageMs / safeMax;
                  return Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Text(
                            '${d.totalUsageMs ~/ 60000}m',
                            style: const TextStyle(fontSize: 9),
                          ),
                          const SizedBox(height: 2),
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 300),
                            height: (110 * ratio).clamp(4, 110),
                            decoration: BoxDecoration(
                              color: const Color(0xFF22C1F1),
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(d.date, style: const TextStyle(fontSize: 9)),
                        ],
                      ),
                    ),
                  );
                }).toList(),
          ),
        ),
        const SizedBox(height: 4),
        Align(
          alignment: Alignment.centerLeft,
          child: Text(
            '最大: ${formatDuration(maxMs)}',
            style: const TextStyle(fontSize: 11, color: Colors.black54),
          ),
        ),
      ],
    );
  }
}

class _WeeklyAppBarChart extends StatelessWidget {
  final List<_AppUsage> appTotals;
  final String Function(int ms) formatDuration;
  const _WeeklyAppBarChart({
    required this.appTotals,
    required this.formatDuration,
  });

  @override
  Widget build(BuildContext context) {
    if (appTotals.isEmpty) return const Text('データがありません');
    final top = appTotals.take(6).toList();
    final maxMs = top
        .map((a) => a.usageMs)
        .fold<int>(0, (a, b) => a > b ? a : b);
    final safeMax = maxMs <= 0 ? 1 : maxMs;
    return Column(
      children:
          top.map((app) {
            final ratio = app.usageMs / safeMax;
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          app.label,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 12,
                          ),
                        ),
                      ),
                      Text(
                        formatDuration(app.usageMs),
                        style: const TextStyle(
                          fontSize: 11,
                          color: Colors.black54,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: ratio,
                      minHeight: 8,
                      backgroundColor: const Color(0xFFE7EEF5),
                      valueColor: const AlwaysStoppedAnimation(
                        Color(0xFFFF6B6B),
                      ),
                    ),
                  ),
                ],
              ),
            );
          }).toList(),
    );
  }
}

class _DayUsage {
  final String date;
  final int totalUsageMs;
  const _DayUsage({required this.date, required this.totalUsageMs});
  factory _DayUsage.fromMap(Map raw) {
    final date = (raw['date'] ?? '').toString();
    final usage =
        raw['totalUsageMs'] is int
            ? raw['totalUsageMs'] as int
            : raw['totalUsageMs'] is double
            ? (raw['totalUsageMs'] as double).toInt()
            : int.tryParse('${raw['totalUsageMs'] ?? 0}') ?? 0;
    return _DayUsage(date: date, totalUsageMs: usage);
  }
}

class _AppUsage {
  final String label;
  final int usageMs;
  const _AppUsage({required this.label, required this.usageMs});
  factory _AppUsage.fromMap(Map raw) {
    final label = (raw['label'] ?? raw['packageName'] ?? '').toString();
    final usage =
        raw['usageMs'] is int
            ? raw['usageMs'] as int
            : raw['usageMs'] is double
            ? (raw['usageMs'] as double).toInt()
            : int.tryParse('${raw['usageMs'] ?? 0}') ?? 0;
    return _AppUsage(label: label, usageMs: usage);
  }
}
