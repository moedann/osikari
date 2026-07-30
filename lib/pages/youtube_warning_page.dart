// ============================================================
// youtube_warning_page.dart
// 【役割】使用時間が制限を超えたときに表示する「警告ダイアログ」
//
// 【2種類の警告画面】
//   1. YouTubeWarningPage（StatelessWidget）
//      → Flutter のダイアログ（showDialog）として表示する。
//        他アプリが表示中でも「アプリ内」に限定した警告。
//
//   2. InAppWarningOverlayPage（StatefulWidget）
//      → フルスクリーンの警告ページとして push される。
//        通知タップ時などにアプリ内で全画面表示する。
//
// 【キャラクターボイスの再生】
//   InAppWarningOverlayPage は表示時にキャラクターの「叱りボイス」を再生する。
//   キャラクター別に異なるボイスが設定されている。
// ============================================================

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:audioplayers/audioplayers.dart';

import '../characters/hisyo1_voice_data.dart';
import '../characters/hien_voice_data.dart';

// ─────────────────────────────────────────────
// YouTubeWarningPage
// 使用時間超過時にダイアログとして表示する警告ウィジェット。
// StatelessWidget = 内部状態を持たない（表示だけする）ウィジェット。
// ─────────────────────────────────────────────
class YouTubeWarningPage extends StatelessWidget {
  // キャラクター画像のアセットパス（nullなら代替表示）
  final String? characterImagePath;
  // キャラクター画像の拡大率（1.0=原寸）
  final double characterScale;
  // キャラクター画像の表示位置オフセット
  final Offset characterOffset;
  // 表示する警告メッセージ
  final String warningMessage;
  // 制限超過したアプリ名（通知メッセージ生成用）
  final String? appName;
  // 現在の使用時間（ミリ秒）
  final int? currentUsageMillis;
  // 設定した制限時間（分）
  final int? limitMinutes;
  // 「閉じる」ボタンを押したときのコールバック
  final VoidCallback? onDismiss;
  // 「アプリを開く」ボタンを押したときのコールバック
  final VoidCallback? onOpenApp;

  const YouTubeWarningPage({
    super.key,
    this.characterImagePath,
    this.characterScale = 1.0,
    this.characterOffset = Offset.zero,
    this.warningMessage = 'YouTube\n使い過ぎ思います',
    this.appName,
    this.currentUsageMillis,
    this.limitMinutes,
    this.onDismiss,
    this.onOpenApp,
  });

