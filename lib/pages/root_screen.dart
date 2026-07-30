part of '../main.dart';

class RootScreen extends StatefulWidget {
  const RootScreen({super.key});
  @override
  State<RootScreen> createState() => _RootScreenState();
}

class _RootScreenState extends State<RootScreen> with WidgetsBindingObserver {
  // BGM アセットパス（ホーム画面で流れるBGM）
  static const String _homeBgmAsset = 'audio/アトリエと電脳世界.mp3';
  // ボタン押下時のSEアセットパス
  static const String _buttonPressSfxAsset = 'audio/決定ボタンを押す46.mp3';
  // 戻るボタンのSEアセットパス
  static const String _backButtonSfxAsset = 'audio/決定ボタンを押す42.mp3';

  // 0: ホーム, 1: 制限設定, 2: キャラ, 3: 総設定（チュートリアルは隠し導線から開く）
  int _selectedIndex = 0; // ホーム（リザルト）を初期表示
  bool _openTotalScreenLimitPickerOnNextOpen = false; // 次回タブ開時にスライダーを自動表示するフラグ
  bool _showGlobalWhiteFlash = false; // 画面遷移時の白フラッシュ演出フラグ
  DateTime? _lastButtonSfxAt; // ボタンSEの連打防止用タイムスタンプ
  bool _isRelogging = false; // 再ログイン処理中フラグ（二重実行防止）
  String? _loginBonusDialogShownDayKey; // ログインボーナスダイアログを表示した論理日付キー

  List<Widget> get _pages => <Widget>[
    DailyResultPage(key: _dailyResultPageKey),
    const TimeSettingsPage(),
    const PlaceholderCharactersTab(),
    GeneralSettingsTab(onOpenTutorialHidden: openTutorialHidden),
  ];

  void _onTap(int index) {
    setState(() => _selectedIndex = index);
    if (index == 0) {
      unawaited(_dailyResultPageKey.currentState?.reloadSelectedCharacter());
    }
  }

  // 外部（通知タップ等）からキャラクタータブに切り替えるメソッド。
  void switchToCharacters() {
    setState(() {
      _selectedIndex = 2;
    });
  }

  // 外部からホームタブ（DailyResultPage）に切り替えるメソッド。
  void switchToConversation() {
    setState(() {
      _selectedIndex = 0;
    });
    unawaited(_dailyResultPageKey.currentState?.reloadSelectedCharacter());
  }

  // 白フラッシュ演出でホームタブに切り替える（キャラクター変更時などに使用）。
  Future<void> flashWhiteThenShowHome() async {
    if (!mounted) return;
    setState(() {
      _showGlobalWhiteFlash = true;
    });

    await Future.delayed(const Duration(milliseconds: 90));
    if (!mounted) return;
    setState(() {
      _selectedIndex = 0;
    });

    await Future.delayed(const Duration(milliseconds: 220));
    if (!mounted) return;
    setState(() {
      _showGlobalWhiteFlash = false;
    });
  }

  // アプリ全体を再初期化する（BGM停止→画面リセット→BGM再開）。
  // キャラクター変更後や設定リセット後に呼ぶ。二重実行は _isRelogging フラグで防止。
  Future<void> relogWholeApp() async {
    if (!mounted || _isRelogging) return;
    _isRelogging = true;
    setState(() {
      _showGlobalWhiteFlash = true;
    });

    try {
      await Future.delayed(const Duration(milliseconds: 180));
      if (!mounted) return;
      await platform.invokeMethod('nativeStopBgm');
      if (!mounted) return;

      // Re-log without recreating RootScreen route to avoid GlobalKey duplication.
      setState(() {
        _selectedIndex = 0;
        _openTotalScreenLimitPickerOnNextOpen = false;
        _showGlobalWhiteFlash = false;
        _lastButtonSfxAt = null;
      });

      await _startBackgroundMusic();
      unawaited(_checkUsagePermission());
    } finally {
      _isRelogging = false;
    }
  }

  void showDailyResultFromNotification() {
    setState(() {
      _selectedIndex = 0;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _dailyResultPageKey.currentState?.triggerResultButtonFromNotification();
    });
  }

  // チュートリアルから設定画面に移動するメソッド
  void switchToSettings() {
    setState(() {
      _selectedIndex = 1;
    });
    unawaited(_dailyResultPageKey.currentState?.reloadSelectedCharacter());
  }

