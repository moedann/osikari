import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';

/// Firebase の認証状態とアプリ内プロフィールの有無に応じて画面を切り替える。
class AuthGate extends StatelessWidget {
  const AuthGate({super.key, required this.authenticatedChild});

  final Widget authenticatedChild;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const _AuthLoadingScreen();
        }

        final user = snapshot.data;
        if (user == null) {
          return const _SignInScreen();
        }

        return _ProfileGate(user: user, child: authenticatedChild);
      },
    );
  }
}

class _ProfileGate extends StatelessWidget {
  const _ProfileGate({required this.user, required this.child});

  final User user;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final profile = FirebaseFirestore.instance
        .collection('users')
        .doc(user.uid);
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: profile.snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _AuthErrorScreen(
            message:
                'プロフィールを読み込めませんでした。\n'
                'Cloud Firestore の設定とセキュリティルールを確認してください。',
            onRetry: () => FirebaseAuth.instance.signOut(),
          );
        }
        if (!snapshot.hasData) {
          return const _AuthLoadingScreen();
        }

        final name = snapshot.data!.data()?['displayName'];
        if (name is! String || name.trim().isEmpty) {
          return _DisplayNameScreen(user: user);
        }
        return child;
      },
    );
  }
}

class _SignInScreen extends StatefulWidget {
  const _SignInScreen();

  @override
  State<_SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<_SignInScreen> {
  static Future<void>? _googleInitialization;
  bool _busy = false;
  String? _error;

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on FirebaseAuthException catch (e) {
      if (mounted) setState(() => _error = _firebaseMessage(e));
    } on GoogleSignInException catch (e) {
      if (e.code != GoogleSignInExceptionCode.canceled && mounted) {
        setState(() => _error = 'Google ログインに失敗しました（${e.code.name}）');
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'ログインに失敗しました。もう一度お試しください。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signInWithGoogle() async {
    final google = GoogleSignIn.instance;
    _googleInitialization ??= google.initialize();
    await _googleInitialization;
    final account = await google.authenticate();
    final credential = GoogleAuthProvider.credential(
      idToken: account.authentication.idToken,
    );
    await FirebaseAuth.instance.signInWithCredential(credential);
  }

  Future<void> _signInAnonymously() async {
    await FirebaseAuth.instance.signInAnonymously();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Card(
                elevation: 2,
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Image.asset('assets/icon.png', width: 96, height: 96),
                      const SizedBox(height: 20),
                      const Text(
                        'ログイン',
                        style: TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'ログイン方法を選んでください',
                        style: TextStyle(color: Colors.black54),
                      ),
                      const SizedBox(height: 28),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed:
                              _busy ? null : () => _run(_signInWithGoogle),
                          icon: const Icon(Icons.account_circle_outlined),
                          label: const Text('Google でログイン'),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          onPressed:
                              _busy ? null : () => _run(_signInAnonymously),
                          icon: const Icon(Icons.person_outline),
                          label: const Text('匿名で始める'),
                          style: ElevatedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                        ),
                      ),
                      if (_busy) ...[
                        const SizedBox(height: 20),
                        const CircularProgressIndicator(),
                      ],
                      if (_error != null) ...[
                        const SizedBox(height: 16),
                        Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.red),
                        ),
                      ],
                      const SizedBox(height: 18),
                      const Text(
                        '匿名アカウントは、端末のデータ削除や機種変更で復元できない場合があります。',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 12, color: Colors.black54),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DisplayNameScreen extends StatefulWidget {
  const _DisplayNameScreen({required this.user});

  final User user;

  @override
  State<_DisplayNameScreen> createState() => _DisplayNameScreenState();
}

class _DisplayNameScreenState extends State<_DisplayNameScreen> {
  final _formKey = GlobalKey<FormState>();
  final _controller = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate() || _busy) return;
    final name = _controller.text.trim();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await FirebaseFirestore.instance
          .collection('users')
          .doc(widget.user.uid)
          .set({
            'displayName': name,
            'isAnonymous': widget.user.isAnonymous,
            'createdAt': FieldValue.serverTimestamp(),
            'updatedAt': FieldValue.serverTimestamp(),
          }, SetOptions(merge: true));
      await widget.user.updateDisplayName(name);
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '名前を保存できませんでした。通信状態をご確認ください。';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.badge_outlined, size: 64),
                        const SizedBox(height: 16),
                        const Text(
                          'アプリ内で使う名前',
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        const Text('あとから設定画面で変更できます。'),
                        const SizedBox(height: 24),
                        TextFormField(
                          controller: _controller,
                          autofocus: true,
                          maxLength: 20,
                          textInputAction: TextInputAction.done,
                          decoration: const InputDecoration(
                            labelText: '表示名',
                            hintText: '2〜20文字',
                            border: OutlineInputBorder(),
                          ),
                          validator: (value) {
                            final length = value?.trim().length ?? 0;
                            if (length < 2) return '2文字以上で入力してください';
                            if (length > 20) return '20文字以内で入力してください';
                            return null;
                          },
                          onFieldSubmitted: (_) => _save(),
                        ),
                        if (_error != null)
                          Text(
                            _error!,
                            style: const TextStyle(color: Colors.red),
                          ),
                        const SizedBox(height: 12),
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton(
                            onPressed: _busy ? null : _save,
                            child:
                                _busy
                                    ? const SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                    : const Text('この名前で始める'),
                          ),
                        ),
                      ],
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
}

class _AuthLoadingScreen extends StatelessWidget {
  const _AuthLoadingScreen();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(body: Center(child: CircularProgressIndicator()));
  }
}

class _AuthErrorScreen extends StatelessWidget {
  const _AuthErrorScreen({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 52, color: Colors.red),
              const SizedBox(height: 16),
              Text(message, textAlign: TextAlign.center),
              const SizedBox(height: 20),
              OutlinedButton(
                onPressed: onRetry,
                child: const Text('ログイン画面へ戻る'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _firebaseMessage(FirebaseAuthException error) {
  switch (error.code) {
    case 'network-request-failed':
      return 'ネットワークに接続できません。';
    case 'operation-not-allowed':
      return 'このログイン方法が Firebase で有効になっていません。';
    case 'account-exists-with-different-credential':
      return '同じメールアドレスの別のログイン方法が登録されています。';
    default:
      return '認証に失敗しました（${error.code}）';
  }
}