  // ─────────────────────────────────────────────
  // show() - 静的ヘルパーメソッド
  // どこからでも YouTubeWarningPage.show(context, ...) と呼ぶだけで
  // ダイアログを表示できる便利メソッド。
  // ─────────────────────────────────────────────
  static void show(
    BuildContext context, {
    String? characterImagePath,
    double characterScale = 1.0,
    Offset characterOffset = Offset.zero,
    String warningMessage = 'YouTube\n使い過ぎ思います',
    String? appName,
    int? currentUsageMillis,
    int? limitMinutes,
    VoidCallback? onDismiss,
    VoidCallback? onOpenApp,
  }) {
    showDialog(
      context: context,
      barrierDismissible: false, // 背景タップで閉じないようにする
      barrierColor: Colors.transparent, // 背景を透明にして他の画面が見える
      builder:
          (context) => YouTubeWarningPage(
            characterImagePath: characterImagePath,
            characterScale: characterScale,
            characterOffset: characterOffset,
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
    // Dialog = Flutter の標準ダイアログウィジェット
    return Dialog(
      backgroundColor: Colors.transparent, // ダイアログ自体は透明
      elevation: 0, // 影なし
      insetPadding: EdgeInsets.zero, // 余白なし（全画面）
      child: GestureDetector(
        onTap: () {
          // 背景をタップで閉じるのを防ぐ（意図しない閉じを防止）
        },
        child: Stack(
          children: [
            // ── 上部: 吹き出しメッセージ + キャラクター画像 ──
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Expanded(
                  child: SizedBox(
                    width: double.infinity,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.start,
                      children: [
                        SizedBox(height: 80),
                        // 吹き出しメッセージボックス
                        Padding(
                          padding: EdgeInsets.symmetric(horizontal: 20),
                          child: Container(
                            decoration: BoxDecoration(
                              color: Color(0xFFB8E6C4), // ライトグリーン背景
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
                // キャラクター画像（中央）
                Expanded(
                  flex: 2,
                  child: Center(
                    child: Transform.translate(
                      offset: characterOffset, // 位置オフセット適用
                      child: Transform.scale(
                        scale: characterScale, // 拡大率適用
                        alignment: Alignment.center,
                        child:
                            characterImagePath != null
                                ? Image.asset(
                                  characterImagePath!,
                                  fit: BoxFit.contain,
                                  // 画像読み込みに失敗したらプレースホルダーを表示
                                  errorBuilder: (context, error, stackTrace) {
                                    return _buildPlaceholderCharacter();
                                  },
                                )
                                : _buildPlaceholderCharacter(), // パスがなければプレースホルダー
                      ),
                    ),
                  ),
                ),
              ],
            ),
            // ── 下部: 「閉じる」「アプリを開く」ボタン ──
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
                        // 「閉じる」ボタン
                        ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: Color(0xFF333333),
                            padding: EdgeInsets.symmetric(
                              horizontal: 32,
                              vertical: 12,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          onPressed: () {
                            if (onDismiss != null) {
                              onDismiss!(); // 外部コールバックがあれば実行
                            } else {
                              Navigator.of(
                                context,
                                rootNavigator: true,
                              ).pop(); // ダイアログを閉じる
                            }
                          },
                          child: Text(
                            '閉じる',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        // 「アプリを開く」ボタン
                        ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: Color(0xFF333333),
                            padding: EdgeInsets.symmetric(
                              horizontal: 32,
                              vertical: 12,
                            ),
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
                          child: Text(
                            'アプリを開く',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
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

  // キャラクター画像が読み込めないときに表示するプレースホルダー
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
          Icon(Icons.sentiment_very_satisfied, size: 80, color: Colors.white54),
          SizedBox(height: 16),
          Text('キャラクター', style: TextStyle(color: Colors.white54, fontSize: 16)),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────
// InAppWarningOverlayPage
// 通知タップ時などにアプリ内でフルスクリーン表示する警告ページ。
// StatefulWidget = 状態（ボイス再生状態など）を持つウィジェット。
// ─────────────────────────────────────────────
class InAppWarningOverlayPage extends StatefulWidget {
  final String? characterImagePath; // キャラクター画像パス
  final double characterScale; // キャラクター拡大率
  final Offset characterOffset; // キャラクター位置オフセット
  final String warningMessage; // 警告メッセージ
  final String backgroundImagePath; // 背景画像パス
  final String characterId; // キャラクターID（ボイス選択に使用）

  const InAppWarningOverlayPage({
    super.key,
    this.characterImagePath,
    this.characterScale = 1.0,
    this.characterOffset = Offset.zero,
    required this.warningMessage,
    this.backgroundImagePath =
        'assets/images/background/osikari_haikei_Lv1.png',
    this.characterId = 'default',
  });

  @override
  State<InAppWarningOverlayPage> createState() =>
      _InAppWarningOverlayPageState();
}

class _InAppWarningOverlayPageState extends State<InAppWarningOverlayPage> {
  // 天野ゆらの叱りボイスアセットパス
  static const String _amnoOverlayWarningVoiceAsset =
      'audio/amno yura/amno叱り.wav';
  // ボイスを再生する AudioPlayer
  final AudioPlayer _voicePlayer = AudioPlayer();
  // ボイスの字幕テキスト（画面に表示する）
  String _voiceSubtitle = '';

  @override
  void initState() {
    super.initState();
    _playWarningVoice(); // 画面が開いたらすぐにボイスを再生
  }

  // キャラクターに応じた叱りボイスを再生する
  Future<void> _playWarningVoice() async {
    final id = widget.characterId.toLowerCase();
    // キャラクターIDで天野ゆら・飛燕・秘書１を判定
    final isAmno =
        widget.characterId.contains('天野') ||
        widget.characterId.contains('ゆら') ||
        (id.contains('amno') && id.contains('yura'));
    final isHien = widget.characterId.contains('飛燕') || id.contains('hien');
    final isHisyo1 = widget.characterId == '秘書１';

    String? asset;
    if (isAmno) {
      asset = _amnoOverlayWarningVoiceAsset; // 天野ゆらの叱りボイス
    } else if (isHien) {
      asset = hienScoldVoiceAsset; // 飛燕の叱りボイス
    } else if (isHisyo1) {
      // 秘書１: リストからランダムに選んで、ネイティブ側で再生（Kotlinで音量調整可能）
      final voice =
          hisyo1LightScoldVoices[Random().nextInt(
            hisyo1LightScoldVoices.length,
          )];
      if (mounted) setState(() => _voiceSubtitle = voice.subtitle); // 字幕を更新
      try {
        await const MethodChannel('com.example.usage_stats').invokeMethod(
          'nativePlayEffect',
          {'asset': voice.asset, 'volume': 1.0, 'gainMb': 1500},
        );
      } catch (_) {}
      return;
    } else {
      return; // 対応キャラクターがなければ何もしない
    }

    try {
      await _voicePlayer.stop(); // 前のボイスを停止
      await _voicePlayer.play(AssetSource(asset)); // 新しいボイスを再生
    } catch (_) {}
  }

  @override
  void dispose() {
    _voicePlayer.dispose(); // メモリリーク防止のためページを閉じたら解放
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          // 背景画像（全体に敷く）
          Image.asset(
            widget.backgroundImagePath,
            fit: BoxFit.cover,
            errorBuilder:
                (_, __, ___) => Container(color: const Color(0xFFF4F6F8)),
          ),
          SafeArea(
            child: Stack(
              children: [
                // キャラクター画像（上部から表示、足が切れてもよい）
                if (widget.characterImagePath != null)
                  Positioned.fill(
                    child: Transform.translate(
                      offset: widget.characterOffset,
                      child: Transform.scale(
                        scale: widget.characterScale,
                        alignment: Alignment.topCenter,
                        child: Image.asset(
                          widget.characterImagePath!,
                          fit: BoxFit.fitHeight,
                          alignment: Alignment.topCenter,
                          errorBuilder:
                              (context, error, stackTrace) =>
                                  const SizedBox.shrink(),
                        ),
                      ),
                    ),
                  ),
                // 上部の警告メッセージボックス
                Positioned(
                  top: 24,
                  left: 20,
                  right: 20,
                  child: Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFFB8E6C4),
                      borderRadius: BorderRadius.circular(20),
                      boxShadow: const [
                        BoxShadow(
                          color: Colors.black26,
                          blurRadius: 8,
                          offset: Offset(0, 4),
                        ),
                      ],
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 16,
                    ),
                    child: Text(
                      widget.warningMessage,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF1a1a1a),
                        height: 1.4,
                      ),
                    ),
                  ),
                ),
                // ボイス字幕（ボイスがある場合のみ表示）
                if (_voiceSubtitle.isNotEmpty)
                  Align(
                    alignment: Alignment.topCenter,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 600, 12, 0),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 14,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(
                            0xFFFFFFFF,
                          ).withValues(alpha: 0.72),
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
                          _voiceSubtitle,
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
                // 下部の「閉じる」ボタン
                Positioned(
                  bottom: 40,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: const Color(0xFF333333),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 36,
                          vertical: 12,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      onPressed: () => Navigator.of(context).pop(), // ページを閉じる
                      child: const Text(
                        '閉じる',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
