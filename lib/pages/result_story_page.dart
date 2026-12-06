// ============================================================
// result_story_page.dart
// 【役割】1日の使用時間の結果をキャラクターが語りかける形で表示する「リザルトページ」
//
// 【画面の流れ（ステップ形式）】
//   ステップ0: 読み込み中
//   ステップ1: 「今日の結果」キャラクター登場
//   ステップ2: 各アプリの達成/超過リスト
//   ステップ3: 週間使用グラフ
//   ステップ4: 好感度の変化表示 + キャラクターのセリフ（褒め/叱り）
//
// 【表示するデータ】
//   - 各アプリの使用時間と制限時間の比較（達成・超過）
//   - 週間の合計使用時間グラフ
//   - 好感度（0〜100）の変化
//   - 連続達成ストリーク数
//
// 【ボイス再生】
//   ステップ4でキャラクターのボイスを再生する。
//   キャラクターと結果（達成/超過）によって異なるボイスを選ぶ。
// ============================================================

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../characters/hisyo1_voice_data.dart';
import '../characters/hien_voice_data.dart';
// main.dart から必要な関数・クラスだけを選んでインポート
import '../main.dart'
    show
        DailyAppMeta,
        DailyUsageEntry,
        loadDailyUsageEntries,
        loadAdjustedUsageSnapshot,
        loadSelectedCharacterId,
        loadTodayTotalUsageMillis,
        kTotalScreenLimitKey,
        CycleConfig,
        loadCycleConfig,
        kAffectionWeeklyStreakCountKey,
        loadAffection,
        kAffectionMin,
        kAffectionMax,
        kAffectionDefault;

// ─────────────────────────────────────────────
// ResultStoryPage: リザルトストーリーページ
// StatefulWidget = 読み込み状態・ステップ進行などの状態を持つ
// ─────────────────────────────────────────────
class ResultStoryPage extends StatefulWidget {
  /// デバッグ用: null なら実データを使用
  final int? debugKeptCount;
  final bool? debugIsOverTotal;

  const ResultStoryPage({
    super.key,
    this.debugKeptCount,
    this.debugIsOverTotal,
  });

  @override
  State<ResultStoryPage> createState() => _ResultStoryPageState();
}

class _ResultStoryPageState extends State<ResultStoryPage> {
  static const String _weeklyUsageHistoryKey =
      'result_story_weekly_total_usage_v1';
  static const String _weeklyTotalLimitHistoryKey =
      'result_story_weekly_total_limit_v1';

  bool _loading = true;
  String _characterId = 'default';
  String? _characterAsset;
  List<DailyUsageEntry> _overEntries = const [];
  List<DailyUsageEntry> _keptEntries = const [];
  CycleConfig? _cycleConfig;
  int _totalUsageMs = 0;
  int _totalLimitMs = 0;
  int _streakCount = 0;
  int _affectionValue = kAffectionDefault;
  List<int> _weeklyUsageMs = const [];
  List<int> _weeklyLimitMs = const [];
  int _currentStep = 0;
  bool _stepContentVisible = false;
  bool _didPlayStepFourVoice = false;
  Hisyo1Voice? _hisyo1ResultVoice;
  Hisyo1Voice? _lastPickedResultVoice;

  @override
  void initState() {
    super.initState();
    _load();
  }

  // パッケージ名をアプリIDに変換（main.dartの _affectionLimitKeyForPackageName と対応）
  static String _packageToAppId(String pkg) {
    switch (pkg) {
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
        return pkg;
    }
  }

  static bool _isCycleApp(String appId, CycleConfig cycle) {
    for (final app in cycle.apps) {
      if (_packageToAppId(app.packageName) == appId) return true;
      if (app.packageName == appId) return true;
    }
    return false;
  }

