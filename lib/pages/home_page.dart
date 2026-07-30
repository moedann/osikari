import 'package:flutter/material.dart';
import 'limit_page.dart';
import 'gacha_page.dart';
import 'shop_page.dart';
import 'mission_page.dart';
import 'settings_page.dart';

class HomePage extends StatefulWidget {
  const HomePage({Key? key}) : super(key: key);

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage>
    with SingleTickerProviderStateMixin {
  late AnimationController _pulseController;
  int coins = 0;
  double affectionLevel = 100.0; // 興味度 (0-100)
  int watchTimeMinutes = 150; // 観測時間（分）
  bool goalAchieved = true;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      duration: const Duration(milliseconds: 1500),
      vsync: this,
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  String _formatWatchTime(int minutes) {
    final hours = minutes ~/ 60;
    final mins = minutes % 60;
    return '${hours}時間${mins}分';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          // 背景画像
          Positioned.fill(
            child: Image.asset(
              'assets/images/background/osikari_haikei_Lv1.png',
              fit: BoxFit.cover,
            ),
          ),

          // メインコンテンツ
          SafeArea(
            child: Column(
              children: [
                // トップバー
                _buildTopBar(),

                const SizedBox(height: 20),

                // メインコンテンツ
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      // 吹き出しとキャラクター
                      _buildCharacterSection(),

                      const SizedBox(height: 30),

                      // 興味度バー
                      _buildAffectionBar(),

                      const SizedBox(height: 20),

                      // 観測時間と目標達成
                      _buildStatusCard(),
                    ],
                  ),
                ),

                const SizedBox(height: 20),

                // ボトムナビゲーション
                _buildBottomNavigation(),

                const SizedBox(height: 10),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopBar() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // ハンバーガーメニュー
          Container(
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.9),
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.1),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: IconButton(
              icon: const Icon(Icons.menu, color: Color(0xFF6B7FD7)),
              onPressed: () {
                // メニュー機能
              },
            ),
          ),

