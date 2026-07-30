import 'dart:async';
import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../main.dart'
    show
        CycleAppConfig,
        CycleConfig,
        clearCycleConfig,
        kCycleDurationDays,
        kCycleTotalLimitMinutesKey,
        kDefaultAppPackages,
        kTotalScreenLimitKey,
        loadTopAppsForSetup,
        saveCycleConfig,
        syncCustomAppsToNative;

const _platform = MethodChannel('com.example.usage_stats');

const Color _kPrimary = Color(0xFF0F172A);
const Color _kAccent = Color(0xFFFF6B6B);
const Color _kIndigo = Color(0xFF6366F1);
const Color _kCard = Color(0xFFFFFFFF);

const List<int> _kHourOptions = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12];
const List<int> _kMinuteOptions = [0, 15, 30, 45];

class CycleSetupPage extends StatefulWidget {
  const CycleSetupPage({super.key});

  @override
  State<CycleSetupPage> createState() => _CycleSetupPageState();
}

class _CycleSetupPageState extends State<CycleSetupPage> {
  int _step = 0;

  // Step 0: daily limit via wheel pickers
  int _limitHour = 3;
  int _limitMinute = 0;
  late FixedExtentScrollController _hourCtrl;
  late FixedExtentScrollController _minuteCtrl;

  // Step 1: app list + selection
  List<Map<String, dynamic>> _topApps = [];
  final List<Map<String, dynamic>> _customApps = [];
  bool _loadingApps = false;
  // packageName -> limitMinutes (null = not selected)
  final Map<String, int?> _selection = {};

  int get _dailyLimitMinutes => _limitHour * 60 + _limitMinute;

  List<Map<String, dynamic>> get _allApps => [..._topApps, ..._customApps];

  @override
  void initState() {
    super.initState();
    _hourCtrl = FixedExtentScrollController(initialItem: _kHourOptions.indexOf(_limitHour));
    _minuteCtrl = FixedExtentScrollController(initialItem: _kMinuteOptions.indexOf(_limitMinute));
    unawaited(_loadInitialLimit());
  }

