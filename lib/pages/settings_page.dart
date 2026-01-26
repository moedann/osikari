import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../main.dart' show usageEventsStream, isMonitoringRunning, startContinuousMonitoring, stopContinuousMonitoring, scheduleDailyResultNotification, loadDailyResultNotificationTime, syncCustomAppsToNative;

const Color _kCardBg = Color(0x99FFFFFF); // 60% opacity
const Color _kSurface = Colors.transparent; // 背景画像が見えるように透明
const Color _kAccent = Color(0xFFFF6B6B);
const Color _kTrack = Color(0xFFECEFF4);
const Color _kPrimary = Color(0xFF0F172A);

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _AppInfo {
  final String id;
  final String name;
  final IconData icon;
  int limitMinutes;
  int currentMs;
  final bool isCustom;
  final String? package; // 保存用パッケージ名（idと同じ場合あり）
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

class _AppCandidate {
  final String id;
  final String name;
  final String? package; // パッケージ名（IDとして使用）
  final String? iconBase64; // reserved for future use if native returns icons
  final bool suggested;
  const _AppCandidate({required this.id, required this.name, this.package, this.iconBase64, this.suggested = false});
}

class _SettingsPageState extends State<SettingsPage> {
  final List<_AppInfo> _apps = [
    _AppInfo(id: 'youtube', name: 'YouTube', icon: Icons.play_circle_fill, limitMinutes: 180, currentMs: 228 * 60 * 1000 + 22 * 1000),
    _AppInfo(id: 'instagram', name: 'Instagram', icon: Icons.camera_alt, limitMinutes: 60, currentMs: 16 * 60 * 1000 + 16 * 1000),
    _AppInfo(id: 'twitter', name: 'Twitter', icon: Icons.chat_bubble_outline, limitMinutes: 60, currentMs: 15 * 60 * 1000 + 50 * 1000),
    _AppInfo(id: 'tiktok', name: 'TikTok', icon: Icons.music_note, limitMinutes: 60, currentMs: 0),
  ];
  final Set<String> _defaultIds = {'youtube', 'instagram', 'twitter', 'tiktok'};

  bool _loading = true;
  final List<String> _eventLog = [];
  StreamSubscription<Map<String, dynamic>>? _eventsSub;
  bool _monitoring = false;
  bool _hardModeEnabled = false; // ハードモード（オーバーレイ）フラグ
  bool _debugModeEnabled = false; // デバッグモード（クールダウンなし）フラグ
  bool _hasOverlayPermission = false; // オーバーレイ権限の状態
  final TextEditingController _newIdCtrl = TextEditingController();
  final TextEditingController _newNameCtrl = TextEditingController();
  final TextEditingController _newLimitCtrl = TextEditingController(text: '60');
  final TextEditingController _searchCtrl = TextEditingController();
  List<_AppCandidate> _installedApps = [];
  List<_AppCandidate> _suggestedApps = [];
  bool _appsLoading = false;
  List<String> _lastFetchedKeys = [];
  TimeOfDay? _dailyResultTime; // Add state to hold user-selected daily result notification time

  @override
  void initState() {
    super.initState();
    _loadLimits();
    _loadHardModeEnabled();
    _loadDebugModeEnabled();
    _loadDailyResultTime();
    _checkOverlayPermission();
    // try to load latest usage values from native on init
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadUsageFromNative();
      // 監視状態を確認（ページ表示直前に再確認）
      _refreshMonitoringStatus();
    });
    // subscribe to native usage events
    _eventsSub = usageEventsStream.listen((map) {
      final String? appKey = map['appKey'] as String?;
      final dynamic rawUsage = map['usageMs'];
      final int? usageMs = rawUsage is int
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
    }, onError: (e) {
      debugPrint('usage event stream error: $e');
    });
    // refresh current monitoring status
    _refreshMonitoringStatus();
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
      builder: (ctx, child) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (picked != null) {
      await scheduleDailyResultNotification(
        picked,
        previewText: '今日の利用時間を振り返りましょう',
      );
      if (mounted) {
        setState(() => _dailyResultTime = picked);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('リザルト通知を ${picked.format(context)} に設定しました')),
        );
      }
    }
  }

  static const MethodChannel _platform = MethodChannel('com.example.usage_stats');

  Future<void> _loadUsageFromNative() async {
    final stamp = DateTime.now().toIso8601String();
    if (mounted) {
      setState(() {
        _appendLog('[refresh] requesting at $stamp');
      });
    }
    try {
      final dynamic map = await _platform.invokeMethod('getLastRecordedUsageTimes');
      if (map is Map) {
        int updated = 0;
        final newApps = <_AppInfo>[];
        final keysPreview = map.keys.map((k) => k.toString()).take(6).join(', ');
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
            final added = newApps.isNotEmpty ? ' + added ${newApps.length}' : '';
            _appendLog('[refresh] updated $updated apps$added; keys(${map.length}): $keysPreview');
            if (updated == 0 && newApps.isEmpty) {
              _appendLog('[refresh] no matching appKey. Add manually with exact ID (see keys above).');
            }
          });
        }
      } else {
        // fallback: read single value
        final dynamic val = await _platform.invokeMethod('getLastRecordedUsageTime');
        final intVal = (val is int) ? val : 0;
        final yt = _apps.firstWhere((e) => e.id == 'youtube', orElse: () => _apps[0]);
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

  Future<void> _loadHardModeEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    final hardModeEnabled = prefs.getBool('hard_mode_enabled') ?? false;
    if (mounted) {
      setState(() {
        _hardModeEnabled = hardModeEnabled;
      });
    }
  }

  Future<void> _setHardModeEnabled(bool enabled) async {
    if (enabled) {
      // ハードモードを有効にする前にオーバーレイ権限をチェック
      try {
        final hasPermission = await _platform.invokeMethod('hasOverlayPermission');
        if (hasPermission != true) {
          // 権限がない場合、設定画面を開く
          if (mounted) {
            final shouldOpenSettings = await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('オーバーレイ権限が必要です'),
                content: const Text(
                  'ハードモードを使用するには、他のアプリの上に表示する権限が必要です。\n設定画面を開きますか？'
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
          content: Text(enabled 
            ? 'ハードモード（オーバーレイ）: 有効'
            : 'ハードモード（オーバーレイ）: 無効'
          )
        )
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
      final hasPermission = await _platform.invokeMethod('hasOverlayPermission');
      if (mounted) {
        setState(() {
          _hasOverlayPermission = hasPermission == true;
        });
      }
    } catch (e) {
      debugPrint('オーバーレイ権限チェックエラー: $e');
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
          content: Text(enabled 
            ? '🐛 デバッグモード: 有効（クールダウンなし）'
            : '🐛 デバッグモード: 無効'
          ),
          backgroundColor: enabled ? Colors.red : Colors.green,
        )
      );
    }
  }

  Future<List<_AppInfo>> _loadCustomApps(SharedPreferences prefs) async {
    final list = prefs.getStringList('custom_apps') ?? [];
    final result = <_AppInfo>[];
    for (final s in list) {
      try {
        final map = json.decode(s) as Map<String, dynamic>;
        result.add(_AppInfo(
          id: map['id'] as String,
          name: map['name'] as String,
          icon: Icons.apps,
          limitMinutes: (map['limit'] as int?) ?? 60,
          currentMs: 0,
          isCustom: true,
        ));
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
      await _platform.invokeMethod('updateLimit', {'limitMinutes': minutes, 'appKey': id});
    } catch (_) {}
  }

  Future<void> _persistCustomApps() async {
    final prefs = await SharedPreferences.getInstance();
    final custom = _apps
        .where((e) => !_defaultIds.contains(e.id))
        .map((e) {
          final map = {'id': e.id, 'name': e.name, 'limit': e.limitMinutes};
          // packageフィールドが空でなければ追加（データサイズ削減）
          final pkg = e.package?.isNotEmpty == true ? e.package : null;
          if (pkg != null) {
            map['package'] = pkg;
          }
          return json.encode(map);
        })
        .toList();
    await prefs.setStringList('custom_apps', custom);
    print('カスタムアプリを保存: $custom');
    
    // Debug: Print all keys in SharedPreferences to help with debugging
    final allKeys = prefs.getKeys();
    print('SharedPreferences all keys: $allKeys');
    for (final key in allKeys) {
      final value = prefs.get(key);
      print('  $key => ${value.runtimeType}: $value');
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
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('パーミッション設定画面を開けませんでした: $e'))
        );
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
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('デバッグ: フルスクリーン通知を送信しました'))
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('デバッグ通知の送信に失敗: $e'))
        );
      }
    }
  }

  Future<void> _startMonitoring() async {
    try {
      final ok = await startContinuousMonitoring(intervalMs: 60000);
      await _refreshMonitoringStatus();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ok ? '常時監視を開始しました' : '常時監視の開始に失敗しました')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('監視開始に失敗しました: $e')));
    }
  }

  Future<void> _stopMonitoring() async {
    try {
      final ok = await stopContinuousMonitoring();
      // Force delay to ensure service has time to clean up
      await Future.delayed(const Duration(milliseconds: 500));
      await _refreshMonitoringStatus();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ok ? '常時監視を停止しました' : '常時監視の停止に失敗しました')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('監視停止に失敗しました: $e')));
    }
  }

  Future<void> _scheduleAggregation() async {
    try {
      await _platform.invokeMethod('schedulePeriodicAggregation');
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('15分集計をスケジュールしました')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('スケジュールに失敗しました: $e')));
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
          decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'アプリ名やIDで検索'),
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
                    child: Text('おすすめ', style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                  ...suggested.map((c) => _buildCandidateTile(dialogContext, c)),
                  const Divider(),
                ],
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 4),
                  child: Text('インストール済み', style: TextStyle(fontWeight: FontWeight.bold)),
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
      trailing: already ? const Text('追加済み', style: TextStyle(color: Colors.black54)) : const Icon(Icons.add),
      onTap: already
          ? null
          : () async {
              setState(() {
                _apps.add(_AppInfo(id: c.id, name: c.name, icon: Icons.apps, limitMinutes: 60, currentMs: 0, isCustom: true, package: c.package ?? c.id));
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
            decoration: const InputDecoration(labelText: '制限(分)', hintText: '例: 60'),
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
                  _apps.add(_AppInfo(id: id, name: name, icon: Icons.apps, limitMinutes: limit, currentMs: 0, isCustom: true, package: id));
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
      final List<dynamic>? res = await _platform.invokeMethod('getInstalledApps');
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
      final List<dynamic>? res = await _platform.invokeMethod('getSuggestedApps');
      if (res == null) return [];
      return res
          .whereType<Map>()
          .map((m) => _AppCandidate(
                id: (m['id'] ?? m['appKey'] ?? '').toString(),
                name: (m['name'] ?? m['label'] ?? m['id'] ?? '').toString(),
                suggested: true,
              ))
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
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('通知リセットを要求しました')));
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
                    child: TabBarView(children: [
                      _buildListTab(ctx),
                      _buildManualTab(ctx),
                    ]),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('閉じる')),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _kSurface,
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 20),
              itemCount: _apps.length + 2,
              separatorBuilder: (_, __) => const SizedBox(height: 14),
              itemBuilder: (context, idx) {
                // インデックス 0: アプリを追加ボタン
                if (idx == 0) {
                  return ElevatedButton.icon(
                    icon: const Icon(Icons.add, size: 28),
                    label: const Text('監視するアプリを追加', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                    onPressed: _showAddDialog,
                    style: ElevatedButton.styleFrom(backgroundColor: Colors.white.withOpacity(0.60), foregroundColor: _kPrimary, padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 24), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                  );
                }
                
                // インデックス 1 to _apps.length: アプリ一覧
                if (idx >= 1 && idx <= _apps.length) {
                  final appIdx = idx - 1;
                  final app = _apps[appIdx];
                  return _UsageCard(
                    appName: app.name,
                    icon: app.icon,
                    limitMinutes: app.limitMinutes,
                    currentMs: app.currentMs,
                    minMinutes: 10,
                    maxMinutes: 420,
                    isCustom: app.isCustom,
                    onDelete: app.isCustom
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
                
                // インデックス _apps.length + 1: 設定ボタン群
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _kPrimary,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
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
                                Icon(Icons.warning, color: Colors.orange, size: 28),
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
                              style: TextStyle(fontSize: 14, color: Colors.black87),
                            ),
                            const SizedBox(height: 12),
                            ElevatedButton.icon(
                              icon: const Icon(Icons.settings),
                              label: const Text('権限を許可する'),
                              onPressed: _openOverlayPermissionSettings,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.orange,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 20),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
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
                        Row(children: [
                          const Icon(Icons.visibility, size: 18, color: Colors.black54),
                          const SizedBox(width: 8),
                          Text(_monitoring ? '常時監視: 実行中' : '常時監視: 停止中', style: const TextStyle(color: Colors.black87)),
                        ],),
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
                      style: ElevatedButton.styleFrom(backgroundColor: Colors.white.withOpacity(0.60), foregroundColor: _kPrimary, padding: const EdgeInsets.symmetric(vertical: 14), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                    ),
                    const SizedBox(height: 8),
                    ElevatedButton.icon(
                      icon: const Icon(Icons.layers),
                      label: const Text('他のアプリの上に表示を許可'),
                      onPressed: _openOverlayPermissionSettings,
                      style: ElevatedButton.styleFrom(backgroundColor: Colors.white.withOpacity(0.60), foregroundColor: Colors.deepOrange, padding: const EdgeInsets.symmetric(vertical: 14), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                    ),
                    const SizedBox(height: 12),
                    // ハードモード選択
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.60),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.grey[300]!, width: 1),
                      ),
                      child: Column(
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '通知表示方法',
                                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.black87),
                                    ),
                                    SizedBox(height: 4),
                                    Text(
                                      '制限時間超過時の動作を選択',
                                      style: TextStyle(fontSize: 12, color: Colors.grey),
                                    ),
                                  ],
                                ),
                              ),
                              Switch(
                                value: _hardModeEnabled,
                                onChanged: _setHardModeEnabled,
                                activeColor: Colors.deepOrange,
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: Colors.white.withOpacity(0.60),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              _hardModeEnabled
                                ? '🔥 ハードモード: アプリが強制的に前に出ます'
                                : '📢 通常モード: 通知をタップして移動します',
                              style: TextStyle(
                                fontSize: 12,
                                color: _hardModeEnabled ? Colors.deepOrange : Colors.blue,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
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
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '🐛 デバッグモード',
                                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.red),
                                    ),
                                    SizedBox(height: 4),
                                    Text(
                                      'クールダウン無しで即座に通知をテスト',
                                      style: TextStyle(fontSize: 12, color: Colors.grey),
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
                                  crossAxisAlignment: CrossAxisAlignment.start,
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
                                        icon: const Icon(Icons.notification_important),
                                        label: const Text('デバッグ: オーバーレイ通知を送る'),
                                        onPressed: _sendDebugOverlayTest,
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: Colors.white.withOpacity(0.60),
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
                      style: ElevatedButton.styleFrom(backgroundColor: _monitoring ? Colors.grey : _kPrimary, padding: const EdgeInsets.symmetric(vertical: 14), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                    ),
                    const SizedBox(height: 8),
                    ElevatedButton.icon(
                      icon: const Icon(Icons.schedule),
                      label: const Text('15分ごとの集計をスケジュール'),
                      onPressed: _scheduleAggregation,
                      style: ElevatedButton.styleFrom(backgroundColor: _kPrimary, padding: const EdgeInsets.symmetric(vertical: 14), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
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
                            style: TextStyle(color: Colors.black54, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    ElevatedButton.icon(
                      icon: const Icon(Icons.notifications_active),
                      label: const Text('通知リセット'),
                      onPressed: _clearAcknowledgement,
                      style: ElevatedButton.styleFrom(backgroundColor: _kAccent, padding: const EdgeInsets.symmetric(vertical: 14), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                    ),
                    const SizedBox(height: 12),
                    // Recently fetched appKeys quick-add chips
                    Builder(builder: (ctx) {
                      final remainingKeys = _lastFetchedKeys
                          .where((k) => _apps.indexWhere((a) => a.id == k) == -1)
                          .toList();
                      if (remainingKeys.isEmpty) return const SizedBox.shrink();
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
                            children: remainingKeys.take(10).map((k) {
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
                                  if (ctx.mounted) ctx.showSnack('追加しました: $k');
                                },
                              );
                            }).toList(),
                          ),
                          if (remainingKeys.length > 10)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Text('...他 ${remainingKeys.length - 10} 件'),
                            ),
                          const SizedBox(height: 12),
                        ],
                      );
                    }),
                    if (_debugModeEnabled) ...[
                      const SizedBox(height: 12),
                      // Live event log (デバッグ時のみ表示)
                      Container(
                        height: 160,
                        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
                        child: Column(children: [
                          Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text('ライブイベント', style: TextStyle(fontWeight: FontWeight.bold)),
                                Text('${_eventLog.length}')
                              ],
                            ),
                          ),
                          const Divider(height: 1),
                          Expanded(
                            child: _eventLog.isEmpty
                                ? const Center(child: Text('イベントはまだありません'))
                                : ListView.builder(
                                    reverse: false,
                                    itemCount: _eventLog.length,
                                    itemBuilder: (context, i) => Padding(
                                      padding: const EdgeInsets.all(8.0),
                                      child: Text(_eventLog[i]),
                                    ),
                                  ),
                          ),
                        ]),
                      ),
                    ],
                  ],
                );
              },
            ),
    );
  }
}