          // コイン表示
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.95),
              borderRadius: BorderRadius.circular(25),
              border: Border.all(color: const Color(0xFFFFB4D5), width: 2),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.1),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFD700),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: const Color(0xFFFF8C00),
                      width: 2,
                    ),
                  ),
                  child: const Icon(
                    Icons.monetization_on,
                    color: Colors.white,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  coins.toString(),
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF333333),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFFFF8EC7), Color(0xFFFFB4D5)],
                    ),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.add, color: Colors.white, size: 20),
                ),
              ],
            ),
          ),

          // 設定ボタン
          Container(
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.9),
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.1),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: IconButton(
              icon: const Icon(Icons.settings, color: Color(0xFF6B7FD7)),
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (context) => const SettingsPage()),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCharacterSection() {
    return Column(
      children: [
        // 吹き出し
        Container(
          margin: const EdgeInsets.symmetric(horizontal: 40),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0xFFB4C7E7), width: 3),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.15),
                blurRadius: 15,
                offset: const Offset(0, 5),
              ),
            ],
          ),
          child: const Text(
            '今日も約束守れるね！\nえらいえらい♪',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: Color(0xFF333333),
              height: 1.5,
            ),
          ),
        ),

        const SizedBox(height: 10),

        // 吹き出しの三角形
        CustomPaint(size: const Size(30, 15), painter: _TrianglePainter()),

        const SizedBox(height: 5),

        // キャラクター画像
        Container(
          width: 200,
          height: 200,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFFFFE5F0), Color(0xFFE5D4FF)],
            ),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFFFF8EC7).withOpacity(0.4),
                blurRadius: 30,
                spreadRadius: 5,
              ),
            ],
          ),
          child: ClipOval(
            child: Image.asset(
              'assets/images/characters/hien.png',
              fit: BoxFit.cover,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildAffectionBar() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 40),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AnimatedBuilder(
                animation: _pulseController,
                builder: (context, child) {
                  return Transform.scale(
                    scale: 1.0 + (_pulseController.value * 0.2),
                    child: const Icon(
                      Icons.favorite,
                      color: Color(0xFFFF69B4),
                      size: 32,
                    ),
                  );
                },
              ),
              const SizedBox(width: 8),
              const Text(
                '興味度 MAX',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                  shadows: [Shadow(color: Color(0xFFFF69B4), blurRadius: 10)],
                ),
              ),
            ],
          ),

          const SizedBox(height: 12),

          Container(
            height: 50,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(25),
              border: Border.all(color: const Color(0xFFFF8EC7), width: 3),
              gradient: const LinearGradient(
                colors: [Colors.white, Color(0xFFFFF0F5)],
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.2),
                  blurRadius: 15,
                  offset: const Offset(0, 5),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(22),
              child: Stack(
                children: [
                  // プログレスバー
                  FractionallySizedBox(
                    widthFactor: affectionLevel / 100,
                    child: Container(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          colors: [Color(0xFFFF8EC7), Color(0xFFFFD700)],
                        ),
                      ),
                    ),
                  ),

                  // キラキラエフェクト
                  if (affectionLevel >= 100)
                    Positioned.fill(
                      child: AnimatedBuilder(
                        animation: _pulseController,
                        builder: (context, child) {
                          return Container(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  Colors.white.withOpacity(
                                    0.3 * _pulseController.value,
                                  ),
                                  Colors.transparent,
                                  Colors.white.withOpacity(
                                    0.3 * (1 - _pulseController.value),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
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

  Widget _buildStatusCard() {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 40),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.95),
        borderRadius: BorderRadius.circular(25),
        border: Border.all(color: const Color(0xFFB4C7E7), width: 3),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.15),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        children: [
          Text(
            '今日の観測時間：${_formatWatchTime(watchTimeMinutes)}',
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              color: Color(0xFF333333),
            ),
          ),

          const SizedBox(height: 8),

          if (goalAchieved)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFFFF8EC7), Color(0xFFFFB4D5)],
                ),
                borderRadius: BorderRadius.circular(20),
              ),
              child: const Text(
                '目標達成！',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBottomNavigation() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.3),
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(30),
          topRight: Radius.circular(30),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _buildNavButton(
            'assets/images/background/button/homebutton.png',
            'ホーム',
            isActive: true,
            onTap: () {},
          ),
          _buildNavButton(
            'assets/images/background/button/limitbutton.png',
            'ロック',
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (context) => const LimitPage()),
              );
            },
          ),
          _buildNavButton(
            'assets/images/background/button/gachabutton.png',
            'ガチャ',
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (context) => const GachaPage()),
              );
            },
          ),
          _buildNavButton(
            'assets/images/background/button/shopbutton.png',
            'ショップ',
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (context) => const ShopPage()),
              );
            },
          ),
          _buildNavButton(
            'assets/images/background/button/missionbutton.png',
            'ミッション',
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (context) => const MissionPage()),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildNavButton(
    String imagePath,
    String label, {
    bool isActive = false,
    VoidCallback? onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 70,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 60,
              height: 60,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color:
                    isActive
                        ? Colors.white.withOpacity(0.9)
                        : Colors.white.withOpacity(0.7),
                shape: BoxShape.circle,
                border: Border.all(
                  color:
                      isActive
                          ? const Color(0xFFFF8EC7)
                          : const Color(0xFFB4C7E7),
                  width: isActive ? 3 : 2,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(isActive ? 0.2 : 0.1),
                    blurRadius: isActive ? 12 : 8,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Image.asset(imagePath, fit: BoxFit.contain),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: isActive ? FontWeight.bold : FontWeight.w500,
                color:
                    isActive
                        ? const Color(0xFFFF8EC7)
                        : const Color(0xFF6B7FD7),
                shadows: [
                  Shadow(color: Colors.white.withOpacity(0.8), blurRadius: 2),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// 吹き出しの三角形を描画
class _TrianglePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint =
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.fill;

    final borderPaint =
        Paint()
          ..color = const Color(0xFFB4C7E7)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3;

    final path =
        Path()
          ..moveTo(size.width / 2, size.height)
          ..lineTo(0, 0)
          ..lineTo(size.width, 0)
          ..close();

    canvas.drawPath(path, paint);
    canvas.drawPath(path, borderPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
