part of '../main.dart';

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    // SettingsPage がある前提。もし SettingsPage のコンストラクタが const なら const を付けても可。
    return SettingsPage();
  }
}

// 会話ページ: 通知タップ時の遷移先として使用するキャラクターとの対話画面。
// overLimitAppName 等が渡された場合は制限超過の警告メッセージを初期表示する。
class ConversationPage extends StatefulWidget {
  final String characterId; // 表示するキャラクターID
  final String? imageUrl; // 通知から渡されるキャラクター画像URL（任意）
  // Over-limit info passed from notification (optional)
  final String? overLimitAppName; // 制限を超えたアプリ名
  final String? overLimitAppKey; // 制限を超えたアプリキー
  final int? currentUsageMillis; // 現在の使用時間（ミリ秒）
  final int? limitMinutes; // 設定した制限時間（分）

  const ConversationPage({
    super.key,
    required this.characterId,
    this.imageUrl,
    this.overLimitAppName,
    this.overLimitAppKey,
    this.currentUsageMillis,
    this.limitMinutes,
  });

  @override
  State<ConversationPage> createState() => _ConversationPageState();
}

class _ConversationPageState extends State<ConversationPage> {
  final List<String> _messages = []; // 表示するメッセージリスト
  // TTS for character voice (used for 飛燕)
  // Note: flutter_tts package must be added to pubspec.yaml
  FlutterTts? _flutterTts; // テキスト読み上げエンジン（現在は飛燕用）
  bool _hasSpokenOverLimit = false; // 制限超過メッセージを読み上げ済みかどうか
  final AudioPlayer _audioPlayer = AudioPlayer(); // ボイスファイル再生用プレイヤー
  bool _hasPlayedHienAudio = false; // 飛燕の音声を再生済みかどうか

  @override
  void initState() {
    super.initState();
    if (widget.overLimitAppName != null && widget.limitMinutes != null) {
      _messages.add(
        '${widget.overLimitAppName} の使用時間が上限 (${widget.limitMinutes} 分) を超えています。まずは深呼吸して、少し休憩しましょう。',
      );
    } else {
      _messages.add('通知を開いてくれてありがとう。ここから会話を始めよう。');
    }
  }

