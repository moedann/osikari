part of '../main.dart';

Future<String> loadSelectedCharacterId() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final selected = prefs.getString('selected_character') ?? 'default';
    if (selected.contains('琴野') || selected.contains('胡兎')) {
      await prefs.setString('selected_character', '星響');
      return '星響';
    }
    return selected;
  } catch (e) {
    debugPrint('loadSelectedCharacterId error: $e');
    return 'default';
  }
}

// 好感度を 0〜100 の範囲に収める（範囲外の値を防ぐため）
int _clampAffection(int v) => v.clamp(kAffectionMin, kAffectionMax);

// キャラクターIDから表示用の名前を返す（一部IDは表示名が異なる）
// 例: '秘書１' → 'マユカ'
String getCharacterDisplayName(String characterId) {
  switch (characterId) {
    case '星響':
      return '星響';
    case '飛燕':
      return '飛燕';
    case '秘書ちゃん':
      return '秘書ちゃん';
    case '天野 ゆら':
      return '天野 ゆら';
    case '秘書１':
      return 'マユカ';
    default:
      return characterId;
  }
}

// 指定キャラの好感度を読む。
// キー: 'affection_星響' のような形式で保存されている。
Future<int> loadAffection(String characterId) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt('affection_$characterId') ?? kAffectionDefault;
  } catch (e) {
    debugPrint('loadAffection error: $e');
    return kAffectionDefault;
  }
}

// 好感度を delta 分変化させる（プラスで加算、マイナスで減算）。
// 戻り値は変化後の好感度値（0〜100の範囲に収められる）。
Future<int> changeAffection(String characterId, int delta) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final current = prefs.getInt('affection_$characterId') ?? kAffectionDefault;
    final next = _clampAffection(current + delta);
    await prefs.setInt('affection_$characterId', next);
    return next;
  } catch (e) {
    debugPrint('changeAffection error: $e');
    return kAffectionDefault;
  }
}

// 好感度を value に直接セットする（上書き）。0〜100にクランプされる。
Future<int> setAffection(String characterId, int value) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final next = _clampAffection(value);
    await prefs.setInt('affection_$characterId', next);
    return next;
  } catch (e) {
    debugPrint('setAffection error: $e');
    return kAffectionDefault;
  }
}

// 好感度を変更する対象キャラIDのリストを返す。
// kKnownCharacterIds（既知の全キャラ）に加えて、現在選択中IDも必ず含む。
List<String> _affectionTargetCharacterIds({String? selectedId}) {
  final set = <String>{...kKnownCharacterIds, 'default'};
  if (selectedId != null && selectedId.isNotEmpty) set.add(selectedId);
  return set.toList();
}

/// 複数キャラへ同一の好感度加算を行う（実質: 好感度をグローバル運用する）
/// 戻り値は「現在選択中キャラ」の加算後の好感度。
Future<int> changeAffectionForAllCharacters(int delta) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final selected = await loadSelectedCharacterId();
    final ids = _affectionTargetCharacterIds(selectedId: selected);

    int? selectedNext;
    for (final id in ids) {
      final next = await changeAffection(id, delta);
      await prefs.setInt('last_affection_delta_$id', delta);
      if (id == selected) selectedNext = next;
    }
    return selectedNext ?? (await loadAffection(selected));
  } catch (e) {
    debugPrint('changeAffectionForAllCharacters error: $e');
    final selected = await loadSelectedCharacterId();
    return loadAffection(selected);
  }
}

// 全キャラの好感度を同じ値に上書きする（週リセット等で使用）。
Future<void> setAffectionForAllCharacters(int value) async {
  try {
    final selected = await loadSelectedCharacterId();
    final ids = _affectionTargetCharacterIds(selectedId: selected);
    for (final id in ids) {
      await setAffection(id, value);
    }
  } catch (e) {
    debugPrint('setAffectionForAllCharacters error: $e');
  }
}

// 日付を "YYYY-MM-DD" 形式の文字列キーに変換する（SharedPreferences のキーに使用）。
String _formatDateKey(DateTime dt) {
  return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
}
