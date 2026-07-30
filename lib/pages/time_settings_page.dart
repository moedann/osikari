import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../main.dart'
    show
        loadTodayTotalUsageMillis,
        loadDayResetMinutes,
        saveDayResetMinutes,
        applyResetTimeChange,
        kTotalScreenLimitKey,
        CycleConfig,
        loadCycleConfig;
import 'cycle_setup_page.dart';

const Color _kPrimary = Color(0xFF1A1A2E);
const Color _kAccent = Color(0xFF6366F1);
const String _kBgImage = 'assets/images/background/osikari_haikei_Lv1.png';
const Color _kCardBg = Color(0xCCFFFFFF); // 白80%
const Color _kCycleBg = Color(0xBBE8E8FF); // ラベンダー半透明

class TimeSettingsPage extends StatefulWidget {
  const TimeSettingsPage({super.key});

  @override
  State<TimeSettingsPage> createState() => _TimeSettingsPageState();
}

class _TimeSettingsPageState extends State<TimeSettingsPage> {
  static const int _kMinTotalScreenLimitMinutes = 30;
  static const int _kMaxTotalScreenLimitMinutes = 12 * 60;
  static final MethodChannel _platform = const MethodChannel(
    'com.hien.osikari/usage',
  );
  static const MethodChannel _usagePlatform = MethodChannel(
    'com.example.usage_stats',
  );

  bool _overviewLoading = true;
  int _dayResetMinutes = 0;
  int _totalScreenLimitMinutes = 180;
  int _todayTotalUsageMs = 0;
  CycleConfig? _cycleConfig;
  bool _hardModeEnabled = false;
  bool _hasOverlayPermission = false;
  bool _challengeNotificationsEnabled = true;
  List<Map<String, dynamic>> _weeklyDays = const [];
  List<Map<String, dynamic>> _todayApps = const [];
  Map<String, Uint8List> _appIcons = const {};

  @override
  void initState() {
    super.initState();
    unawaited(_loadOverviewData());
  }

