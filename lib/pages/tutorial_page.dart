// ============================================================
// tutorial_page.dart
// 【役割】アプリの初回起動時に表示するチュートリアル画面
//
// 【画面の構成】
//   5ステップのウィザード形式：
//   ① 権限を許可しよう（使用統計/通知/オーバーレイ/制限付きアクセス）
//   ② キャラを設定しよう
//   ③ 使用時間を決めよう（デフォルトアプリ）
//   ④ 任意のアプリの使用時間を決めよう
//   ⑤ リザルト通知の時間設定をしよう
//
// 【権限について】
//   このアプリが正常に動作するために4つの Android 権限が必要：
//   - PACKAGE_USAGE_STATS  : アプリの使用時間を取得
//   - POST_NOTIFICATIONS   : 通知を送信
//   - SYSTEM_ALERT_WINDOW  : 他アプリの上にオーバーレイ表示
//   - 制限付きアクセス       : アプリを制限する
//
// 【ルーティング】
//   各ステップのボタンは onOpenSettings / onOpenCharacters などの
//   コールバックを通じて親ウィジェット（RootScreen）にページ遷移を委ねる。
// ============================================================

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:awesome_notifications/awesome_notifications.dart';
import 'dart:async';

// このページ内で使う色定数
const Color _kPrimary = Color(0xFF0F172A); // ダークネイビー（テキスト・アクセント）
const Color _kAccent = Color(0xFFFF6B6B);  // コーラルレッド（ボタン・プログレスバー）
const Color _kSurface = Color(0xFFF7F7FA); // 薄いグレー（背景）

// ─────────────────────────────────────────────
// TutorialPage
// チュートリアル画面の本体。StatefulWidget なので状態を持てる。
// ─────────────────────────────────────────────
class TutorialPage extends StatefulWidget {
  // 設定ページを開くコールバック（親から渡される）
  final VoidCallback? onOpenSettings;
  // キャラクター選択ページを開くコールバック
  final VoidCallback? onOpenCharacters;
  // スマホ全体の制限設定を開くコールバック
  final VoidCallback? onOpenTotalScreenLimitSettings;
  // true の場合、右上に「閉じる」ボタンを表示する
  final bool allowClose;

  const TutorialPage({
    super.key,
    this.onOpenSettings,
    this.onOpenCharacters,
    this.onOpenTotalScreenLimitSettings,
    this.allowClose = false,
  });

  @override
  State<TutorialPage> createState() => _TutorialPageState();
}

class _TutorialPageState extends State<TutorialPage> {
  static const platform = MethodChannel('com.example.usage_stats');
  static const String _kBackgroundAsset =
      'assets/images/background/osikari_haikei_Lv1.png';
  
  int _currentStep = 0;
  bool _usagePermission = false;
  bool _notificationPermission = false;
  bool _overlayPermission = false;
  bool _restrictedPermission = false;
  bool _permissionsLoading = true;
  final List<TutorialStep> _steps = [
    TutorialStep(
      title: '①権限を許可しよう',
      description: 'アプリが正しく動作するために4つの権限が必要です',
      permissions: [
        Permission(
          name: '使用時間へのアクセス',
          description: 'アプリの使用時間を記録するために必要',
          icon: Icons.history,
          key: 'usage',
          actionKey: 'requestUsageAccess',
        ),
        Permission(
          name: '通知設定',
          description: '使用時間を超過したときに通知を受け取ります',
          icon: Icons.notifications,
          key: 'notification',
          actionKey: 'requestNotificationPermission',
        ),
        Permission(
          name: '他のアプリの上に表示',
          description: '使用時間超過時に警告画面を表示します',
          icon: Icons.layers,
          key: 'overlay',
          actionKey: 'requestOverlayPermission',
        ),
        Permission(
          name: '制限付きアクセス',
          description: 'アプリの使用を制限するために必要',
          icon: Icons.security,
          key: 'restricted',
          actionKey: 'requestRestrictedAccess',
        ),
      ],
    ),
    TutorialStep(
      title: '②キャラを設定しよう',
      description: 'あなたを見守るキャラを選びましょう。リザルト画面やメッセージに登場します',
      hasAction: true,
      actionLabel: 'キャラ画面を開く',
      actionTarget: TutorialActionTarget.characters,
    ),
    TutorialStep(
      title: '③使用時間を決めよう',
      description: 'YouTubeやInstagramなど、デフォルトアプリの制限時間を決めます',
      hasAction: true,
      actionLabel: 'スマホ全体設定を開く',
      actionTarget: TutorialActionTarget.totalScreenLimit,
    ),
    TutorialStep(
      title: '④任意のアプリの使用時間を決めよう',
      description: 'デフォルト以外のアプリを監視したい場合、ここで追加します',
      hasAction: true,
      actionLabel: '制限設定を開く',
      actionTarget: TutorialActionTarget.limits,
    ),
    TutorialStep(
      title: '⑤リザルト通知の時間設定をしよう',
      description: '毎日決まった時間に、その日の使用時間をキャラからの通知として受け取ります',
      hasAction: true,
      actionLabel: '制限設定を開く',
      actionTarget: TutorialActionTarget.limits,
    ),
  ];

