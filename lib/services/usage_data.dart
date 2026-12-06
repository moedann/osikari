part of '../main.dart';

const Set<String> kDefaultAppPackages = {
  'com.google.android.youtube',
  'com.instagram.android',
  'com.twitter.android',
  'com.ss.android.ugc.tiktok',
  'com.zhiliaoapp.musically',
  'com.bytedance.android.tiktok',
  'com.ss.android.tiktok',
  'com.ss.android.ugc.trill',
};

// 監視対象のデフォルトアプリ一覧（YouTube / Instagram / Twitter / TikTok）。
// カスタムアプリはこれに追加して使用する。
const List<DailyAppMeta> _kDailyApps = [
  DailyAppMeta(
    id: 'youtube',
    name: 'YouTube',
    icon: Icons.play_circle_fill,
    defaultLimitMinutes: 180,
  ),
  DailyAppMeta(
    id: 'instagram',
    name: 'Instagram',
    icon: Icons.camera_alt,
    defaultLimitMinutes: 60,
  ),
  DailyAppMeta(
    id: 'twitter',
    name: 'Twitter',
    icon: Icons.chat_bubble_outline,
    defaultLimitMinutes: 60,
  ),
  DailyAppMeta(
    id: 'tiktok',
    name: 'TikTok',
    icon: Icons.music_note,
    defaultLimitMinutes: 60,
  ),
];

// ネイティブ（Android）から最新の使用時間スナップショットを取得する。
// キー: appKey（"youtube" 等）、値: 使用時間（ミリ秒）のマップを返す。
Future<Map<String, int>> _fetchUsageSnapshot() async {
  final raw = <String, int>{};
  try {
    final dynamic map = await platform.invokeMethod(
      'getLastRecordedUsageTimes',
    );
    if (map is Map) {
      raw.addEntries(
        map.entries.map(
          (e) => MapEntry(
            e.key.toString(),
            (e.value is int)
                ? e.value as int
                : int.tryParse(e.value.toString()) ?? 0,
          ),
        ),
      );
      return await _applyUsageResetAdjustment(raw);
    }
    final dynamic val = await platform.invokeMethod('getLastRecordedUsageTime');
    if (val is int) {
      raw['youtube'] = val;
      return await _applyUsageResetAdjustment(raw);
    }
  } catch (e) {
    debugPrint('fetchUsageSnapshot error: $e');
  }
  return {};
}

// 今日の全アプリ使用時間の合計をネイティブから取得する。
// なお、loadTodayTotalUsageMillisはresult_story_pageの188行目で使用される。
Future<int> loadTodayTotalUsageMillis() async {
  try {
    //androidへgetTodayTotalUsageTime メソッド呼び出しを投げる
    final dynamic value = await platform.invokeMethod('getTodayTotalUsageTime');
    final int parsed =
        // 使用時間（ミリ秒）をパース
        value is int
            ? value
            : value is double
            ? value.toInt()
            : int.tryParse(value?.toString() ?? '') ?? 0;
    debugPrint(
      'loadTodayTotalUsageMillis: raw=$value (${value.runtimeType}) parsed=$parsed',
    );
    return parsed;
  } catch (e) {
    debugPrint('loadTodayTotalUsageMillis error: $e');
    return 0;
  }
}

// 今日の全アプリ使用時間の内訳（アプリ別ランキング形式）をネイティブから取得する。
// WeeklyStatsPage のグラフ表示などに使用する。
Future<List<Map<String, dynamic>>> loadTodayTotalUsageBreakdown() async {
  try {
    final dynamic value = await platform.invokeMethod(
      'getTodayTotalUsageBreakdown',
    );
    if (value is! List) return const [];
    return value
        .whereType<Map>()
        .map(
          (item) => item.map<String, dynamic>(
            (key, itemValue) => MapEntry(key.toString(), itemValue),
          ),
        )
        .toList();
  } catch (e) {
    debugPrint('loadTodayTotalUsageBreakdown error: $e');
    return const [];
  }
}

// 使用時間スナップショットを取得する（外部から呼び出す際の公開 API）。
Future<Map<String, int>> loadAdjustedUsageSnapshot() async {
  return _fetchUsageSnapshot();
}

// JSON 文字列を {appKey: usageMs} のマップにデコードする。
// デコード失敗時は空マップを返す（クラッシュしない）。
Map<String, int> _decodeUsageMap(String? rawJson) {
  if (rawJson == null || rawJson.isEmpty) return {};
  try {
    final dynamic decoded = json.decode(rawJson);
    if (decoded is! Map) return {};
    return decoded.map<String, int>((k, v) {
      final parsed =
          (v is int) ? v : (v is double ? v.toInt() : int.tryParse('$v') ?? 0);
      return MapEntry(k.toString(), parsed);
    });
  } catch (_) {
    return {};
  }
}

