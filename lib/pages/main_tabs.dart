part of '../main.dart';

class PlaceholderHomeTab extends StatelessWidget {
  const PlaceholderHomeTab({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Text(
          'ホームコンテンツをここに追加します',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      ),
    );
  }
}

// キャラクター選択タブ。スワイプで5体のキャラクターを切り替えて選択できる。
// 無限スクロール実現のため PageController に _loopSeed * キャラ数のオフセットを乗せている。
class PlaceholderCharactersTab extends StatefulWidget {
  const PlaceholderCharactersTab({super.key});

  @override
  State<PlaceholderCharactersTab> createState() =>
      _PlaceholderCharactersTabState();
}

class _PlaceholderCharactersTabState extends State<PlaceholderCharactersTab> {
  // 選択可能なキャラクター一覧（id/表示名/キャッチコピー/立ち絵アセット）
  static const List<Map<String, String>> _characters = [
    {
      'id': '星響',
      'name': '星響',
      'subtitle': '夜空に憧れる少女ひびき',
      'asset': 'assets/images/characters/hibiki.png',
    },
    {
      'id': '飛燕',
      'name': '飛燕',
      'subtitle': '推しかりを造りし者',
      'asset': 'assets/images/characters/hien.png',
    },
    {
      'id': '秘書ちゃん',
      'name': '秘書ちゃん',
      'subtitle': 'クールな秘書',
      'asset': 'assets/images/characters/hisyo.png',
    },
    {
      'id': '天野 ゆら',
      'name': '天野 ゆら',
      'subtitle': 'やわらかな微笑みの見守り役',
      'asset': 'assets/images/characters/amno yura/amno yur No3.png',
    },
    {
      'id': '秘書１',
      'name': 'マユカ',
      'subtitle': 'できる秘書',
      'asset': 'assets/characters/秘書１/立ち絵/「推しかり」内立ち絵清書1(原寸)_20260510.png',
    },
  ];

  // 無限ループ用オフセット（_loopSeed × キャラ数を初期ページとして無限スクロールを実現）
  static const int _loopSeed = 10000;
  late final PageController _pageController;
  int _currentPage = 0; // 現在表示中のキャラクターインデックス（0〜4）
  String? _savedCharacterId; // SharedPreferences に保存済みのキャラクターID

  @override
  void initState() {
    super.initState();
    _pageController = PageController(
      viewportFraction: 0.82,
      initialPage: _characters.length * _loopSeed,
    );
    unawaited(_loadSelectedCharacter());
  }

