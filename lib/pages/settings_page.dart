// ============================================================
// settings_page.dart
// 【役割】アプリの制限設定・監視モード・通知設定などを管理する設定ページ
//
// 【主な機能】
//   - 各アプリ（YouTube/Instagram/X/TikTok/カスタムアプリ）の
//     使用時間制限をスライダーで設定する
//   - スマホ全体の1日の使用時間上限を設定する
//   - 監視サービスの開始/停止
//   - デイリーリザルト通知の時刻設定
//   - 7日サイクル測定の設定
//   - ハードモードの有効/無効
//
// 【データの流れ】
//   設定値は SharedPreferences に保存される。
//   保存後、syncCustomAppsToNative() で Kotlin 側にも反映する。
//
// 【カスタムアプリ】
//   ユーザーが任意のアプリを追加できる。
//   Android側から getInstalledApps を呼んでアプリ一覧を取得し、
//   選択したアプリを custom_apps キーで保存する。
// ============================================================

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:awesome_notifications/awesome_notifications.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

// main.dart から必要な関数・定数だけを名前でインポート
import '../main.dart'
    show
        usageEventsStream,
        isMonitoringRunning,
        startContinuousMonitoring,
        stopContinuousMonitoring,
        schedulePeriodicAggregation,
        cancelPeriodicAggregation,
        scheduleDailyResultNotification,
        scheduleBoundaryNotification,
        applyResetTimeChange,
        loadDailyResultNotificationTime,
        syncCustomAppsToNative,
        loadTodayTotalUsageMillis,
        loadDayResetMinutes,
        saveDayResetMinutes,
        loadLoginBonusRewards,
        saveLoginBonusRewards,
        kTotalScreenLimitKey,
        CycleConfig,
        loadCycleConfig,
        clearCycleConfig,
        kCycleDurationDays,
        checkExactAlarmPermission,
        openExactAlarmSettings;
import 'cycle_setup_page.dart';
import 'debug_page.dart';

part '../widgets/settings_usage_card.dart';

// このページ内で使う色定数
const Color _kCardBg = Color(0x99FFFFFF); // カード背景: 60% 不透明白
const Color _kSurface = Colors.transparent; // 背景画像が透けるよう透明
const Color _kAccent = Color(0xFFFF6B6B); // アクセントカラー（コーラルレッド）
const Color _kTrack = Color(0xFFECEFF4); // スライダーのトラック色
const Color _kPrimary = Color(0xFF0F172A); // 主テキスト色（ダークネイビー）

// ─────────────────────────────────────────────
// SettingsPage: 設定ページの外枠（StatefulWidget）
// openTotalScreenLimitPickerOnStart: true なら開いた瞬間に
//   スマホ全体の制限設定ダイアログを自動で開く
// ─────────────────────────────────────────────
class SettingsPage extends StatefulWidget {
  final bool openTotalScreenLimitPickerOnStart;
  final VoidCallback? onOpenTutorialHidden; // チュートリアルを開くコールバック

  const SettingsPage({
    super.key,
    this.openTotalScreenLimitPickerOnStart = false,
    this.onOpenTutorialHidden,
  });

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

// ─────────────────────────────────────────────
// _AppInfo: 設定画面で管理する「1アプリ」の情報
// ─────────────────────────────────────────────
class _AppInfo {
  final String id; // アプリを識別するID（例: "youtube"）
  final String name; // 表示名（例: "YouTube"）
  final IconData icon; // 表示するアイコン
  int limitMinutes; // 設定した制限時間（分）※変更可能なので final でない
  int currentMs; // 今日の使用時間（ミリ秒）
  final bool isCustom; // ユーザーが追加したカスタムアプリかどうか
  final String? package; // Android のパッケージ名（IDと同じ場合もある）
  _AppInfo({
    required this.id,
    required this.name,
    required this.icon,
    required this.limitMinutes,
    required this.currentMs,
    this.isCustom = false,
    this.package,
  });
}

// ─────────────────────────────────────────────
// _AppCandidate: カスタムアプリ追加ダイアログで表示する候補アプリ
// ─────────────────────────────────────────────
class _AppCandidate {
  final String id; // アプリID（パッケージ名）
  final String name; // 表示名
  final String? package; // パッケージ名（IDとして使用）
  final String? iconBase64; // 将来的にアイコン画像を表示するための予約フィールド
  final bool suggested; // 使用頻度が高いため候補として強調表示するか
  const _AppCandidate({
    required this.id,
    required this.name,
    this.package,
    this.iconBase64,
    this.suggested = false,
  });
}

class _SettingsPageState extends State<SettingsPage> {
  final List<_AppInfo> _apps = [
    _AppInfo(
      id: 'youtube',
      name: 'YouTube',
      icon: Icons.play_circle_fill,
      limitMinutes: 180,
      currentMs: 228 * 60 * 1000 + 22 * 1000,
    ),
    _AppInfo(
      id: 'instagram',
      name: 'Instagram',
      icon: Icons.camera_alt,
      limitMinutes: 60,
      currentMs: 16 * 60 * 1000 + 16 * 1000,
    ),
    _AppInfo(
      id: 'twitter',
      name: 'Twitter',
      icon: Icons.chat_bubble_outline,
      limitMinutes: 60,
      currentMs: 15 * 60 * 1000 + 50 * 1000,
    ),
    _AppInfo(
      id: 'tiktok',
      name: 'TikTok',
      icon: Icons.music_note,
      limitMinutes: 60,
      currentMs: 0,
    ),
  ];
  final Set<String> _defaultIds = {'youtube', 'instagram', 'twitter', 'tiktok'};

  static const int _kMinTotalScreenLimitMinutes = 30; // 00:30
  static const int _kMaxTotalScreenLimitMinutes = 12 * 60; // 12:00

  int _dayResetMinutes = 0;
  int _totalScreenLimitMinutes = 180;
  int _todayTotalUsageMs = 0;
  bool _overviewLoading = true;
  List<int> _loginBonusRewards = <int>[];
  bool _loginBonusRewardsLoading = true;
  CycleConfig? _cycleConfig;

  bool _loading = true;
  final List<String> _eventLog = [];
  StreamSubscription<Map<String, dynamic>>? _eventsSub;
  bool _monitoring = false;
  bool _hardModeEnabled = false; // ハードモード（オーバーレイ）フラグ
  bool _debugModeEnabled = false; // デバッグモード（クールダウンなし）フラグ
  // 監視モード: 0=リアルタイム(1分) / 1=省エネ(15分) / 2=監視しない
  int _monitorMode = 0;
  bool _hasOverlayPermission = false; // オーバーレイ権限の状態
  bool _hasExactAlarmPermission = true; // SCHEDULE_EXACT_ALARM権限の状態
  final TextEditingController _newIdCtrl = TextEditingController();
  final TextEditingController _newNameCtrl = TextEditingController();
  final TextEditingController _newLimitCtrl = TextEditingController(text: '60');
  final TextEditingController _searchCtrl = TextEditingController();
  List<_AppCandidate> _installedApps = [];
  List<_AppCandidate> _suggestedApps = [];
  bool _appsLoading = false;
  List<String> _lastFetchedKeys = [];
  TimeOfDay?
  _dailyResultTime; // Add state to hold user-selected daily result notification time