// 2つの使用時間マップをマージする（同キーの値を加算）。
// リセット調整でキャリー（前日分）を合算する際に使用する。
Map<String, int> _mergeUsageMaps(
  Map<String, int> base,
  Map<String, int> carry,
) {
  final merged = <String, int>{...base};
  for (final entry in carry.entries) {
    merged[entry.key] = (merged[entry.key] ?? 0) + entry.value;
  }
  return merged;
}

// 論理日リセット時刻をまたいだ場合の使用時間を調整する。
// Android の UsageStats は0時リセットだが、アプリは任意のリセット時刻を持つため、
// 深夜リセット後〜論理リセット時刻の間は前日分を加算（キャリー）する必要がある。
Future<Map<String, int>> _applyUsageResetAdjustment(
  Map<String, int> raw,
) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now();
    final nativeDate = _formatDateKey(now);
    final yesterdayDate = _formatDateKey(now.subtract(const Duration(days: 1)));
    final resetMinutes = await loadDayResetMinutes();

    final lastNativeDate = prefs.getString(kUsageAdjustLastNativeDateKey);
    final lastRaw = _decodeUsageMap(
      prefs.getString(kUsageAdjustLastRawSnapshotKey),
    );
    String? carryNativeDate = prefs.getString(kUsageAdjustCarryNativeDateKey);
    Map<String, int> carryMap = _decodeUsageMap(
      prefs.getString(kUsageAdjustCarrySnapshotKey),
    );

    final nowMinutes = now.hour * 60 + now.minute;
    final bool beforeReset = nowMinutes < resetMinutes;

    // ネイティブ側が既に「計測リセット時刻」を境界に集計している場合、深夜で raw がリセットされない。
    // その場合に carry 合算を行うと二重加算になるため、raw が直前スナップショットより減っている痕跡がある時だけ合算する。
    bool didResetAtMidnight = false;
    try {
      for (final e in raw.entries) {
        final prev = lastRaw[e.key];
        if (prev != null && prev > 0 && e.value < prev) {
          didResetAtMidnight = true;
          break;
        }
      }
    } catch (_) {
      didResetAtMidnight = false;
    }

    if (beforeReset) {
      if (!didResetAtMidnight) {
        // raw が深夜でリセットされていない → 調整不要
        if (carryNativeDate != null || carryMap.isNotEmpty) {
          await prefs.remove(kUsageAdjustCarryNativeDateKey);
          await prefs.remove(kUsageAdjustCarrySnapshotKey);
        }
        await prefs.setString(kUsageAdjustLastNativeDateKey, nativeDate);
        await prefs.setString(kUsageAdjustLastRawSnapshotKey, json.encode(raw));
        return raw;
      }

      final bool needsNewCarry = carryNativeDate != nativeDate;
      final bool crossedMidnightFromYesterday =
          lastNativeDate == yesterdayDate && nativeDate != yesterdayDate;

      if (needsNewCarry && crossedMidnightFromYesterday && lastRaw.isNotEmpty) {
        carryMap = lastRaw;
        carryNativeDate = nativeDate;
        await prefs.setString(kUsageAdjustCarryNativeDateKey, carryNativeDate);
        await prefs.setString(
          kUsageAdjustCarrySnapshotKey,
          json.encode(carryMap),
        );
      }

      final adjusted = _mergeUsageMaps(raw, carryMap);
      await prefs.setString(kUsageAdjustLastNativeDateKey, nativeDate);
      await prefs.setString(kUsageAdjustLastRawSnapshotKey, json.encode(raw));
      return adjusted;
    }

    if (carryNativeDate != null || carryMap.isNotEmpty) {
      await prefs.remove(kUsageAdjustCarryNativeDateKey);
      await prefs.remove(kUsageAdjustCarrySnapshotKey);
    }

    await prefs.setString(kUsageAdjustLastNativeDateKey, nativeDate);
    await prefs.setString(kUsageAdjustLastRawSnapshotKey, json.encode(raw));
    return raw;
  } catch (e) {
    debugPrint('_applyUsageResetAdjustment error: $e');
    return raw;
  }
}