  // 保存済みのキャラクターIDを読み込み、対応するページを表示する。
  Future<void> _loadSelectedCharacter() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString('selected_character') ?? '星響';
      final idx = _characters.indexWhere((c) => c['id'] == saved);
      final nextIndex = idx >= 0 ? idx : 0;
      if (!mounted) return;
      setState(() {
        _savedCharacterId = saved;
        _currentPage = nextIndex;
      });
      final loopStart = _characters.length * _loopSeed;
      _pageController.jumpToPage(loopStart + nextIndex);
    } catch (e) {
      debugPrint('load selected character error: $e');
    }
  }

  // 現在ページのキャラクターをアクティブキャラクターとして保存し、
  // ホーム画面（DailyResultPage）にキャラクター変更を反映させる。
  Future<void> _applyCurrentCharacter() async {
    final selected = _characters[_currentPage]['id']!;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('selected_character', selected);
      if (!mounted) return;
      setState(() {
        _savedCharacterId = selected;
      });
      unawaited(_dailyResultPageKey.currentState?.reloadSelectedCharacter());
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('$selected を選択しました')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('保存に失敗しました: $e')));
    }
  }

  void _moveCharacterPage(int delta) {
    final basePage =
        _pageController.hasClients
            ? (_pageController.page?.round() ??
                (_characters.length * _loopSeed + _currentPage))
            : (_characters.length * _loopSeed + _currentPage);
    _pageController.animateToPage(
      basePage + delta,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final current = _characters[_currentPage];
    final bool isAlreadySelected = current['id'] == _savedCharacterId;

    return Scaffold(
      body: Column(
        children: [
          const SizedBox(height: 16),
          Text(
            '現在の選択: ${_savedCharacterId ?? '読み込み中...'}',
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: Colors.black87,
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: Row(
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: IconButton(
                    onPressed: () => _moveCharacterPage(-1),
                    icon: const Text(
                      '＜',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: PageView.builder(
                    controller: _pageController,
                    onPageChanged: (index) {
                      setState(() {
                        _currentPage = index % _characters.length;
                      });
                    },
                    itemBuilder: (context, index) {
                      final char = _characters[index % _characters.length];
                      final bool active =
                          (index % _characters.length) == _currentPage;
                      return AnimatedScale(
                        duration: const Duration(milliseconds: 180),
                        scale: active ? 1.0 : 0.95,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 10,
                          ),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color:
                                    active
                                        ? Colors.white.withValues(alpha: 0.85)
                                        : Colors.white.withValues(alpha: 0.35),
                                width: active ? 2 : 1,
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Expanded(
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(12),
                                      child: Image.asset(
                                        char['asset']!,
                                        fit: BoxFit.contain,
                                        errorBuilder:
                                            (_, __, ___) => const Icon(
                                              Icons.person,
                                              size: 96,
                                              color: Colors.black38,
                                            ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  Text(
                                    char['name']!,
                                    style: const TextStyle(
                                      fontSize: 22,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    char['subtitle']!,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      color: Colors.black54,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: IconButton(
                    onPressed: () => _moveCharacterPage(1),
                    icon: const Text(
                      '＞',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(_characters.length, (i) {
              return Container(
                margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                width: i == _currentPage ? 20 : 8,
                height: 8,
                decoration: BoxDecoration(
                  color: i == _currentPage ? kAccentColor : Colors.black26,
                  borderRadius: BorderRadius.circular(8),
                ),
              );
            }),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            child: SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton(
                onPressed: isAlreadySelected ? null : _applyCurrentCharacter,
                child: Text(
                  isAlreadySelected ? 'このキャラを使用中' : 'このキャラにする！',
                  style: const TextStyle(fontSize: 16),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class PlaceholderStoreTab extends StatelessWidget {
  const PlaceholderStoreTab({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Text(
          'ストア画面をここに実装します',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      ),
    );
  }
}

// 「総設定」タブ。制限設定・設定詳細などへのナビゲーションボタンをリストで表示する。
class GeneralSettingsTab extends StatelessWidget {
  final VoidCallback? onOpenTutorialHidden;

  const GeneralSettingsTab({super.key, this.onOpenTutorialHidden});

  Future<bool?> _requestDeveloperPassword(BuildContext context) async {
    var password = '';
    return showDialog<bool>(
      context: context,
      builder:
          (dialogContext) => AlertDialog(
            title: const Text('開発者ページ'),
            content: TextField(
              autofocus: true,
              obscureText: true,
              keyboardType: TextInputType.number,
              maxLength: 4,
              onChanged: (value) => password = value,
              decoration: const InputDecoration(
                labelText: 'パスワード',
                hintText: '4桁のパスワードを入力',
              ),
              onSubmitted:
                  (_) => Navigator.of(
                    dialogContext,
                  ).pop(password == '0815'),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('キャンセル'),
              ),
              FilledButton(
                onPressed:
                    () => Navigator.of(
                      dialogContext,
                    ).pop(password == '0815'),
                child: const Text('開く'),
              ),
            ],
          ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = <String>[
      '開発者ページ',
      'アカウント情報',
      'お知らせ',
      '通知',
      '設定',
      'フィードバック、お問い合わせ',
    ];

    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ...items.map((title) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: SizedBox(
                  width: 180,
                  height: 48,
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      backgroundColor: Colors.white,
                      side: const BorderSide(color: Colors.black45, width: 2),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(4),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    onPressed: () async {
                      if (title == '開発者ページ') {
                        final authenticated = await _requestDeveloperPassword(
                          context,
                        );
                        if (!context.mounted) return;
                        if (authenticated == null) return;
                        if (!authenticated) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('パスワードが違います')),
                          );
                          return;
                        }
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder:
                                (_) => SettingsPage(
                                  onOpenTutorialHidden: onOpenTutorialHidden,
                                ),
                          ),
                        );
                        return;
                      }
                      if (title == 'アカウント情報') {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const _AccountInformationPage(),
                          ),
                        );
                        return;
                      }
                      if (title == '通知') {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const _NotificationSettingsPage(),
                          ),
                        );
                        return;
                      }
                      if (title == '設定') {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const SettingsDetailPage(),
                          ),
                        );
                        return;
                      }
                      ScaffoldMessenger.of(
                        context,
                      ).showSnackBar(SnackBar(content: Text('$title は準備中です')));
                    },
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.black87),
                    ),
                  ),
                ),
              );
            }),
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: onOpenTutorialHidden,
              icon: const Icon(Icons.school_outlined, size: 18),
              label: const Text('チュートリアル'),
            ),
          ],
        ),
      ),
    );
  }
}