  void switchToTotalScreenLimitSettings() {
    setState(() {
      _selectedIndex = 1;
      _openTotalScreenLimitPickerOnNextOpen = true;
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_openTotalScreenLimitPickerOnNextOpen) return;
      setState(() {
        _openTotalScreenLimitPickerOnNextOpen = false;
      });
    });
  }

  // ホーム右上の設定ボタンから総設定タブへ移動
  void switchToGeneralSettings() {
    setState(() {
      _selectedIndex = 3;
    });
  }

  // 設定画面の隠しボタンからチュートリアルを開く（初回セットアップの再実行）。
  void openTutorialHidden() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder:
            (_) => TutorialPage(
              onOpenSettings: switchToSettings,
              onOpenCharacters: switchToCharacters,
              onOpenTotalScreenLimitSettings: switchToTotalScreenLimitSettings,
              allowClose: true,
            ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_startBackgroundMusic());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkUsagePermission();
      unawaited(_maybeShowLoginBonusDialog());
    });
  }

  // 条件が満たされた場合にログインボーナスダイアログを表示する。
  // 同じ論理日に2回表示されないよう _loginBonusDialogShownDayKey でガードする。
  // forceShow: true にすると受取済みでも強制表示（設定画面のデバッグ用）。
  Future<void> _maybeShowLoginBonusDialog({bool forceShow = false}) async {
    if (!mounted) return;

    final rewards = await loadLoginBonusRewards();
    final claimedDates = await loadLoginBonusClaimedDates();

    final eligiblePreview = await loadLoginBonusPreview();
    final canClaim = eligiblePreview != null;

    late final LoginBonusPreview preview;
    if (eligiblePreview != null) {
      preview = eligiblePreview;
    } else {
      if (!forceShow) return;

      final todayKey = await _getLogicalTodayString();
      final currentStreak = await loadLoginBonusStreak();
      final displayStreak = max(1, currentStreak);
      final reward = _loginBonusRewardForStreakDay(displayStreak, rewards);
      preview = LoginBonusPreview(
        todayKey: todayKey,
        nextStreak: displayStreak,
        rewardAffection: reward,
      );
    }

    if (!mounted) return;
    if (!forceShow && _loginBonusDialogShownDayKey == preview.todayKey) return;
    _loginBonusDialogShownDayKey = preview.todayKey;

    final pageContext = context;
    await showDialog<void>(
      context: pageContext,
      barrierDismissible: false,
      builder: (ctx) {
        bool busy = false;
        bool claiming = false;
        bool claimedNow = !canClaim;

        return StatefulBuilder(
          builder: (ctx, setLocalState) {
            final cycleDays = max(1, rewards.length);
            final todayIndex = (preview.nextStreak - 1) % cycleDays;
            final todayDate = _parseDateKeyLocal(preview.todayKey);

            String formatDate(DateTime dt) {
              final y = dt.year.toString().padLeft(4, '0');
              final m = dt.month.toString().padLeft(2, '0');
              final d = dt.day.toString().padLeft(2, '0');
              return '$y/$m/$d';
            }

            DateTime dateTimeForIndex(int index) {
              // index が todayIndex より大きい場合（未来分）は +日、
              // 小さい場合（過去分）は -日 になる。
              final diff = index - todayIndex;
              return todayDate.add(Duration(days: diff));
            }

            String dateForIndex(int index) =>
                formatDate(dateTimeForIndex(index));

            String? claimedDateFromHistory(int index) {
              if (index > todayIndex) return null;
              if (index == todayIndex) {
                return claimedNow ? dateForIndex(index) : null;
              }
              final historyIndex = claimedDates.length - (todayIndex - index);
              if (historyIndex < 0 || historyIndex >= claimedDates.length) {
                return dateForIndex(index);
              }
              return formatDate(_parseDateKeyLocal(claimedDates[historyIndex]));
            }

            Widget stampCell({required int index}) {
              final isToday = index == todayIndex;
              final isClaimedBeforeToday = index < todayIndex;
              final isClaimed = isClaimedBeforeToday || (isToday && claimedNow);
              final isAnimatingToday = isToday && claiming && !claimedNow;
              final claimedDate = claimedDateFromHistory(index);
              final stampDate = dateTimeForIndex(index);
              final stampDateStr = formatDate(stampDate);
              final tooltipText =
                  isToday
                      ? (claimedNow
                          ? '受取日: ${claimedDate ?? stampDateStr}'
                          : '本日受取可能: $stampDateStr')
                      : isClaimed
                      ? '受取日: ${claimedDate ?? stampDateStr}'
                      : '未受取';

              return Tooltip(
                message: tooltipText,
                preferBelow: false,
                child: AnimatedScale(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutBack,
                  scale: isAnimatingToday ? 1.06 : 1.0,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    width: 72,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    decoration: BoxDecoration(
                      color:
                          isClaimed
                              ? kPrimaryColor.withValues(alpha: 0.08)
                              : isAnimatingToday
                              ? const Color(0xFFFFF3C4)
                              : Colors.transparent,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color:
                            isToday
                                ? (claimedNow || isAnimatingToday
                                    ? kAccentColor
                                    : kAccentColor.withValues(alpha: 0.55))
                                : isClaimed
                                ? kPrimaryColor.withValues(alpha: 0.55)
                                : Colors.black12,
                        width: isToday ? 2.5 : 1.5,
                      ),
                      boxShadow:
                          isAnimatingToday
                              ? [
                                BoxShadow(
                                  color: kAccentColor.withValues(alpha: 0.30),
                                  blurRadius: 14,
                                  spreadRadius: 1,
                                ),
                              ]
                              : const [],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 56,
                          height: 56,
                          decoration: BoxDecoration(
                            color:
                                isClaimed
                                    ? kPrimaryColor
                                    : isAnimatingToday
                                    ? kAccentColor.withValues(alpha: 0.18)
                                    : Colors.white,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color:
                                  isToday
                                      ? kAccentColor
                                      : isClaimed
                                      ? kPrimaryColor
                                      : Colors.black26,
                              width: isToday ? 3 : 2,
                            ),
                          ),
                          child: Center(
                            child:
                                isClaimed
                                    ? const Icon(
                                      Icons.check,
                                      color: Colors.white,
                                      size: 26,
                                    )
                                    : Text(
                                      '${stampDate.day}',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w900,
                                        fontSize: 18,
                                        color:
                                            isAnimatingToday
                                                ? kAccentColor
                                                : (isToday
                                                    ? kPrimaryColor
                                                    : Colors.black54),
                                      ),
                                    ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          isToday
                              ? '今日'
                              : '${stampDate.month}/${stampDate.day}',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight:
                                isToday ? FontWeight.w900 : FontWeight.w700,
                            color: isToday ? kAccentColor : Colors.black45,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }

            return Dialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
              backgroundColor: Colors.white,
              insetPadding: const EdgeInsets.symmetric(
                horizontal: 24,
                vertical: 24,
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'ログインボーナス',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                        color: Colors.black87,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '連続${preview.nextStreak}日目',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: Colors.black54,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
                      decoration: BoxDecoration(
                        color: Colors.blueGrey.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: Colors.black12),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text(
                            'スタンプカード',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w900,
                              color: Colors.black87,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            alignment: WrapAlignment.center,
                            spacing: 10,
                            runSpacing: 10,
                            children: [
                              for (var i = 0; i < cycleDays; i++)
                                stampCell(index: i),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(
                                Icons.favorite,
                                color: kAccentColor,
                                size: 20,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                canClaim
                                    ? '本日の報酬 好感度 +${preview.rewardAffection}'
                                    : '本日受取済み',
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w900,
                                  color: kPrimaryColor,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'スタンプを長押しすると受け取り日を確認できます',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.black45, fontSize: 11),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        TextButton(
                          onPressed:
                              busy
                                  ? null
                                  : () {
                                    Navigator.of(ctx).pop();
                                  },
                          child: const Text('閉じる'),
                        ),
                        const Spacer(),
                        SizedBox(
                          height: 42,
                          width: 140,
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: kPrimaryColor,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(22),
                              ),
                            ),
                            onPressed:
                                (busy || !canClaim)
                                    ? null
                                    : () async {
                                      setLocalState(() {
                                        busy = true;
                                        claiming = true;
                                      });
                                      await Future.delayed(
                                        const Duration(milliseconds: 180),
                                      );
                                      final result =
                                          await claimLoginBonusIfAvailable();
                                      if (!mounted) return;
                                      if (result == null) {
                                        setLocalState(() {
                                          busy = false;
                                          claiming = false;
                                        });
                                        return;
                                      }
                                      setLocalState(() {
                                        claimedNow = true;
                                        claiming = false;
                                      });
                                      await Future.delayed(
                                        const Duration(milliseconds: 260),
                                      );
                                      if (!mounted) return;
                                      Navigator.of(ctx).pop();
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            'ログボ 好感度 +${result.rewardAffection}（現在 ${result.currentAffection}）',
                                          ),
                                        ),
                                      );
                                    },
                            child:
                                busy
                                    ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                    : Text(
                                      canClaim ? '受け取る' : '受取済',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w900,
                                      ),
                                    ),
                          ),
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
  }

  // スタンプカード（ログインボーナスダイアログ）を強制表示する（設定画面から呼ぶ）。
  Future<void> showStampCard() async {
    await _maybeShowLoginBonusDialog(forceShow: true);
  }

  // アプリのライフサイクル変化を検知するコールバック（WidgetsBindingObserver）。
  // resumed: BGM再開 + データリロード
  // それ以外: BGM停止
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        unawaited(_startBackgroundMusic());
        unawaited(_dailyResultPageKey.currentState?.runMaintenanceAndReload());
        break;
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        unawaited(platform.invokeMethod('nativeStopBgm'));
        break;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(platform.invokeMethod('nativeStopBgm'));
    super.dispose();
  }

  // ホームBGMをネイティブ（MediaPlayer）で再生する。
  // すでに再生中の場合はネイティブ側で重複再生しない実装になっている。
  Future<void> _startBackgroundMusic() async {
    try {
      await platform.invokeMethod('nativePlayBgm', {
        'asset': _homeBgmAsset,
        'volume': 0.35,
      });
    } catch (e) {
      debugPrint('Failed to start home BGM: $e');
    }
  }

  // ボタンSEを再生する。80ms以内の連打は無視してSEの重複再生を防ぐ。
  Future<void> _playButtonPressSfx(String assetPath) async {
    final now = DateTime.now();
    if (_lastButtonSfxAt != null &&
        now.difference(_lastButtonSfxAt!) < const Duration(milliseconds: 80)) {
      return;
    }
    _lastButtonSfxAt = now;

    try {
      await platform.invokeMethod('nativePlayEffect', {
        'asset': assetPath,
        'volume': 1.0,
      });
    } catch (e) {
      debugPrint('play button sfx error: $e');
    }
  }

  String _getBackgroundImage() {
    return 'assets/images/background/osikari_haikei_Lv1.png';
  }

  // アプリ起動時に「使用状況へのアクセス」権限があるかを確認する。
  // 権限がなければ Snackbar で通知し、許可ダイアログを表示する。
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

  // 「使用状況へのアクセス」権限が必要である旨のダイアログを表示し、
  // ユーザーが「設定を開く」を選択した場合に Android の権限設定画面を開く。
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

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) {
        final topInset = MediaQuery.of(context).padding.top;
        final isBackButtonLikeTap =
            event.position.dx <= 96 && event.position.dy <= topInset + 88;
        unawaited(
          _playButtonPressSfx(
            isBackButtonLikeTap ? _backButtonSfxAsset : _buttonPressSfxAsset,
          ),
        );
      },
      child: Scaffold(
        body: Stack(
          children: [
            Container(
              decoration: BoxDecoration(
                image: DecorationImage(
                  image: AssetImage(_getBackgroundImage()),
                  fit: BoxFit.cover,
                ),
              ),
              child: SafeArea(
                child:
                    _selectedIndex >= _pages.length
                        ? Center(
                          child: Text(
                            'Error: Invalid index $_selectedIndex of ${_pages.length} pages',
                          ),
                        )
                        : IndexedStack(index: _selectedIndex, children: _pages),
              ),
            ),
            Positioned.fill(
              child: IgnorePointer(
                ignoring: true,
                child: AnimatedOpacity(
                  opacity: _showGlobalWhiteFlash ? 1 : 0,
                  duration: Duration(
                    milliseconds: _showGlobalWhiteFlash ? 90 : 3000,
                  ),
                  curve:
                      _showGlobalWhiteFlash
                          ? Curves.easeOut
                          : Curves.easeOutCubic,
                  child: const ColoredBox(color: Colors.white),
                ),
              ),
            ),
          ],
        ),
        bottomNavigationBar:
            _selectedIndex == 0
                ? null
                : NavigationBar(
                  selectedIndex: _selectedIndex,
                  onDestinationSelected: _onTap,
                  destinations: const [
                    NavigationDestination(
                      icon: Icon(Icons.home_outlined),
                      label: 'ホーム',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.settings_outlined),
                      label: '時間設定',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.person_outline),
                      label: 'キャラ',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.tune_outlined),
                      label: '総設定',
                    ),
                  ],
                ),
        floatingActionButton: null,
      ),
    );
  }
}