  @override
  void initState() {
    super.initState();
    _checkPermissions();
  }

  Future<void> _checkPermissions() async {
    try {
      final usageAccess = await platform.invokeMethod<bool>('hasUsagePermission') ?? false;
      final overlayAccess = await platform.invokeMethod<bool>('hasOverlayPermission') ?? false;
      
      final notificationAllowed = await AwesomeNotifications().isNotificationAllowed();
      setState(() {
        _usagePermission = usageAccess;
        _overlayPermission = overlayAccess;
        _notificationPermission = notificationAllowed;
        _restrictedPermission = true;
        _permissionsLoading = false;
      });
    } catch (e) {
      debugPrint('Permission check error: $e');
      setState(() {
        _permissionsLoading = false;
      });
    }
  }

  bool _getPermissionStatus(String key) {
    switch (key) {
      case 'usage':
        return _usagePermission;
      case 'notification':
        return _notificationPermission;
      case 'overlay':
        return _overlayPermission;
      case 'restricted':
        return _restrictedPermission;
      default:
        return false;
    }
  }

  void _nextStep() {
    if (_currentStep < _steps.length - 1) {
      setState(() => _currentStep++);
      _checkPermissions();
    } else {
      _completeTutorial();
    }
  }

  void _prevStep() {
    if (_currentStep > 0) {
      setState(() => _currentStep--);
      _checkPermissions();
    }
  }