  Future<void> _load() async {
    if (widget.debugKeptCount != null || widget.debugIsOverTotal != null) {
      await _loadDebugData();
      return;
    }
    try {
      final entries = await loadDailyUsageEntries();
      final cycleConfig = await loadCycleConfig();
      final activeCycle =
          (cycleConfig != null && !cycleConfig.isExpired) ? cycleConfig : null;

      // Prefer the active challenge limits when building the result.
      if (activeCycle != null) {
        final usageMap = await loadAdjustedUsageSnapshot();
        for (final app in activeCycle.apps) {
          final appId = _packageToAppId(app.packageName);
          final existingIndex = entries.indexWhere(
            (entry) =>
                entry.meta.id == app.packageName || entry.meta.id == appId,
          );
          if (existingIndex >= 0) {
            final existing = entries[existingIndex];
            entries[existingIndex] = DailyUsageEntry(
              meta: DailyAppMeta(
                id: existing.meta.id,
                name: existing.meta.name,
                icon: existing.meta.icon,
                defaultLimitMinutes: app.limitMinutes,
              ),
              usageMs: existing.usageMs,
              limitMinutes: app.limitMinutes,
            );
          } else {
            final ms = usageMap[app.packageName] ?? usageMap[appId] ?? 0;
            entries.add(
              DailyUsageEntry(
                meta: DailyAppMeta(
                  id: app.packageName,
                  name: app.label,
                  icon: Icons.apps,
                  defaultLimitMinutes: app.limitMinutes,
                ),
                usageMs: ms,
                limitMinutes: app.limitMinutes,
              ),
            );
          }
        }
      }

      // サイクルがアクティブな場合はサイクルのアプリのみ対象、それ以外は全アプリ
      final targetEntries =
          activeCycle != null
              ? entries
                  .where((e) => _isCycleApp(e.meta.id, activeCycle))
                  .toList()
              : entries;

      final keptEntries =
          targetEntries
              .where((e) => e.usageMs <= e.limitMinutes * 60000)
              .toList();
      final overEntries =
          targetEntries
              .where((e) => e.usageMs > e.limitMinutes * 60000)
              .toList();
      final kept = keptEntries.length;
      final over = overEntries.length;
      final prefs = await SharedPreferences.getInstance();
      final totalLimitMinutes =
          activeCycle?.totalLimitMinutes ??
          prefs.getInt(kTotalScreenLimitKey) ??
          180;
      final streakCount = prefs.getInt(kAffectionWeeklyStreakCountKey) ?? 0;
      //totalUsageMsとは今日の合計時間である
      final totalUsageMs = await loadTodayTotalUsageMillis();
      //weeklyusage(7日分の「1日あたりの合計使用時間（ミリ秒）」を保持するフィールド)へ
      final weeklyUsageMs = await _loadAndUpdateWeeklyUsage(totalUsageMs);
      final weeklyLimitMs = await _loadAndUpdateWeeklyTotalLimit(
        totalLimitMinutes * 60000,
      );

      final nativeWeeklyData = await _fetchWeeklyDataFromNative();
      final normalizedNativeData =
          nativeWeeklyData.isEmpty
              ? <int>[]
              : _normalizeWeeklyData(nativeWeeklyData);

      final List<int> weeklyUsageToDisplay;
      if (normalizedNativeData.isNotEmpty) {
        final adjusted = List<int>.from(normalizedNativeData);
        adjusted[adjusted.length - 1] = totalUsageMs;
        weeklyUsageToDisplay = adjusted;
      } else {
        weeklyUsageToDisplay = weeklyUsageMs;
      }

      // Debug log
      debugPrint('=== Result Story Debug ===');
      debugPrint('Total entries: ${entries.length}');
      debugPrint('Kept: $kept, Over: $over');
      for (var e in entries) {
        final status = e.usageMs <= e.limitMinutes * 60000 ? '達成' : '未達成';
        debugPrint(
          'App: ${e.meta.id} (${e.meta.name}), usage: ${e.usageMs}ms, limit: ${e.limitMinutes}min [$status]',
        );
      }

      final charId = await loadSelectedCharacterId();
      final asset = _assetForId(charId);
      final affection = await loadAffection(charId);
      if (!mounted) return;
      setState(() {
        _characterId = charId;
        _characterAsset = asset;
        _overEntries = overEntries;
        _keptEntries = keptEntries;
        _cycleConfig = activeCycle;
        _totalUsageMs = totalUsageMs;
        _totalLimitMs = totalLimitMinutes * 60000;
        _streakCount = streakCount;
        _affectionValue = affection;
        _weeklyUsageMs = weeklyUsageToDisplay;
        _weeklyLimitMs = weeklyLimitMs;
        _currentStep = 0;
        _stepContentVisible = false;
        _didPlayStepFourVoice = false;
        _hisyo1ResultVoice = null;
        _loading = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() {
          _stepContentVisible = true;
        });
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _overEntries = const [];
        _keptEntries = const [];
        _totalUsageMs = 0;
        _totalLimitMs = 0;
        _weeklyUsageMs = const [];
        _weeklyLimitMs = const [];
        _currentStep = 0;
        _stepContentVisible = true;
        _didPlayStepFourVoice = false;
        _hisyo1ResultVoice = null;
      });
    }
  }

  Future<List<int>> _fetchWeeklyDataFromNative() async {
    try {
      const platform = MethodChannel('com.example.usage_stats');
      final dynamic result = await platform.invokeMethod(
        'getWeeklyUsageHistory',
      );
      if (result is List) {
        final converted = <int>[];
        for (final item in result) {
          final int val;
          if (item is int) {
            val = item;
          } else if (item is double) {
            val = item.toInt();
          } else {
            val = int.tryParse(item.toString()) ?? 0;
          }
          converted.add(math.max(0, val));
        }
        if (converted.length == 7) return converted;
      }
    } catch (e) {
      debugPrint('_fetchWeeklyDataFromNative error: $e');
    }
    return [];
  }

  Future<List<int>> _loadAndUpdateWeeklyUsage(int todayUsageMs) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_weeklyUsageHistoryKey);
      final Map<String, int> map = {};
      if (raw != null && raw.isNotEmpty) {
        final dynamic decoded = json.decode(raw);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            final value = entry.value;
            final parsed =
                value is int
                    ? value
                    : value is double
                    ? value.toInt()
                    : int.tryParse(value.toString()) ?? 0;
            map[entry.key.toString()] = math.max(0, parsed);
          }
        }
      }
      final now = DateTime.now();
      map[_formatDateKey(now)] = math.max(0, todayUsageMs);
      map.removeWhere((key, _) {
        final dt = DateTime.tryParse(key);
        return dt == null ||
            dt.isBefore(now.subtract(const Duration(days: 21)));
      });
      await prefs.setString(_weeklyUsageHistoryKey, json.encode(map));
      final series = <int>[];
      for (int back = 6; back >= 0; back--) {
        series.add(
          map[_formatDateKey(now.subtract(Duration(days: back)))] ?? 0,
        );
      }
      return series;
    } catch (_) {
      return [];
    }
  }

  Future<List<int>> _loadAndUpdateWeeklyTotalLimit(int todayLimitMs) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_weeklyTotalLimitHistoryKey);
      final Map<String, int> map = {};
      if (raw != null && raw.isNotEmpty) {
        final dynamic decoded = json.decode(raw);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            final value = entry.value;
            final parsed =
                value is int
                    ? value
                    : value is double
                    ? value.toInt()
                    : int.tryParse(value.toString()) ?? 0;
            map[entry.key.toString()] = math.max(0, parsed);
          }
        }
      }
      final now = DateTime.now();
      map[_formatDateKey(now)] = math.max(0, todayLimitMs);
      map.removeWhere((key, _) {
        final dt = DateTime.tryParse(key);
        return dt == null ||
            dt.isBefore(now.subtract(const Duration(days: 21)));
      });
      await prefs.setString(_weeklyTotalLimitHistoryKey, json.encode(map));
      final series = <int>[];
      for (int back = 6; back >= 0; back--) {
        series.add(
          map[_formatDateKey(now.subtract(Duration(days: back)))] ?? 0,
        );
      }
      return series;
    } catch (_) {
      return List<int>.filled(7, 0);
    }
  }

  List<int> _normalizeWeeklyData(List<int> rawData) {
    const maxMsPerDay = 24 * 60 * 60 * 1000;
    return rawData.map((v) => v > maxMsPerDay ? maxMsPerDay : v).toList();
  }

  String _formatDateKey(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  String _formatDuration(int ms) {
    final totalMinutes = ms ~/ 60000;
    final h = totalMinutes ~/ 60;
    final m = totalMinutes % 60;
    return h > 0 ? '$h時間$m分' : '$m分';
  }

  Future<void> _loadDebugData() async {
    final charId = await loadSelectedCharacterId();
    final asset = _assetForId(charId);
    final keptCount = widget.debugKeptCount ?? 0;
    final isOverTotal = widget.debugIsOverTotal ?? true;

    final keptEntries = List.generate(
      keptCount,
      (i) => DailyUsageEntry(
        meta: DailyAppMeta(
          id: 'debug_app_$i',
          name: 'テストアプリ ${i + 1}',
          icon: Icons.smartphone,
          defaultLimitMinutes: 60,
        ),
        usageMs: 30 * 60000,
        limitMinutes: 60,
      ),
    );

    const totalLimit = 180 * 60000;
    final totalUsage = isOverTotal ? 220 * 60000 : 100 * 60000;

    if (!mounted) return;
    setState(() {
      _characterId = charId;
      _characterAsset = asset;
      _overEntries = [];
      _keptEntries = keptEntries;
      _cycleConfig = null;
      _totalUsageMs = totalUsage;
      _totalLimitMs = totalLimit;
      _weeklyUsageMs = List.filled(7, totalUsage);
      _weeklyLimitMs = List.filled(7, totalLimit);
      _currentStep = 0;
      _stepContentVisible = false;
      _didPlayStepFourVoice = false;
      _hisyo1ResultVoice = null;
      _loading = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => _stepContentVisible = true);
    });
  }

  bool get _isOverTotal => _totalUsageMs > _totalLimitMs;
  bool get _isHisyo1 => _characterId == '秘書１';
  bool get _isThreeAppsAchieved => _keptEntries.length >= 3;

  Hisyo1Voice _pickHisyo1ResultVoice() {
    final appsOk = _isThreeAppsAchieved;
    final timeOk = !_isOverTotal;
    final List<Hisyo1Voice> pool;
    if (appsOk && timeOk) {
      pool = hisyo1HighPraiseVoices;
    } else if (appsOk || timeOk) {
      pool = hisyo1PraiseVoices;
    } else {
      pool = hisyo1ScoldVoices;
    }
    final candidates =
        pool.length > 1
            ? pool.where((v) => v != _lastPickedResultVoice).toList()
            : pool;
    final chosen = candidates[math.Random().nextInt(candidates.length)];
    _lastPickedResultVoice = chosen;
    return chosen;
  }

  Future<void> _playHisyo1ResultVoice(Hisyo1Voice voice) async {
    try {
      await const MethodChannel('com.example.usage_stats').invokeMethod(
        'nativePlayEffect',
        {'asset': voice.asset, 'volume': 1.0, 'gainMb': 1500},
      );
    } catch (e) {
      debugPrint('play hisyo1 result voice error: $e');
    }
  }

  Future<void> _saveHisyo1BonusVoiceType() async {
    final appsOk = _isThreeAppsAchieved;
    final timeOk = !_isOverTotal;
    final type =
        (appsOk && timeOk)
            ? 'high_praise'
            : (appsOk || timeOk)
            ? 'praise'
            : '';
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('hisyo1_result_voice_type', type);
    } catch (_) {}
  }

  Future<void> _playStepFourPraiseVoice() async {
    final lower = _characterId.toLowerCase();
    String? asset;

    if (_characterId.contains('天野') ||
        _characterId.contains('ゆら') ||
        (lower.contains('amno') && lower.contains('yura'))) {
      asset = 'audio/amno yura/amno褒める.wav';
    } else if (_characterId.contains('飛燕') || lower.contains('hien')) {
      asset = hienPraiseVoiceAsset;
    } else {
      asset = 'audio/推しかり！起動ボイス.wav';
    }

    try {
      await const MethodChannel(
        'com.example.usage_stats',
      ).invokeMethod('nativePlayEffect', {'asset': asset, 'volume': 1.0});
    } catch (e) {
      debugPrint('play step four praise voice error: $e');
    }
  }

  void _moveToStep(int step) {
    if (step == 3) {
      // キャラ褒めステップはアニメーションなしで即時切替
      setState(() {
        _currentStep = step;
      });
      return;
    }
    setState(() {
      _stepContentVisible = false;
      _currentStep = step;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() {
        _stepContentVisible = true;
      });
    });
  }

  void _nextStep() {
    if (_currentStep == 2) {
      if (_isHisyo1) {
        final voice = _pickHisyo1ResultVoice();
        _hisyo1ResultVoice = voice;
        _moveToStep(3);
        if (!_didPlayStepFourVoice) {
          _didPlayStepFourVoice = true;
          unawaited(_playHisyo1ResultVoice(voice));
          unawaited(_saveHisyo1BonusVoiceType());
        }
        return;
      }
      if (_isOverTotal) {
        // 未達成: 褒め画面をスキップして好感度パネルへ
        _moveToStep(4);
        return;
      }
      _moveToStep(3);
      if (!_didPlayStepFourVoice) {
        _didPlayStepFourVoice = true;
        unawaited(_playStepFourPraiseVoice());
      }
      return;
    }

    if (_currentStep == 3) {
      _moveToStep(4);
      return;
    }

    if (_currentStep == 4) {
      _moveToStep(5);
      return;
    }

    if (_currentStep >= 5) {
      Navigator.of(context).pop();
      return;
    }

    _moveToStep(_currentStep + 1);
  }

  Widget _buildAppLimitTile(DailyUsageEntry entry, int index) {
    final usageMs = entry.usageMs;
    final limitMs = entry.limitMinutes * 60000;
    final progress = limitMs == 0 ? 0.0 : (usageMs / limitMs).clamp(0.0, 1.25);
    final isOver = usageMs > limitMs;

    return Container(
      margin: EdgeInsets.only(top: index == 0 ? 0 : 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: (isOver ? const Color(0xFFEF4444) : const Color(0xFF22C55E))
              .withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  entry.meta.name,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ),
              Text(
                '${_formatDuration(usageMs)} / ${_formatDuration(limitMs)}',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF334155),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: Container(
              height: 10,
              color: const Color(0xFFE2E8F0),
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: progress),
                duration: Duration(milliseconds: 380 + index * 120),
                curve: Curves.easeOutCubic,
                builder: (context, value, child) {
                  return Align(
                    alignment: Alignment.centerLeft,
                    child: FractionallySizedBox(
                      widthFactor: value.clamp(0.0, 1.0),
                      child: Container(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors:
                                isOver
                                    ? const [
                                      Color(0xFFF97316),
                                      Color(0xFFEF4444),
                                    ]
                                    : const [
                                      Color(0xFF22C55E),
                                      Color(0xFF16A34A),
                                    ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStepOneOrTwoPanel({
    required String title,
    required List<DailyUsageEntry> entries,
    required String subtitle,
  }) {
    final listed = entries.take(4).toList();
    final extra = entries.length - listed.length;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            color: Color(0xFF111827),
          ),
        ),
        const SizedBox(height: 10),
        if (listed.isEmpty)
          const Text(
            'なし',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: Color(0xFF334155),
            ),
          )
        else
          ...listed.asMap().entries.map(
            (e) => _buildAppLimitTile(e.value, e.key),
          ),
        if (extra > 0)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              '他 $extra 件',
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: Color(0xFF475569),
              ),
            ),
          ),
        const SizedBox(height: 12),
        Text(
          subtitle,
          style: const TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: Color(0xFF1F2937),
            height: 1.3,
          ),
        ),
      ],
    );
  }

  Widget _buildStepThreePanel({
    required DailyUsageEntry totalEntry,
    required bool isOverTotal,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '①今日のスマホ使用時間',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            color: Color(0xFF111827),
          ),
        ),
        const SizedBox(height: 10),
        _buildAppLimitTile(totalEntry, 0),
        const SizedBox(height: 10),
        _buildWeeklyLineChart(),
        const SizedBox(height: 12),
        //リザルト画面①の下部の判定文
        Text(
          isOverTotal
              ? '判定: 制限を超えた。明日はこの線を下げていこう。'
              : '判定: 制限を超えていない。いいペースで継続しよう。',
          style: const TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: Color(0xFF1F2937),
            height: 1.3,
          ),
        ),
      ],
    );
  }

  Widget _buildStepPanel() {
    if (_currentStep == 0) {
      final totalEntry = DailyUsageEntry(
        meta: const DailyAppMeta(
          id: 'total_screen',
          name: 'スマホ全体',
          icon: Icons.phone_android,
          defaultLimitMinutes: 0,
        ),
        usageMs: _totalUsageMs,
        limitMinutes: _totalLimitMs ~/ 60000,
      );
      return _buildStepThreePanel(
        totalEntry: totalEntry,
        isOverTotal: _isOverTotal,
      );
    }
    if (_currentStep == 1) {
      return _buildStepOneOrTwoPanel(
        title: '②約束を守れなかったアプリ',
        entries: _overEntries,
        subtitle:
            _overEntries.isEmpty
                ? '今日は未達成のアプリなし！この調子！'
                : 'ここを減らせば、明日はもっと良くなるよ。',
      );
    }
    if (_currentStep == 2) {
      return _buildStepOneOrTwoPanel(
        title: '③約束を守れたアプリ',
        entries: _keptEntries,
        subtitle:
            _keptEntries.isEmpty
                ? '守れたアプリはなかったけど、明日は取り返そう。'
                : '守れたアプリはしっかり継続しよう。',
      );
    }
    if (_currentStep == 3) {
      // キャラ褒めステップ: ③のアプリ一覧をそのまま表示（字幕は上のOverlayで表示）
      return _buildStepOneOrTwoPanel(
        title: '③約束を守れたアプリ',
        entries: _keptEntries,
        subtitle:
            _keptEntries.isEmpty
                ? '守れたアプリはなかったけど、明日は取り返そう。'
                : '守れたアプリはしっかり継続しよう。',
      );
    }
    if (_currentStep == 4) {
      return _buildAffectionDeltaPanel();
    }
    if (_currentStep == 5) {
      return _buildStepFivePanel();
    }
    return const SizedBox.shrink();
  }

  // 新仕様: A)+7 B)連続ボーナス C)上位3アプリ+1
  ({
    int base,
    int additional,
    int appBonus,
    int projectedStreak,
    List<DailyUsageEntry> top3,
  })
  _computeAffectionBreakdown() {
    final totalKept = !_isOverTotal;
    final projectedStreak = totalKept ? (_streakCount + 1).clamp(0, 7) : 0;
    final base = totalKept ? 7 : 0;
    final additional =
        projectedStreak > 1 ? (projectedStreak - 1).clamp(0, 6) : 0;

    final allEntries = [..._keptEntries, ..._overEntries];
    final withLimits =
        allEntries.where((e) => e.limitMinutes > 0).toList()
          ..sort((a, b) => b.usageMs.compareTo(a.usageMs));
    final top3 = withLimits.take(3).toList();
    final appBonus =
        top3.where((e) => e.usageMs <= e.limitMinutes * 60000).length;

    return (
      base: base,
      additional: additional,
      appBonus: appBonus,
      projectedStreak: projectedStreak,
      top3: top3,
    );
  }

  Widget _buildAffectionRow({
    required IconData icon,
    required Color color,
    required String label,
    required String deltaText,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: Color(0xFF374151),
              ),
            ),
          ),
          Text(
            deltaText,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAffectionDeltaPanel() {
    final b = _computeAffectionBreakdown();
    final totalKept = !_isOverTotal;
    final delta = (b.base + b.additional + b.appBonus).clamp(0, 16);
    final sign = delta >= 0 ? '+' : '';
    final deltaColor =
        delta > 0 ? const Color(0xFF22C55E) : const Color(0xFF94A3B8);
    final hasAppLimits = [
      ..._keptEntries,
      ..._overEntries,
    ].any((e) => e.limitMinutes > 0);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '④今日の好感度変動',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            color: Color(0xFF111827),
          ),
        ),
        const SizedBox(height: 12),
        Center(
          child: Text(
            '$sign$delta',
            style: TextStyle(
              fontSize: 72,
              fontWeight: FontWeight.w900,
              color: deltaColor,
              height: 1,
            ),
          ),
        ),
        const SizedBox(height: 16),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            children: [
              // A) スマホ全体制限
              _buildAffectionRow(
                icon: Icons.smartphone,
                color:
                    totalKept
                        ? const Color(0xFF22C55E)
                        : const Color(0xFF94A3B8),
                label: totalKept ? 'スマホ全体制限達成' : 'スマホ全体制限未達成',
                deltaText: totalKept ? '+7' : '+0',
              ),
              // B) 連続達成ボーナス（達成した日のみ表示）
              if (totalKept)
                _buildAffectionRow(
                  icon: Icons.local_fire_department,
                  color:
                      b.additional > 0
                          ? const Color(0xFFF97316)
                          : const Color(0xFF94A3B8),
                  label: '連続達成ボーナス（${b.projectedStreak}日目）',
                  deltaText: '+${b.additional}',
                ),
              // C) 上位3アプリ（個別制限設定時のみ表示）
              if (hasAppLimits)
                _buildAffectionRow(
                  icon: Icons.apps,
                  color:
                      b.appBonus > 0
                          ? const Color(0xFF22C55E)
                          : const Color(0xFF94A3B8),
                  label: '上位アプリ達成 × ${b.appBonus} / ${b.top3.length}',
                  deltaText: '+${b.appBonus}',
                ),
              const Divider(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  const Text(
                    '合計',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF374151),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    '$sign$delta',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                      color: deltaColor,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Text(
          delta > 0 ? '継続することで好感度はもっと上がるよ！' : '明日は制限を守って好感度を取り戻そう。',
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: Color(0xFF1F2937),
            height: 1.4,
          ),
        ),
      ],
    );
  }

  String _buildStep3SubtitleText() {
    if (_isHisyo1 && _hisyo1ResultVoice != null)
      return _hisyo1ResultVoice!.subtitle;
    return _keptEntries.isNotEmpty
        ? '偉いね！\n今日もちゃんと頑張れたね。'
        : 'どうか私の期待を裏切らないでくれますか？';
  }

  Widget _buildStepFivePanel() {
    final b = _computeAffectionBreakdown();
    final delta = (b.base + b.additional + b.appBonus).clamp(0, 16);
    final toValue =
        _affectionValue.clamp(kAffectionMin, kAffectionMax).toDouble();
    const fromValue = 0.0;
    final sign = delta >= 0 ? '+' : '';
    final deltaColor =
        delta > 0 ? const Color(0xFF22C55E) : const Color(0xFF94A3B8);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        const Text(
          '⑤好感度',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            color: Color(0xFF111827),
          ),
        ),
        const SizedBox(height: 24),
        TweenAnimationBuilder<double>(
          tween: Tween(begin: fromValue, end: toValue),
          duration: const Duration(milliseconds: 1600),
          curve: Curves.easeOutCubic,
          builder: (context, animValue, _) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  animValue.round().toString(),
                  style: const TextStyle(
                    fontSize: 64,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFF0F172A),
                    height: 1,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  '/ 100',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF64748B),
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  height: 38,
                  child: CustomPaint(
                    painter: _AffectionGaugePainter(value: animValue),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: const [
                    Text(
                      '0',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF94A3B8),
                      ),
                    ),
                    Text(
                      '50',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF94A3B8),
                      ),
                    ),
                    Text(
                      '100',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF94A3B8),
                      ),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 20),
        Text(
          '$sign$delta',
          style: TextStyle(
            fontSize: 36,
            fontWeight: FontWeight.w900,
            color: deltaColor,
            height: 1,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          delta > 0 ? '継続で好感度はさらに上がる！' : '明日は制限を守って取り戻そう。',
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: Color(0xFF374151),
          ),
          textAlign: TextAlign.center,
        ),
      ],
    );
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
    if (id == '秘書１') {
      return 'assets/characters/秘書１/立ち絵/「推しかり」内立ち絵清書1(原寸)_20260510.png';
    }
    if (id.contains('秘書') ||
        lower.contains('hisyo') ||
        lower.contains('hisho')) {
      return 'assets/images/characters/hisyo.png';
    }
    if (id.contains('飛燕') || lower.contains('飛燕') || lower.contains('hien')) {
      return 'assets/images/characters/hien.png';
    }
    if (lower.contains('星響') || lower.contains('hibiki')) {
      return 'assets/images/characters/hibiki.png';
    }
    if (id.contains('天野') ||
        id.contains('ゆら') ||
        (lower.contains('amno') && lower.contains('yura'))) {
      return 'assets/images/characters/amno yura/amno yur No3.png';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final isLastStep = _currentStep >= 5;

    return Scaffold(
      appBar: AppBar(title: const Text('今日のリザルト')),
      body:
          _loading
              ? const Center(child: CircularProgressIndicator())
              : GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _nextStep,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: Image.asset(
                        'assets/images/background/osikari_haikei_Lv1.png',
                        fit: BoxFit.cover,
                      ),
                    ),
                    SafeArea(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final h = constraints.maxHeight;
                          final w = constraints.maxWidth;
                          // キャラ: 全幅・全高（下マージン分を除く）
                          final charAreaW = w;
                          final charAreaH = h - 48;
                          const charLeft = 0.0;
                          // グラフステップは画面中央に表示、それ以外は下寄せ
                          final panelTop =
                              (_currentStep == 0 ||
                                      _currentStep == 4 ||
                                      _currentStep == 5)
                                  ? h * 0.08
                                  : h * 0.62;

                          return Stack(
                            children: [
                              // キャラクター（中央・下寄せ・常時表示）
                              if (_characterAsset != null)
                                Positioned(
                                  bottom: 48,
                                  left: charLeft,
                                  width: charAreaW,
                                  height: charAreaH,
                                  child: Image.asset(
                                    _characterAsset!,
                                    fit: BoxFit.contain,
                                    alignment: Alignment.bottomCenter,
                                    errorBuilder:
                                        (_, __, ___) => const SizedBox.shrink(),
                                  ),
                                ),

                              // UIパネル
                              Positioned(
                                top: panelTop,
                                left: 12,
                                right: 12,
                                bottom: 48,
                                child: SingleChildScrollView(
                                  child: Builder(
                                    builder: (context) {
                                      final isCentered =
                                          _currentStep == 0 ||
                                          _currentStep == 4 ||
                                          _currentStep == 5;
                                      final availH = h - panelTop - 48;
                                      final panel = AnimatedSwitcher(
                                        duration: const Duration(
                                          milliseconds: 260,
                                        ),
                                        switchInCurve: Curves.easeOutCubic,
                                        switchOutCurve: Curves.easeInCubic,
                                        transitionBuilder: (child, animation) {
                                          return FadeTransition(
                                            opacity: animation,
                                            child: SlideTransition(
                                              position: Tween<Offset>(
                                                begin: const Offset(0, 0.06),
                                                end: Offset.zero,
                                              ).animate(animation),
                                              child: child,
                                            ),
                                          );
                                        },
                                        child: Container(
                                          key:
                                              (_currentStep == 2 ||
                                                      _currentStep == 3)
                                                  ? const ValueKey('kept_apps')
                                                  : ValueKey(_currentStep),
                                          width: double.infinity,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 18,
                                            vertical: 12,
                                          ),
                                          decoration: BoxDecoration(
                                            color: Colors.white.withValues(
                                              alpha: 0.72,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              14,
                                            ),
                                            border: Border.all(
                                              color: const Color(
                                                0xFF9CA3AF,
                                              ).withValues(alpha: 0.65),
                                              width: 1,
                                            ),
                                          ),
                                          child: AnimatedOpacity(
                                            opacity:
                                                _stepContentVisible ? 1 : 0,
                                            duration:
                                                _currentStep == 3
                                                    ? Duration.zero
                                                    : const Duration(
                                                      milliseconds: 240,
                                                    ),
                                            curve: Curves.easeOutCubic,
                                            child: AnimatedSlide(
                                              offset:
                                                  _stepContentVisible
                                                      ? Offset.zero
                                                      : const Offset(0, 0.08),
                                              duration:
                                                  _currentStep == 3
                                                      ? Duration.zero
                                                      : const Duration(
                                                        milliseconds: 240,
                                                      ),
                                              curve: Curves.easeOutCubic,
                                              child: _buildStepPanel(),
                                            ),
                                          ),
                                        ),
                                      );
                                      if (isCentered) {
                                        return ConstrainedBox(
                                          constraints: BoxConstraints(
                                            minHeight: availH,
                                          ),
                                          child: Align(
                                            alignment: Alignment.center,
                                            child: panel,
                                          ),
                                        );
                                      }
                                      return panel;
                                    },
                                  ),
                                ),
                              ),

                              // キャラ褒め字幕（step3: ③UIの上に表示）
                              if (_currentStep == 3)
                                Positioned(
                                  bottom: h - panelTop + 8,
                                  left: 12,
                                  right: 12,
                                  child: AnimatedOpacity(
                                    opacity: _stepContentVisible ? 1.0 : 0.0,
                                    duration: const Duration(milliseconds: 300),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 10,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.black.withValues(
                                          alpha: 0.55,
                                        ),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: _TypewriterText(
                                        text: _buildStep3SubtitleText(),
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 20,
                                          fontWeight: FontWeight.w700,
                                          height: 1.4,
                                          shadows: [
                                            Shadow(
                                              color: Colors.black54,
                                              blurRadius: 3,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),

                              // タップヒント（下部中央）
                              Positioned(
                                bottom: 16,
                                left: 0,
                                right: 0,
                                child: Center(
                                  child: Text(
                                    isLastStep ? 'タップで閉じる' : 'タップで次へ',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      shadows: [
                                        Shadow(
                                          color: Colors.black87,
                                          blurRadius: 4,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
    );
  }

  List<int> _padWeeklyData(List<int> data) {
    if (data.length >= 7) return data.sublist(data.length - 7);
    return [...List<int>.filled(7 - data.length, 0), ...data];
  }

  //一週間の使用時間グラフの描写
  Widget _buildWeeklyLineChart() {
    //週ごとの使用時間（ミリ秒）を保持するリスト
    final values = _padWeeklyData(_weeklyUsageMs);
    final limitValues = _padWeeklyData(_weeklyLimitMs);
    final maxValue = values.fold<int>(0, (p, e) => e > p ? e : p);

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.82),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: const Color(0xFF94A3B8).withValues(alpha: 0.38),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '1週間の使用時間グラフ',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: Color(0xFF1E293B),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 220,
            width: double.infinity,
            child: CustomPaint(
              painter: _WeeklyLineChartPainter(
                values: values,
                limitValues: limitValues,
                lineColor: const Color(0xFF2563EB),
              ),
            ),
          ),
          const SizedBox(height: 8),
          const Row(
            children: [
              _ChartLegendDot(color: Color(0xFF2563EB), label: '使用時間'),
              SizedBox(width: 12),
              _ChartLegendDot(color: Color(0xFFEF4444), label: '使用時間制限'),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: List.generate(7, (index) {
              final label = index == 6 ? '今日' : '${6 - index}日前';
              return Expanded(
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF64748B),
                  ),
                ),
              );
            }),
          ),
          const SizedBox(height: 4),
          Text(
            '最大: ${_formatDuration(maxValue)}',
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: Color(0xFF475569),
            ),
          ),
        ],
      ),
    );
  }
}

class _WeeklyLineChartPainter extends CustomPainter {
  final List<int> values;
  final List<int> limitValues;
  final Color lineColor;

  const _WeeklyLineChartPainter({
    required this.values,
    required this.limitValues,
    required this.lineColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty) return;

    const left = 46.0;
    const top = 8.0;
    final right = size.width - 8;
    final bottom = size.height - 26;
    final width = (right - left).clamp(1.0, double.infinity);
    final height = (bottom - top).clamp(1.0, double.infinity);

    final textPainter = TextPainter(textDirection: TextDirection.ltr);
    const textStyle = TextStyle(
      color: Color(0xFF64748B),
      fontSize: 13,
      fontWeight: FontWeight.w600,
    );

    final usageMax = values.fold<int>(0, (p, e) => e > p ? e : p);
    final limitMax = limitValues.fold<int>(0, (p, e) => e > p ? e : p);
    final maxValue = math.max(usageMax, limitMax);
    final scaleMax = math.max(1, maxValue);
    final maxHours = (scaleMax / 3600000).ceil();
    final displayMaxHours = ((maxHours + 4) ~/ 5) * 5;

    final gridPaint =
        Paint()
          ..color = const Color(0xFFE2E8F0)
          ..strokeWidth = 0.8;
    for (int hours = 0; hours <= displayMaxHours; hours++) {
      final ratio = hours / displayMaxHours;
      final y = bottom - (height * ratio);
      canvas.drawLine(Offset(left, y), Offset(right, y), gridPaint);
      textPainter.text = TextSpan(text: '${hours}h', style: textStyle);
      textPainter.layout();
      textPainter.paint(
        canvas,
        Offset(left - textPainter.width - 6, y - textPainter.height / 2),
      );
    }

    final days = ['月', '火', '水', '木', '金', '土', '日'];
    final now = DateTime.now();
    final boundary = DateTime(now.year, now.month, now.day);
    final logicalToday =
        now.isBefore(boundary) ? now.subtract(const Duration(days: 1)) : now;

    List<Offset> buildPoints(List<int> source) {
      final points = <Offset>[];
      for (int i = 0; i < source.length; i++) {
        final ratio = source.length == 1 ? 0.0 : i / (source.length - 1);
        final x = left + width * ratio;
        final normalized = (source[i] / (displayMaxHours * 3600000)).clamp(
          0.0,
          1.0,
        );
        points.add(Offset(x, bottom - (height * normalized)));
      }
      return points;
    }

    final points = buildPoints(values);
    final limitPoints = buildPoints(limitValues);

    final limitPath =
        Path()..moveTo(limitPoints.first.dx, limitPoints.first.dy);
    for (int i = 1; i < limitPoints.length; i++) {
      limitPath.lineTo(limitPoints[i].dx, limitPoints[i].dy);
    }
    canvas.drawPath(
      limitPath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..color = const Color(0xFFEF4444)
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    if (points.length >= 2) {
      final fillPath = Path()..moveTo(points.first.dx, bottom);
      for (final p in points) {
        fillPath.lineTo(p.dx, p.dy);
      }
      fillPath
        ..lineTo(points.last.dx, bottom)
        ..close();
      canvas.drawPath(
        fillPath,
        Paint()
          ..style = PaintingStyle.fill
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              lineColor.withValues(alpha: 0.22),
              lineColor.withValues(alpha: 0.02),
            ],
          ).createShader(Rect.fromLTRB(left, top, right, bottom)),
      );
    }

    final linePath = Path()..moveTo(points.first.dx, points.first.dy);
    for (int i = 1; i < points.length; i++) {
      linePath.lineTo(points[i].dx, points[i].dy);
    }
    canvas.drawPath(
      linePath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..color = lineColor
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    final dotPaint = Paint()..color = lineColor;
    final dotInnerPaint = Paint()..color = Colors.white;
    for (final p in points) {
      canvas.drawCircle(p, 3.6, dotPaint);
      canvas.drawCircle(p, 1.7, dotInnerPaint);
    }

    const dayTextStyle = TextStyle(
      color: Color(0xFF64748B),
      fontSize: 13,
      fontWeight: FontWeight.w600,
    );
    for (int i = 0; i < points.length; i++) {
      final dayIndex =
          (logicalToday.weekday - 1 - (values.length - 1 - i) + 7) % 7;
      final tp = TextPainter(
        text: TextSpan(text: days[dayIndex], style: dayTextStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(points[i].dx - tp.width / 2, bottom + 6));
    }
  }

  @override
  bool shouldRepaint(covariant _WeeklyLineChartPainter old) {
    if (old.lineColor != lineColor) return true;
    if (old.values.length != values.length) return true;
    for (int i = 0; i < values.length; i++) {
      if (old.values[i] != values[i]) return true;
    }
    if (old.limitValues.length != limitValues.length) return true;
    for (int i = 0; i < limitValues.length; i++) {
      if (old.limitValues[i] != limitValues[i]) return true;
    }
    return false;
  }
}

class _AffectionGaugePainter extends CustomPainter {
  final double value; // 0–100

  const _AffectionGaugePainter({required this.value});

  @override
  void paint(Canvas canvas, Size size) {
    const radius = Radius.circular(999);

    // 背景トラック
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0, 0, size.width, size.height),
        radius,
      ),
      Paint()..color = const Color(0xFFE2E8F0),
    );

    // 前景バー（グラデーション、横方向に伸びる）
    final filled = (value / 100).clamp(0.0, 1.0);
    if (filled > 0) {
      final fillWidth = size.width * filled;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(0, 0, fillWidth, size.height),
          radius,
        ),
        Paint()
          ..shader = const LinearGradient(
            colors: [Color(0xFFE7A5FF), Color(0xFFA78BFA)],
          ).createShader(Rect.fromLTWH(0, 0, size.width, size.height)),
      );
    }

    // 目盛り線（25, 50, 75）
    final tickPaint =
        Paint()
          ..color = Colors.white.withValues(alpha: 0.6)
          ..strokeWidth = 2;
    for (final pct in [0.25, 0.50, 0.75]) {
      final x = size.width * pct;
      canvas.drawLine(Offset(x, 4), Offset(x, size.height - 4), tickPaint);
    }
  }

  @override
  bool shouldRepaint(_AffectionGaugePainter old) => old.value != value;
}

class _ChartLegendDot extends StatelessWidget {
  final Color color;
  final String label;

  const _ChartLegendDot({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: Color(0xFF475569),
          ),
        ),
      ],
    );
  }
}

class _TypewriterText extends StatefulWidget {
  final String text;
  final TextStyle style;
  final Duration charDuration;

  const _TypewriterText({
    required this.text,
    required this.style,
    this.charDuration = const Duration(milliseconds: 50),
  });

  @override
  State<_TypewriterText> createState() => _TypewriterTextState();
}

class _TypewriterTextState extends State<_TypewriterText> {
  int _visibleChars = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _startAnimation();
  }

  @override
  void didUpdateWidget(_TypewriterText old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) {
      _timer?.cancel();
      _visibleChars = 0;
      _startAnimation();
    }
  }

  void _startAnimation() {
    _timer = Timer.periodic(widget.charDuration, (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() {
        if (_visibleChars < widget.text.length) {
          _visibleChars++;
        } else {
          timer.cancel();
        }
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Text(widget.text.substring(0, _visibleChars), style: widget.style);
  }
}