/* ----- Usage Card（スクショ風） ----- */
class _UsageCard extends StatefulWidget {
  final String appName;
  final IconData icon;
  final int limitMinutes;
  final int currentMs;
  final int minMinutes;
  final int maxMinutes;
  final ValueChanged<int> onChanged;
  final bool isCustom;
  final VoidCallback? onDelete;

  const _UsageCard({
    required this.appName,
    required this.icon,
    required this.limitMinutes,
    required this.currentMs,
    required this.minMinutes,
    required this.maxMinutes,
    required this.onChanged,
    this.isCustom = false,
    this.onDelete,
  });

  @override
  State<_UsageCard> createState() => _UsageCardState();
}

class _UsageCardState extends State<_UsageCard> {
  late double _pos;
  late TextEditingController _limitCtrl;

  @override
  void initState() {
    super.initState();
    _pos = (widget.limitMinutes - widget.minMinutes) / (widget.maxMinutes - widget.minMinutes);
    _limitCtrl = TextEditingController(text: widget.limitMinutes.toString());
  }

  @override
  void dispose() {
    _limitCtrl.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _UsageCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    _pos = (widget.limitMinutes - widget.minMinutes) / (widget.maxMinutes - widget.minMinutes);
    _limitCtrl.text = widget.limitMinutes.toString();
  }