  Future<void> _loadOverviewData() async {
    if (mounted) setState(() => _overviewLoading = true);
    try {
      final resetMinutes = await loadDayResetMinutes();
      final prefs = await SharedPreferences.getInstance();
      final limitMinutes =
          prefs.getInt(kTotalScreenLimitKey) ?? _totalScreenLimitMinutes;
      final totalUsageMs = await loadTodayTotalUsageMillis();
      final cycleConfig = await loadCycleConfig();
      final weeklySummary = await _loadWeeklySummary();
      final todayApps = await _loadTodayApps();
      final appIcons = await _loadAppIcons();
      final hardModeEnabled = prefs.getBool('hard_mode_enabled') ?? false;
      final challengeNotificationsEnabled =
          prefs.getBool('challenge_notifications_enabled') ?? true;
      bool hasOverlayPermission = false;
      try {
        hasOverlayPermission =
            await _platform.invokeMethod('hasOverlayPermission') == true;
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _dayResetMinutes = resetMinutes.clamp(0, 23 * 60 + 59);
        _totalScreenLimitMinutes = limitMinutes.clamp(
          _kMinTotalScreenLimitMinutes,
          _kMaxTotalScreenLimitMinutes,
        );
        _todayTotalUsageMs = totalUsageMs;
        _cycleConfig = cycleConfig;
        _hardModeEnabled = hardModeEnabled;
        _hasOverlayPermission = hasOverlayPermission;
        _challengeNotificationsEnabled = challengeNotificationsEnabled;
        _weeklyDays = weeklySummary;
        _todayApps = todayApps;
        _appIcons = appIcons;
        _overviewLoading = false;
      });
    } catch (e) {
      debugPrint('_loadOverviewData error: $e');
      if (!mounted) return;
      setState(() => _overviewLoading = false);
    }
  }

  Future<List<Map<String, dynamic>>> _loadWeeklySummary() async {
    try {
      final raw = await _usagePlatform.invokeMethod('getWeeklyUsageSummary');
      if (raw is! Map || raw['days'] is! List) return const [];
      return (raw['days'] as List)
          .whereType<Map>()
          .map(
            (day) => day.map<String, dynamic>(
              (key, value) => MapEntry(key.toString(), value),
            ),
          )
          .toList();
    } catch (e) {
      debugPrint('_loadWeeklySummary error: $e');
      return const [];
    }
  }

  Future<List<Map<String, dynamic>>> _loadTodayApps() async {
    try {
      final raw = await _usagePlatform.invokeMethod(
        'getTodayTotalUsageBreakdown',
      );
      if (raw is! List) return const [];
      return raw
          .whereType<Map>()
          .map(
            (app) => app.map<String, dynamic>(
              (key, value) => MapEntry(key.toString(), value),
            ),
          )
          .toList();
    } catch (e) {
      debugPrint('_loadTodayApps error: $e');
      return const [];
    }
  }

  Future<Map<String, Uint8List>> _loadAppIcons() async {
    try {
      final raw = await _usagePlatform.invokeMethod<List<dynamic>>(
        'getInstalledApps',
      );
      final icons = <String, Uint8List>{};
      for (final item in raw ?? const <dynamic>[]) {
        if (item is! Map) continue;
        final packageName = (item['package'] ?? item['id'] ?? '').toString();
        final encoded = item['icon']?.toString() ?? '';
        if (packageName.isEmpty || encoded.isEmpty) continue;
        try {
          icons[packageName] = base64Decode(encoded);
        } catch (_) {}
      }
      return icons;
    } catch (e) {
      debugPrint('_loadAppIcons error: $e');
      return const {};
    }
  }

  String _formatResetTime(int minutes) {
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

  Widget _buildDurationRichText(int minutes) {
    final h = minutes ~/ 60;
    final m = minutes % 60;
    return RichText(
      text: TextSpan(
        style: const TextStyle(color: _kPrimary),
        children: [
          TextSpan(
            text: '$h',
            style: const TextStyle(fontSize: 42, fontWeight: FontWeight.w900),
          ),
          const TextSpan(
            text: '時間  ',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
          TextSpan(
            text: '$m',
            style: const TextStyle(fontSize: 42, fontWeight: FontWeight.w900),
          ),
          const TextSpan(
            text: '分',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }

  Widget _buildCard({
    required IconData icon,
    required Color iconBgColor,
    required Color iconColor,
    required String title,
    required Widget valueWidget,
    required String subtitle,
    bool tappable = false,
    VoidCallback? onTap,
  }) {
    final content = Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      decoration: BoxDecoration(
        color: _kCardBg,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: iconBgColor,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: iconColor, size: 28),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF6B7280),
                  ),
                ),
                const SizedBox(height: 4),
                valueWidget,
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF9CA3AF),
                  ),
                ),
              ],
            ),
          ),
          if (tappable)
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: const Color(0xFFF3F4F6),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                Icons.chevron_right,
                color: Color(0xFF9CA3AF),
                size: 20,
              ),
            ),
        ],
      ),
    );

    if (onTap == null) return content;
    return GestureDetector(onTap: onTap, child: content);
  }

  Widget _pickerSelectionOverlay() => const SizedBox.shrink();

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
                        _formatResetTime(previewMinutes),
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
                                backgroundColor: _kAccent,
                                foregroundColor: Colors.white,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(22),
                                ),
                              ),
                              onPressed: () {
                                Navigator.of(
                                  ctx,
                                ).pop(tempHour * 60 + tempMinute);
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

    final now = DateTime.now();
    var nextFire = DateTime(now.year, now.month, now.day, newH, picked % 60);
    if (!nextFire.isAfter(now))
      nextFire = nextFire.add(const Duration(days: 1));
    final dayLabel = nextFire.day == now.day ? '本日' : '明日';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('次のリセット通知: $dayLabel $newH:$newM'),
        duration: const Duration(seconds: 4),
      ),
    );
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

  Future<void> _openTotalScreenLimitPicker() async {
    final current = _totalScreenLimitMinutes.clamp(
      _kMinTotalScreenLimitMinutes,
      _kMaxTotalScreenLimitMinutes,
    );

    final hourOptions = List<int>.generate(13, (i) => i);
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
                        'スマホ全体の使用時間制限',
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
                                backgroundColor: _kAccent,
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

  Future<void> _setHardModeEnabled(bool enabled) async {
    if (enabled) {
      try {
        final hasPermission = await _platform.invokeMethod(
          'hasOverlayPermission',
        );
        if (hasPermission != true) {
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
              return;
            } else {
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
    setState(() => _hardModeEnabled = enabled);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(enabled ? 'ハードモード（オーバーレイ）: 有効' : 'ハードモード（オーバーレイ）: 無効'),
        ),
      );
    }
  }

  Future<void> _openOverlayPermissionSettings() async {
    try {
      await _platform.invokeMethod('requestOverlayPermission');
      await Future.delayed(const Duration(milliseconds: 500));
      final hasPermission = await _platform.invokeMethod(
        'hasOverlayPermission',
      );
      if (mounted)
        setState(() => _hasOverlayPermission = hasPermission == true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('パーミッション設定画面を開けませんでした: $e')));
      }
    }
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
          color: _hardModeEnabled ? Colors.deepOrange : const Color(0xFFECEFF4),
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

  Widget _buildCycleSection() {
    final cycle = _cycleConfig;
    final isActive = cycle != null && !cycle.isExpired;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: _kCycleBg,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.flag, color: _kAccent, size: 24),
              const SizedBox(width: 8),
              const Text(
                '7日間チャレンジ',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: _kPrimary,
                ),
              ),
              if (isActive) ...[
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: _kAccent,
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
            ],
          ),
          const SizedBox(height: 12),
          Material(
            color: Colors.white.withValues(alpha: 0.72),
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              onTap: _openDayResetMinutesPicker,
              borderRadius: BorderRadius.circular(14),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: const BoxDecoration(
                        color: Color(0xFFE8E8FF),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.update,
                        color: _kAccent,
                        size: 21,
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '計測リセット時刻',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                              color: _kPrimary,
                            ),
                          ),
                          SizedBox(height: 2),
                          Text(
                            'チャレンジの1日を区切る時刻',
                            style: TextStyle(
                              fontSize: 11,
                              color: Color(0xFF9CA3AF),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      _formatResetTime(_dayResetMinutes),
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                        color: _kPrimary,
                      ),
                    ),
                    const SizedBox(width: 4),
                    const Icon(
                      Icons.chevron_right,
                      size: 20,
                      color: Color(0xFF9CA3AF),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (isActive) ...[
            Text(
              '1日上限: ${cycle.totalLimitMinutes ~/ 60}時間${cycle.totalLimitMinutes % 60 == 0 ? '' : '${cycle.totalLimitMinutes % 60}分'}',
              style: const TextStyle(fontSize: 13, color: Color(0xFF6B7280)),
            ),
            const SizedBox(height: 4),
            ...cycle.apps.map(
              (a) => Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Row(
                  children: [
                    const Icon(Icons.circle, size: 7, color: _kAccent),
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
                        color: Color(0xFF9CA3AF),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
          ] else ...[
            const Text(
              '7日間連続で目標時間以内の使用を目指しましょう。\n達成すると、より良いデジタル習慣を身につけることができます。',
              style: TextStyle(
                fontSize: 13,
                color: Color(0xFF6B7280),
                height: 1.6,
              ),
            ),
            const SizedBox(height: 16),
          ],
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: () async {
                final result = await Navigator.push<bool>(
                  context,
                  MaterialPageRoute(builder: (_) => const CycleSetupPage()),
                );
                if (result == true) unawaited(_loadOverviewData());
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: _kAccent,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 16),
                textStyle: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(isActive ? '新しいサイクルを設定' : 'サイクルを開始'),
                  const SizedBox(width: 8),
                  const Icon(Icons.chevron_right, size: 20),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  int _asInt(dynamic value) {
    if (value is int) return value;
    if (value is double) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  Widget _dashboardCard({required Widget child, EdgeInsets? padding}) {
    return Container(
      width: double.infinity,
      padding: padding ?? const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xF7FFFFFF),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFEDEDFC)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF4F46E5).withValues(alpha: 0.055),
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: child,
    );
  }

  Widget _sectionTitle(IconData icon, String title, {Widget? trailing}) {
    return Row(
      children: [
        Icon(icon, color: _kAccent, size: 20),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            title,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: _kPrimary,
            ),
          ),
        ),
        if (trailing != null) trailing,
      ],
    );
  }

  Widget _buildChallengeOverview() {
    final cycle = _cycleConfig;
    final active = cycle != null && !cycle.isExpired;
    final now = DateTime.now();
    final start = active
        ? DateTime(
            cycle.startDate.year,
            cycle.startDate.month,
            cycle.startDate.day,
          )
        : DateTime(now.year, now.month, now.day);
    final today = DateTime(now.year, now.month, now.day);
    final day = active ? today.difference(start).inDays.clamp(0, 6) + 1 : 0;
    final progress = active ? day / 7.0 : 0.0;

    return _dashboardCard(
      child: Column(
        children: [
          _sectionTitle(
            Icons.flag_rounded,
            '7日間チャレンジ',
            trailing: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF7664F6), Color(0xFF5745E8)],
                ),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                active ? '残り${cycle.daysRemaining}日' : '未設定',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Text(
                active ? 'Day $day' : 'Day —',
                style: const TextStyle(
                  color: _kAccent,
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const Text(
                ' / 7',
                style: TextStyle(
                  color: Color(0xFF9CA3AF),
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Row(
                  children: List.generate(
                    7,
                    (index) => Expanded(
                      child: Container(
                        height: 9,
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        decoration: BoxDecoration(
                          color: index < day
                              ? _kAccent
                              : const Color(0xFFE5E7EB),
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Text(
                '${(progress * 100).round()}%',
                style: const TextStyle(
                  color: _kAccent,
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          const Divider(height: 1),
          InkWell(
            onTap: _openDayResetMinutesPicker,
            child: Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Row(
                children: [
                  const CircleAvatar(
                    radius: 17,
                    backgroundColor: Color(0xFFF0EEFF),
                    child: Icon(Icons.update_rounded, color: _kAccent),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '計測リセット時刻',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                        Text(
                          'チャレンジの1日を区切る時刻',
                          style: TextStyle(
                            color: Color(0xFF9CA3AF),
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    _formatResetTime(_dayResetMinutes),
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                      color: _kPrimary,
                    ),
                  ),
                  const Icon(Icons.chevron_right, color: Color(0xFF9CA3AF)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTodayUsageCard() {
    final cycle = _cycleConfig;
    final todayUsageByPackage = <String, Map<String, dynamic>>{
      for (final app in _todayApps)
        (app['packageName'] ?? '').toString(): app,
    };
    final apps = cycle == null
        ? _todayApps.take(3).toList()
        : cycle.apps.take(3).map((configuredApp) {
            final usage = todayUsageByPackage[configuredApp.packageName];
            return <String, dynamic>{
              'packageName': configuredApp.packageName,
              'label': configuredApp.label,
              'usageMs': usage?['usageMs'] ?? 0,
            };
          }).toList();
    final colors = const [
      Color(0xFFFF5353),
      Color(0xFFFFB62E),
      Color(0xFF6C7BFF),
    ];
    return _dashboardCard(
      child: Column(
        children: [
          _sectionTitle(
            Icons.schedule_rounded,
            '今日の使用状況',
            trailing: Text(
              '1日上限：${cycle?.totalLimitMinutes ?? _totalScreenLimitMinutes}分',
              style: const TextStyle(
                color: Color(0xFF6B7280),
                fontSize: 11,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(height: 10),
          if (apps.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 14),
              child: Text(
                '使用データはまだありません',
                style: TextStyle(color: Color(0xFF9CA3AF)),
              ),
            )
          else
            for (var index = 0; index < apps.length; index++)
              _usageAppRow(apps[index], colors[index], cycle),
        ],
      ),
    );
  }

  Widget _usageAppRow(
    Map<String, dynamic> app,
    Color color,
    CycleConfig? cycle,
  ) {
    final packageName = (app['packageName'] ?? '').toString();
    final label = (app['label'] ?? packageName).toString();
    final usedMinutes = _asInt(app['usageMs']) ~/ 60000;
    final packageLower = packageName.toLowerCase();
    final iconBytes = _appIcons[packageName];
    final appIcon = packageLower.contains('youtube')
        ? Icons.play_arrow_rounded
        : packageLower.contains('instagram')
            ? Icons.camera_alt_rounded
            : packageLower.contains('twitter') || packageLower.endsWith('.x')
                ? Icons.close_rounded
                : Icons.apps_rounded;
    final matching = cycle?.apps.where(
      (item) => item.packageName == packageName,
    );
    final limit = matching != null && matching.isNotEmpty
        ? matching.first.limitMinutes
        : 60;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(11),
            ),
            clipBehavior: Clip.antiAlias,
            child: iconBytes != null
                  ? Image.memory(
                    iconBytes,
                    fit: BoxFit.cover,
                    filterQuality: FilterQuality.high,
                    gaplessPlayback: true,
                  )
                : Icon(appIcon, color: color),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 82,
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: LinearProgressIndicator(
                value: limit <= 0 ? 0 : (usedMinutes / limit).clamp(0.0, 1.0),
                minHeight: 8,
                color: color,
                backgroundColor: const Color(0xFFE5E7EB),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            '$usedMinutes分',
            style: TextStyle(
              color: color,
              fontSize: 12,
              fontWeight: FontWeight.w800,
            ),
          ),
          Text(
            ' / $limit分',
            style: const TextStyle(
              color: Color(0xFF9CA3AF),
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Color _statusColor(int minutes, int limit) {
    if (minutes > limit) return const Color(0xFFFF5757);
    if (minutes >= limit * 0.8) return const Color(0xFFFFB82E);
    return const Color(0xFF4FC675);
  }

  String _formatChartUsage(int minutes) {
    if (minutes >= 60) return '${minutes ~/ 60}時間';
    return '$minutes分';
  }

  Map<String, dynamic>? _usageDayForDate(DateTime date) {
    for (final day in _weeklyDays) {
      final startMs = _asInt(day['startMs']);
      if (startMs <= 0) continue;
      final measuredDate = DateTime.fromMillisecondsSinceEpoch(startMs);
      if (measuredDate.year == date.year &&
          measuredDate.month == date.month &&
          measuredDate.day == date.day) {
        return day;
      }
    }
    return null;
  }

  Widget _buildWeeklyChart() {
    final limit = _cycleConfig?.totalLimitMinutes ?? _totalScreenLimitMinutes;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final chartStart = _cycleConfig == null
        ? today.subtract(const Duration(days: 6))
        : DateTime(
            _cycleConfig!.startDate.year,
            _cycleConfig!.startDate.month,
            _cycleConfig!.startDate.day,
          );
    final chartEnd = chartStart.add(const Duration(days: 6));
    final rangeLabel =
        '${chartStart.month}/${chartStart.day}〜${chartEnd.month}/${chartEnd.day}';
    final values = List<int?>.generate(7, (index) {
      final date = chartStart.add(Duration(days: index));
      if (date.isAfter(today)) return null;
      final usageDay = _usageDayForDate(date);
      if (usageDay == null) return null;
      return _asInt(usageDay['totalUsageMs']) ~/ 60000;
    });
    final chartMax = values.whereType<int>().fold<int>(
      limit,
      (largest, value) => value > largest ? value : largest,
    );
    const weekdays = ['月', '火', '水', '木', '金', '土', '日'];
    return _dashboardCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionTitle(
            Icons.bar_chart_rounded,
            '7日間の使用時間推移',
            trailing: Text(
              rangeLabel,
              style: const TextStyle(
                color: Color(0xFF6B7280),
                fontSize: 10,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 142,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: List.generate(7, (index) {
                final minutes = values[index];
                final measured = minutes != null;
                final height = measured && chartMax > 0
                    ? (minutes! / chartMax * 92)
                        .clamp(7.0, 92.0)
                        .toDouble()
                    : 38.0;
                final date = chartStart.add(Duration(days: index));
                return Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Text(
                        measured ? _formatChartUsage(minutes!) : '未定',
                        style: const TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Container(
                        width: 24,
                        height: height,
                        decoration: BoxDecoration(
                          color: measured
                              ? _statusColor(minutes!, limit)
                              : const Color(0xFFF3F4F6),
                          border: measured
                              ? null
                              : Border.all(
                                  color: const Color(0xFFD1D5DB),
                                  style: BorderStyle.solid,
                                ),
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(8),
                          ),
                        ),
                      ),
                      const SizedBox(height: 7),
                      Text(
                        '${date.month}/${date.day}\n${weekdays[date.weekday - 1]}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Color(0xFF6B7280),
                          fontSize: 9,
                          height: 1.15,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAchievementCalendar() {
    final limit = _cycleConfig?.totalLimitMinutes ?? _totalScreenLimitMinutes;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final cycleStart = _cycleConfig == null
        ? today.subtract(const Duration(days: 6))
        : DateTime(
            _cycleConfig!.startDate.year,
            _cycleConfig!.startDate.month,
            _cycleConfig!.startDate.day,
          );
    final cycleEnd = cycleStart.add(const Duration(days: 6));
    final rangeLabel =
        '${cycleStart.month}/${cycleStart.day}〜${cycleEnd.month}/${cycleEnd.day}';
    const weekdays = ['月', '火', '水', '木', '金', '土', '日'];
    return _dashboardCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionTitle(
            Icons.calendar_month_rounded,
            '達成カレンダー',
            trailing: Text(
              rangeLabel,
              style: const TextStyle(
                color: Color(0xFF6B7280),
                fontSize: 10,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(height: 11),
          Row(
            children: List.generate(7, (index) {
              final challengeDate = cycleStart.add(Duration(days: index));
              final day = _usageDayForDate(challengeDate);
              final measured =
                  day != null && !challengeDate.isAfter(today);
              final minutes = measured
                  ? _asInt(day!['totalUsageMs']) ~/ 60000
                  : 0;
              final color = measured
                  ? _statusColor(minutes, limit)
                  : const Color(0xFFD1D5DB);
              final date = '${challengeDate.month}/${challengeDate.day}';
              final weekday = weekdays[challengeDate.weekday - 1];
              final icon = !measured
                  ? Icons.circle_outlined
                  : minutes > limit
                      ? Icons.sentiment_dissatisfied_rounded
                      : minutes >= limit * 0.8
                          ? Icons.sentiment_neutral_rounded
                          : Icons.sentiment_satisfied_alt_rounded;
              return Expanded(
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.11),
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: Column(
                    children: [
                      Text(
                        date,
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        '($weekday)',
                        style: const TextStyle(
                          color: Color(0xFF6B7280),
                          fontSize: 8,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Icon(icon, color: color, size: 23),
                      if (!measured)
                        const Text(
                          '未定',
                          style: TextStyle(
                            color: Color(0xFF9CA3AF),
                            fontSize: 7,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                    ],
                  ),
                ),
              );
            }),
          ),
        ],
      ),
    );
  }

  Widget _buildStatsRow() {
    final values = _weeklyDays
        .map((day) => _asInt(day['totalUsageMs']) ~/ 60000)
        .toList();
    final total = values.fold<int>(0, (sum, value) => sum + value);
    final average = values.isEmpty ? 0 : total ~/ values.length;
    final limit = _cycleConfig?.totalLimitMinutes ?? _totalScreenLimitMinutes;
    var streak = 0;
    var bestStreak = 0;
    for (final value in values) {
      if (value <= limit) {
        streak++;
        if (streak > bestStreak) bestStreak = streak;
      } else {
        streak = 0;
      }
    }
    Widget stat(
      IconData icon,
      String title,
      String value,
      String subtitle,
    ) {
      return Expanded(
        child: _dashboardCard(
          padding: const EdgeInsets.all(11),
          child: Column(
            children: [
              Row(
                children: [
                  Icon(icon, color: _kAccent, size: 18),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 9),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  value,
                  style: const TextStyle(
                    color: _kAccent,
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Color(0xFF6B7280),
                  fontSize: 9,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        stat(Icons.schedule, '平均使用時間', '$average分', '1日あたり'),
        const SizedBox(width: 8),
        stat(Icons.emoji_events_outlined, '最高連続達成', '$bestStreak日', '🔥 連続達成'),
        const SizedBox(width: 8),
        stat(
          Icons.access_time_rounded,
          '総使用時間',
          '${total ~/ 60}時間${total % 60}分',
          '目標：${limit * 7 ~/ 60}時間以内',
        ),
      ],
    );
  }

  Widget _buildResetSettings() {
    final cycle = _cycleConfig;
    final start = cycle?.startDate;
    final end = start?.add(const Duration(days: 6));
    String dateText(DateTime? value) =>
        value == null ? '—' : '${value.year}/${value.month}/${value.day}';
    return _dashboardCard(
      child: Column(
        children: [
          _sectionTitle(Icons.sync_rounded, 'リセット設定'),
          const SizedBox(height: 10),
          Row(
            children: [
              _settingCell(
                Icons.schedule,
                'リセット時刻',
                _formatResetTime(_dayResetMinutes),
                _openDayResetMinutesPicker,
              ),
              _settingCell(
                Icons.notifications_none_rounded,
                '通知',
                _challengeNotificationsEnabled ? 'ON' : 'OFF',
                () async {
                  final next = !_challengeNotificationsEnabled;
                  final prefs = await SharedPreferences.getInstance();
                  await prefs.setBool('challenge_notifications_enabled', next);
                  if (mounted) {
                    setState(() => _challengeNotificationsEnabled = next);
                  }
                },
              ),
              _settingCell(
                Icons.calendar_today_outlined,
                '開始日',
                dateText(start),
                null,
              ),
              _settingCell(
                Icons.event_outlined,
                '終了日',
                dateText(end),
                null,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _settingCell(
    IconData icon,
    String title,
    String value,
    VoidCallback? onTap,
  ) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
          child: Column(
            children: [
              Icon(icon, color: _kAccent, size: 23),
              const SizedBox(height: 6),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 3),
              FittedBox(
                child: Text(
                  value,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCycleDashboard() {
    return Column(
      children: [
        _buildChallengeOverview(),
        const SizedBox(height: 10),
        _buildTodayUsageCard(),
        const SizedBox(height: 10),
        _buildWeeklyChart(),
        const SizedBox(height: 10),
        _buildAchievementCalendar(),
        const SizedBox(height: 10),
        SizedBox(height: 116, child: _buildStatsRow()),
        const SizedBox(height: 10),
        _buildResetSettings(),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          height: 50,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF745CF5), Color(0xFF5039E8)],
              ),
              borderRadius: BorderRadius.circular(25),
              boxShadow: [
                BoxShadow(
                  color: _kAccent.withValues(alpha: 0.28),
                  blurRadius: 18,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: TextButton(
              onPressed: () async {
                final result = await Navigator.push<bool>(
                  context,
                  MaterialPageRoute(builder: (_) => const CycleSetupPage()),
                );
                if (result == true) unawaited(_loadOverviewData());
              },
              child: const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    '新しいチャレンジを設定する',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  SizedBox(width: 10),
                  Icon(Icons.chevron_right, color: Colors.white),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildBackground({required Widget child}) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Image.asset(_kBgImage, fit: BoxFit.cover),
        const ColoredBox(color: Color(0xDDF8F9FF)),
        child,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_overviewLoading) {
      return Scaffold(
        body: _buildBackground(
          child: const Center(child: CircularProgressIndicator()),
        ),
      );
    }

    final canPop = Navigator.of(context).canPop();

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: _buildBackground(
        child: MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.noScaling),
          child: SafeArea(
            child: Column(
            children: [
              // ヘッダー
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 10),
                child: Stack(
                  alignment: Alignment.centerLeft,
                  children: [
                    if (canPop)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: GestureDetector(
                          onTap: () => Navigator.of(context).pop(),
                          child: Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(12),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.06),
                                  blurRadius: 8,
                                  offset: const Offset(0, 2),
                                ),
                              ],
                            ),
                            child: const Icon(
                              Icons.chevron_left,
                              color: _kPrimary,
                            ),
                          ),
                        ),
                      ),
                    Padding(
                      padding: EdgeInsets.only(left: canPop ? 52 : 4),
                      child: const Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '7日間チャレンジ設定',
                          style: TextStyle(
                            fontSize: 24,
                            height: 1.05,
                            fontWeight: FontWeight.w800,
                            color: _kPrimary,
                          ),
                        ),
                        SizedBox(height: 5),
                        Text(
                          '7日間の目標と計測時刻を管理',
                          style: TextStyle(
                            fontSize: 12,
                            color: Color(0xFF9CA3AF),
                          ),
                        ),
                      ],
                      ),
                    ),
                  ],
                ),
              ),
              // カード一覧
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(14, 6, 14, 20),
                  children: [
                    _buildCycleDashboard(),
                  ],
                ),
              ),
            ],
            ),
          ),
        ),
      ),
    );
  }
}