class _AccountInformationPage extends StatelessWidget {
  const _AccountInformationPage();

  Widget _background({required Widget child}) {
    return Container(
      decoration: const BoxDecoration(
        image: DecorationImage(
          image: AssetImage(
            'assets/images/background/osikari_haikei_Lv1.png',
          ),
          fit: BoxFit.cover,
        ),
      ),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(title: const Text('アカウント情報')),
      body: _background(
        child:
          user == null
              ? const Center(child: Text('ログインしていません'))
              : FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                future:
                    FirebaseFirestore.instance
                        .collection('users')
                        .doc(user.uid)
                        .get(),
                builder: (context, snapshot) {
                  final profileName =
                      snapshot.data?.data()?['displayName']?.toString();
                  final displayName =
                      (profileName != null && profileName.trim().isNotEmpty)
                          ? profileName
                          : (user.displayName?.trim().isNotEmpty ?? false)
                          ? user.displayName!
                          : '未設定';
                  return ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      const Icon(
                        Icons.account_circle,
                        size: 88,
                        color: Color(0xFF6366F1),
                      ),
                      const SizedBox(height: 16),
                      Card(
                        child: Column(
                          children: [
                            ListTile(
                              leading: const Icon(Icons.badge_outlined),
                              title: const Text('表示名'),
                              subtitle: Text(displayName),
                            ),
                            const Divider(height: 1),
                            ListTile(
                              leading: const Icon(Icons.email_outlined),
                              title: const Text('メールアドレス'),
                              subtitle: Text(user.email ?? '未登録'),
                            ),
                            const Divider(height: 1),
                            ListTile(
                              leading: const Icon(Icons.login),
                              title: const Text('ログイン方法'),
                              subtitle: Text(
                                user.isAnonymous ? '匿名アカウント' : 'Googleアカウント',
                              ),
                            ),
                            const Divider(height: 1),
                            ListTile(
                              leading: const Icon(Icons.fingerprint),
                              title: const Text('ユーザーID'),
                              subtitle: SelectableText(user.uid),
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
      ),
    );
  }
}

class _NotificationSettingsPage extends StatefulWidget {
  const _NotificationSettingsPage();

  @override
  State<_NotificationSettingsPage> createState() =>
      _NotificationSettingsPageState();
}

class _NotificationSettingsPageState
    extends State<_NotificationSettingsPage> {
  bool _loading = true;
  bool _allowed = false;
  bool _hardModeEnabled = false;
  bool _hasOverlayPermission = false;
  TimeOfDay? _resultTime;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final allowed = await AwesomeNotifications().isNotificationAllowed();
    final resultTime = await loadDailyResultNotificationTime();
    final prefs = await SharedPreferences.getInstance();
    final hardModeEnabled = prefs.getBool('hard_mode_enabled') ?? false;
    var hasOverlayPermission = false;
    try {
      hasOverlayPermission =
          await platform.invokeMethod('hasOverlayPermission') == true;
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _allowed = allowed;
      _hardModeEnabled = hardModeEnabled;
      _hasOverlayPermission = hasOverlayPermission;
      _resultTime = resultTime;
      _loading = false;
    });
  }

  Future<void> _requestPermission() async {
    await AwesomeNotifications().requestPermissionToSendNotifications();
    await _load();
  }

  Future<void> _pickResultTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _resultTime ?? const TimeOfDay(hour: 21, minute: 0),
    );
    if (picked == null || !mounted) return;
    await scheduleDailyResultNotification(picked);
    if (!mounted) return;
    setState(() => _resultTime = picked);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('リザルト通知を ${picked.format(context)} に設定しました')),
    );
  }

  Future<void> _setHardModeEnabled(bool enabled) async {
    if (enabled && !_hasOverlayPermission) {
      final openSettings = await showDialog<bool>(
        context: context,
        builder:
            (dialogContext) => AlertDialog(
              title: const Text('オーバーレイ権限が必要です'),
              content: const Text(
                'ハードモードでは、制限時間を超えたときに警告画面を他のアプリより前面に表示します。\n\n'
                '使用するには「他のアプリの上に表示」の権限を許可してください。',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('キャンセル'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  child: const Text('設定を開く'),
                ),
              ],
            ),
      );
      if (openSettings != true || !mounted) return;
      try {
        await platform.invokeMethod('requestOverlayPermission');
        await Future<void>.delayed(const Duration(milliseconds: 500));
        _hasOverlayPermission =
            await platform.invokeMethod('hasOverlayPermission') == true;
      } catch (_) {
        _hasOverlayPermission = false;
      }
      if (!mounted) return;
      if (!_hasOverlayPermission) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('オーバーレイ権限を許可するとONにできます')),
        );
        return;
      }
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('hard_mode_enabled', enabled);
    if (!mounted) return;
    setState(() => _hardModeEnabled = enabled);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(enabled ? 'ハードモードをONにしました' : 'ハードモードをOFFにしました')),
    );
  }

  Widget _background({required Widget child}) {
    return Container(
      decoration: const BoxDecoration(
        image: DecorationImage(
          image: AssetImage(
            'assets/images/background/osikari_haikei_Lv1.png',
          ),
          fit: BoxFit.cover,
        ),
      ),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(title: const Text('通知設定')),
      body: _background(
        child:
          _loading
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Card(
                    child: ListTile(
                      leading: Icon(
                        _allowed
                            ? Icons.notifications_active
                            : Icons.notifications_off_outlined,
                        color: _allowed ? Colors.green : Colors.orange,
                      ),
                      title: const Text('通知権限'),
                      subtitle: Text(_allowed ? '許可されています' : '許可されていません'),
                      trailing:
                          _allowed
                              ? const Icon(Icons.check_circle, color: Colors.green)
                              : FilledButton(
                                onPressed: _requestPermission,
                                child: const Text('許可する'),
                              ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.schedule),
                      title: const Text('リザルト通知の時間'),
                      subtitle: Text(
                        _resultTime?.format(context) ?? '未設定',
                      ),
                      trailing: TextButton(
                        onPressed: _pickResultTime,
                        child: const Text('変更'),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Card(
                    color:
                        _hardModeEnabled
                            ? const Color(0xFFFFF3E0)
                            : null,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 8, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                _hardModeEnabled
                                    ? Icons.local_fire_department
                                    : Icons.notifications_outlined,
                                color:
                                    _hardModeEnabled
                                        ? Colors.deepOrange
                                        : Colors.black54,
                              ),
                              const SizedBox(width: 12),
                              const Expanded(
                                child: Text(
                                  'ハードモード',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                              Switch(
                                value: _hardModeEnabled,
                                onChanged: _setHardModeEnabled,
                                activeColor: Colors.deepOrange,
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _hardModeEnabled
                                ? 'ON：制限時間を超えると、警告画面を強制的に前面へ表示します。'
                                : 'OFF：制限時間を超えたときは、通常の通知でお知らせします。',
                            style: const TextStyle(
                              height: 1.5,
                              color: Colors.black54,
                            ),
                          ),
                          if (_hardModeEnabled &&
                              !_hasOverlayPermission) ...[
                            const SizedBox(height: 8),
                            const Text(
                              '「他のアプリの上に表示」の権限が必要です',
                              style: TextStyle(
                                color: Colors.orange,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

// 会話タブ: キャラクター一覧を表示し、タップで ConversationPage（会話画面）を開く。
// 現在は一覧形式のリストで実装されている。
class ConversationTab extends StatelessWidget {
  const ConversationTab({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Card(
            color: Colors.white.withValues(alpha: 0.60),
            child: ListTile(
              leading: const CircleAvatar(child: Text('響')),
              title: const Text('星響'),
              subtitle: const Text('夜空に憧れる少女ひびき'),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const ConversationPage(characterId: '星響'),
                  ),
                );
              },
            ),
          ),
          Card(
            color: Colors.white.withValues(alpha: 0.60),
            child: ListTile(
              leading: const CircleAvatar(child: Text('飛')),
              title: const Text('飛燕'),
              subtitle: const Text('風が呼んでいる'),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const ConversationPage(characterId: '飛燕'),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// --- 追加: キャラクター詳細ページ（通知で遷移） ---
class CharacterDetailPage extends StatelessWidget {
  final String characterId;
  final String? imageUrl;

  const CharacterDetailPage({
    super.key,
    required this.characterId,
    this.imageUrl,
  });

  @override
  Widget build(BuildContext context) {
    final resolvedImageUrl =
        imageUrl ??
        'https://via.placeholder.com/600x600.png?text=${Uri.encodeComponent("キャラ:$characterId")}';
    return Scaffold(
      appBar: AppBar(title: const Text('キャラ詳細')),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Builder(
                builder: (context) {
                  // Determine if we should show the bundled asset for this character
                  final img = imageUrl;
                  final bool isYorugumoId =
                      characterId == '星響' ||
                      characterId == 'hibiki' ||
                      characterId == 'hibiki';
                  if (isYorugumoId) {
                    return Image.asset(
                      'assets/images/characters/hibiki.png',
                      width: double.infinity,
                      height: 360,
                      fit: BoxFit.contain,
                      errorBuilder:
                          (context, error, stackTrace) => Container(
                            width: double.infinity,
                            height: 360,
                            color: Colors.grey.shade200,
                            child: const Center(
                              child: Icon(
                                Icons.broken_image,
                                size: 64,
                                color: Colors.black45,
                              ),
                            ),
                          ),
                    );
                  }

                  if (characterId == '秘書１') {
                    return Image.asset(
                      'assets/characters/秘書１/立ち絵/「推しかり」内立ち絵清書1(原寸)_20260510.png',
                      width: double.infinity,
                      height: 360,
                      fit: BoxFit.contain,
                      errorBuilder:
                          (context, error, stackTrace) => Container(
                            width: double.infinity,
                            height: 360,
                            color: Colors.grey.shade200,
                            child: const Center(
                              child: Icon(
                                Icons.broken_image,
                                size: 64,
                                color: Colors.black45,
                              ),
                            ),
                          ),
                    );
                  }

                  // 新キャラ: 秘書ちゃん のバンドル画像を優先表示
                  final bool isHisho =
                      characterId == '秘書ちゃん' ||
                      characterId.toLowerCase().contains('hisyo') ||
                      characterId.toLowerCase().contains('hisho');
                  if (isHisho) {
                    return Image.asset(
                      'assets/images/characters/hisyo.png',
                      width: double.infinity,
                      height: 360,
                      fit: BoxFit.contain,
                      errorBuilder:
                          (context, error, stackTrace) => Container(
                            width: double.infinity,
                            height: 360,
                            color: Colors.grey.shade200,
                            child: const Center(
                              child: Icon(
                                Icons.broken_image,
                                size: 64,
                                color: Colors.black45,
                              ),
                            ),
                          ),
                    );
                  }

                  final bool isYura =
                      characterId == '天野 ゆら' ||
                      characterId.contains('天野') ||
                      characterId.contains('ゆら') ||
                      (characterId.toLowerCase().contains('amno') &&
                          characterId.toLowerCase().contains('yura'));
                  if (isYura) {
                    return Image.asset(
                      'assets/images/characters/amno yura/amno yur No3.png',
                      width: double.infinity,
                      height: 360,
                      fit: BoxFit.contain,
                      errorBuilder:
                          (context, error, stackTrace) => Container(
                            width: double.infinity,
                            height: 360,
                            color: Colors.grey.shade200,
                            child: const Center(
                              child: Icon(
                                Icons.broken_image,
                                size: 64,
                                color: Colors.black45,
                              ),
                            ),
                          ),
                    );
                  }

                  // 新キャラ: 飛燕 のバンドル画像を優先表示
                  final bool isHien =
                      characterId == '飛燕' ||
                      characterId.toLowerCase().contains('飛燕') ||
                      characterId.toLowerCase().contains('hien');
                  if (isHien) {
                    return Image.asset(
                      'assets/images/characters/hien.png',
                      width: double.infinity,
                      height: 360,
                      fit: BoxFit.contain,
                      errorBuilder:
                          (context, error, stackTrace) => Container(
                            width: double.infinity,
                            height: 360,
                            color: Colors.grey.shade200,
                            child: const Center(
                              child: Icon(
                                Icons.broken_image,
                                size: 64,
                                color: Colors.black45,
                              ),
                            ),
                          ),
                    );
                  }

                  if (img != null && img.startsWith('asset://')) {
                    final assetPath = img.substring('asset://'.length);
                    return Image.asset(
                      assetPath,
                      width: double.infinity,
                      height: 360,
                      fit: BoxFit.contain,
                      errorBuilder:
                          (context, error, stackTrace) => Container(
                            width: double.infinity,
                            height: 360,
                            color: Colors.grey.shade200,
                            child: const Center(
                              child: Icon(
                                Icons.broken_image,
                                size: 64,
                                color: Colors.black45,
                              ),
                            ),
                          ),
                    );
                  }

                  return Image.network(
                    resolvedImageUrl,
                    width: double.infinity,
                    height: 360,
                    fit: BoxFit.contain,
                    // ネットワークや DNS エラーで例外が発生してもクラッシュしないようフォールバックを表示する
                    errorBuilder: (
                      BuildContext context,
                      Object error,
                      StackTrace? stackTrace,
                    ) {
                      // ログとしてエラー内容を出力（デバッグ用）
                      debugPrint('Image.network error: $error');
                      return Container(
                        width: double.infinity,
                        height: 360,
                        color: Colors.grey.shade200,
                        child: const Center(
                          child: Icon(
                            Icons.broken_image,
                            size: 64,
                            color: Colors.black45,
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
            const SizedBox(height: 12),

            // （注）小さい二次表示は削除しました。メイン画像のみを表示します。
            Text(
              'Name : $characterId',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: () async {
                try {
                  final prefs = await SharedPreferences.getInstance();
                  await prefs.setString('selected_character', characterId);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('このキャラを既定に設定しました')),
                    );
                  }
                } catch (e) {
                  debugPrint('prefs error: $e');
                }
              },
              child: const Text('このキャラに設定'),
            ),
            const SizedBox(height: 8),
            ElevatedButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('閉じる'),
            ),
          ],
        ),
      ),
    );
  }
}
