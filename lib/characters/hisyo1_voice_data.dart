class Hisyo1Voice {
  final String asset;
  final String subtitle;

  const Hisyo1Voice({required this.asset, required this.subtitle});
}

const String _base = 'characters/秘書１/ボイス/';

// ホームボイス（キャラタップ時）
const List<Hisyo1Voice> hisyo1HomeVoices = [
  Hisyo1Voice(
    asset: '$_baseホーム1.wav',
    subtitle: 'お疲れ様です。 今日も"一緒に" 張り切ってゆきましょう。',
  ),
  Hisyo1Voice(asset: '$_baseホーム2.wav', subtitle: '貴方の頑張り、 よぉーく見ていますよ。'),
  Hisyo1Voice(asset: '$_baseホーム3.wav', subtitle: '今日はどこまで行けるでしょうか。'),
];

// お褒めボイス（達成時）
const List<Hisyo1Voice> hisyo1PraiseVoices = [
  Hisyo1Voice(
    asset: '$_baseお褒め1.wav',
    subtitle: 'お疲れ様です。 今日のあなたもよく頑張っていましたね。 あなたは素晴らしい一歩 を歩んだのです。',
  ),
  Hisyo1Voice(
    asset: '$_baseお褒め2.wav',
    subtitle: 'これは中々。ずいぶんと強い意思を持ったお方のようですね。見どころがあります。',
  ),
];

// 最上級のお褒めボイス（連続達成等）
const List<Hisyo1Voice> hisyo1HighPraiseVoices = [
  Hisyo1Voice(
    asset: '$_base最上級1.wav',
    subtitle: '素晴らしい 花丸です！見事自分に打ち勝ちました！明日のあなたも楽しみです。この調子で連続達成していきましょう',
  ),
  Hisyo1Voice(
    asset: '$_base最上級2.wav',
    subtitle: 'なんと。挑戦しただけでなく達成するとは。 あなたに対する私 の評価 も改めざるを得ませんね。',
  ),
];

// 軽い叱りボイス（少しオーバー時）
const List<Hisyo1Voice> hisyo1LightScoldVoices = [
  Hisyo1Voice(
    asset: '$_base軽い叱り1.wav',
    subtitle: '少々オーバーしてしまいましたね。明日のあなたに期待、 していますよ。',
  ),
  Hisyo1Voice(
    asset: '$_base軽い叱り2.wav',
    subtitle: 'まぁこんなものでしょう。挑戦にこそ意味があるのです。 明日も頑張りましょう。 あなたならできますよ。',
  ),
];

// 叱りボイス（大きく超過時）
const List<Hisyo1Voice> hisyo1ScoldVoices = [
  Hisyo1Voice(
    asset: '$_base叱り1.wav',
    subtitle: 'どうか私の期待を裏切らないでくれますか？ 明日のあなたの頑張り、 信じていますよ。',
  ),
  Hisyo1Voice(asset: '$_base叱り2.wav', subtitle: '失望させないでくれます？'),
  Hisyo1Voice(asset: '$_base叱り3.wav', subtitle: '挑戦する心意気は素晴らしいです。 次は頑張りましょう。'),
];