  Future<void> _completeTutorial() async {
    final prefs = await SharedPreferences.getInstance();
    // 完了後すぐに再挑戦できるよう、完了フラグはリセット状態に戻す
    await prefs.setBool('tutorial_completed', false);
    if (mounted) {
      setState(() {
        _currentStep = 0;
      });
    }
    await _checkPermissions();

    // TutorialPageはナビゲーションバーで表示されているため、popしない
    // 代わりに完了とリセット完了メッセージを表示
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('チュートリアル完了。最初から再開できます'),
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final step = _steps[_currentStep];

    return WillPopScope(
      onWillPop: () async {
        // 隠し導線から開いた場合のみ戻る操作を許可
        return widget.allowClose;
      },
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Stack(
          children: [
            Positioned.fill(
              child: Image.asset(
                _kBackgroundAsset,
                fit: BoxFit.cover,
              ),
            ),
            SafeArea(
              child: Column(
                children: [
                  // ヘッダー（プログレスバー）
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'チュートリアル',
                                style: Theme.of(context)
                                    .textTheme
                                    .headlineSmall
                                    ?.copyWith(
                                      fontWeight: FontWeight.bold,
                                      color: _kPrimary,
                                    ),
                              ),
                            ),
                            if (widget.allowClose)
                              IconButton(
                                tooltip: '閉じる',
                                onPressed: () => Navigator.of(context).pop(),
                                icon: const Icon(Icons.close),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: (_currentStep + 1) / _steps.length,
                            minHeight: 6,
                            backgroundColor: _kSurface,
                            valueColor:
                                const AlwaysStoppedAnimation<Color>(_kAccent),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'ステップ ${_currentStep + 1}/${_steps.length}',
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(color: Colors.grey),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),

                  // メインコンテンツ
                  Expanded(
                    child: SingleChildScrollView(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // タイトル
                            Text(
                              step.title,
                              style: Theme.of(context)
                                  .textTheme
                                  .headlineSmall
                                  ?.copyWith(
                                    fontWeight: FontWeight.bold,
                                    color: _kPrimary,
                                  ),
                            ),
                            const SizedBox(height: 12),

                            // 説明
                            Text(
                              step.description,
                              style: Theme.of(context)
                                  .textTheme
                                  .bodyMedium
                                  ?.copyWith(
                                    color: Colors.grey[700],
                                    height: 1.6,
                                  ),
                            ),
                            const SizedBox(height: 24),

                            // ステップ別コンテンツ
                            if (_currentStep == 0)
                              _buildPermissionStep(step),
                            if (_currentStep > 0 && _currentStep < 5)
                              _buildActionStep(step),

                            const SizedBox(height: 24),
                          ],
                        ),
                      ),
                    ),
                  ),

                  // フッター（ボタン）
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: _kSurface,
                      border: Border(top: BorderSide(color: Colors.grey[300]!)),
                    ),
                    child: Row(
                      children: [
                        if (_currentStep > 0)
                          Expanded(
                            child: OutlinedButton(
                              onPressed: _prevStep,
                              child: const Text('戻る'),
                            ),
                          ),
                        if (_currentStep > 0) const SizedBox(width: 12),
                        Expanded(
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _kAccent,
                              foregroundColor: Colors.white,
                            ),
                            onPressed: _nextStep,
                            child: Text(
                              _currentStep == _steps.length - 1
                                  ? 'チュートリアル完了'
                                  : '次へ',
                            ),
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

  Widget _buildPermissionStep(TutorialStep step) {
    if (_permissionsLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    return Column(
      children: step.permissions!.map((perm) {
        final isGranted = _getPermissionStatus(perm.key);
        return Card(
          margin: const EdgeInsets.only(bottom: 12),
          color: Colors.white,
          elevation: 2,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Container(
                  width: 50,
                  height: 50,
                  decoration: BoxDecoration(
                    color: _kAccent.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(perm.icon, color: _kAccent, size: 24),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        perm.name,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                          color: _kPrimary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        perm.description,
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.grey[600],
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (!isGranted)
                        ElevatedButton.icon(
                          icon: const Icon(Icons.check, size: 16),
                          label: const Text('許可する'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _kAccent,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                            textStyle: const TextStyle(fontSize: 12),
                          ),
                          onPressed: () async {
                            try {
                              await platform.invokeMethod(perm.actionKey!);
                              Future.delayed(const Duration(milliseconds: 500), () {
                                if (mounted) _checkPermissions();
                              });
                            } catch (e) {
                              debugPrint('Permission request error: $e');
                            }
                          },
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildActionStep(TutorialStep step) {
    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: _kAccent.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: _kAccent.withValues(alpha: 0.3)),
          ),
          child: Column(
            children: [
              Icon(
                Icons.info_outline,
                color: _kAccent,
                size: 40,
              ),
              const SizedBox(height: 12),
              Text(
                step.description,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: _kPrimary,
                  fontSize: 14,
                  height: 1.6,
                ),
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                icon: const Icon(Icons.edit),
                label: Text(step.actionLabel!),
                style: ElevatedButton.styleFrom(
                  backgroundColor: _kPrimary,
                  foregroundColor: Colors.white,
                ),
                onPressed: () {
                  if (step.actionTarget == TutorialActionTarget.characters) {
                    widget.onOpenCharacters?.call();
                    return;
                  }
                  if (step.actionTarget ==
                      TutorialActionTarget.totalScreenLimit) {
                    widget.onOpenTotalScreenLimitSettings?.call();
                    return;
                  }
                  if (step.actionTarget == TutorialActionTarget.limits) {
                    widget.onOpenSettings?.call();
                  }
                },
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────
// TutorialStep: チュートリアルの1ステップを表すデータクラス
// ─────────────────────────────────────────────
class TutorialStep {
  final String title;                       // ステップのタイトル（例: "①権限を許可しよう"）
  final String description;                 // ステップの説明文
  final List<Permission>? permissions;      // ①権限ステップの場合に使う権限リスト（nullなら不要）
  final bool hasAction;                     // アクションボタンがあるかどうか
  final String? actionLabel;                // アクションボタンのラベル
  final TutorialActionTarget? actionTarget; // ボタンを押したときの遷移先

  TutorialStep({
    required this.title,
    required this.description,
    this.permissions,
    this.hasAction = false,
    this.actionLabel,
    this.actionTarget,
  });
}

// ─────────────────────────────────────────────
// TutorialActionTarget: ボタンタップ時に開くページの種類
// ─────────────────────────────────────────────
enum TutorialActionTarget {
  characters,       // キャラクター選択ページ
  totalScreenLimit, // スマホ全体の使用時間制限設定
  limits,           // 個別アプリの制限設定
}

// ─────────────────────────────────────────────
// Permission: 権限ステップで表示する1件の権限情報
// ─────────────────────────────────────────────
class Permission {
  final String name;        // 権限の表示名
  final String description; // 権限が必要な理由の説明
  final IconData icon;      // 表示するアイコン
  final String key;         // 権限の識別キー（'usage', 'notification' など）
  final String? actionKey;  // 権限リクエスト時に MethodChannel へ送るキー

  Permission({
    required this.name,
    required this.description,
    required this.icon,
    required this.key,
    this.actionKey,
  });
}