  void _updateFromLocal(Offset local, double width) {
    if (width <= 0) return; // avoid divide-by-zero or negative constraints
    final nx = (local.dx / width).clamp(0.0, 1.0);
    final raw = widget.minMinutes + nx * (widget.maxMinutes - widget.minMinutes);
    final minutes = (raw / 5).round() * 5;
    setState(() => _pos = nx);
    widget.onChanged(minutes.clamp(widget.minMinutes, widget.maxMinutes).toInt());
  }

  /// つまみ（knob）の半径内かどうかを判定
  bool _isNearKnob(Offset local, double width) {
    const knobRadius = 28.0 / 2;
    const touchPadding = 20.0; // タッチできる範囲を拡張
    final screenW = MediaQuery.of(context).size.width;
    final barWidth = max(0.0, screenW - 64);
    // Ensure clamp upper bound is not below lower bound to avoid ArgumentError
    final maxBound = max(0.0, barWidth - 24);
    final knobX = (_pos * barWidth).clamp(0.0, maxBound);
    
    final distance = (local.dx - knobX).abs();
    return distance <= knobRadius + touchPadding;
  }

  String _formatMs(int ms) {
    final m = ms ~/ 60000;
    final s = (ms % 60000) ~/ 1000;
    return '$m分$s秒';
  }

