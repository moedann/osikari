import 'package:flutter/material.dart';

class YouTubeWarningPage extends StatelessWidget {
  final String? characterImagePath;
  final String warningMessage;
  final String? appName;
  final int? currentUsageMillis;
  final int? limitMinutes;
  final VoidCallback? onDismiss;
  final VoidCallback? onOpenApp;

  const YouTubeWarningPage({
    Key? key,
    this.characterImagePath,
    this.warningMessage = 'YouTube\n使い過ぎ思います',
    this.appName,
    this.currentUsageMillis,
    this.limitMinutes,
    this.onDismiss,
    this.onOpenApp,
  }) : super(key: key);

  static void show(
    BuildContext context, {
    String? characterImagePath,
    String warningMessage = 'YouTube\n使い過ぎ思います',
    String? appName,
    int? currentUsageMillis,
    int? limitMinutes,
    VoidCallback? onDismiss,
    VoidCallback? onOpenApp,
  }) {
    showDialog(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.transparent,
      builder: (context) => YouTubeWarningPage(
        characterImagePath: characterImagePath,
        warningMessage: warningMessage,
        appName: appName,
        currentUsageMillis: currentUsageMillis,
        limitMinutes: limitMinutes,
        onDismiss: onDismiss,
        onOpenApp: onOpenApp,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: EdgeInsets.zero,
      child: GestureDetector(
        onTap: () {
          // 背景をタップで閉じるのを防ぐ
        },
        child: Stack(
          children: [
            // キャラクター＋吹き出しコンテンツ
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Expanded(
                  child: Container(
                    width: double.infinity,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.start,
                      children: [
                        SizedBox(height: 40),
                        // 吹き出しメッセージ
                        Padding(
                          padding: EdgeInsets.symmetric(horizontal: 20),
                          child: Container(
                            decoration: BoxDecoration(
                              color: Color(0xFFB8E6C4), // ライトグリーン
                              borderRadius: BorderRadius.circular(20),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black26,
                                  blurRadius: 8,
                                  offset: Offset(0, 4),
                                ),
                              ],
                            ),
                            padding: EdgeInsets.symmetric(
                              horizontal: 24,
                              vertical: 16,
                            ),
                            child: Text(
                              warningMessage,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF1a1a1a),
                                height: 1.4,
                              ),
                            ),
                          ),
                        ),
                        SizedBox(height: 60),
                      ],
                    ),
                  ),
                ),
                // キャラクター画像
                Expanded(
                  flex: 2,
                  child: Center(
                    child: characterImagePath != null
                        ? Image.asset(
                            characterImagePath!,
                            fit: BoxFit.contain,
                            errorBuilder: (context, error, stackTrace) {
                              return _buildPlaceholderCharacter();
                            },
                          )
                        : _buildPlaceholderCharacter(),
                  ),
                ),
              ],
            ),
            // ボタンパネル（下中央）
            Positioned(
              bottom: 60,
              left: 0,
              right: 0,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: 40),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: Color(0xFF333333),
                            padding: EdgeInsets.symmetric(horizontal: 32, vertical: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          onPressed: () {
                            if (onDismiss != null) {
                              onDismiss!();
                            } else {
                              Navigator.of(context, rootNavigator: true).pop();
                            }
                          },
                          child: Text('閉じる', style: TextStyle(fontWeight: FontWeight.bold)),
                        ),
                        ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: Color(0xFF333333),
                            padding: EdgeInsets.symmetric(horizontal: 32, vertical: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          onPressed: () {
                            if (onOpenApp != null) {
                              onOpenApp!();
                            } else {
                              Navigator.of(context, rootNavigator: true).pop();
                            }
                          },
                          child: Text('アプリを開く', style: TextStyle(fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPlaceholderCharacter() {
    return Container(
      width: 200,
      height: 300,
      decoration: BoxDecoration(
        color: Colors.grey[800],
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.sentiment_very_satisfied,
            size: 80,
            color: Colors.white54,
          ),
          SizedBox(height: 16),
          Text(
            'キャラクター',
            style: TextStyle(
              color: Colors.white54,
              fontSize: 16,
            ),
          ),
        ],
      ),
    );
  }
}
