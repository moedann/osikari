part of '../main.dart';

class DailyResultPage extends StatefulWidget {
  final bool autoTriggerResultOnStart;

  const DailyResultPage({super.key, this.autoTriggerResultOnStart = false});

  @override
  State<DailyResultPage> createState() => _DailyResultPageState();
}

class _DailyResultPageState extends State<DailyResultPage> {
  bool _loading = true; // 初期データ読み込み中フラグ
  List<DailyUsageEntry> _entries = const []; // アプリ別使用状況エントリ一覧
  String _characterId = 'default'; // 現在選択中のキャラクターID
  int _affection = kAffectionDefault; // 現在の好感度
  // 好感度メーターアニメーションの起点（変化検知に使用）
  int _previousAffection = kAffectionDefault;
  Key _affectionMeterKey = UniqueKey(); // 好感度メーターを再描画する際のキー
  int _totalScreenLimitMinutes = 180; // スマホ全体の使用制限（分）
  int _dayResetMinutes = kDefaultDayResetMinutes;
  int _todayTotalUsageMs = 0; // 今日のスマホ合計使用時間（ミリ秒）
  DateTime? _lastTotalUsageRefreshAt; // 最後に合計使用時間を更新した日時
  StreamSubscription<Map<String, dynamic>>? _usageSub; // 使用量イベントのサブスク
  String? _pressedButtonId; // 現在押下中のボタンID（アニメーション用）
  Timer? _characterSubtitleHideTimer; // キャラクター字幕の非表示タイマー
  Timer? _dailyEvalBoundaryTimer; // 日次評価（リセット時刻）タイマー
  Timer? _weeklyResetBoundaryTimer; // 週次リセット（月曜）タイマー
  bool _showCharacterSubtitle = false; // 字幕を表示するか
  String _characterSubtitleText = ''; // 字幕テキスト
  double _characterScaleAdjust = 1.0; // キャラクター画像の拡大率調整
  double _characterOffsetY = 0.0; // キャラクター画像のY位置オフセット
  Hisyo1Voice? _lastHisyo1HomeVoice;
  bool _isChallengeCardExpanded = false;
  bool _isAppsCardExpanded = false;
  bool _isLoginBonusClaimedToday = false;
  bool _hasUsageAccess = false;
  bool _monitoringRunning = false;
  Map<String, Uint8List> _homeAppIcons = const {};
  CycleConfig? _homeCycleConfig;
  List<Map<String, dynamic>> _homeFrequentApps = const [];

  @override
  void initState() {
    super.initState();
    _load();
    _subscribeUsageEvents();
    characterAdjustmentsRevision.addListener(_onCharacterAdjustmentsChanged);
    unawaited(_loadCharacterAdjustments());
    unawaited(_scheduleMaintenanceTimers());
  }

  // キャラクター調整値（scale/offsetY）が変更されたときに呼ばれるリスナー。
  void _onCharacterAdjustmentsChanged() {
    unawaited(_loadCharacterAdjustments());
  }