  @override
  void initState() {
    super.initState();
    unawaited(_loadOverviewData());
    _loadLimits();
    _loadHardModeEnabled();
    _loadDebugModeEnabled();
    _loadMonitorMode();
    _loadDailyResultTime();
    _checkOverlayPermission();
    unawaited(_checkExactAlarmPermission());
    // try to load latest usage values from native on init
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadUsageFromNative();
      // 監視状態を確認（ページ表示直前に再確認）
      _refreshMonitoringStatus();

      if (widget.openTotalScreenLimitPickerOnStart) {
        unawaited(_openTotalScreenLimitPicker());
      }
    });
    // subscribe to native usage events
    _eventsSub = usageEventsStream.listen(
      (map) {
        final String? appKey = map['appKey'] as String?;
        final dynamic rawUsage = map['usageMs'];
        final int? usageMs =
            rawUsage is int
                ? rawUsage
                : rawUsage is double
                ? rawUsage.toInt()
                : int.tryParse(rawUsage?.toString() ?? '');
        final appLabel = appKey ?? 'unknown';
        final text = '$appLabel: ${usageMs ?? rawUsage ?? 0}ms';

        if (!mounted) return;
        setState(() {
          if (appKey != null && usageMs != null) {
            final idx = _apps.indexWhere((a) => a.id == appKey);
            if (idx != -1) {
              _apps[idx].currentMs = usageMs;
            }
          }
          _appendLog(text);
        });
      },
      onError: (e) {
        debugPrint('usage event stream error: $e');
      },
    );
    // refresh current monitoring status
    _refreshMonitoringStatus();
  }

  Future<void> _loadOverviewData() async {
    if (mounted) {
      setState(() => _overviewLoading = true);
    }
    try {
      final resetMinutes = await loadDayResetMinutes();
      final prefs = await SharedPreferences.getInstance();
      final limitMinutes =
          prefs.getInt(kTotalScreenLimitKey) ?? _totalScreenLimitMinutes;
      final totalUsageMs = await loadTodayTotalUsageMillis();
      final loginBonusRewards = await loadLoginBonusRewards();
      final cycleConfig = await loadCycleConfig();
      if (!mounted) return;
      setState(() {
        _dayResetMinutes = resetMinutes.clamp(0, 23 * 60 + 59);
        _totalScreenLimitMinutes = limitMinutes.clamp(
          _kMinTotalScreenLimitMinutes,
          _kMaxTotalScreenLimitMinutes,
        );
        _todayTotalUsageMs = totalUsageMs;
        _loginBonusRewards = loginBonusRewards;
        _cycleConfig = cycleConfig;
        _overviewLoading = false;
        _loginBonusRewardsLoading = false;
      });
    } catch (e) {
      debugPrint('_loadOverviewData error: $e');
      if (!mounted) return;
      setState(() {
        _overviewLoading = false;
        _loginBonusRewardsLoading = false;
      });
    }
  }

  @override
  void dispose() {
    _eventsSub?.cancel();
    _newIdCtrl.dispose();
    _newNameCtrl.dispose();
    _newLimitCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _appendLog(String message) {
    _eventLog.insert(0, message);
    if (_eventLog.length > 50) _eventLog.removeLast();
  }

  Future<void> _refreshMonitoringStatus() async {
    try {
      final running = await isMonitoringRunning();
      if (!mounted) return;
      setState(() => _monitoring = running);
      debugPrint('refreshMonitoringStatus: $_monitoring');
    } catch (e) {
      debugPrint('refreshMonitoringStatus error: $e');
      // Fallback: assume not running on error
      if (!mounted) return;
      setState(() => _monitoring = false);
    }
  }

  Future<void> _loadDailyResultTime() async {
    try {
      final t = await loadDailyResultNotificationTime();
      if (mounted) setState(() => _dailyResultTime = t);
    } catch (e) {
      debugPrint('loadDailyResultTime error: $e');
    }
  }

  Future<void> _pickDailyResultTime() async {
    final now = TimeOfDay.now();
    final initial = _dailyResultTime ?? now;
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
      final oldTime = _dailyResultTime;
      final oldStr =
          oldTime != null
              ? '${oldTime.hour}:${oldTime.minute.toString().padLeft(2, '0')}'
              : '未設定';
      final newStr =
          '${picked.hour}:${picked.minute.toString().padLeft(2, '0')}';
      debugPrint('[NOTIF_SETTINGS] リザルト通知時刻変更: $oldStr → $newStr');
      await scheduleDailyResultNotification(
        picked,
        previewText: '今日の利用時間を振り返りましょう',
      );
      debugPrint('[NOTIF_SETTINGS] リザルト通知スケジュール更新完了: $newStr');
      if (mounted) {
        setState(() => _dailyResultTime = picked);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('リザルト通知を ${picked.format(context)} に設定しました')),
        );
      }
    }
  }

  static const MethodChannel _platform = MethodChannel(
    'com.example.usage_stats',
  );

  Future<void> _loadUsageFromNative() async {
    final stamp = DateTime.now().toIso8601String();
    if (mounted) {
      setState(() {
        _appendLog('[refresh] requesting at $stamp');
      });
    }
    try {
      final dynamic map = await _platform.invokeMethod(
        'getLastRecordedUsageTimes',
      );
      if (map is Map) {
        int updated = 0;
        final newApps = <_AppInfo>[];
        final keysPreview = map.keys
            .map((k) => k.toString())
            .take(6)
            .join(', ');
        _lastFetchedKeys = map.keys.map((k) => k.toString()).toList();

        map.forEach((key, v) {
          final keyStr = key.toString();
          final intVal = (v is int) ? v : int.tryParse(v.toString()) ?? 0;
          final idx = _apps.indexWhere((a) => a.id == keyStr);
          if (idx != -1) {
            _apps[idx].currentMs = intVal;
            updated++;
          } else {
            newApps.add(
              _AppInfo(
                id: keyStr,
                name: keyStr,
                icon: Icons.apps,
                limitMinutes: 60,
                currentMs: intVal,
                isCustom: true,
              ),
            );
          }
        });

        if (newApps.isNotEmpty) {
          _apps.addAll(newApps);
          for (final a in newApps) {
            await _saveLimit(a.id, a.limitMinutes);
          }
          await _persistCustomApps();
        }

        if (mounted) {
          setState(() {
            final added =
                newApps.isNotEmpty ? ' + added ${newApps.length}' : '';
            _appendLog(
              '[refresh] updated $updated apps$added; keys(${map.length}): $keysPreview',
            );
            if (updated == 0 && newApps.isEmpty) {
              _appendLog(
                '[refresh] no matching appKey. Add manually with exact ID (see keys above).',
              );
            }
          });
        }
      } else {
        // fallback: read single value
        final dynamic val = await _platform.invokeMethod(
          'getLastRecordedUsageTime',
        );
        final intVal = (val is int) ? val : 0;
        final yt = _apps.firstWhere(
          (e) => e.id == 'youtube',
          orElse: () => _apps[0],
        );
        yt.currentMs = intVal;
        if (mounted) {
          setState(() {
            _appendLog('[refresh] fallback single value');
          });
        }
      }
    } catch (e) {
      // ignore platform errors; leave sample values
      debugPrint('loadUsageFromNative error: $e');
      if (mounted) {
        setState(() {
          _appendLog('[refresh] error: $e');
        });
      }
    }
  }

  Future<void> _loadLimits() async {
    final prefs = await SharedPreferences.getInstance();
    for (var a in _apps) {
      a.limitMinutes = prefs.getInt('limit_${a.id}') ?? a.limitMinutes;
    }
    final custom = await _loadCustomApps(prefs);
    _apps.addAll(custom);
    if (!mounted) return;
    setState(() => _loading = false);
  }

  String _formatResetTimeLabelFromMinutes(int minutes) {
    final clamped = minutes.clamp(0, 23 * 60 + 59);
    final hh = (clamped ~/ 60).toString().padLeft(2, '0');
    final mm = (clamped % 60).toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  String _formatMinutesLabel(int minutes) {
    final clamped = minutes.clamp(0, 24 * 60);
    final h = clamped ~/ 60;
    final m = clamped % 60;
    return '$h時間$m分';
  }

  Widget _buildOverviewCardCentered({
    required String title,
    required Widget child,
    VoidCallback? onTap,
  }) {
    final card = Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: _kCardBg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: Colors.black87,
            ),
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );

    if (onTap == null) return card;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: card,
    );
  }

  Widget _buildHardModeSection() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color:
            _hardModeEnabled
                ? const Color(0xFFFFF3E0)
                : Colors.white.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: _hardModeEnabled ? Colors.deepOrange : _kTrack,
          width: _hardModeEnabled ? 2 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                _hardModeEnabled
                    ? Icons.local_fire_department
                    : Icons.notifications_outlined,
                color: _hardModeEnabled ? Colors.deepOrange : Colors.black45,
                size: 20,
              ),
              const SizedBox(width: 8),
              Text(
                'ハードモード',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: _hardModeEnabled ? Colors.deepOrange : Colors.black87,
                ),
              ),
              const Spacer(),
              Switch(
                value: _hardModeEnabled,
                onChanged: _setHardModeEnabled,
                activeColor: Colors.deepOrange,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            _hardModeEnabled
                ? '制限超過時にアプリが強制的に前面に表示されます'
                : '制限超過時に通知で知らせます（タップで画面に移動）',
            style: TextStyle(
              fontSize: 13,
              color:
                  _hardModeEnabled
                      ? Colors.deepOrange.shade700
                      : Colors.black54,
            ),
          ),
          if (_hardModeEnabled && !_hasOverlayPermission) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.orange[50],
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.orange),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.warning_amber,
                    color: Colors.orange,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      '「他のアプリの上に表示」の権限が必要です',
                      style: TextStyle(fontSize: 12, color: Colors.orange),
                    ),
                  ),
                  TextButton(
                    onPressed: _openOverlayPermissionSettings,
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.orange,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                    ),
                    child: const Text(
                      '許可する',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildMonitoringModeSection() {
    const modeColors = [
      Color(0xFF2563EB),
      Color(0xFF16A34A),
      Color(0xFF9CA3AF),
    ];
    const modeIcons = [
      Icons.bolt,
      Icons.eco_outlined,
      Icons.pause_circle_outline,
    ];
    const modeLabels = ['リアルタイム', '省エネ', '監視しない'];
    const modeSubs = ['毎1分', '毎15分', 'OFF'];
    const modeDescs = [
      '1分ごとに正確に監視。制限超過をすぐに検知できます。',
      '15分ごとに省エネ監視。通知が少し遅れる場合があります。',
      '自動監視を停止します。手動で使用状況を確認できます。',
    ];

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _kTrack),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                _monitorMode == 2 ? Icons.sensors_off_outlined : Icons.sensors,
                color: modeColors[_monitorMode],
                size: 20,
              ),
              const SizedBox(width: 8),
              Text(
                'バックグラウンド監視',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: _kPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: List.generate(3, (i) {
              final selected = _monitorMode == i;
              final color = modeColors[i];
              return Expanded(
                child: Padding(
                  padding: EdgeInsets.only(right: i < 2 ? 8 : 0),
                  child: GestureDetector(
                    onTap: () => _applyMonitorMode(i),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      decoration: BoxDecoration(
                        color:
                            selected
                                ? color.withValues(alpha: 0.12)
                                : Colors.grey[100],
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: selected ? color : Colors.transparent,
                          width: 2,
                        ),
                      ),
                      child: Column(
                        children: [
                          Icon(
                            modeIcons[i],
                            color: selected ? color : Colors.black38,
                            size: 22,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            modeLabels[i],
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: selected ? color : Colors.black54,
                            ),
                          ),
                          Text(
                            modeSubs[i],
                            style: TextStyle(
                              fontSize: 10,
                              color:
                                  selected
                                      ? color.withValues(alpha: 0.8)
                                      : Colors.black38,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }),
          ),
          const SizedBox(height: 10),
          Text(
            modeDescs[_monitorMode],
            style: TextStyle(
              fontSize: 12,
              color: modeColors[_monitorMode].withValues(alpha: 0.85),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCycleSection() {
    final cycle = _cycleConfig;
    final isActive = cycle != null && !cycle.isExpired;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color:
            isActive
                ? const Color(0xFFEEF2FF)
                : Colors.white.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isActive ? const Color(0xFF6366F1) : _kTrack,
          width: isActive ? 2 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isActive ? Icons.flag : Icons.flag_outlined,
                color: isActive ? const Color(0xFF6366F1) : Colors.black45,
                size: 20,
              ),
              const SizedBox(width: 8),
              Text(
                '7日間チャレンジ',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: isActive ? const Color(0xFF6366F1) : Colors.black87,
                ),
              ),
              const Spacer(),
              if (isActive)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF6366F1),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '残り${cycle.daysRemaining}日',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (isActive) ...[
            Text(
              '1日上限: ${cycle.totalLimitMinutes ~/ 60}時間${cycle.totalLimitMinutes % 60 == 0 ? '' : '${cycle.totalLimitMinutes % 60}分'}',
              style: const TextStyle(fontSize: 13, color: Colors.black54),
            ),
            const SizedBox(height: 4),
            ...cycle.apps.map(
              (a) => Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Row(
                  children: [
                    const Icon(Icons.circle, size: 7, color: Color(0xFF6366F1)),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        a.label,
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                    Text(
                      '${a.limitMinutes}分',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Colors.black45,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
          ] else
            const Padding(
              padding: EdgeInsets.only(bottom: 10),
              child: Text(
                '毎日の利用制限と制限するアプリ3つを決めて、7日間チャレンジを始めましょう。達成すると好感度ボーナスを獲得できます！',
                style: TextStyle(fontSize: 13, color: Colors.black54),
              ),
            ),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: () async {
                final result = await Navigator.push<bool>(
                  context,
                  MaterialPageRoute(builder: (_) => const CycleSetupPage()),
                );
                if (result == true) {
                  unawaited(_loadOverviewData());
                }
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF6366F1),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: Text(
                isActive ? '新しいサイクルを設定' : 'サイクルを開始',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOverviewSection() {
    if (_overviewLoading) {
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 18),
        decoration: BoxDecoration(
          color: _kCardBg,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
        ),
        child: const Center(child: CircularProgressIndicator()),
      );
    }

    final todayMinutes = (_todayTotalUsageMs / 60000).floor();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!_hasExactAlarmPermission) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0xFFFF6B6B).withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: const Color(0xFFFF6B6B).withValues(alpha: 0.6),
              ),
            ),
            child: Row(
              children: [
                const Icon(Icons.alarm_off, color: Color(0xFFCC0000), size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: const [
                      Text(
                        'アラームとリマインダーの許可が必要です',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                          color: Color(0xFFCC0000),
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'この許可がないとリセット時刻の通知が最大10分遅れます。',
                        style: TextStyle(fontSize: 12, color: Colors.black87),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () async {
                    await openExactAlarmSettings();
                    await Future.delayed(const Duration(milliseconds: 800));
                    await _checkExactAlarmPermission();
                  },
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFFCC0000),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                  ),
                  child: const Text(
                    '許可する',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        _buildOverviewCardCentered(
          title: '計測リセット時刻',
          onTap: _openDayResetMinutesPicker,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _formatResetTimeLabelFromMinutes(_dayResetMinutes),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 34,
                  fontWeight: FontWeight.w900,
                  color: Colors.black87,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'タップして設定',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.black45, fontSize: 14),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _buildOverviewCardCentered(
          title: 'スマホ全体の使用時間制限',
          onTap: _openTotalScreenLimitPicker,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _formatMinutesLabel(_totalScreenLimitMinutes),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 34,
                  fontWeight: FontWeight.w900,
                  color: Colors.black87,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'タップして設定',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.black45, fontSize: 14),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _buildOverviewCardCentered(
          title: 'スマホ全体の使用時間',
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _formatMinutesLabel(todayMinutes),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 34,
                  fontWeight: FontWeight.w900,
                  color: Colors.black87,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                '今日の使用時間',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.black45, fontSize: 14),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _buildLoginBonusRewardCard(),
      ],
    );
  }

  String _formatLoginBonusRewardsSummary() {
    final rewards =
        _loginBonusRewards.isEmpty ? <int>[100, 150, 200] : _loginBonusRewards;
    return rewards.map((value) => '$value').join(' / ');
  }

  Widget _buildLoginBonusRewardCard() {
    return _buildOverviewCardCentered(
      title: 'ログインボーナス報酬',
      onTap: _openLoginBonusRewardEditor,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_loginBonusRewardsLoading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: CircularProgressIndicator(),
            )
          else
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                for (
                  var i = 0;
                  i <
                      (_loginBonusRewards.isEmpty
                          ? 1
                          : _loginBonusRewards.length);
                  i++
                )
                  Chip(
                    label: Text(
                      _loginBonusRewards.isEmpty
                          ? '未設定'
                          : 'Day ${i + 1}: ${_loginBonusRewards[i]}',
                    ),
                    backgroundColor: const Color(0xFFF4F6FB),
                  ),
              ],
            ),
          const SizedBox(height: 8),
          const Text(
            'タップして編集',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.black45, fontSize: 14),
          ),
        ],
      ),
    );
  }

  Future<void> _openLoginBonusRewardEditor() async {
    final initialRewards =
        _loginBonusRewards.isEmpty
            ? <int>[100, 150, 200, 250, 300, 400, 500]
            : List<int>.from(_loginBonusRewards);
    final controllers =
        initialRewards
            .map((value) => TextEditingController(text: value.toString()))
            .toList();

    if (!mounted) return;

    final saved = await showDialog<List<int>>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setLocalState) {
            void addRow() {
              setLocalState(() {
                controllers.add(TextEditingController(text: '100'));
              });
            }

            void removeRow(int index) {
              if (controllers.length == 1) return;
              setLocalState(() {
                controllers[index].dispose();
                controllers.removeAt(index);
              });
            }

            List<int> buildRewards() {
              return controllers
                  .map((controller) => int.tryParse(controller.text) ?? 0)
                  .where((value) => value > 0)
                  .toList();
            }

            return AlertDialog(
              title: const Text('ログインボーナス報酬を編集'),
              content: SizedBox(
                width: 420,
                height: 360,
                child: Column(
                  children: [
                    const Text(
                      '各日ごとの報酬コインを編集できます。',
                      style: TextStyle(fontSize: 13, color: Colors.black54),
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: ListView.separated(
                        itemCount: controllers.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (context, index) {
                          return Row(
                            children: [
                              SizedBox(
                                width: 74,
                                child: Text(
                                  'Day ${index + 1}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              Expanded(
                                child: TextField(
                                  controller: controllers[index],
                                  keyboardType: TextInputType.number,
                                  inputFormatters: [
                                    FilteringTextInputFormatter.digitsOnly,
                                  ],
                                  decoration: const InputDecoration(
                                    isDense: true,
                                    border: OutlineInputBorder(),
                                    hintText: 'コイン数',
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              IconButton(
                                onPressed: () => removeRow(index),
                                icon: const Icon(Icons.remove_circle_outline),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        TextButton.icon(
                          onPressed: addRow,
                          icon: const Icon(Icons.add),
                          label: const Text('行を追加'),
                        ),
                        const Spacer(),
                        TextButton(
                          onPressed: () => Navigator.of(ctx).pop(),
                          child: const Text('キャンセル'),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton(
                          onPressed: () {
                            final values = buildRewards();
                            Navigator.of(
                              ctx,
                            ).pop(values.isEmpty ? _loginBonusRewards : values);
                          },
                          child: const Text('保存'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    for (final controller in controllers) {
      controller.dispose();
    }

    if (saved == null || saved.isEmpty) return;
    await saveLoginBonusRewards(saved);
    if (!mounted) return;
    setState(() {
      _loginBonusRewards = saved;
    });
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('ログボ報酬を保存しました')));
  }

  Future<void> _saveTotalScreenLimitMinutes(int minutes) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(
        kTotalScreenLimitKey,
        minutes.clamp(
          _kMinTotalScreenLimitMinutes,
          _kMaxTotalScreenLimitMinutes,
        ),
      );
    } catch (e) {
      debugPrint('_saveTotalScreenLimitMinutes error: $e');
    }
  }

  Widget _pickerSelectionOverlay() {
    return const SizedBox.shrink();
  }

  TextStyle _pickerItemStyle({required bool selected}) {
    return TextStyle(
      fontSize: 18,
      fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
      color: selected ? Colors.white : Colors.black45,
    );
  }

  Widget _pickerItem({required String text, required bool selected}) {
    return Center(
      child: Container(
        height: 44,
        margin: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: selected ? _kPrimary : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        alignment: Alignment.center,
        child: Text(text, style: _pickerItemStyle(selected: selected)),
      ),
    );
  }

  Future<void> _openDayResetMinutesPicker() async {
    final current = _dayResetMinutes.clamp(0, 23 * 60 + 59);
    final hourOptions = List<int>.generate(24, (i) => i);
    final minuteOptions = List<int>.generate(60, (i) => i);

    int tempHour = (current ~/ 60).clamp(0, 23);
    int tempMinute = (current % 60).clamp(0, 59);

    final hourController = FixedExtentScrollController(initialItem: tempHour);
    final minuteController = FixedExtentScrollController(
      initialItem: tempMinute,
    );

    if (!mounted) return;

    final picked = await showDialog<int>(
      context: context,
      builder: (ctx) {
        return Dialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          backgroundColor: Colors.white,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 24,
            vertical: 24,
          ),
          child: StatefulBuilder(
            builder: (ctx, setLocalState) {
              final previewMinutes = tempHour * 60 + tempMinute;
              return SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 16, 14, 14),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        '計測リセット時刻',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _formatResetTimeLabelFromMinutes(previewMinutes),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w900,
                          color: _kPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      const Text(
                        'スライドして時間を設定',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.black45, fontSize: 12),
                      ),
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.blueGrey.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: Colors.black12),
                        ),
                        child: SizedBox(
                          height: 150,
                          child: Row(
                            children: [
                              Expanded(
                                child: CupertinoPicker(
                                  scrollController: hourController,
                                  itemExtent: 44,
                                  selectionOverlay: _pickerSelectionOverlay(),
                                  useMagnifier: false,
                                  onSelectedItemChanged: (index) {
                                    setLocalState(
                                      () => tempHour = hourOptions[index],
                                    );
                                  },
                                  children: [
                                    for (final h in hourOptions)
                                      _pickerItem(
                                        text: h.toString().padLeft(2, '0'),
                                        selected: h == tempHour,
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: CupertinoPicker(
                                  scrollController: minuteController,
                                  itemExtent: 44,
                                  selectionOverlay: _pickerSelectionOverlay(),
                                  useMagnifier: false,
                                  onSelectedItemChanged: (index) {
                                    setLocalState(
                                      () => tempMinute = minuteOptions[index],
                                    );
                                  },
                                  children: [
                                    for (final m in minuteOptions)
                                      _pickerItem(
                                        text: m.toString().padLeft(2, '0'),
                                        selected: m == tempMinute,
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        '1分単位で設定できます',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.black45, fontSize: 12),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          TextButton(
                            onPressed: () => Navigator.of(ctx).pop(),
                            child: const Text('キャンセル'),
                          ),
                          const Spacer(),
                          SizedBox(
                            width: 120,
                            height: 40,
                            child: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: _kPrimary,
                                foregroundColor: Colors.white,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(22),
                                ),
                              ),
                              onPressed: () {
                                final minutes = tempHour * 60 + tempMinute;
                                Navigator.of(ctx).pop(minutes);
                              },
                              child: const Text('決定'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );

    hourController.dispose();
    minuteController.dispose();

    if (picked == null) return;
    final oldMinutes = _dayResetMinutes;
    final oldH = oldMinutes ~/ 60;
    final oldM = (oldMinutes % 60).toString().padLeft(2, '0');
    final newH = picked ~/ 60;
    final newM = (picked % 60).toString().padLeft(2, '0');
    debugPrint('[NOTIF_SETTINGS] 計測リセット時刻変更: $oldH:$oldM → $newH:$newM');
    await saveDayResetMinutes(picked);
    await applyResetTimeChange(picked);
    if (!mounted) return;
    setState(() => _dayResetMinutes = picked);
    unawaited(_loadOverviewData());
    unawaited(_checkExactAlarmPermission());

    // 次の通知がいつ届くか Snackbar で明示
    final now = DateTime.now();
    var nextFire = DateTime(now.year, now.month, now.day, newH, picked % 60);
    if (!nextFire.isAfter(now))
      nextFire = nextFire.add(const Duration(days: 1));
    final dayLabel = nextFire.day == now.day ? '本日' : '明日';
    final minLabel = (picked % 60).toString().padLeft(2, '0');
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('次のリセット通知: $dayLabel $newH:$minLabel'),
        duration: const Duration(seconds: 4),
      ),
    );
  }

  Future<void> _openTotalScreenLimitPicker() async {
    final current = _totalScreenLimitMinutes.clamp(
      _kMinTotalScreenLimitMinutes,
      _kMaxTotalScreenLimitMinutes,
    );

    final hourOptions = List<int>.generate(13, (i) => i); // 0..12
    final minuteOptions = List<int>.generate(60, (i) => i);

    int tempHour = (current ~/ 60).clamp(0, 12);
    int tempMinute = current % 60;

    final hourController = FixedExtentScrollController(initialItem: tempHour);
    final minuteController = FixedExtentScrollController(
      initialItem: tempMinute,
    );

    if (!mounted) return;

    final picked = await showDialog<int>(
      context: context,
      builder: (ctx) {
        return Dialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          backgroundColor: Colors.white,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 24,
            vertical: 24,
          ),
          child: StatefulBuilder(
            builder: (ctx, setLocalState) {
              final raw = tempHour * 60 + tempMinute;
              final previewMinutes =
                  raw
                      .clamp(
                        _kMinTotalScreenLimitMinutes,
                        _kMaxTotalScreenLimitMinutes,
                      )
                      .toInt();
              return SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 16, 14, 14),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'スマホ全体の使用時間',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _formatMinutesLabel(previewMinutes),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w900,
                          color: _kPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      const Text(
                        'スライドして時間を設定',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.black45, fontSize: 12),
                      ),
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.blueGrey.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: Colors.black12),
                        ),
                        child: SizedBox(
                          height: 150,
                          child: Row(
                            children: [
                              Expanded(
                                child: CupertinoPicker(
                                  scrollController: hourController,
                                  itemExtent: 44,
                                  selectionOverlay: _pickerSelectionOverlay(),
                                  useMagnifier: false,
                                  onSelectedItemChanged: (index) {
                                    setLocalState(
                                      () => tempHour = hourOptions[index],
                                    );
                                  },
                                  children: [
                                    for (final h in hourOptions)
                                      _pickerItem(
                                        text: h.toString().padLeft(2, '0'),
                                        selected: h == tempHour,
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: CupertinoPicker(
                                  scrollController: minuteController,
                                  itemExtent: 44,
                                  selectionOverlay: _pickerSelectionOverlay(),
                                  useMagnifier: false,
                                  onSelectedItemChanged: (index) {
                                    setLocalState(
                                      () => tempMinute = minuteOptions[index],
                                    );
                                  },
                                  children: [
                                    for (final m in minuteOptions)
                                      _pickerItem(
                                        text: m.toString().padLeft(2, '0'),
                                        selected: m == tempMinute,
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        '設定範囲: 00:30 ～ 12:00（1分単位）',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.black45, fontSize: 12),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          TextButton(
                            onPressed: () => Navigator.of(ctx).pop(),
                            child: const Text('キャンセル'),
                          ),
                          const Spacer(),
                          SizedBox(
                            width: 120,
                            height: 40,
                            child: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: _kPrimary,
                                foregroundColor: Colors.white,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(22),
                                ),
                              ),
                              onPressed: () {
                                final raw = tempHour * 60 + tempMinute;
                                final clamped =
                                    raw
                                        .clamp(
                                          _kMinTotalScreenLimitMinutes,
                                          _kMaxTotalScreenLimitMinutes,
                                        )
                                        .toInt();
                                Navigator.of(ctx).pop(clamped);
                              },
                              child: const Text('決定'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );

    hourController.dispose();
    minuteController.dispose();

    if (picked == null) return;
    await _saveTotalScreenLimitMinutes(picked);
    if (!mounted) return;
    setState(() => _totalScreenLimitMinutes = picked);
    unawaited(_loadOverviewData());
  }

  Future<void> _loadHardModeEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    final hardModeEnabled = prefs.getBool('hard_mode_enabled') ?? false;
    if (mounted) {
      setState(() {
        _hardModeEnabled = hardModeEnabled;
      });
    }
  }

  Future<void> _loadMonitorMode() async {
    final prefs = await SharedPreferences.getInstance();
    final mode = prefs.getInt('monitor_mode') ?? 0;
    if (mounted) setState(() => _monitorMode = mode.clamp(0, 2));
  }

  Future<void> _applyMonitorMode(int mode) async {
    if (!mounted) return;
    setState(() => _monitorMode = mode);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('monitor_mode', mode);
    switch (mode) {
      case 0: // リアルタイム（毎1分 フォアグラウンドサービス）
        await startContinuousMonitoring(intervalMs: 60000);
        await cancelPeriodicAggregation();
      case 1: // 省エネ（毎15分 WorkManager）
        await stopContinuousMonitoring();
        await schedulePeriodicAggregation();
      case 2: // 監視しない
        await stopContinuousMonitoring();
        await cancelPeriodicAggregation();
    }
    await _refreshMonitoringStatus();
  }

  Future<void> _setHardModeEnabled(bool enabled) async {
    if (enabled) {
      // ハードモードを有効にする前にオーバーレイ権限をチェック
      try {
        final hasPermission = await _platform.invokeMethod(
          'hasOverlayPermission',
        );
        if (hasPermission != true) {
          // 権限がない場合、設定画面を開く
          if (mounted) {
            final shouldOpenSettings = await showDialog<bool>(
              context: context,
              builder:
                  (context) => AlertDialog(
                    title: const Text('オーバーレイ権限が必要です'),
                    content: const Text(
                      'ハードモードを使用するには、他のアプリの上に表示する権限が必要です。\n設定画面を開きますか？',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text('キャンセル'),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('設定を開く'),
                      ),
                    ],
                  ),
            );

            if (shouldOpenSettings == true) {
              await _openOverlayPermissionSettings();
              // 権限付与を待つ
              return;
            } else {
              // キャンセルされた場合、有効化しない
              return;
            }
          }
        }
      } catch (e) {
        debugPrint('オーバーレイ権限チェックエラー: $e');
      }
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('hard_mode_enabled', enabled);
    setState(() {
      _hardModeEnabled = enabled;
    });
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(enabled ? 'ハードモード（オーバーレイ）: 有効' : 'ハードモード（オーバーレイ）: 無効'),
        ),
      );
    }
  }

  Future<void> _loadDebugModeEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    final debugModeEnabled = prefs.getBool('debug_mode_enabled') ?? false;
    if (mounted) {
      setState(() {
        _debugModeEnabled = debugModeEnabled;
      });
    }
  }

  Future<void> _checkOverlayPermission() async {
    try {
      final hasPermission = await _platform.invokeMethod(
        'hasOverlayPermission',
      );
      if (mounted) {
        setState(() {
          _hasOverlayPermission = hasPermission == true;
        });
      }
    } catch (e) {
      debugPrint('オーバーレイ権限チェックエラー: $e');
    }
  }

  Future<void> _checkExactAlarmPermission() async {
    final has = await checkExactAlarmPermission();
    if (mounted) {
      setState(() => _hasExactAlarmPermission = has);
    }
  }

  Future<void> _setDebugModeEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('debug_mode_enabled', enabled);
    setState(() {
      _debugModeEnabled = enabled;
    });
    if (mounted) {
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

  Future<List<_AppInfo>> _loadCustomApps(SharedPreferences prefs) async {
    final list = prefs.getStringList('custom_apps') ?? [];
    final result = <_AppInfo>[];
    for (final s in list) {
      try {
        final map = json.decode(s) as Map<String, dynamic>;
        result.add(
          _AppInfo(
            id: map['id'] as String,
            name: map['name'] as String,
            icon: Icons.apps,
            limitMinutes: (map['limit'] as int?) ?? 60,
            currentMs: 0,
            isCustom: true,
          ),
        );
      } catch (e) {
        debugPrint('loadCustomApps decode error: $e');
      }
    }
    return result;
  }

  Future<void> _saveLimit(String id, int minutes) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('limit_$id', minutes);
    // Also inform native side so background worker uses updated limits
    try {
      await _platform.invokeMethod('updateLimit', {
        'limitMinutes': minutes,
        'appKey': id,
      });
    } catch (_) {}
  }

  Future<void> _persistCustomApps() async {
    final prefs = await SharedPreferences.getInstance();
    final custom =
        _apps.where((e) => !_defaultIds.contains(e.id)).map((e) {
          final map = {'id': e.id, 'name': e.name, 'limit': e.limitMinutes};
          // packageフィールドが空でなければ追加（データサイズ削減）
          final pkg = e.package?.isNotEmpty == true ? e.package : null;
          if (pkg != null) {
            map['package'] = pkg;
          }
          return json.encode(map);
        }).toList();
    await prefs.setStringList('custom_apps', custom);
    debugPrint('カスタムアプリを保存: $custom');

    // Debug: Print all keys in SharedPreferences to help with debugging
    final allKeys = prefs.getKeys();
    debugPrint('SharedPreferences all keys: $allKeys');
    for (final key in allKeys) {
      final value = prefs.get(key);
      debugPrint('  $key => ${value.runtimeType}: $value');
    }

    // Sync to native side
    await syncCustomAppsToNative();
  }

  Future<void> _openUsageAccessSettings() async {
    try {
      await _platform.invokeMethod('requestUsageAccess');
    } catch (_) {}
  }

  Future<void> _openOverlayPermissionSettings() async {
    try {
      await _platform.invokeMethod('requestOverlayPermission');
      // 権限設定画面から戻ってきたら権限状態を再チェック
      await Future.delayed(const Duration(milliseconds: 500));
      await _checkOverlayPermission();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('パーミッション設定画面を開けませんでした: $e')));
      }
    }
  }

  Future<void> _sendDebugOverlayTest() async {
    try {
      // Android 13+ の場合は通知許可も試行
      await _platform.invokeMethod('requestNotificationPermission');
    } catch (_) {}
    try {
      await _platform.invokeMethod('debugTestOverlayNotification');
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('デバッグ: フルスクリーン通知を送信しました')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('デバッグ通知の送信に失敗: $e')));
      }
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
        ).showSnackBar(SnackBar(content: Text('監視開始に失敗しました: $e')));
      }
    }
  }

  Future<void> _stopMonitoring() async {
    try {
      final ok = await stopContinuousMonitoring();
      // Force delay to ensure service has time to clean up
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
        ).showSnackBar(SnackBar(content: Text('監視停止に失敗しました: $e')));
      }
    }
  }

  Future<void> _scheduleAggregation() async {
    try {
      await _platform.invokeMethod('schedulePeriodicAggregation');
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('15分集計をスケジュールしました')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('スケジュールに失敗しました: $e')));
      }
    }
  }

  Future<void> _loadAppLists() async {
    setState(() => _appsLoading = true);
    try {
      final installed = await _fetchInstalledApps();
      final suggested = await _fetchSuggestedApps();
      if (mounted) {
        setState(() {
          _installedApps = installed;
          _suggestedApps = suggested;
        });
      }
    } finally {
      if (mounted) setState(() => _appsLoading = false);
    }
  }

  Widget _buildListTab(BuildContext dialogContext) {
    final installed = _installedApps.filtered(_searchCtrl.text);
    final suggested = _suggestedApps.filtered(_searchCtrl.text);

    return Column(
      children: [
        TextField(
          controller: _searchCtrl,
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: 'アプリ名やIDで検索',
          ),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 8),
        if (_appsLoading)
          const Expanded(child: Center(child: CircularProgressIndicator()))
        else
          Expanded(
            child: ListView(
              children: [
                if (suggested.isNotEmpty) ...[
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 4),
                    child: Text(
                      'おすすめ',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                  ...suggested.map(
                    (c) => _buildCandidateTile(dialogContext, c),
                  ),
                  const Divider(),
                ],
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 4),
                  child: Text(
                    'インストール済み',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                ...installed.map((c) => _buildCandidateTile(dialogContext, c)),
                if (installed.isEmpty && suggested.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('取得できるアプリがありません。権限を確認してください。'),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildCandidateTile(BuildContext dialogContext, _AppCandidate c) {
    final already = _apps.any((e) => e.id == c.id);
    return ListTile(
      leading: CircleAvatar(child: Text(c.name.isNotEmpty ? c.name[0] : '?')),
      title: Text(c.name),
      subtitle: Text(c.id),
      trailing:
          already
              ? const Text('追加済み', style: TextStyle(color: Colors.black54))
              : const Icon(Icons.add),
      onTap:
          already
              ? null
              : () async {
                setState(() {
                  _apps.add(
                    _AppInfo(
                      id: c.id,
                      name: c.name,
                      icon: Icons.apps,
                      limitMinutes: 60,
                      currentMs: 0,
                      isCustom: true,
                      package: c.package ?? c.id,
                    ),
                  );
                });
                await _saveLimit(c.id, 60);
                await _persistCustomApps();
                if (mounted) dialogContext.showSnack('追加しました');
                if (dialogContext.mounted) Navigator.of(dialogContext).pop();
              },
    );
  }

  Widget _buildManualTab(BuildContext ctx) {
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _newIdCtrl,
            decoration: const InputDecoration(labelText: 'アプリID (パッケージ名など)'),
          ),
          TextField(
            controller: _newNameCtrl,
            decoration: const InputDecoration(labelText: '表示名'),
          ),
          TextField(
            controller: _newLimitCtrl,
            decoration: const InputDecoration(
              labelText: '制限(分)',
              hintText: '例: 60',
            ),
            keyboardType: TextInputType.number,
          ),
          const SizedBox(height: 12),
          ElevatedButton(
            onPressed: () async {
              final id = _newIdCtrl.text.trim();
              final name = _newNameCtrl.text.trim();
              final limit = _newLimitCtrl.asIntOrZero;
              if (id.isEmpty || name.isEmpty || limit <= 0) {
                ctx.showSnack('ID・名前・制限(分)を入力してください');
                return;
              }
              final exists = _apps.indexWhere((e) => e.id == id);
              setState(() {
                if (exists >= 0) {
                  _apps[exists].limitMinutes = limit;
                } else {
                  _apps.add(
                    _AppInfo(
                      id: id,
                      name: name,
                      icon: Icons.apps,
                      limitMinutes: limit,
                      currentMs: 0,
                      isCustom: true,
                      package: id,
                    ),
                  );
                }
              });
              await _saveLimit(id, limit);
              await _persistCustomApps();
              if (mounted) ctx.showSnack('追加しました');
              if (ctx.mounted) Navigator.of(ctx).pop();
            },
            child: const Text('追加'),
          ),
        ],
      ),
    );
  }

  Future<List<_AppCandidate>> _fetchInstalledApps() async {
    try {
      final List<dynamic>? res = await _platform.invokeMethod(
        'getInstalledApps',
      );
      if (res == null) return [];
      return res
          .whereType<Map>()
          .map((m) {
            final packageStr = (m['package'] ?? m['id'] ?? '').toString();
            return _AppCandidate(
              id: packageStr,
              name: (m['name'] ?? m['label'] ?? '').toString(),
              package: packageStr.isNotEmpty ? packageStr : null,
              iconBase64: m['icon']?.toString(),
            );
          })
          .where((c) => c.id.isNotEmpty && c.name.isNotEmpty)
          .toList();
    } catch (e) {
      debugPrint('getInstalledApps error: $e');
      return [];
    }
  }

  Future<List<_AppCandidate>> _fetchSuggestedApps() async {
    try {
      final List<dynamic>? res = await _platform.invokeMethod(
        'getSuggestedApps',
      );
      if (res == null) return [];
      return res
          .whereType<Map>()
          .map(
            (m) => _AppCandidate(
              id: (m['id'] ?? m['appKey'] ?? '').toString(),
              name: (m['name'] ?? m['label'] ?? m['id'] ?? '').toString(),
              suggested: true,
            ),
          )
          .where((c) => c.id.isNotEmpty && c.name.isNotEmpty)
          .toList();
    } catch (e) {
      debugPrint('getSuggestedApps error: $e');
      return [];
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

  Future<void> _showAddDialog() async {
    _newIdCtrl.clear();
    _newNameCtrl.clear();
    _newLimitCtrl.text = '60';
    _searchCtrl.clear();
    await _loadAppLists();

    await showDialog(
      context: context,
      builder: (ctx) {
        final maxH = min(320.0, MediaQuery.of(ctx).size.height * 0.6);
        return DefaultTabController(
          length: 2,
          child: AlertDialog(
            title: const Text('アプリを追加'),
            content: SizedBox(
              width: 360,
              height: maxH + 48,
              child: Column(
                mainAxisSize: MainAxisSize.max,
                children: [
                  const TabBar(tabs: [Tab(text: '一覧から選ぶ'), Tab(text: '手入力')]),
                  Expanded(
                    child: TabBarView(
                      children: [_buildListTab(ctx), _buildManualTab(ctx)],
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('閉じる'),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildAccountCard() {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return const SizedBox.shrink();
    final profile = FirebaseFirestore.instance
        .collection('users')
        .doc(user.uid);

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: profile.snapshots(),
      builder: (context, snapshot) {
        final name =
            snapshot.data?.data()?['displayName'] as String? ??
            user.displayName ??
            '名前未設定';
        return Card(
          color: Colors.white.withValues(alpha: 0.85),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'アカウント',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 12),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const CircleAvatar(child: Icon(Icons.person)),
                  title: Text(name),
                  subtitle: Text(user.isAnonymous ? '匿名ログイン' : 'Google ログイン'),
                  trailing: IconButton(
                    tooltip: '名前を変更',
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () => _editDisplayName(profile, name),
                  ),
                ),
                const SizedBox(height: 4),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _confirmSignOut,
                    icon: const Icon(Icons.logout),
                    label: const Text('ログアウト'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _editDisplayName(
    DocumentReference<Map<String, dynamic>> profile,
    String currentName,
  ) async {
    final controller = TextEditingController(text: currentName);
    final formKey = GlobalKey<FormState>();
    final name = await showDialog<String>(
      context: context,
      builder:
          (dialogContext) => AlertDialog(
            title: const Text('アプリ内の名前を変更'),
            content: Form(
              key: formKey,
              child: TextFormField(
                controller: controller,
                autofocus: true,
                maxLength: 20,
                decoration: const InputDecoration(
                  labelText: '表示名',
                  border: OutlineInputBorder(),
                ),
                validator: (value) {
                  final length = value?.trim().length ?? 0;
                  if (length < 2) return '2文字以上で入力してください';
                  if (length > 20) return '20文字以内で入力してください';
                  return null;
                },
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('キャンセル'),
              ),
              FilledButton(
                onPressed: () {
                  if (formKey.currentState!.validate()) {
                    Navigator.pop(dialogContext, controller.text.trim());
                  }
                },
                child: const Text('保存'),
              ),
            ],
          ),
    );
    controller.dispose();
    if (name == null) return;
    try {
      await profile.set({
        'displayName': name,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      await FirebaseAuth.instance.currentUser?.updateDisplayName(name);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('名前を保存できませんでした')));
      }
    }
  }

  Future<void> _confirmSignOut() async {
    final accepted = await showDialog<bool>(
      context: context,
      builder:
          (dialogContext) => AlertDialog(
            title: const Text('ログアウトしますか？'),
            content: const Text('匿名ログインの場合、このアカウントに戻れないことがあります。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('キャンセル'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('ログアウト'),
              ),
            ],
          ),
    );
    if (accepted == true) {
      await FirebaseAuth.instance.signOut();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _kSurface,
      body:
          _loading
              ? const Center(child: CircularProgressIndicator())
              : ListView.separated(
                padding: const EdgeInsets.fromLTRB(16, 20, 16, 20),
                itemCount: _apps.length + 7,
                separatorBuilder: (_, __) => const SizedBox(height: 14),
                itemBuilder: (context, idx) {
                  // インデックス 0: 概要（リセット時刻 / 全体制限 / 今日の使用時間）
                  if (idx == 0) {
                    return _buildOverviewSection();
                  }

                  // インデックス 1: 7日サイクルセクション
                  if (idx == 1) {
                    return _buildCycleSection();
                  }

                  // インデックス 2: ハードモード
                  if (idx == 2) {
                    return _buildHardModeSection();
                  }

                  // インデックス 3: バックグラウンド監視モード
                  if (idx == 3) {
                    return _buildMonitoringModeSection();
                  }

                  // インデックス 4: ログボ報酬設定
                  if (idx == 4) {
                    return _buildLoginBonusRewardCard();
                  }

                  // インデックス 5: アプリを追加ボタン
                  if (idx == 5) {
                    return ElevatedButton.icon(
                      icon: const Icon(Icons.add, size: 28),
                      label: const Text(
                        '監視するアプリを追加',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      onPressed: _showAddDialog,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white.withValues(alpha: 0.60),
                        foregroundColor: _kPrimary,
                        padding: const EdgeInsets.symmetric(
                          vertical: 20,
                          horizontal: 24,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    );
                  }

                  // インデックス 6 to _apps.length + 5: アプリ一覧
                  if (idx >= 6 && idx <= _apps.length + 5) {
                    final appIdx = idx - 6;
                    final app = _apps[appIdx];
                    return _UsageCard(
                      appName: app.name,
                      icon: app.icon,
                      limitMinutes: app.limitMinutes,
                      currentMs: app.currentMs,
                      minMinutes: 10,
                      maxMinutes: 420,
                      isCustom: app.isCustom,
                      onDelete:
                          app.isCustom
                              ? () async {
                                setState(() => _apps.removeAt(appIdx));
                                await _persistCustomApps();
                              }
                              : null,
                      onChanged: (m) {
                        setState(() => app.limitMinutes = m);
                        _saveLimit(app.id, m);
                      },
                    );
                  }

                  // インデックス _apps.length + 2: 設定ボタン群
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildAccountCard(),
                      const SizedBox(height: 14),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _kPrimary,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        icon: const Icon(Icons.save),
                        label: const Text('設定を保存'),
                        onPressed: () async {
                          // Save all limits
                          for (var a in _apps) {
                            await _saveLimit(a.id, a.limitMinutes);
                          }
                          await _persistCustomApps();

                          if (mounted) {
                            ScaffoldMessenger.of(this.context).showSnackBar(
                              const SnackBar(content: Text('設定を保存しました')),
                            );
                          }
                        },
                      ),
                      const SizedBox(height: 8),
                      // デバッグページへ
                      ElevatedButton.icon(
                        icon: const Icon(Icons.bug_report),
                        label: const Text('デバッグページ'),
                        onPressed:
                            () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const DebugPage(),
                              ),
                            ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.red[900],
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      // オーバーレイ権限の状態表示
                      if (!_hasOverlayPermission && _hardModeEnabled)
                        Container(
                          padding: const EdgeInsets.all(16),
                          margin: const EdgeInsets.only(bottom: 12),
                          decoration: BoxDecoration(
                            color: Colors.orange[50],
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.orange, width: 2),
                          ),
                          child: Column(
                            children: [
                              const Row(
                                children: [
                                  Icon(
                                    Icons.warning,
                                    color: Colors.orange,
                                    size: 28,
                                  ),
                                  SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      'オーバーレイ権限が必要です',
                                      style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.bold,
                                        color: Colors.orange,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              const Text(
                                'ハードモードを使用するには、他のアプリの上に表示する権限が必要です。下のボタンから設定画面を開いて権限を許可してください。',
                                style: TextStyle(
                                  fontSize: 14,
                                  color: Colors.black87,
                                ),
                              ),
                              const SizedBox(height: 12),
                              ElevatedButton.icon(
                                icon: const Icon(Icons.settings),
                                label: const Text('権限を許可する'),
                                onPressed: _openOverlayPermissionSettings,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.orange,
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 12,
                                    horizontal: 20,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(height: 12),
                      // Monitoring status
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              const Icon(
                                Icons.visibility,
                                size: 18,
                                color: Colors.black54,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                _monitoring ? '常時監視: 実行中' : '常時監視: 停止中',
                                style: const TextStyle(color: Colors.black87),
                              ),
                            ],
                          ),
                          IconButton(
                            icon: const Icon(Icons.refresh),
                            onPressed: _refreshMonitoringStatus,
                            tooltip: '状態を更新',
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      ElevatedButton.icon(
                        icon: const Icon(Icons.lock_open),
                        label: const Text('使用履歴アクセスを開く'),
                        onPressed: _openUsageAccessSettings,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.white.withValues(alpha: 0.60),
                          foregroundColor: _kPrimary,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      ElevatedButton.icon(
                        icon: const Icon(Icons.layers),
                        label: const Text('他のアプリの上に表示を許可'),
                        onPressed: _openOverlayPermissionSettings,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.white.withValues(alpha: 0.60),
                          foregroundColor: Colors.deepOrange,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      // デバッグモード選択
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.red[50],
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.red[300]!, width: 1),
                        ),
                        child: Column(
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '🐛 デバッグモード',
                                        style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.bold,
                                          color: Colors.red,
                                        ),
                                      ),
                                      SizedBox(height: 4),
                                      Text(
                                        'クールダウン無しで即座に通知をテスト',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: Colors.grey,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Switch(
                                  value: _debugModeEnabled,
                                  onChanged: _setDebugModeEnabled,
                                  activeColor: Colors.red,
                                ),
                              ],
                            ),
                            if (_debugModeEnabled)
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    color: Colors.red[100],
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const Text(
                                        '⚠️ デバッグモード ON：通知のクールダウンが無効です',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: Colors.red,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      Align(
                                        alignment: Alignment.centerRight,
                                        child: ElevatedButton.icon(
                                          icon: const Icon(
                                            Icons.notification_important,
                                          ),
                                          label: const Text(
                                            'デバッグ: オーバーレイ通知を送る',
                                          ),
                                          onPressed: _sendDebugOverlayTest,
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor: Colors.white
                                                .withValues(alpha: 0.60),
                                            foregroundColor: Colors.red,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      Align(
                                        alignment: Alignment.centerRight,
                                        child: ElevatedButton.icon(
                                          icon: const Icon(
                                            Icons.notifications_active,
                                          ),
                                          label: const Text('テスト: 即時通知を送る'),
                                          onPressed: () async {
                                            final messenger =
                                                ScaffoldMessenger.of(context);
                                            try {
                                              debugPrint(
                                                '[NOTIF_TEST] 即時テスト通知を送信',
                                              );
                                              await AwesomeNotifications()
                                                  .createNotification(
                                                    content: NotificationContent(
                                                      id: 9999,
                                                      channelKey:
                                                          'usage_channel',
                                                      title: '★テスト通知★',
                                                      body:
                                                          'この通知が届いていれば通知は正常に機能しています',
                                                      payload: const {
                                                        'route': 'story',
                                                      },
                                                      notificationLayout:
                                                          NotificationLayout
                                                              .Default,
                                                      displayOnForeground: true,
                                                      displayOnBackground: true,
                                                    ),
                                                  );
                                              messenger.showSnackBar(
                                                const SnackBar(
                                                  content: Text(
                                                    '即時通知を送信しました。届かない場合は権限を確認してください。',
                                                  ),
                                                ),
                                              );
                                            } catch (e) {
                                              debugPrint(
                                                '[NOTIF_TEST] 即時通知エラー: $e',
                                              );
                                              messenger.showSnackBar(
                                                SnackBar(
                                                  content: Text('通知送信エラー: $e'),
                                                ),
                                              );
                                            }
                                          },
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor: Colors.green[100],
                                            foregroundColor: Colors.green[900],
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      Align(
                                        alignment: Alignment.centerRight,
                                        child: ElevatedButton.icon(
                                          icon: const Icon(Icons.alarm),
                                          label: const Text('テスト: 1分後に通知を送る'),
                                          onPressed: () async {
                                            final messenger =
                                                ScaffoldMessenger.of(context);
                                            try {
                                              await scheduleBoundaryNotification(
                                                DateTime.now().hour * 60 +
                                                    DateTime.now().minute +
                                                    1,
                                              );
                                              messenger.showSnackBar(
                                                const SnackBar(
                                                  content: Text(
                                                    '1分後に通知が届きます。届かない場合はアラームとリマインダーの権限を確認してください。',
                                                  ),
                                                ),
                                              );
                                            } catch (e) {
                                              messenger.showSnackBar(
                                                SnackBar(
                                                  content: Text('通知送信エラー: $e'),
                                                ),
                                              );
                                            }
                                          },
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor: Colors.blue[100],
                                            foregroundColor: Colors.blue[900],
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      Align(
                                        alignment: Alignment.centerRight,
                                        child: ElevatedButton.icon(
                                          icon: const Icon(Icons.loop),
                                          label: const Text(
                                            'デバッグ: 7日サイクルをリセット',
                                          ),
                                          onPressed: () async {
                                            final messenger =
                                                ScaffoldMessenger.of(context);
                                            await clearCycleConfig();
                                            if (mounted) {
                                              setState(
                                                () => _cycleConfig = null,
                                              );
                                              messenger.showSnackBar(
                                                const SnackBar(
                                                  content: Text(
                                                    '7日サイクルをリセットしました',
                                                  ),
                                                ),
                                              );
                                            }
                                          },
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor: Colors.white
                                                .withValues(alpha: 0.60),
                                            foregroundColor: Colors.red,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      ElevatedButton.icon(
                        icon: Icon(_monitoring ? Icons.stop : Icons.play_arrow),
                        label: Text(_monitoring ? '常時監視を停止' : '常時監視を開始'),
                        onPressed: () async {
                          if (_monitoring) {
                            await _stopMonitoring();
                          } else {
                            await _startMonitoring();
                          }
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor:
                              _monitoring ? Colors.grey : _kPrimary,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      ElevatedButton.icon(
                        icon: const Icon(Icons.schedule),
                        label: const Text('15分ごとの集計をスケジュール'),
                        onPressed: _scheduleAggregation,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _kPrimary,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      // Daily result notification time picker
                      Container(
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.grey[300]!),
                        ),
                        padding: const EdgeInsets.all(12),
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
                                  _dailyResultTime != null
                                      ? _dailyResultTime!.format(context)
                                      : '未設定',
                                  style: const TextStyle(fontSize: 16),
                                ),
                                TextButton.icon(
                                  onPressed: _pickDailyResultTime,
                                  icon: const Icon(Icons.access_time),
                                  label: const Text('時間を設定'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            const Text(
                              '指定した時刻に1日のリザルト通知を送ります',
                              style: TextStyle(
                                color: Colors.black54,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      ElevatedButton.icon(
                        icon: const Icon(Icons.notifications_active),
                        label: const Text('通知リセット'),
                        onPressed: _clearAcknowledgement,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _kAccent,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      // Recently fetched appKeys quick-add chips
                      Builder(
                        builder: (ctx) {
                          final remainingKeys =
                              _lastFetchedKeys
                                  .where(
                                    (k) =>
                                        _apps.indexWhere((a) => a.id == k) ==
                                        -1,
                                  )
                                  .toList();
                          if (remainingKeys.isEmpty) {
                            return const SizedBox.shrink();
                          }
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                '検出された未登録アプリ',
                                style: TextStyle(fontWeight: FontWeight.bold),
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children:
                                    remainingKeys.take(10).map((k) {
                                      return ActionChip(
                                        label: Text(k),
                                        avatar: const Icon(Icons.add, size: 18),
                                        onPressed: () async {
                                          setState(() {
                                            _apps.add(
                                              _AppInfo(
                                                id: k,
                                                name: k,
                                                icon: Icons.apps,
                                                limitMinutes: 60,
                                                currentMs: 0,
                                                isCustom: true,
                                              ),
                                            );
                                          });
                                          await _saveLimit(k, 60);
                                          await _persistCustomApps();
                                          if (ctx.mounted) {
                                            ctx.showSnack('追加しました: $k');
                                          }
                                        },
                                      );
                                    }).toList(),
                              ),
                              if (remainingKeys.length > 10)
                                Padding(
                                  padding: const EdgeInsets.only(top: 8),
                                  child: Text(
                                    '...他 ${remainingKeys.length - 10} 件',
                                  ),
                                ),
                              const SizedBox(height: 12),
                            ],
                          );
                        },
                      ),
                      if (_debugModeEnabled) ...[
                        const SizedBox(height: 12),
                        // Live event log (デバッグ時のみ表示)
                        Container(
                          height: 160,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Column(
                            children: [
                              Padding(
                                padding: const EdgeInsets.all(8.0),
                                child: Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    const Text(
                                      'ライブイベント',
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    Text('${_eventLog.length}'),
                                  ],
                                ),
                              ),
                              const Divider(height: 1),
                              Expanded(
                                child:
                                    _eventLog.isEmpty
                                        ? const Center(
                                          child: Text('イベントはまだありません'),
                                        )
                                        : ListView.builder(
                                          reverse: false,
                                          itemCount: _eventLog.length,
                                          itemBuilder:
                                              (context, i) => Padding(
                                                padding: const EdgeInsets.all(
                                                  8.0,
                                                ),
                                                child: Text(_eventLog[i]),
                                              ),
                                        ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  );
                },
              ),
    );
  }
}
