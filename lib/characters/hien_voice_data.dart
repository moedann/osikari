// ============================================================
// hien_voice_data.dart
// 【役割】キャラクター「飛燕（ひえん）」のボイスファイルパスを定義する
//
// 使い方:
//   - hienPraiseVoiceAsset  : 制限達成時（褒める）に再生するwavファイルのパス
//   - hienScoldVoiceAsset   : 制限超過時（叱る）に再生するwavファイルのパス
//
// 実際のファイルは assets/audio/ フォルダに入っている。
// pubspec.yaml の assets セクションに登録が必要。
// ============================================================

// 褒めボイス：ユーザーが使用制限を守れた時に再生する
const String hienPraiseVoiceAsset = 'audio/ひえんほめ.wav';

// 叱りボイス：ユーザーが使用制限を超過した時に再生する
const String hienScoldVoiceAsset = 'audio/ひえんしかり.wav';
