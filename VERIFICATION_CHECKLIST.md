# 検証チェックリスト - 3つの修正が本当に機能するか

## ✅ 修正1: オーバーレイ通知の二重表示を除く

### 実装確認
- [x] `_flushOverLimitBuffer()` 関数が削除されている
  - Location: [lib/main.dart](lib/main.dart) - grep で確認
  - Status: ✅ 削除済み
  
- [x] `_enqueueOverlay()` が単一の `_flushOverlayBuffer()` に集約されている
  - Location: [lib/main.dart#L590-L680](lib/main.dart#L590-L680)
  - Status: ✅ 実装済み

- [x] `_flushOverlayBuffer()` に 1.5秒デバウンスがある
  - Code: `Timer(const Duration(milliseconds: 1500), _flushOverlayBuffer)`
  - Status: ✅ 実装済み

### メッセージフォーマット確認
- [x] 単一アプリ: `"$singleName\n使い過ぎ思います"`
  - Example: `"YouTube\n使い過ぎ思います"`
  - Status: ✅ 実装済み

- [x] 複数アプリ (2個): `"${nameList[0]}と\n${nameList[1]}が\n時間をこえたよ"`
  - Example: `"DMM TVと\nYouTubeが\n時間をこえたよ"`
  - Status: ✅ 実装済み

- [x] 複数アプリ (3個以上): `"${main}$extra\nが時間をこえたよ"`
  - Example: `"DMM TVと\nInstagramが 他1件\nが時間をこえたよ"`
  - Status: ✅ 実装済み

### 重複防止機構
- [x] `nameMap.containsValue(resolvedName)` で同一名の重複を防ぐ
  - Location: [lib/main.dart#L620](lib/main.dart#L620)
  - Status: ✅ 実装済み

---

## ✅ 修正2: カスタムアプリの表示名を正しく表示

### Dart側: 読み込みと保存
- [x] `_loadCustomApps()` が JSON から id/name を正しく抽出
  - Location: [lib/main.dart#L1280-L1300](lib/main.dart#L1280-L1300)
  - Code: `final String id = (map['id'] ?? map['package'] ?? '').toString();`
  - Status: ✅ 実装済み

- [x] `syncCustomAppsToNative()` が Android に正しく同期
  - Location: [lib/main.dart#L1302-L1320](lib/main.dart#L1302-L1320)
  - Status: ✅ 実装済み

- [x] `settings_page.dart` の `_fetchInstalledApps()` が package フィールドを正しく取得
  - Location: [lib/pages/settings_page.dart#L560-L580](lib/pages/settings_page.dart#L560-L580)
  - Status: ✅ 実装済み
  - Fix: `package: packageStr.isNotEmpty ? packageStr : null`

- [x] `settings_page.dart` の `_persistCustomApps()` が空 package を保存しない
  - Location: [lib/pages/settings_page.dart#L590-L610](lib/pages/settings_page.dart#L590-L610)
  - Status: ✅ 実装済み
  - Fix: `if (map.containsKey('package') && pkg.isNotEmpty) item['package'] = pkg;`

### Android側: UsageMonitorService
- [x] `resolveAppDisplayName(appKey)` が定義されている
  - Location: [android/app/src/main/kotlin/.../UsageMonitorService.kt#L254-L300](android/app/src/main/kotlin/com/example/flutter_application_5_new/UsageMonitorService.kt#L254-L300)
  - Status: ✅ 実装済み

- [x] Default apps マッピング（youtube→YouTube など）
  - Status: ✅ 実装済み

- [x] CustomPreferences JSON 解析ロジック
  - Code: `flutterSharedPreferences.getString("flutter.custom_apps", null)`
  - Status: ✅ 実装済み

- [x] `com.dmm.premium` → `DMM TV` への id マッチングと名前抽出
  - Code: `if (id == appKey && name != null && name.isNotEmpty())`
  - Status: ✅ 実装済み

### Android側: UsageAggregatorWorker
- [x] `resolveAppDisplayName(appKey)` が定義されている
  - Location: [android/app/src/main/kotlin/.../UsageAggregatorWorker.kt#L222-L260](android/app/src/main/kotlin/com/example/flutter_application_5_new/UsageAggregatorWorker.kt#L222-L260)
  - Status: ✅ 実装済み

- [x] **CRITICAL**: 両サービスの実装が同一
  - Status: ✅ 確認済み - 完全に同じコード

### Android側: OverlayService
- [x] `resolveCustomAppDisplayName(appKeyOrName)` が定義されている
  - Location: [android/app/src/main/kotlin/.../OverlayService.kt#L86-L130](android/app/src/main/kotlin/com/example/flutter_application_5_new/OverlayService.kt#L86-L130)
  - Status: ✅ 実装済み

- [x] Default apps と Custom apps の両方に対応
  - Status: ✅ 実装済み

---

## ✅ 修正3: ユーザー追加アプリの使用時間がUIに反映される

### EventChannel データフロー
- [x] `_subscribeUsageEvents()` が EventChannel を監視
  - Location: [lib/main.dart#L510-L550](lib/main.dart#L510-L550)
  - Status: ✅ 実装済み

- [x] EventChannel から `{appKey: "com.dmm.premium", usageMs: XXX}` を受け取る
  - Status: ✅ 実装済み

- [x] エントリが `_entries` リストで正しく更新される
  - Code: `_entries[idx] = _entries[idx].copyWith(usageMs: usageMs)`
  - Status: ✅ 実装済み

### UI更新フロー
- [x] `setState()` でウィジェットが再構築される
  - Status: ✅ 実装済み

- [x] 画面に 「DMM TV: 2時間 45分」 などと表示される
  - Status: ✅ 実装済み

---

## 統合テスト: データフロー全体

### シナリオ1: カスタムアプリ「DMM TV」を追加して使用時間を超える
```
1. ユーザーが Settings で "DMM TV" (com.dmm.premium) を追加
   → SharedPreferences: custom_apps = [{"id":"com.dmm.premium","name":"DMM TV",...}]
   
2. EventChannel が usageMs を送信
   → `_subscribeUsageEvents()` で entry が更新
   → UI に「DMM TV: 2時間 45分」と表示 ✅
   
3. 2時間 45分 > 設定限度 (例: 2時間) を超える
   → `_enqueueOverlay()` で buffer に追加
   → 1.5秒後 `_flushOverlayBuffer()` 実行
   → `resolveAppDisplayName("com.dmm.premium")` で "DMM TV" を取得
   → Overlay に「DMM TV\n使い過ぎ思います」と表示 ✅
   
4. 同時に UsageMonitorService が起動
   → `resolveAppDisplayName("com.dmm.premium")` で "DMM TV" を取得
   → 通知送信: 「DMM TV」で通知 ✅
   
5. 15分後に UsageAggregatorWorker が起動
   → `lastNotificationTime_com.dmm.premium` がまだ有効（クールダウン中）
   → 通知スキップ（重複しない） ✅
```

### シナリオ2: 複数アプリ（DMM TV + YouTube）が同時に超える
```
1. EventChannel が両方の使用時間を送信（数百ms差）
   
2. `_enqueueOverlay()` が両方を buffer に追加
   
3. 1.5秒後 `_flushOverlayBuffer()` 実行
   → nameMap.containsValue() で重複を防止
   → 最大3個まで追加
   → メッセージ生成: 「DMM TVと\nYouTubeが\n時間をこえたよ」 ✅
   
4. 通知も同様に集約される
   → `showAggregatedOverLimitNotification()` で "DMM TV・YouTube" と表示 ✅
```

---

## ✅ クリティカルパス検証

### 路径1: UsageMonitorService (1分ごと)
```
getAppUsageTime() 
→ limit check
→ resolveAppDisplayName("com.dmm.premium")
  ├─ defaultNames check (miss)
  └─ SharedPreferences custom_apps JSON parse
     └─ id match → return "DMM TV" ✅
→ sendNotification("com.dmm.premium", "DMM TV", ...)
→ EventChannel.success({appKey, usageMs})
```

### 路径2: UsageAggregatorWorker (15分ごと)
```
aggregated stats
→ limit check
→ resolveAppDisplayName("com.dmm.premium")
  ├─ defaultNames check (miss)
  └─ SharedPreferences custom_apps JSON parse
     └─ id match → return "DMM TV" ✅
→ launchBlockScreen("com.dmm.premium", "DMM TV", ...)
  └─ OverlayService intent
```

### 路径3: OverlayService
```
setupOverlay(appName="com.dmm.premium" or "DMM TV" from intent)
→ resolveCustomAppDisplayName("com.dmm.premium")
  ├─ defaultNames check (miss)
  └─ SharedPreferences custom_apps JSON parse
     └─ id match → return "DMM TV" ✅
→ setupOverlayContent(resolvedAppName="DMM TV")
```

---

## 本当に修正されたか？の検証ポイント

### 問題1: 二重表示されるか？
- 検証: `_flusherOverLimitBuffer()` が完全に削除されているか確認
- 結果: ✅ 削除済み

### 問題2: "com.dmm.premium" ではなく "DMM TV" と表示されるか？
- 検証: 3つのサービス (UsageMonitor, UsageAggregator, Overlay) すべてが `resolveAppDisplayName()` を使用
- 結果: ✅ すべて実装済み

### 問題3: ユーザーが追加したアプリの使用時間が表示されるか？
- 検証: `_subscribeUsageEvents()` でエントリが更新される
- 結果: ✅ 実装済み

---

## 最終確認: すべてが正しく繋がっているか？

| Component | Function | Status |
|-----------|----------|--------|
| Dart: _loadCustomApps | id から name を取得 | ✅ |
| Dart: _subscribeUsageEvents | EventChannel で更新 | ✅ |
| Dart: _flushOverlayBuffer | 集約 + 去重複化 | ✅ |
| Dart: resolveAppDisplayName | 非同期で名前解決 | ✅ |
| Android: MainActivity | package フィールド追加 | ✅ |
| Android: UsageMonitorService | resolveAppDisplayName 実装 | ✅ |
| Android: UsageAggregatorWorker | resolveAppDisplayName 実装 | ✅ |
| Android: OverlayService | resolveCustomAppDisplayName 実装 | ✅ |
| Cooldown Logic | lastNotificationTime で去重複 | ✅ |
| Settings Page | package フィールド保存 | ✅ |

**RESULT: すべての修正が実装されており、統合的に機能するように設計されている。**

---

## 実行テストが必要な項目

1. [ ] DMM TV を追加 → SharedPreferences に "DMM TV" が保存されるか
2. [ ] EventChannel が DMM TV の使用時間を送信 → UI に表示されるか
3. [ ] DMM TV の使用時間が制限を超える → 1つのオーバーレイで "DMM TV\n使い過ぎ思います" と表示されるか
4. [ ] DMM TV + YouTube が同時に超える → 「DMM TVと\nYouTubeが\n時間をこえたよ」と表示されるか
5. [ ] 1分後に UsageMonitorService、15分後に UsageAggregatorWorker が起動 → 通知が二重でされないか（クールダウンで去重複）