  Future<Map<String, String?>> _loadSelected() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString('selected_character');
      // Prefer the explicit characterId passed to this page. Only fall back to saved default when
      // the passed characterId is missing or set to the placeholder 'default'.
      final bool hasExplicit =
          widget.characterId.isNotEmpty && widget.characterId != 'default';
      final String display =
          hasExplicit
              ? widget.characterId
              : ((saved != null && saved.isNotEmpty)
                  ? saved
                  : widget.characterId);
      final String? asset = _assetForId(display);
      return {'name': display, 'asset': asset};
    } catch (_) {
      final String display = widget.characterId;
      return {'name': display, 'asset': _assetForId(display)};
    }
  }

  // キャラクターIDから立ち絵アセットパスを返す（ConversationPage 専用版）。
  // _DailyResultPageState._assetForCharacter と同様のロジックだが独立して定義されている。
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
    if (id == '飛燕' || lower.contains('飛燕') || lower.contains('hien')) {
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

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, String?>>(
      future: _loadSelected(),
      builder: (context, snap) {
        final data = snap.data;
        final asset = data != null ? data['asset'] : null;
        return Scaffold(
          backgroundColor: const Color(0xFFF7F7F7),
          body: Padding(
            padding: EdgeInsets.only(
              top: MediaQuery.of(context).size.height * 0.05,
            ),
            child: Column(
              children: [
                // If over-limit info is present, show a character-specific banner
                if (widget.overLimitAppName != null &&
                    widget.limitMinutes != null)
                  Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: Card(
                      color: Colors.yellow.shade100,
                      child: Padding(
                        padding: const EdgeInsets.all(12.0),
                        child: Builder(
                          builder: (context) {
                            final msg = _overLimitMessage(
                              widget.characterId,
                              widget.overLimitAppName!,
                              widget.overLimitAppKey,
                              widget.currentUsageMillis,
                              widget.limitMinutes!,
                            );
                            // If this is Hien (飛燕) and we haven't played the audio yet, try asset playback first
                            WidgetsBinding.instance.addPostFrameCallback((
                              _,
                            ) async {
                              final bool isHien =
                                  (widget.characterId.contains('飛燕') ||
                                      widget.characterId.toLowerCase().contains(
                                        'hien',
                                      ));
                              if (isHien && !_hasPlayedHienAudio) {
                                try {
                                  // Attempt to maximize playback volume from the app side.
                                  // Note: most audio APIs clamp volume to 0.0..1.0 (device/system max).
                                  // To get louder than the system maximum you'd need to preprocess the
                                  // audio file (increase amplitude) or change device volume via native APIs.
                                  try {
                                    await _audioPlayer.setVolume(
                                      1.0,
                                    ); // max application-side volume
                                  } catch (e) {
                                    // ignore if setVolume isn't supported on the platform/version
                                    debugPrint(
                                      'setVolume failed or unsupported: $e',
                                    );
                                  }

                                  await _audioPlayer.play(
                                    AssetSource(hienScoldVoiceAsset),
                                  );
                                  _hasPlayedHienAudio = true;
                                } catch (e) {
                                  debugPrint(
                                    'Audio playback failed, falling back to TTS: $e',
                                  );
                                  // Fallback to TTS
                                  if (!_hasSpokenOverLimit) {
                                    try {
                                      _flutterTts ??= FlutterTts();
                                      await _flutterTts?.setLanguage('ja-JP');
                                      await _flutterTts?.setSpeechRate(0.9);
                                      // Make TTS as loud as possible (0.0..1.0)
                                      try {
                                        await _flutterTts?.setVolume(1.0);
                                      } catch (e) {
                                        debugPrint('TTS setVolume failed: $e');
                                      }
                                      await _flutterTts?.speak(msg);
                                      _hasSpokenOverLimit = true;
                                    } catch (e) {
                                      debugPrint('TTS speak error: $e');
                                    }
                                  }
                                }
                              }
                            });

                            return Text(
                              msg,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),

                if (asset != null)
                  Padding(
                    padding: const EdgeInsets.all(12.0),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: SizedBox(
                        width: double.infinity,
                        height: 260,
                        child: Center(
                          child: Image.asset(
                            asset,
                            width: double.infinity,
                            height: 260,
                            fit: BoxFit.contain,
                            errorBuilder:
                                (context, error, stackTrace) => Container(
                                  width: double.infinity,
                                  height: 260,
                                  color: Colors.grey.shade200,
                                  child: const Center(
                                    child: Icon(
                                      Icons.broken_image,
                                      size: 48,
                                      color: Colors.black45,
                                    ),
                                  ),
                                ),
                          ),
                        ),
                      ),
                    ),
                  ),

                if (asset == null)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.black12),
                      ),
                      child: const Text(
                        'キャラクター画像を読み込めませんでした。メッセージはこのまま確認できます。',
                        style: TextStyle(fontSize: 13, color: Colors.black54),
                      ),
                    ),
                  ),

                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: _messages.length,
                    itemBuilder: (context, i) {
                      final m = _messages[i];
                      return Align(
                        alignment: Alignment.centerLeft,
                        child: Card(
                          child: Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Text(m),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // キャラクターごとに異なる制限超過メッセージを返す。
  // キャラクターのセリフ調に合わせてそれぞれカスタマイズされている。
  String _overLimitMessage(
    String characterId,
    String appName,
    String? appKey,
    int? currentUsage,
    int limitMinutes,
  ) {
    // Customize messages per character
    if (characterId.contains('夜雲') ||
        characterId.toLowerCase().contains('yorugumo')) {
      return '$appName の制限が超えているよ。ちょっと休もうか？';
    }
    if (characterId.contains('琴野') || characterId.contains('胡兎')) {
      return '$appName の時間オーバーだよ！今すぐ気をつけてね';
    }
    if (characterId.contains('飛燕') ||
        characterId.toLowerCase().contains('hien')) {
      return '$appName の制限を超えてるじゃないすかぁ。';
    }
    // Default message
    return '$appName の制限が超えています（上限 $limitMinutes 分）。';
  }

  @override
  void dispose() {
    try {
      _audioPlayer.stop();
      _audioPlayer.dispose();
    } catch (_) {}
    try {
      _flutterTts?.stop();
    } catch (_) {}
    super.dispose();
  }
}
