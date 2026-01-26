import 'package:flutter/material.dart';
import '../main.dart'
    show
        loadDailyUsageEntries,
        loadSelectedCharacterId,
        getCharacterDisplayName;

class ResultStoryPage extends StatefulWidget {
  const ResultStoryPage({super.key});

  @override
  State<ResultStoryPage> createState() => _ResultStoryPageState();
}

class _ResultStoryPageState extends State<ResultStoryPage> {
  bool _loading = true;
  int _kept = 0;
  int _over = 0;
  String _characterId = 'default';
  String? _characterAsset;
  int _current = 0;
  List<String> _lines = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final entries = await loadDailyUsageEntries();
      // Count ALL apps (both default and custom) for story
      final kept = entries.where((e) => e.usageMs <= e.limitMinutes * 60000).length;
      final over = entries.length - kept;
      
      // Debug log
      print('=== Result Story Debug ===');
      print('Total entries: ${entries.length}');
      print('Kept: $kept, Over: $over');
      for (var e in entries) {
        final status = e.usageMs <= e.limitMinutes * 60000 ? '達成' : '未達成';
        print('App: ${e.meta.id} (${e.meta.name}), usage: ${e.usageMs}ms, limit: ${e.limitMinutes}min [$status]');
      }
      
      final charId = await loadSelectedCharacterId();
      final displayName = getCharacterDisplayName(charId);
      final asset = _assetForId(charId);
      final line1 = kept == 0
          ? '今日はまだ約束を守れなかったよ…'
          : '今日は${kept}個のアプリで約束をまもれたよ！';
      final line2 = over == 0
          ? '全部のアプリで約束を守れたね！すごい！'
          : 'だけど${over}個のアプリで約束を守れなかったね';
      final line3 = _line3(charId, displayName, kept, over);
      if (!mounted) return;
      setState(() {
        _kept = kept;
        _over = over;
        _characterId = charId;
        _characterAsset = asset;
        _lines = [
          line1,
          line2,
          line3,
        ];
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _lines = ['データの読み込みに失敗しました'];
      });
    }
  }

  String _line3(String charId, String displayName, int kept, int over) {
    final lower = charId.toLowerCase();
    if (charId.contains('飛燕') || lower.contains('hien')) {
      return 'あと少しで完璧っすよ、${displayName}と一緒にがんばりましょう！';
    }
    if (charId.contains('琴野') || charId.contains('胡兎') || lower.contains('kotonoha')) {
      return '次は全部守ろうね、${displayName}は応援してるよ！';
    }
    if (charId.contains('星響') || lower.contains('hibiki')) {
      return '今日もお疲れさま。明日はもっと上を目指そう！';
    }
    if (charId.contains('秘書') || lower.contains('hisho') || lower.contains('hisyo')) {
      return '予定管理はお任せください。次は全勝を狙いましょう。';
    }
    // Default
    return '今日はがんばったね。明日も一緒にがんばろう！';
  }

  void _next() {
    if (_current >= _lines.length - 1) {
      Navigator.of(context).pop();
    } else {
      setState(() => _current++);
    }
  }

  String? _assetForId(String id) {
    final lower = id.toLowerCase();
    if (lower.contains('夜雲') || lower.contains('yorugumo') || lower.contains('sora')) {
      return 'assets/images/characters/yorugumo_sora.png';
    }
    if (lower.contains('琴野') || lower.contains('kotonoha') || lower.contains('胡兎')) {
      return 'assets/images/characters/kotonoha_koto.png';
    }
    if (id.contains('秘書') || lower.contains('hisyo') || lower.contains('hisho')) {
      return 'assets/images/characters/hisyo.png';
    }
    if (id.contains('飛燕') || lower.contains('飛燕') || lower.contains('hien')) {
      return 'assets/images/characters/hien.png';
    }
    if (lower.contains('星響') || lower.contains('hibiki')) {
      return 'assets/images/characters/hibiki.png';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final display = getCharacterDisplayName(_characterId);
    final line = (_lines.isEmpty || _current >= _lines.length) ? '' : _lines[_current];
    return Scaffold(
      appBar: AppBar(
        title: const Text('今日のリザルト'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  const SizedBox(height: 16),
                  SizedBox(
                    height: 320,
                    child: Stack(
                      alignment: Alignment.bottomCenter,
                      children: [
                        Container(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                Colors.blueGrey.shade900.withOpacity(0.85),
                                Colors.blueGrey.shade700.withOpacity(0.65),
                              ],
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                            ),
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 60, left: 12, right: 12),
                          child: _characterAsset != null
                              ? ClipRRect(
                                  borderRadius: BorderRadius.circular(16),
                                  child: Image.asset(
                                    _characterAsset!,
                                    fit: BoxFit.contain,
                                    height: 280,
                                    errorBuilder: (_, __, ___) => _fallbackAvatar(display),
                                  ),
                                )
                              : _fallbackAvatar(display),
                        ),
                        Positioned(
                          bottom: 62,
                          child: Material(
                            color: Colors.transparent,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              decoration: BoxDecoration(
                                color: Colors.black.withOpacity(0.55),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                display,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          bottom: 12,
                          child: Row(
                            children: [
                              Chip(
                                avatar: const Icon(Icons.check, size: 18, color: Colors.white),
                                backgroundColor: Colors.green.shade600,
                                label: Text('達成 ${_kept}件', style: const TextStyle(color: Colors.white)),
                              ),
                              const SizedBox(width: 8),
                              Chip(
                                avatar: const Icon(Icons.warning_amber_rounded, size: 18, color: Colors.white),
                                backgroundColor: Colors.orange.shade600,
                                label: Text('未達 ${_over}件', style: const TextStyle(color: Colors.white)),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  const SizedBox(height: 8),
                  Card(
                    color: Colors.white.withOpacity(0.60),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        line,
                        style: const TextStyle(fontSize: 18),
                      ),
                    ),
                  ),
                  const Spacer(),
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton(
                          onPressed: _next,
                          child: Text(_current >= _lines.length - 1 ? '閉じる' : '次へ'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => Navigator.of(context).pop('open_total'),
                          icon: const Icon(Icons.summarize),
                          label: const Text('今日の合計を見る'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
    );
  }
}

Widget _fallbackAvatar(String display) {
  return Container(
    decoration: BoxDecoration(
      color: Colors.blueGrey.shade800,
      borderRadius: BorderRadius.circular(12),
    ),
    alignment: Alignment.center,
    child: Text(
      display.isNotEmpty ? display[0] : '?',
      style: const TextStyle(color: Colors.white, fontSize: 28),
    ),
  );
}