  @override
  Widget build(BuildContext context) {
    final cardRadius = 14.0;
    final screenW = MediaQuery.of(context).size.width;
    final barWidth = max(0.0, screenW - 64);
    final maxBound = max(0.0, barWidth - 24);
    final knobX = (_pos * barWidth).clamp(0.0, maxBound);
    final usedMinutes = (widget.currentMs / 60000).floor();
    final usedRight = Text('$usedMinutes分', style: const TextStyle(fontSize: 12, color: Colors.black54));

    return Card(
      elevation: 3,
      color: _kCardBg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(cardRadius)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            CircleAvatar(backgroundColor: _kPrimary, child: Icon(widget.icon, color: Colors.white)),
            const SizedBox(width: 12),
            Expanded(child: Text(widget.appName, style: const TextStyle(fontWeight: FontWeight.bold))),
            usedRight,
            if (widget.isCustom && widget.onDelete != null)
              IconButton(
                icon: const Icon(Icons.delete_outline, color: Colors.black54),
                onPressed: widget.onDelete,
                tooltip: '削除',
              ),
          ]),
          const SizedBox(height: 12),
          Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(_formatMs(widget.currentMs), style: const TextStyle(fontSize: 26, fontWeight: FontWeight.bold)),
              const SizedBox(height: 6),
              Text('残り ${max(0, (widget.limitMinutes * 60 * 1000) - widget.currentMs) ~/ 60000}分${((max(0, (widget.limitMinutes * 60 * 1000) - widget.currentMs) % 60000) ~/ 1000).toString().padLeft(2, '0')}秒', style: const TextStyle(color: Colors.black54)),
            ]),
          ),
          const SizedBox(height: 12),
          GestureDetector(
            behavior: HitTestBehavior.translucent,
            onPanDown: (e) {
              final screenW = MediaQuery.of(context).size.width;
              final barWidth = max(0.0, screenW - 64);
              if (_isNearKnob(e.localPosition, barWidth)) {
                _updateFromLocal(e.localPosition, barWidth);
              }
            },
            onPanUpdate: (e) {
              final screenW = MediaQuery.of(context).size.width;
              final barWidth = max(0.0, screenW - 64);
              if (_isNearKnob(e.localPosition, barWidth)) {
                _updateFromLocal(e.localPosition, barWidth);
              }
            },
            child: SizedBox(
              height: 44,
              child: Stack(alignment: Alignment.centerLeft, children: [
                Container(width: double.infinity, height: 10, decoration: BoxDecoration(color: _kTrack, borderRadius: BorderRadius.circular(8))),
                Positioned(left: 0, child: Container(width: _pos * barWidth, height: 10, decoration: BoxDecoration(color: _kAccent, borderRadius: BorderRadius.circular(8)))),
                Positioned(left: knobX, child: _buildKnob()),
              ]),
            ),
          ),
          const SizedBox(height: 10),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Expanded(
              child: Text('制限: ${widget.limitMinutes} 分', style: const TextStyle(color: Colors.black87)),
            ),
            SizedBox(
              width: 100,
              child: TextField(
                controller: _limitCtrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                  hintText: '分',
                  suffixText: '分',
                ),
                onSubmitted: (value) {
                  final newLimit = int.tryParse(value) ?? widget.limitMinutes;
                  final clamped = newLimit.clamp(widget.minMinutes, widget.maxMinutes);
                  _limitCtrl.text = clamped.toString();
                  widget.onChanged(clamped);
                },
              ),
            ),
            const SizedBox(width: 12),
            Text('${widget.minMinutes}-${widget.maxMinutes}分', style: const TextStyle(color: Colors.black45, fontSize: 12)),
          ]),
        ]),
      ),
    );
  }

  Widget _buildKnob() {
    return Container(
      width: 28,
      height: 28,
      decoration: BoxDecoration(color: _kPrimary, shape: BoxShape.circle, boxShadow: [BoxShadow(color: Colors.black12, blurRadius: 6, offset: Offset(0, 3))]),
      child: const Center(child: Icon(Icons.drag_handle, color: Colors.white, size: 12)),
    );
  }
}

extension on TextEditingController {
  int get asIntOrZero => int.tryParse(text.trim()) ?? 0;
}

extension _SnackExt on BuildContext {
  void showSnack(String msg) => ScaffoldMessenger.of(this).showSnackBar(SnackBar(content: Text(msg)));
}

extension _CandidateListExt on List<_AppCandidate> {
  List<_AppCandidate> filtered(String keyword) {
    if (keyword.trim().isEmpty) return this;
    final lower = keyword.toLowerCase();
    return where((c) => c.name.toLowerCase().contains(lower) || c.id.toLowerCase().contains(lower)).toList();
  }
}