  // SharedPreferences からキャラクターの表示調整値（拡大率・Y位置）を読み込む。
  Future<void> _loadCharacterAdjustments() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final scale = (prefs.getDouble('character_scale') ?? 1.0).clamp(
        0.5,
        10.0,
      );
      final offsetY = (prefs.getDouble('character_offset_y') ?? 0.0).clamp(
        -1000.0,
        1000.0,
      );
      if (!mounted) return;
      setState(() {
        _characterScaleAdjust = scale;
        _characterOffsetY = offsetY;
      });
    } catch (e) {
      debugPrint('load character adjustments error: $e');
    }
  }

  void triggerResultButtonFromNotification() {
    // 字幕機能は削除されました
    if (!mounted) return;
  }

  // キャラクター選択が変わった時に呼ばれる（設定画面からの復帰時など）。
  Future<void> reloadSelectedCharacter() async {
    final charId = await loadSelectedCharacterId();
    final affection = await loadAffection(charId);
    if (!mounted) return;
    setState(() {
      _characterId = charId;
      _affection = affection;
    });
  }

  // EventChannel 経由でAndroidから届く使用量イベントを購読し、
  // _entries リストをリアルタイム更新する。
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

        final frequentIndex = _homeFrequentApps.indexWhere(
          (app) => (app['packageName'] ?? '').toString() == appKey,
        );
        if (frequentIndex != -1) {
          final frequentApps = List<Map<String, dynamic>>.from(
            _homeFrequentApps,
          );
          frequentApps[frequentIndex] = <String, dynamic>{
            ...frequentApps[frequentIndex],
            'usageMs': usageMs,
          };
          setState(() => _homeFrequentApps = frequentApps);
        }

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
            final resolvedName = await resolveAppDisplayName(
              appKey,
              prefs: prefs,
            );
            final limit = prefs.getInt('limit_$appKey') ?? 60;
            if (!mounted) return;
            setState(() {
              final newEntry = DailyUsageEntry(
                meta: DailyAppMeta(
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

        unawaited(_refreshTodayTotalUsage());
      } catch (e) {
        debugPrint('usageEventsStream update error: $e');
      }
    });
  }

  @override
  void dispose() {
    _characterSubtitleHideTimer?.cancel();
    _dailyEvalBoundaryTimer?.cancel();
    _weeklyResetBoundaryTimer?.cancel();
    _usageSub?.cancel();
    characterAdjustmentsRevision.removeListener(_onCharacterAdjustmentsChanged);
    super.dispose();
  }

  // 好感度評価・データ更新を実行し画面をリロードする。
  // アプリ復帰時・リセット時刻到達時に呼ばれる。
  Future<void> runMaintenanceAndReload() async {
    await _load();
    unawaited(_refreshTodayTotalUsage(force: true));
  }

  // 日次評価タイマーと週次リセットタイマーを初期化する。
  Future<void> _scheduleMaintenanceTimers() async {
    if (!mounted) return;
    await _scheduleNextDailyEvalBoundary();
    await _scheduleNextWeeklyResetBoundary();
  }

  // 次のリセット時刻に合わせてOS通知スケジュールとアプリ内Timerを設定する。
  Future<void> _scheduleNextDailyEvalBoundary() async {
    _dailyEvalBoundaryTimer?.cancel();

    final resetMinutes = await loadDayResetMinutes();
    // アプリが閉じていてもOSが発火する AwesomeNotifications スケジュール通知
    await scheduleBoundaryNotification(resetMinutes);
    _resetInAppBoundaryTimer(resetMinutes, onFire: _onDailyBoundaryReached);
  }

  // 設定変更時に外部から呼び出してアプリ内Timerを即時更新する
  Future<void> rescheduleBoundaryTimer(int resetMinutes) async {
    debugPrint(
      '[NOTIF_SETTINGS] アプリ内Timer即時更新: リセット時刻=${resetMinutes ~/ 60}:${(resetMinutes % 60).toString().padLeft(2, '0')}',
    );
    if (mounted) {
      setState(() => _dayResetMinutes = resetMinutes.clamp(0, 1439));
    }
    _dailyEvalBoundaryTimer?.cancel();
    _resetInAppBoundaryTimer(resetMinutes, onFire: _onDailyBoundaryReached);
  }

  // アプリ内Timer を次のリセット時刻に合わせてセットする。
  // リセット時刻を過ぎている場合は翌日のリセット時刻にセットする。
  void _resetInAppBoundaryTimer(
    int resetMinutes, {
    required Future<void> Function() onFire,
  }) {
    final resetH = resetMinutes ~/ 60;
    final resetM = (resetMinutes % 60).toString().padLeft(2, '0');

    final now = DateTime.now();
    DateTime boundary = DateTime(
      now.year,
      now.month,
      now.day,
      resetMinutes ~/ 60,
      resetMinutes % 60,
    );
    if (!now.isBefore(boundary)) {
      boundary = boundary.add(const Duration(days: 1));
    }

    final duration = boundary.difference(now);
    if (duration.isNegative) {
      debugPrint('[NOTIF_SCHEDULE] タイマー設定スキップ: duration が負');
      return;
    }
    final fireAt = boundary.toIso8601String();
    debugPrint(
      '[NOTIF_SCHEDULE] アプリ内Timerをセット: 次回発火=$fireAt (約${duration.inMinutes}分後) リセット時刻=$resetH:$resetM',
    );
    _dailyEvalBoundaryTimer = Timer(duration + const Duration(seconds: 2), () {
      unawaited(onFire());
    });
  }

  // リセット時刻に到達した時の処理。好感度評価 → 画面リロード → 翌日タイマー再設定。
  Future<void> _onDailyBoundaryReached() async {
    debugPrint(
      '[NOTIF_BOUNDARY] ★リセット時刻に到達★ ${DateTime.now().toIso8601String()}',
    );
    await runMaintenanceAndReload();
    // AwesomeNotifications は repeats:true で自動的に翌日分を再スケジュールするため
    // ここで scheduleBoundaryNotification() を呼ぶと表示中の通知が cancel されてしまう
    // → アプリ内 Timer のみ翌日分に更新する
    _dailyEvalBoundaryTimer?.cancel();
    final resetMinutes = await loadDayResetMinutes();
    debugPrint(
      '[NOTIF_BOUNDARY] メンテナンス完了。次回アプリ内Timer再スケジュール: リセット時刻=${resetMinutes ~/ 60}:${(resetMinutes % 60).toString().padLeft(2, '0')}',
    );
    _resetInAppBoundaryTimer(resetMinutes, onFire: _onDailyBoundaryReached);
  }

  // 次の月曜0時0分に週次リセットが実行されるようタイマーをセットする。
  Future<void> _scheduleNextWeeklyResetBoundary() async {
    _weeklyResetBoundaryTimer?.cancel();

    final now = DateTime.now();
    final mondayStart = _startOfWeekMonday(now);
    DateTime next = mondayStart;
    if (!now.isBefore(next)) {
      next = next.add(const Duration(days: 7));
    }

    final duration = next.difference(now);
    if (duration.isNegative) return;
    _weeklyResetBoundaryTimer = Timer(
      duration + const Duration(seconds: 2),
      () {
        unawaited(runMaintenanceAndReload());
        unawaited(_scheduleNextWeeklyResetBoundary());
      },
    );
  }

  // キャラクター画像をタップした時に再生するボイスを選んで再生する。
  // 天野ゆら・飛燕のみ対応（他キャラは無音）。
  Future<void> _playCharacterTapVoice() async {
    final lower = _characterId.toLowerCase();
    String? asset;

    if (_characterId.contains('天野') ||
        _characterId.contains('ゆら') ||
        (lower.contains('amno') && lower.contains('yura'))) {
      asset = 'audio/amno yura/amnoホーム画面.wav';
    } else if (_characterId.contains('飛燕') || lower.contains('hien')) {
      asset = hienPraiseVoiceAsset;
    }

    if (asset == null) return;

    try {
      await const MethodChannel(
        'com.example.usage_stats',
      ).invokeMethod('nativePlayEffect', {'asset': asset, 'volume': 1.0});
    } catch (e) {
      debugPrint('play character tap voice error: $e');
    }
  }

  // 秘書１キャラのホーム画面ボイスをランダムに選ぶ。
  // リザルト種別（high_praise/praise）に応じて追加ボイスプールから抽選する。
  // 直前に再生したボイスは候補から除外してバリエーションを確保する。
  Future<Hisyo1Voice> _pickHisyo1HomeVoice() async {
    final List<Hisyo1Voice> pool = List.of(hisyo1HomeVoices);
    try {
      final prefs = await SharedPreferences.getInstance();
      final bonusType = prefs.getString('hisyo1_result_voice_type') ?? '';
      if (bonusType == 'high_praise') {
        pool.addAll(hisyo1HighPraiseVoices);
      } else if (bonusType == 'praise') {
        pool.addAll(hisyo1PraiseVoices);
      }
    } catch (_) {}
    final candidates =
        pool.length > 1
            ? pool.where((v) => v != _lastHisyo1HomeVoice).toList()
            : pool;
    final chosen = candidates[Random().nextInt(candidates.length)];
    _lastHisyo1HomeVoice = chosen;
    return chosen;
  }

  // 秘書１キャラのボイスを MethodChannel 経由でネイティブ再生する。
  // gainMb=1500 は音量を上げるための Kotlin 側パラメーター（ミリベル単位）。
  Future<void> _playHisyo1VoiceAsset(String asset) async {
    try {
      await const MethodChannel('com.example.usage_stats').invokeMethod(
        'nativePlayEffect',
        {'asset': asset, 'volume': 1.0, 'gainMb': 1500},
      );
    } catch (e) {
      debugPrint('play hisyo1 voice error: $e');
    }
  }

  String _buildCharacterTapSubtitleText() {
    final totalLimitMs = _totalScreenLimitMinutes * 60000;
    final over = _screenMeterUsageMs > totalLimitMs;
    if (over) {
      return '使い過ぎ思います。\n明日はこの線を下げていこう。';
    }
    return 'お帰り！\n今日はちゃんと頑張ってる？';
  }

  // キャラクター画像タップ時の反応を表示する（字幕 + ボイス再生）。
  // 秘書１はボイスと字幕が連動した専用処理を持つ。
  void _showCharacterTapReaction() {
    if (_characterId == '秘書１') {
      unawaited(_showHisyo1TapReaction());
      return;
    }

    final message = _buildCharacterTapSubtitleText();
    _characterSubtitleHideTimer?.cancel();

    if (!mounted) return;
    setState(() {
      _characterSubtitleText = message;
      _showCharacterSubtitle = true;
    });

    unawaited(_playCharacterTapVoice());
    // 7秒後に字幕を自動非表示にする
    _characterSubtitleHideTimer = Timer(const Duration(seconds: 7), () {
      if (!mounted) return;
      setState(() {
        _showCharacterSubtitle = false;
      });
    });
  }

  // 秘書１キャラのタップ反応（字幕テキストとボイスがセットになった Hisyo1Voice を使用）。
  Future<void> _showHisyo1TapReaction() async {
    final voice = await _pickHisyo1HomeVoice();
    _characterSubtitleHideTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _characterSubtitleText = voice.subtitle;
      _showCharacterSubtitle = true;
    });
    unawaited(_playHisyo1VoiceAsset(voice.asset));
    _characterSubtitleHideTimer = Timer(const Duration(seconds: 7), () {
      if (!mounted) return;
      setState(() {
        _showCharacterSubtitle = false;
      });
    });
  }

  // キャラクターの字幕を画面上部に重ねて表示するウィジェットを生成する。
  // _showCharacterSubtitle が false の時は透明でスライドアウト状態になる。
  Widget _buildCharacterSubtitleOverlay() {
    return IgnorePointer(
      child: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 180, 12, 0),
            child: AnimatedSlide(
              offset:
                  _showCharacterSubtitle ? Offset.zero : const Offset(0, 0.16),
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOutCubic,
              child: AnimatedOpacity(
                opacity: _showCharacterSubtitle ? 1 : 0,
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeOutCubic,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFFFF).withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x1A000000),
                        blurRadius: 8,
                        offset: Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Text(
                    _characterSubtitleText,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF0F172A),
                      height: 1.5,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildOutlinedActionButton({
    required String assetPath,
    required IconData fallbackIcon,
  }) {
    Widget buildOutlineLayer(double dx, double dy) {
      return Transform.translate(
        offset: Offset(dx, dy),
        child: ColorFiltered(
          colorFilter: const ColorFilter.mode(
            Color.fromARGB(239, 151, 151, 151),
            BlendMode.srcIn,
          ),
          child: Image.asset(
            assetPath,
            width: 150,
            height: 150,
            fit: BoxFit.contain,
            errorBuilder:
                (_, __, ___) => const SizedBox(width: 150, height: 150),
          ),
        ),
      );
    }

    return SizedBox(
      width: 150,
      height: 150,
      child: Stack(
        alignment: Alignment.center,
        children: [
          buildOutlineLayer(-2.8, 0),
          buildOutlineLayer(2.8, 0),
          buildOutlineLayer(0, -2.8),
          buildOutlineLayer(0, 2.8),
          buildOutlineLayer(-2.0, -2.0),
          buildOutlineLayer(2.0, -2.0),
          buildOutlineLayer(-2.0, 2.0),
          buildOutlineLayer(2.0, 2.0),
          Image.asset(
            assetPath,
            width: 150,
            height: 150,
            fit: BoxFit.contain,
            errorBuilder:
                (_, __, ___) => Container(
                  width: 150,
                  height: 150,
                  color: const Color.fromARGB(255, 255, 255, 255),
                  child: Center(child: Icon(fallbackIcon)),
                ),
          ),
        ],
      ),
    );
  }

  // タップで縮小アニメーションするアクションボタンを生成する。
  // タップダウン時に 0.92 倍に縮み、タップアップで元のサイズに戻る。
  Widget _buildPressAnimatedActionButton({
    required String buttonId,
    required String assetPath,
    required IconData fallbackIcon,
    required Future<void> Function() onTap,
  }) {
    final isPressed = _pressedButtonId == buttonId;
    return GestureDetector(
      onTapDown: (_) {
        if (!mounted) return;
        setState(() {
          _pressedButtonId = buttonId;
        });
      },
      onTapCancel: () {
        if (!mounted) return;
        setState(() {
          _pressedButtonId = null;
        });
      },
      onTapUp: (_) {},
      onTap: () async {
        await Future.delayed(const Duration(milliseconds: 140));
        if (!mounted) return;
        setState(() {
          _pressedButtonId = null;
        });
        await onTap();
      },
      child: AnimatedScale(
        scale: isPressed ? 0.92 : 1,
        duration: const Duration(milliseconds: 95),
        curve: Curves.easeOutCubic,
        child: _buildOutlinedActionButton(
          assetPath: assetPath,
          fallbackIcon: fallbackIcon,
        ),
      ),
    );
  }

  // 画面表示に必要なデータを一括ロードする。
  // 週次リセット・日次評価を実行した後、好感度が変化した場合はメーターアニメーションを発火させる。
  Future<void> _load() async {
    final entries = await loadDailyUsageEntries();
    final totalUsageMs = await loadTodayTotalUsageMillis();
    final frequentApps = await loadTodayTotalUsageBreakdown();
    final cycleConfig = await loadCycleConfig();
    final dayResetMinutes = await loadDayResetMinutes();
    final charId = await loadSelectedCharacterId();
    final loginBonusPreview = await loadLoginBonusPreview();
    final homeNativeState = await _loadHomeNativeState();
    final prefs = await SharedPreferences.getInstance();
    final totalLimitMinutes = prefs.getInt(kTotalScreenLimitKey) ?? 180;

    // Capture current affection BEFORE evaluation to detect if it changes.
    final affectionBefore = _affection;

    // 週次リセット（月曜0:00）と、計測リセット跨ぎの日次評価（前日分）
    await runAffectionWeeklyResetAndDailyEvaluationIfNeeded();

    // Load current affection (after potential update)
    final affection = await loadAffection(charId);
    final affectionChanged = affectionBefore != affection;

    if (!mounted) return;
    setState(() {
      _entries = entries;
      _todayTotalUsageMs = totalUsageMs;
      _characterId = charId;
      _isLoginBonusClaimedToday = loginBonusPreview == null;
      _hasUsageAccess = homeNativeState.hasUsageAccess;
      _monitoringRunning = homeNativeState.monitoringRunning;
      _homeAppIcons = homeNativeState.icons;
      _homeCycleConfig = cycleConfig;
      _homeFrequentApps = frequentApps;
      _previousAffection = affectionChanged ? affectionBefore : affection;
      _affection = affection;
      // Rotate the key only when affection actually changed so the meter
      // animation plays exactly once (on the first load after a daily reset).
      if (affectionChanged) _affectionMeterKey = UniqueKey();
      _totalScreenLimitMinutes = totalLimitMinutes;
      _dayResetMinutes = dayResetMinutes;
      _loading = false;
    });
  }

  Future<
    ({
      bool hasUsageAccess,
      bool monitoringRunning,
      Map<String, Uint8List> icons,
    })
  >
  _loadHomeNativeState() async {
    var hasUsageAccess = false;
    var monitoringRunning = false;
    final iconsByPackage = <String, Uint8List>{};

    try {
      hasUsageAccess =
          await platform.invokeMethod<bool>('hasUsagePermission') ?? false;
      monitoringRunning = await isMonitoringRunning();
      final rawApps = await platform.invokeMethod<List<dynamic>>(
        'getInstalledApps',
      );
      for (final raw in rawApps ?? const <dynamic>[]) {
        if (raw is! Map) continue;
        final packageName = (raw['package'] ?? raw['id'] ?? '').toString();
        final encoded = raw['icon']?.toString();
        if (packageName.isEmpty || encoded == null || encoded.isEmpty) continue;
        try {
          iconsByPackage[packageName] = base64Decode(encoded);
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('load home native state error: $e');
    }

    Uint8List? firstIcon(Iterable<String> packages) {
      for (final packageName in packages) {
        final icon = iconsByPackage[packageName];
        if (icon != null) return icon;
      }
      return null;
    }

    final icons = <String, Uint8List>{...iconsByPackage};
    final defaultPackages = <String, List<String>>{
      'youtube': ['com.google.android.youtube'],
      'instagram': ['com.instagram.android'],
      'twitter': ['com.twitter.android'],
      'tiktok': [
        'com.ss.android.ugc.tiktok',
        'com.zhiliaoapp.musically',
        'com.bytedance.android.tiktok',
        'com.ss.android.tiktok',
        'com.ss.android.ugc.trill',
      ],
    };
    for (final entry in defaultPackages.entries) {
      final icon = firstIcon(entry.value);
      if (icon != null) icons[entry.key] = icon;
    }

    return (
      hasUsageAccess: hasUsageAccess,
      monitoringRunning: monitoringRunning,
      icons: icons,
    );
  }

  // 監視対象アプリの使用時間合計（ミリ秒）。
  int get _totalMs => _entries.fold(0, (p, e) => p + e.usageMs);
  // 画面全体のメーター表示用使用時間。
  // ネイティブから取得した今日の合計値を優先し、なければ _entries の合計を使う。
  int get _screenMeterUsageMs =>
      _todayTotalUsageMs > 0 ? _todayTotalUsageMs : _totalMs;

  // 今日のスマホ合計使用時間を更新する（10秒以内の連続呼び出しはスキップ）。
  Future<void> _refreshTodayTotalUsage({bool force = false}) async {
    final now = DateTime.now();
    if (!force &&
        _lastTotalUsageRefreshAt != null &&
        now.difference(_lastTotalUsageRefreshAt!) <
            const Duration(seconds: 10)) {
      return;
    }
    _lastTotalUsageRefreshAt = now;

    final totalUsageMs = await loadTodayTotalUsageMillis();
    if (!mounted) return;
    if (totalUsageMs != _todayTotalUsageMs) {
      setState(() {
        _todayTotalUsageMs = totalUsageMs;
      });
    }
  }

  // キャラクターIDから立ち絵アセットパスを返す（未対応キャラは null）。
  String? _assetForCharacter(String id) {
    final lower = id.toLowerCase();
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
    if (id.contains('飛燕') || lower.contains('hien')) {
      return 'assets/images/characters/hien.png';
    }
    if (id.contains('星響') || lower.contains('hibiki')) {
      return 'assets/images/characters/hibiki.png';
    }
    if (id.contains('天野') ||
        id.contains('ゆら') ||
        (lower.contains('amno') && lower.contains('yura'))) {
      return 'assets/images/characters/amno yura/amno yur No3.png';
    }
    return null;
  }

  String? _affectionIconAssetForCharacter(String id) {
    final lower = id.toLowerCase();
    if (id.contains('天野') ||
        id.contains('ゆら') ||
        (lower.contains('amno') && lower.contains('yura'))) {
      return 'assets/images/characters/amno yura/amno yur アイコン.png';
    }
    if (id.contains('飛燕') || lower.contains('hien')) {
      return 'assets/images/characters/hien.png';
    }
    if (id == '秘書１') {
      return 'assets/characters/秘書１/立ち絵/あいこん.png';
    }
    if (id.contains('秘書') ||
        lower.contains('hisyo') ||
        lower.contains('hisho')) {
      return 'assets/images/characters/hisyo.png';
    }
    if (id.contains('星響') || lower.contains('hibiki')) {
      return 'assets/images/characters/hibiki.png';
    }
    if (lower.contains('琴野') ||
        lower.contains('kotonoha') ||
        lower.contains('胡兎')) {
      return 'assets/images/characters/kotonoha_koto.png';
    }
    return _assetForCharacter(id);
  }

  // 使用量ゲージバーを構築するウィジェット。
  // value が 1.0 を超えると赤くなり制限超過を視覚的に表示する。
  // animKey を変えると fromValue → value へのアニメーションが再生される。
  Widget _buildMeterBlock({
    required String title,
    required double value,
    required List<Color> fillColors,
    // When provided, the bar animates from [fromValue] to [value].
    // The [animKey] controls when the animation restarts (change it only when
    // the value actually changes so the animation plays exactly once).
    double? fromValue,
    Key? animKey,
  }) {
    final displayFactor = value.clamp(0.0, 1.0);
    final startFactor = (fromValue ?? value).clamp(0.0, 1.0);
    final isOverLimit = value > 1.0;
    final percentText = '${(value * 100).round()}%';
    final meterColors =
        isOverLimit ? const [Color(0xFFFF8A80), Color(0xFFE53935)] : fillColors;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 34,
          child: Align(
            alignment: Alignment.centerLeft,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                title,
                maxLines: 1,
                softWrap: false,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF374151),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 22,
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  color: Colors.white.withValues(alpha: 0.34),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.45),
                    width: 1,
                  ),
                ),
              ),
              TweenAnimationBuilder<double>(
                key: animKey,
                tween: Tween(begin: startFactor, end: displayFactor),
                duration: const Duration(milliseconds: 700),
                curve: Curves.easeOutCubic,
                builder: (_, animValue, __) {
                  return FractionallySizedBox(
                    widthFactor: animValue.clamp(0.0, 1.0),
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(999),
                        gradient: LinearGradient(colors: meterColors),
                        boxShadow: [
                          BoxShadow(
                            color: meterColors.last.withValues(alpha: 0.35),
                            blurRadius: 8,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
              Positioned(
                right: 10,
                child: Text(
                  percentText,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF4B5563),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildStatusMeterCard(String? characterAsset) {
    final affectionRate = (_affection / kAffectionMax).clamp(0.0, 1.0);
    final screenRate = _screenMeterUsageMs / (_totalScreenLimitMinutes * 60000);

    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 9, sigmaY: 9),
              child: Container(
                padding: const EdgeInsets.fromLTRB(12, 10, 14, 12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Colors.white.withValues(alpha: 0.55),
                      Colors.white.withValues(alpha: 0.26),
                    ],
                  ),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.65),
                  ),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x22000000),
                      blurRadius: 12,
                      offset: Offset(0, 4),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Container(
                      width: 58,
                      height: 58,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 2),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x22000000),
                            blurRadius: 8,
                            offset: Offset(0, 2),
                          ),
                        ],
                      ),
                      child: ClipOval(
                        child: Image.asset(
                          _affectionIconAssetForCharacter(_characterId) ??
                              characterAsset ??
                              'assets/icon.png',
                          fit: BoxFit.cover,
                          errorBuilder:
                              (_, __, ___) =>
                                  characterAsset != null
                                      ? Image.asset(
                                        characterAsset,
                                        fit: BoxFit.cover,
                                      )
                                      : Container(
                                        color: const Color(0xFFDDE7F3),
                                        alignment: Alignment.center,
                                        child: const Icon(
                                          Icons.person,
                                          color: Color(0xFF5B6679),
                                        ),
                                      ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Row(
                        children: [
                          Expanded(
                            child: _buildMeterBlock(
                              title: '好感度メーター',
                              value: affectionRate,
                              fromValue: (_previousAffection / kAffectionMax)
                                  .clamp(0.0, 1.0),
                              animKey: _affectionMeterKey,
                              fillColors: const [
                                Color(0xFFE7A5FF),
                                Color(0xFFA78BFA),
                              ],
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: _buildMeterBlock(
                              title: '制限時間メーター',
                              value: screenRate,
                              fillColors: const [
                                Color(0xFF6EE7F9),
                                Color(0xFF22C1F1),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final characterAsset = _assetForCharacter(_characterId);
    return _buildRedesignedDailyHome(context, characterAsset);
  }

  // 旧ホーム画面。比較・段階的移行用に到達可能な補助メソッドとして保持する。
  // ignore: unused_element
  Widget _buildLegacyHome(BuildContext context) {
    final characterAsset = _assetForCharacter(_characterId);
    final lowerCharacterId = _characterId.toLowerCase();
    final isAmanoYura =
        _characterId.contains('天野') ||
        _characterId.contains('ゆら') ||
        (lowerCharacterId.contains('amno') &&
            lowerCharacterId.contains('yura'));
    final baseHomeCharacterScale = isAmanoYura ? 1.6 : 1.5;
    final baseHomeCharacterOffset =
        isAmanoYura ? const Offset(0, 180) : const Offset(0, 90);
    final effectiveScale = baseHomeCharacterScale * _characterScaleAdjust;
    final effectiveOffset =
        baseHomeCharacterOffset + Offset(0, _characterOffsetY);

    return Scaffold(
      body: Stack(
        children: [
          _loading
              ? const Center(child: CircularProgressIndicator())
              : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 4),
                      _buildStatusMeterCard(characterAsset),
                      const SizedBox(height: 12),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Material(
                                color: Colors.transparent,
                                child: InkWell(
                                  onTap: () {
                                    Navigator.of(context).push(
                                      MaterialPageRoute(
                                        builder: (_) => const ResultStoryPage(),
                                      ),
                                    );
                                  },
                                  borderRadius: BorderRadius.circular(8),
                                  child: Padding(
                                    padding: const EdgeInsets.all(4),
                                    child: Transform.rotate(
                                      angle: 0.78539816339,
                                      child: Container(
                                        width: 56,
                                        height: 56,
                                        decoration: BoxDecoration(
                                          color: Colors.white,
                                          border: Border.all(
                                            color: const Color(0xFF0F172A),
                                            width: 2,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            6,
                                          ),
                                          boxShadow: const [
                                            BoxShadow(
                                              color: Colors.black12,
                                              blurRadius: 4,
                                              offset: Offset(0, 2),
                                            ),
                                          ],
                                        ),
                                        child: Transform.rotate(
                                          angle: -0.78539816339,
                                          child: const Center(
                                            child: Text(
                                              'リザルト',
                                              style: TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w700,
                                                color: Color(0xFF0F172A),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Material(
                                color: Colors.transparent,
                                child: InkWell(
                                  onTap: () {
                                    Navigator.of(context).push(
                                      MaterialPageRoute(
                                        builder: (_) => const MissionPage(),
                                      ),
                                    );
                                  },
                                  borderRadius: BorderRadius.circular(8),
                                  child: Stack(
                                    alignment: Alignment.center,
                                    children: [
                                      Image.asset(
                                        'assets/images/characters/syosinnsya.png',
                                        width: 79,
                                        height: 79,
                                        fit: BoxFit.contain,
                                      ),
                                      const Text(
                                        'タスク',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold,
                                          color: Colors.white,
                                          shadows: [
                                            Shadow(
                                              color: Colors.black,
                                              blurRadius: 3,
                                              offset: Offset(0, 1),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox.shrink(),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Expanded(
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: _showCharacterTapReaction,
                                child:
                                    characterAsset != null
                                        ? SizedBox.expand(
                                          child: Transform.translate(
                                            offset: effectiveOffset,
                                            child: Transform.scale(
                                              scale:
                                                  effectiveScale, // 立ち絵のサイズ（設定反映）
                                              alignment: Alignment.bottomCenter,
                                              child: Image.asset(
                                                characterAsset,
                                                fit: BoxFit.fitHeight,
                                                alignment:
                                                    Alignment.bottomCenter,
                                                errorBuilder:
                                                    (_, __, ___) =>
                                                        const Center(
                                                          child: Icon(
                                                            Icons.person,
                                                            size: 150,
                                                            color:
                                                                Colors.black45,
                                                          ),
                                                        ),
                                              ),
                                            ),
                                          ),
                                        )
                                        : const Center(
                                          child: Icon(
                                            Icons.person,
                                            size: 160,
                                            color: Colors.black45,
                                          ),
                                        ),
                              ),
                            ),
                            Positioned(
                              left: 16,
                              bottom: 174,
                              child: _buildPressAnimatedActionButton(
                                buttonId: 'home',
                                assetPath:
                                    'assets/images/button/button v1/ホームボタン.png',
                                fallbackIcon: Icons.home,
                                onTap: () async {
                                  final rootState =
                                      rootScreenKey.currentState as dynamic;
                                  if (rootState != null) {
                                    await rootState.relogWholeApp();
                                  }
                                },
                              ),
                            ),
                            Positioned(
                              right: 16,
                              bottom: 174,
                              child: _buildPressAnimatedActionButton(
                                buttonId: 'time_settings',
                                assetPath:
                                    'assets/images/button/button v1/時間設定ボタン.png',
                                fallbackIcon: Icons.timer_outlined,
                                onTap: () async {
                                  final rootState =
                                      rootScreenKey.currentState as dynamic;
                                  if (rootState != null) {
                                    rootState.switchToSettings();
                                  }
                                },
                              ),
                            ),
                            Positioned(
                              left: 16,
                              bottom: 8,
                              child: _buildPressAnimatedActionButton(
                                buttonId: 'character_settings',
                                assetPath:
                                    'assets/images/button/button v1/キャラ設定ボタン.png',
                                fallbackIcon: Icons.person,
                                onTap: () async {
                                  final rootState =
                                      rootScreenKey.currentState as dynamic;
                                  if (rootState != null) {
                                    rootState.switchToCharacters();
                                  }
                                },
                              ),
                            ),
                            Positioned(
                              right: 16,
                              bottom: 8,
                              child: _buildPressAnimatedActionButton(
                                buttonId: 'general_settings',
                                assetPath:
                                    'assets/images/button/button v1/設定ボタン.png',
                                fallbackIcon: Icons.settings,
                                onTap: () async {
                                  final rootState =
                                      rootScreenKey.currentState as dynamic;
                                  if (rootState != null) {
                                    rootState.switchToGeneralSettings();
                                  }
                                },
                              ),
                            ),
                            _buildCharacterSubtitleOverlay(),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
        ],
      ),
    );
  }
}