  @override
  void dispose() {
    _hourCtrl.dispose();
    _minuteCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadInitialLimit() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getInt(kTotalScreenLimitKey);
      if (saved != null && mounted) {
        final h = (saved ~/ 60).clamp(0, 12);
        final rawMin = saved % 60;
        final m = _kMinuteOptions.contains(rawMin) ? rawMin : 0;
        setState(() {
          _limitHour = h;
          _limitMinute = m;
        });
        _hourCtrl.jumpToItem(_kHourOptions.indexOf(h));
        _minuteCtrl.jumpToItem(_kMinuteOptions.indexOf(m));
      }
    } catch (_) {}
  }

  Future<void> _loadTopApps() async {
    if (!mounted) return;
    setState(() => _loadingApps = true);
    try {
      final apps = await loadTopAppsForSetup(days: 7, limit: 5);
      if (!mounted) return;
      setState(() {
        _topApps = apps;
        _loadingApps = false;
      });
    } catch (e) {
      if (mounted) setState(() => _loadingApps = false);
    }
  }

  List<MapEntry<String, int>> get _selectedEntries =>
      _selection.entries
          .where((e) => e.value != null)
          .map((e) => MapEntry(e.key, e.value!))
          .toList();

  bool get _canFinishStep1 => _selectedEntries.length == 3;

  // ─── Open per-app limit picker ──────────────────────────────────────────
  Future<void> _openAppLimitPicker(String pkg) async {
    final current = _selection[pkg] ?? 60;
    const hourOptions = [0, 1, 2, 3, 4, 5, 6];
    const minOptions = [0, 15, 30, 45];

    int tempH = (current ~/ 60).clamp(0, 6);
    int tempM = current % 60;
    if (!minOptions.contains(tempM)) tempM = 0;

    final hCtrl = FixedExtentScrollController(initialItem: hourOptions.indexOf(tempH));
    final mCtrl = FixedExtentScrollController(initialItem: minOptions.indexOf(tempM));

    final picked = await showDialog<int>(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        backgroundColor: Colors.white,
        child: StatefulBuilder(
          builder: (ctx, setLocal) {
            final total = tempH * 60 + tempM;
            final label = total == 0
                ? '0分'
                : tempH > 0 && tempM > 0
                    ? '$tempH時間$tempM分'
                    : tempH > 0
                        ? '$tempH時間'
                        : '$tempM分';
            return Padding(
              padding: const EdgeInsets.fromLTRB(14, 16, 14, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    '1日の制限時間',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    label,
                    style: const TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w900,
                      color: _kPrimary,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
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
                              scrollController: hCtrl,
                              itemExtent: 44,
                              selectionOverlay: const SizedBox.shrink(),
                              useMagnifier: false,
                              onSelectedItemChanged: (i) =>
                                  setLocal(() => tempH = hourOptions[i]),
                              children: [
                                for (final h in hourOptions)
                                  _pickerItem(
                                    text: '${h.toString().padLeft(2, '0')}時',
                                    selected: h == tempH,
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: CupertinoPicker(
                              scrollController: mCtrl,
                              itemExtent: 44,
                              selectionOverlay: const SizedBox.shrink(),
                              useMagnifier: false,
                              onSelectedItemChanged: (i) =>
                                  setLocal(() => tempM = minOptions[i]),
                              children: [
                                for (final m in minOptions)
                                  _pickerItem(
                                    text: '${m.toString().padLeft(2, '0')}分',
                                    selected: m == tempM,
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      TextButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        child: const Text('キャンセル'),
                      ),
                      const Spacer(),
                      SizedBox(
                        width: 100,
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
                            final total = tempH * 60 + tempM;
                            Navigator.of(ctx).pop(total.clamp(10, 6 * 60));
                          },
                          child: const Text('決定'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );

    hCtrl.dispose();
    mCtrl.dispose();

    if (picked != null && mounted) {
      setState(() => _selection[pkg] = picked);
    }
  }

  // ─── Add custom app dialog ──────────────────────────────────────────────
  Future<void> _showAddCustomAppDialog() async {
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (ctx) => const _AddAppDialog(),
    );
    if (result == null || !mounted) return;
    final pkg = result['package'] ?? '';
    final name = result['name'] ?? '';
    if (pkg.isEmpty || name.isEmpty) return;
    final alreadyExists = _allApps.any((a) => a['packageName'] == pkg);
    if (!alreadyExists) {
      setState(() {
        _customApps.add({'packageName': pkg, 'label': name, 'usageMs': 0});
      });
    }
  }

  Future<void> _startCycle() async {
    final entries = _selectedEntries;
    final apps = entries.map((e) {
      final meta = _allApps.firstWhere(
        (a) => a['packageName'] == e.key,
        orElse: () => {'packageName': e.key, 'label': e.key},
      );
      return CycleAppConfig(
        packageName: e.key,
        label: (meta['label'] ?? e.key).toString(),
        limitMinutes: e.value,
      );
    }).toList();

    final config = CycleConfig(
      startDate: DateTime.now(),
      totalLimitMinutes: _dailyLimitMinutes,
      apps: apps,
    );

    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(kTotalScreenLimitKey, _dailyLimitMinutes);
    await prefs.setInt(kCycleTotalLimitMinutesKey, _dailyLimitMinutes);
    await clearCycleConfig();
    await saveCycleConfig(config);

    // サイクルアプリを custom_apps に追加してネイティブ計測を有効化
    await _addCycleAppsToCustomApps(prefs, apps);
    await syncCustomAppsToNative();

    if (mounted) Navigator.pop(context, true);
  }

  Future<void> _addCycleAppsToCustomApps(
    SharedPreferences prefs,
    List<CycleAppConfig> cycleApps,
  ) async {
    final existing = prefs.getStringList('custom_apps') ?? [];
    final existingIds = <String>{};
    for (final s in existing) {
      try {
        final map = json.decode(s) as Map<String, dynamic>;
        existingIds.add((map['id'] ?? map['package'] ?? '').toString());
      } catch (_) {}
    }
    final updated = List<String>.from(existing);
    for (final app in cycleApps) {
      if (kDefaultAppPackages.contains(app.packageName)) continue;
      if (existingIds.contains(app.packageName)) continue;
      updated.add(json.encode({
        'id': app.packageName,
        'name': app.label,
        'limit': app.limitMinutes,
        'package': app.packageName,
      }));
      await prefs.setInt('limit_${app.packageName}', app.limitMinutes);
    }
    await prefs.setStringList('custom_apps', updated);
  }

  // ─── Picker helpers (same style as settings_page) ──────────────────────
  Widget _pickerItem({required String text, required bool selected}) {
    return Center(
      child: Container(
        height: 44,
        margin: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: selected ? _kPrimary : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        alignment: Alignment.center,
        child: Text(
          text,
          style: TextStyle(
            fontSize: 18,
            fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
            color: selected ? Colors.white : Colors.black45,
          ),
        ),
      ),
    );
  }

  // ─── Scaffold ──────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4F6F8),
      appBar: AppBar(
        backgroundColor: _kPrimary,
        foregroundColor: Colors.white,
        title: const Text('7日間チャレンジ設定'),
        elevation: 0,
      ),
      body: Column(
        children: [
          _buildStepDots(),
          Expanded(
            child: _step == 0
                ? _buildStep0()
                : _step == 1
                ? _buildStep1()
                : _buildStep2(),
          ),
        ],
      ),
    );
  }

  Widget _buildStepDots() {
    return Container(
      color: _kPrimary,
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: List.generate(3, (i) {
          final active = i == _step;
          return AnimatedContainer(
            duration: const Duration(milliseconds: 250),
            margin: const EdgeInsets.symmetric(horizontal: 5),
            width: active ? 24 : 10,
            height: 10,
            decoration: BoxDecoration(
              color: active ? _kAccent : Colors.white38,
              borderRadius: BorderRadius.circular(5),
            ),
          );
        }),
      ),
    );
  }

  // ─── Step 0: 1日の利用制限（ホイールピッカー） ──────────────────────────
  Widget _buildStep0() {
    final previewLabel = _limitHour > 0 && _limitMinute > 0
        ? '$_limitHour時間$_limitMinute分'
        : _limitHour > 0
        ? '$_limitHour時間'
        : '$_limitMinute分';

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '1日の利用制限を設定',
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.bold,
              color: _kPrimary,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            '7日間チャレンジ中のスマートフォン1日合計利用時間の上限を設定してください。',
            style: TextStyle(fontSize: 14, color: Colors.black54),
          ),
          const SizedBox(height: 28),
          Center(
            child: Text(
              previewLabel,
              style: const TextStyle(
                fontSize: 40,
                fontWeight: FontWeight.w900,
                color: _kPrimary,
              ),
            ),
          ),
          const SizedBox(height: 4),
          const Center(
            child: Text(
              'スクロールして時間を設定',
              style: TextStyle(fontSize: 12, color: Colors.black45),
            ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.blueGrey.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.black12),
            ),
            child: SizedBox(
              height: 160,
              child: Row(
                children: [
                  Expanded(
                    child: CupertinoPicker(
                      scrollController: _hourCtrl,
                      itemExtent: 44,
                      selectionOverlay: const SizedBox.shrink(),
                      useMagnifier: false,
                      onSelectedItemChanged: (i) {
                        setState(() => _limitHour = _kHourOptions[i]);
                      },
                      children: [
                        for (final h in _kHourOptions)
                          _pickerItem(
                            text: '${h.toString().padLeft(2, '0')}時間',
                            selected: h == _limitHour,
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: CupertinoPicker(
                      scrollController: _minuteCtrl,
                      itemExtent: 44,
                      selectionOverlay: const SizedBox.shrink(),
                      useMagnifier: false,
                      onSelectedItemChanged: (i) {
                        setState(() => _limitMinute = _kMinuteOptions[i]);
                      },
                      children: [
                        for (final m in _kMinuteOptions)
                          _pickerItem(
                            text: '${m.toString().padLeft(2, '0')}分',
                            selected: m == _limitMinute,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          const Center(
            child: Text(
              '設定範囲: 0時間～12時間（15分単位）',
              style: TextStyle(fontSize: 12, color: Colors.black45),
            ),
          ),
          const Spacer(),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: _dailyLimitMinutes >= 15
                  ? () {
                      setState(() => _step = 1);
                      unawaited(_loadTopApps());
                    }
                  : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: _kPrimary,
                foregroundColor: Colors.white,
                disabledBackgroundColor: Colors.grey[300],
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: const Text('次へ', style: TextStyle(fontSize: 16)),
            ),
          ),
        ],
      ),
    );
  }

  // ─── Step 1: アプリ選択 ────────────────────────────────────────────────
  Widget _buildStep1() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '制限するアプリを3つ選択',
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.bold,
              color: _kPrimary,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            '過去7日間によく使ったアプリ。リストにないアプリは「＋ 追加」から手動で登録できます。',
            style: TextStyle(fontSize: 13, color: Colors.black54),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Icon(
                Icons.check_circle,
                size: 16,
                color: _canFinishStep1 ? Colors.green : Colors.black38,
              ),
              const SizedBox(width: 4),
              Text(
                '選択済み: ${_selectedEntries.length}/3',
                style: TextStyle(
                  fontSize: 13,
                  color: _canFinishStep1 ? Colors.green : Colors.black54,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Expanded(child: _buildAppList()),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: _canFinishStep1 ? () => setState(() => _step = 2) : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: _kPrimary,
                foregroundColor: Colors.white,
                disabledBackgroundColor: Colors.grey[300],
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: Text(
                _canFinishStep1 ? '次へ' : '3つのアプリを選択してください',
                style: const TextStyle(fontSize: 16),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAppList() {
    if (_loadingApps) {
      return const Center(child: CircularProgressIndicator());
    }

    final apps = _allApps;

    return ListView.separated(
      itemCount: apps.length + 1, // +1 for the "add" button
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        // Last item: manual add button
        if (i == apps.length) {
          return OutlinedButton.icon(
            icon: const Icon(Icons.add),
            label: const Text('アプリを手動で追加'),
            onPressed: () => unawaited(_showAddCustomAppDialog()),
            style: OutlinedButton.styleFrom(
              foregroundColor: _kIndigo,
              side: const BorderSide(color: _kIndigo),
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          );
        }

        final app = apps[i];
        final pkg = (app['packageName'] ?? '').toString();
        final label = (app['label'] ?? pkg).toString();
        final rawMs = app['usageMs'];
        final usageMs = (rawMs is int)
            ? rawMs
            : (rawMs is double
                ? rawMs.toInt()
                : int.tryParse(rawMs?.toString() ?? '') ?? 0);

        final isSelected = _selection[pkg] != null;
        final canSelect = isSelected || _selectedEntries.length < 3;
        final limitMinutes = _selection[pkg] ?? 60;

        return _AppSelectCard(
          label: label,
          usageMs: usageMs,
          isSelected: isSelected,
          canSelect: canSelect,
          limitMinutes: limitMinutes,
          onToggle: (selected) async {
            if (selected) {
              setState(() => _selection[pkg] = 60);
              await _openAppLimitPicker(pkg);
            } else {
              setState(() => _selection.remove(pkg));
            }
          },
          onTapLimit: () => unawaited(_openAppLimitPicker(pkg)),
        );
      },
    );
  }

  // ─── Step 2: 確認 / スタート ────────────────────────────────────────────
  Widget _buildStep2() {
    final entries = _selectedEntries;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '7日間チャレンジを開始',
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.bold,
              color: _kPrimary,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '以下の設定で$kCycleDurationDays日間チャレンジを開始します。',
            style: const TextStyle(fontSize: 14, color: Colors.black54),
          ),
          const SizedBox(height: 24),
          _buildSummaryCard(entries),
          const Spacer(),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: () => unawaited(_startCycle()),
              style: ElevatedButton.styleFrom(
                backgroundColor: _kAccent,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 18),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: Text(
                '$kCycleDurationDays日間スタート！',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryCard(List<MapEntry<String, int>> entries) {
    final h = _limitHour;
    final m = _limitMinute;
    final label = h > 0 && m > 0
        ? '$h時間$m分'
        : h > 0
        ? '$h時間'
        : '$m分';

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: _kCard,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.07),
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
              const Icon(Icons.timer, color: _kPrimary, size: 20),
              const SizedBox(width: 8),
              const Text(
                '1日の利用制限',
                style: TextStyle(fontWeight: FontWeight.bold, color: _kPrimary),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(left: 28),
            child: Text(
              label,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
          ),
          const Divider(height: 24),
          Row(
            children: [
              const Icon(Icons.apps, color: _kPrimary, size: 20),
              const SizedBox(width: 8),
              const Text(
                '制限アプリ（好感度ボーナス対象）',
                style: TextStyle(fontWeight: FontWeight.bold, color: _kPrimary),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ...entries.map((e) {
            final meta = _allApps.firstWhere(
              (a) => a['packageName'] == e.key,
              orElse: () => {'label': e.key},
            );
            final appLabel = (meta['label'] ?? e.key).toString();
            final lh = e.value ~/ 60;
            final lm = e.value % 60;
            final limitLabel = lh > 0 && lm > 0
                ? '$lh時間$lm分'
                : lh > 0
                ? '$lh時間'
                : '$lm分';
            return Padding(
              padding: const EdgeInsets.only(left: 28, bottom: 8),
              child: Row(
                children: [
                  const Icon(Icons.circle, size: 8, color: _kAccent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(appLabel, style: const TextStyle(fontSize: 15)),
                  ),
                  Text(
                    '制限 $limitLabel',
                    style: const TextStyle(fontSize: 13, color: Colors.black54),
                  ),
                ],
              ),
            );
          }),
          const Divider(height: 16),
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text(
              '各アプリの制限を守ると好感度ボーナスが加算されます。',
              style: TextStyle(fontSize: 12, color: Colors.black45),
            ),
          ),
        ],
      ),
    );
  }
}

// ─── Add-app dialog: shows installed apps list with search ──────────────────
class _AddAppDialog extends StatefulWidget {
  const _AddAppDialog();

  @override
  State<_AddAppDialog> createState() => _AddAppDialogState();
}

class _AddAppDialogState extends State<_AddAppDialog> {
  final _searchCtrl = TextEditingController();
  List<_InstalledApp> _all = [];
  List<_InstalledApp> _filtered = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _searchCtrl.addListener(_onSearch);
    unawaited(_loadApps());
  }

  @override
  void dispose() {
    _searchCtrl.removeListener(_onSearch);
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onSearch() {
    final q = _searchCtrl.text.toLowerCase().trim();
    setState(() {
      _filtered = q.isEmpty
          ? _all
          : _all
              .where(
                (a) =>
                    a.name.toLowerCase().contains(q) ||
                    a.package.toLowerCase().contains(q),
              )
              .toList();
    });
  }

  Future<void> _loadApps() async {
    try {
      final List<dynamic>? res = await _platform.invokeMethod('getInstalledApps');
      if (!mounted) return;
      final apps = (res ?? [])
          .whereType<Map>()
          .map((m) {
            final pkg = (m['package'] ?? m['id'] ?? '').toString();
            final name = (m['name'] ?? m['label'] ?? '').toString();
            final icon = m['icon']?.toString();
            return _InstalledApp(package: pkg, name: name, iconBase64: icon);
          })
          .where((a) => a.package.isNotEmpty && a.name.isNotEmpty)
          .toList()
        ..sort((a, b) => a.name.compareTo(b.name));
      setState(() {
        _all = apps;
        _filtered = apps;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 40),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'アプリを選択',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _searchCtrl,
              decoration: InputDecoration(
                hintText: 'アプリ名・パッケージ名で検索',
                prefixIcon: const Icon(Icons.search),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                contentPadding: const EdgeInsets.symmetric(vertical: 8),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 340,
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _filtered.isEmpty
                  ? const Center(child: Text('アプリが見つかりません'))
                  : ListView.builder(
                      itemCount: _filtered.length,
                      itemBuilder: (ctx, i) {
                        final app = _filtered[i];
                        final iconData = app.iconBase64;
                        Widget iconWidget;
                        if (iconData != null) {
                          try {
                            iconWidget = Image.memory(
                              base64Decode(iconData),
                              width: 36,
                              height: 36,
                              errorBuilder: (_, __, ___) =>
                                  const Icon(Icons.android, color: Colors.black38, size: 36),
                            );
                          } catch (_) {
                            iconWidget = const Icon(Icons.android, color: Colors.black38, size: 36);
                          }
                        } else {
                          iconWidget = const Icon(Icons.android, color: Colors.black38, size: 36);
                        }
                        return ListTile(
                          leading: iconWidget,
                          title: Text(app.name),
                          subtitle: Text(
                            app.package,
                            style: const TextStyle(
                              fontSize: 11,
                              color: Colors.black45,
                            ),
                          ),
                          dense: true,
                          onTap: () => Navigator.of(context).pop(
                            {'package': app.package, 'name': app.name},
                          ),
                        );
                      },
                    ),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('キャンセル'),
            ),
          ],
        ),
      ),
    );
  }
}

class _InstalledApp {
  final String package;
  final String name;
  final String? iconBase64;
  const _InstalledApp({
    required this.package,
    required this.name,
    this.iconBase64,
  });
}

// ─── App selection card ─────────────────────────────────────────────────────
class _AppSelectCard extends StatelessWidget {
  final String label;
  final int usageMs;
  final bool isSelected;
  final bool canSelect;
  final int limitMinutes;
  final ValueChanged<bool> onToggle;
  final VoidCallback onTapLimit;

  const _AppSelectCard({
    required this.label,
    required this.usageMs,
    required this.isSelected,
    required this.canSelect,
    required this.limitMinutes,
    required this.onToggle,
    required this.onTapLimit,
  });

  String _fmtMs(int ms) {
    final h = ms ~/ 3600000;
    final m = (ms % 3600000) ~/ 60000;
    if (h > 0 && m > 0) return '$h時間$m分';
    if (h > 0) return '$h時間';
    return '$m分';
  }

  String _fmtLimit(int min) {
    final h = min ~/ 60;
    final m = min % 60;
    if (h > 0 && m > 0) return '$h時間$m分';
    if (h > 0) return '$h時間';
    return '$m分';
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      decoration: BoxDecoration(
        color: isSelected ? const Color(0xFFF0F4FF) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isSelected ? _kIndigo : Colors.grey[300]!,
          width: isSelected ? 2 : 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: InkWell(
        onTap: canSelect || isSelected ? () => onToggle(!isSelected) : null,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    isSelected
                        ? Icons.check_circle
                        : Icons.radio_button_unchecked,
                    color: isSelected
                        ? _kIndigo
                        : canSelect
                        ? Colors.grey
                        : Colors.grey[300],
                    size: 22,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: canSelect || isSelected
                            ? _kPrimary
                            : Colors.grey[400],
                      ),
                    ),
                  ),
                  if (usageMs > 0)
                    Text(
                      '過去7日: ${_fmtMs(usageMs)}',
                      style: const TextStyle(fontSize: 12, color: Colors.black45),
                    ),
                ],
              ),
              if (isSelected) ...[
                const SizedBox(height: 10),
                const Divider(height: 1),
                const SizedBox(height: 8),
                GestureDetector(
                  onTap: onTapLimit,
                  child: Row(
                    children: [
                      const Icon(
                        Icons.timer_outlined,
                        size: 16,
                        color: Colors.black45,
                      ),
                      const SizedBox(width: 6),
                      const Text(
                        '1日の制限:',
                        style: TextStyle(fontSize: 13, color: Colors.black54),
                      ),
                      const Spacer(),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: _kPrimary,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _fmtLimit(limitMinutes),
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(width: 4),
                            const Icon(
                              Icons.edit,
                              size: 12,
                              color: Colors.white70,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