// SharedPreferences の "custom_apps" リストからカスタムアプリのメタ情報を読み込む。
// 各エントリは JSON 文字列形式で保存されている。
Future<List<DailyAppMeta>> _loadCustomApps(SharedPreferences prefs) async {
  final list = prefs.getStringList('custom_apps') ?? [];
  final result = <DailyAppMeta>[];
  for (final s in list) {
    try {
      final map = json.decode(s) as Map<String, dynamic>;
      // ID はパッケージ名を想定。古い保存形式でも id を使用。
      final String id = (map['id'] ?? map['package'] ?? '').toString();
      final String name = (map['name'] ?? id).toString();
      result.add(
        DailyAppMeta(
          id: id,
          name: name,
          icon: Icons.apps,
          defaultLimitMinutes: (map['limit'] as int?) ?? 60,
        ),
      );
    } catch (e) {
      debugPrint('loadCustomApps decode error: $e');
    }
  }
  return result;
}

// アクティブなサイクルアプリが custom_apps に未登録なら追加する（起動時マイグレーション）
Future<void> _migrateCycleAppsToCustomApps() async {
  try {
    final cycleConfig = await loadCycleConfig();
    if (cycleConfig == null || cycleConfig.isExpired) return;
    final prefs = await SharedPreferences.getInstance();
    final existing = prefs.getStringList('custom_apps') ?? [];

    // デフォルトアプリと重複して追加されたエントリを除去
    final cleaned =
        existing.where((s) {
          try {
            final map = json.decode(s) as Map<String, dynamic>;
            final id = (map['id'] ?? '').toString();
            return !kDefaultAppPackages.contains(id);
          } catch (_) {
            return true;
          }
        }).toList();

    final existingIds = <String>{};
    for (final s in cleaned) {
      try {
        final map = json.decode(s) as Map<String, dynamic>;
        existingIds.add((map['id'] ?? map['package'] ?? '').toString());
      } catch (_) {}
    }
    final updated = List<String>.from(cleaned);
    bool changed = cleaned.length != existing.length;
    for (final app in cycleConfig.apps) {
      if (kDefaultAppPackages.contains(app.packageName)) continue;
      if (existingIds.contains(app.packageName)) continue;
      updated.add(
        json.encode({
          'id': app.packageName,
          'name': app.label,
          'limit': app.limitMinutes,
          'package': app.packageName,
        }),
      );
      await prefs.setInt('limit_${app.packageName}', app.limitMinutes);
      changed = true;
    }
    if (changed) {
      await prefs.setStringList('custom_apps', updated);
      debugPrint(
        'migrateCycleApps: custom_apps updated (${updated.length} items)',
      );
    }
  } catch (e) {
    debugPrint('migrateCycleAppsToCustomApps error: $e');
  }
}

// ネイティブ側へカスタムアプリ一覧を同期（setCustomApps 実装がある場合）
Future<void> syncCustomAppsToNative() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList('custom_apps') ?? [];
    // Flutter の SharedPreferences と Native の型衝突で list が空になった場合は
    // ネイティブ側の保存データを上書きしない（カスタムアプリが消えるのを防ぐ）
    if (list.isEmpty) {
      debugPrint(
        'syncCustomAppsToNative: list is empty, skipping to avoid clearing native storage',
      );
      return;
    }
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

// デフォルトアプリ＋カスタムアプリのすべての使用状況エントリを読み込む。
// 画面表示・好感度計算・通知判定に使用するメインのデータ取得関数。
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

// appKey から表示名を解決する。
// 優先順位: デフォルトアプリ → カスタムアプリ → appKey をそのまま返す。
Future<String> resolveAppDisplayName(
  String appKey, {
  SharedPreferences? prefs,
}) async {
  if (appKey.isEmpty) return 'アプリ';
  if (appKey == kTotalScreenAppKey) return 'スマホ全体';
  final defaultMeta = _kDailyApps.firstWhere(
    (m) => m.id == appKey,
    orElse:
        () => const DailyAppMeta(
          id: '',
          name: '',
          icon: Icons.apps,
          defaultLimitMinutes: 0,
        ),
  );
  if (defaultMeta.id.isNotEmpty) return defaultMeta.name;

  final p = prefs ?? await SharedPreferences.getInstance();
  final custom = await _loadCustomApps(p);
  final found = custom.firstWhere(
    (m) => m.id == appKey,
    orElse:
        () => const DailyAppMeta(
          id: '',
          name: '',
          icon: Icons.apps,
          defaultLimitMinutes: 0,
        ),
  );
  if (found.id.isNotEmpty) return found.name;
  return appKey;
}
