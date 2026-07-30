part of '../main.dart';

class _StartupSplashGate extends StatefulWidget {
  const _StartupSplashGate();

  @override
  State<_StartupSplashGate> createState() => _StartupSplashGateState();
}

class _StartupSplashGateState extends State<_StartupSplashGate> {
  bool _ready = false; // true になると RootScreen を表示する
  final AudioPlayer _startupVoicePlayer = AudioPlayer(); // 起動ボイス再生用プレイヤー

  @override
  void initState() {
    super.initState();
    unawaited(_playStartupVoice());
    Future.delayed(const Duration(seconds: 3), () {
      if (!mounted) return;
      unawaited(_startupVoicePlayer.stop());
      setState(() {
        _ready = true;
      });
    });
  }

  Future<void> _playStartupVoice() async {
    try {
      await _startupVoicePlayer.play(AssetSource('audio/推しかり！起動ボイス.wav'));
    } catch (e) {
      debugPrint('startup voice play error: $e');
    }
  }

  @override
  void dispose() {
    unawaited(_startupVoicePlayer.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_ready) {
      return RootScreen(key: rootScreenKey);
    }

    return const _StartupSplashScreen();
  }
}

// 起動中に表示するスプラッシュ画面。アイコン + バージョン文字列を中央に表示する。
class _StartupSplashScreen extends StatelessWidget {
  const _StartupSplashScreen();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(22),
              child: Image.asset(
                'assets/icon.png',
                width: 120,
                height: 120,
                fit: BoxFit.cover,
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'alpha test version',
              style: TextStyle(
                color: Colors.black87,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
