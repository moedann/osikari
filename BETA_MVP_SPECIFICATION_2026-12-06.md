# 「推しかり！」β版 MVP 詳細仕様書

- **作成日**：2026-12-06
- **対象リポジトリ**：`moedann/osikari`（[ROADMAP_2026-12-06.md](ROADMAP_2026-12-06.md) / [MEETING_POLICY_PROPOSAL_2026-12-06.md](MEETING_POLICY_PROPOSAL_2026-12-06.md) と対になる技術・体験仕様書）
- **対象読者**：開発メンバー（人間が読んで全体像と理由がすぐ分かり、AIがそのまま実装の設計図として参照できる構成）

---

## 目次

1. [β版MVPの定義と完成ライン（何ができたら完成か）](#1-β版mvpの定義と完成ライン何ができたら完成か)
2. [全体アーキテクチャと既存コードの現在地](#2-全体アーキテクチャと既存コードの現在地)
3. [VRoid（3D）導入仕様（自動切替・モーション・口パク）](#3-vroid3d導入仕様自動切替モーション口パク)
4. [LLM自由会話仕様（使用モデル・プロンプト・自己嫌悪防止ルール）](#4-llm自由会話仕様使用モデルプロンプト自己嫌悪防止ルール)
5. [月1,000円以下に収めるコスト設計（試算と安全装置）](#5-月1000円以下に収めるコスト設計試算と安全装置)
6. [ゲーム音声方式の仕様 & 事前生成ボイス全30種リスト](#6-ゲーム音声方式の仕様--事前生成ボイス全30種リスト)
7. [省電力監視・介入・継続ループの接続設計](#7-省電力監視介入継続ループの接続設計)
8. [新3ステップ・チュートリアル仕様](#8-新3ステップチュートリアル仕様)
9. [7日間チャレンジ代替設計：「週次・絆シーズン制」](#9-7日間チャレンジ代替設計週次絆シーズン制)
10. [新ホーム画面UIの接続要件（β版での最小構成）](#10-新ホーム画面uiの接続要件β版での最小構成)

---

## 1. β版MVPの定義と完成ライン（何ができたら完成か）

### 目的（北極星）
- **YouTube等の見すぎによって「また時間を溶かしてしまった…」と自己嫌悪に陥る状態を防ぐこと。**
- 冷たい時間制限・罰則ではなく、**「目の前の3Dパートナー（VRoid）が現実の使用状況に気づいて呼び止め、弱音を受け止めて自己嫌悪を中和し、小さな合意で前向きに戻してくれる」**体験を作る。

### β版完成の5つの必須条件（MVP達成ライン）

| # | 領域 | 完成条件 |
|---|---|---|
| 1 | **VRoid（3D）** | 画面上で `.vrm` モデルが表示され、プリセットモーション・表情・口パクが動くこと（※導入時に2D立ち絵フォールバックは自動無効化）。 |
| 2 | **LLM自由会話** | リアルタイムのスマホ使用状況とユーザーの弱音に合わせ、自己嫌悪を防ぐルールで短文応答（JSON形式）を返すこと。 |
| 3 | **ゲーム音声方式** | 「LLM自由テキスト ＋ VRM口パク ＋ 事前生成の相槌ボイス（24種）＆ 締めの決めボイス（6種）同梱」が自然に連動すること。 |
| 4 | **監視・継続ループ** | 省電力「予測アラーム監視」の自動開始、新3ステップチュートリアル、超過呼び止め、「週次・絆シーズン制」が新ホームUIから一本の導線で繋がっていること。 |
| 5 | **コスト基準** | テスト段階のLLM運用費が **月1,000円以下** に収まる設計（文字数制限・回数上限・中継サーバー制御）であること。 |

> **※β版では作らないもの（Phase 4 へ後ろ倒し）**：勉強へ繋げて褒める専用タイマー（チェックポイント仕様）、動的TTSによるフル音声生成、マユカ等他キャラクターの複数展開。

---

## 2. 全体アーキテクチャと既存コードの現在地

```text
┌─────────────────────────────────────────────────────────────────────────┐
│ Android Native (Kotlin)                                                 │
│  UsageLimitMonitor / UsageLimitPredictionPolicy / UsageLimitAlarm...    │
│   └─ 残り時間から次回チェックを予測（画面OFF時は15分バックオフ）        │
│   └─ 超過検知 → OverlayService（呼び止めバナー）/ 通知                  │
│        ├─ [彼女と話す] ──► MainActivity (open_conversation=true)        │
│        ├─ [あと5分だけ] ─► 1日2回までスヌーズ延長                      │
│        └─ [閉じて休む] ──► 当日通知抑制                                 │
└───────────────────────────────┬─────────────────────────────────────────┘
                                │ MethodChannel ('com.example.usage_stats')
┌───────────────────────────────▼─────────────────────────────────────────┐
│ Flutter App (Dart)                                                      │
│  RootScreen ──► 初回: TutorialPage (3ステップ) ──► ensureAutoMonitoring │
│    ├─ 新ホームUI（絆ゲージ・親愛ランク・会話入口・監視状態）※今後実装   │
│    └─ ConversationPage                                                  │
│         ├─ CharacterStageShell ──► VRM(WebView + three-vrm) / 2D代用    │
│         ├─ CompanionAiBackend ───► 中継サーバー ──► Gemini API          │
│         ├─ AudioPlayer ──────────► 同梱WAV再生 ＋ 口パク連動            │
│         └─ WeeklyBondSeasonService ──► 週リセット絆 ＋ 累計親愛ランク   │
└─────────────────────────────────────────────────────────────────────────┘
```

### 実装状況の整理（2026-12-06時点）

| コンポーネント | 状態 | 主なファイル |
|---|---|---|
| 省電力予測監視・スヌーズ | **土台実装済み（要実機確認）** | `UsageLimitPredictionPolicy.kt`, `UsageLimitMonitor.kt`, `MainActivity.kt`, `OverlayService.kt`, `lib/services/monitoring_service.dart` |
| VRoid受け皿＋2D代用切替 | **土台実装済み（WebView本体はこれから）** | `lib/services/character_stage_controller.dart`, `lib/widgets/character_stage_shell.dart` |
| 新3ステップチュートリアル | **土台実装済み（要実機確認）** | `lib/pages/tutorial_page.dart`, `lib/pages/root_screen.dart` |
| 会話画面・A/B/C抽象・仮応答 | **器実装済み（LLM連携・新ボイスはこれから）** | `lib/pages/conversation_page.dart`, `lib/services/companion_dialogue_service.dart` |
| 週次・絆シーズン制ロジック | **土台実装済み（ホームUI表示はこれから）** | `lib/services/weekly_bond_season_service.dart` |
| 新ホーム画面UI | **未実装（現ホームは旧ダッシュボード）** | `lib/pages/daily_home_redesign.dart`（改修または置換予定） |

---

## 3. VRoid（3D）導入仕様（自動切替・モーション・口パク）

### 3-1. なぜFlutterにWebView + Three.js方式を使うのか
- Unity組み込みはアプリ容量・ビルド時間・メモリ負荷が大きくなりやすい。
- 本プロジェクトはすでに `pubspec.yaml` に `webview_flutter: ^4.14.1` および `assets/vrm/`、`assets/vrm/vendor/`、`assets/vrm/motions/` のアセット定義が入っている。
- Flutter 内の軽量 WebView で **Three.js + `@pixiv/three-vrm`** を動かすことで、追加ライセンス費0円・Unity不要で `.vrm` 表示、`.vrma` モーション、表情 BlendShape、音声連動リップシンクを実現する。

### 3-2. 配置ルールと「2D代用の自動無効化」
すでに実装されている `CharacterModelConfig.resolve(...)`（`lib/services/character_stage_controller.dart`）のルールを正とする：
1. アプリ起動・画面初期化時に `AssetManifest` から `assets/vrm/companion.vrm` の存在を確認する。
2. **`companion.vrm` が存在する場合**：`vrmEnabled = true`、`preferredMode = CharacterRenderMode.vrm3d` となり、`CharacterStageShell` は `vrmRendererBuilder`（WebView 3Dステージ）のみを描画し、**2D立ち絵フォールバックは一切動作しない**。
3. **`companion.vrm` が未配置の場合のみ**：2D立ち絵フォールバック（`_Portrait2dFallbackStage`）が動作する。

### 3-3. プリセットモーション・表情仕様
`CharacterStageController` に定義済みの5モーション・4表情に 1対1 で対応させる。

| 識別子 | 種別 | 使いどころ | VRoid側（`.vrma` / BlendShape） |
|---|---|---|---|
| `idle` | モーション | 待機中・発話終了後 | 呼吸＋軽い体重移動のループ |
| `nod` | モーション | 弱音への共感・傾聴（トーンB） | 首を少し傾げて頷く |
| `tsun` | モーション | 超過のツッコミ・延長交渉（トーンC） | 腕組み／腰に手を当てる |
| `happy` | モーション | 褒め・挨拶・小さな勝ち | 両手を胸元／小さくガッツポーズ |
| `wave` | モーション | 初回挨拶・ホーム復帰 | 軽く手を振る |
| `neutral` | 表情 | 通常待機 | デフォルト＋自動まばたき |
| `gentle` | 表情 | 共感・寄り添い（トーンB） | 優しい微笑み／少し心配そうな眉 |
| `tsun` | 表情 | 呆れ・呼び止め（トーンC） | ジト目／軽くむくれた口元 |
| `happy` | 表情 | 全力褒め・嬉しい時 | 満面の笑顔（目閉じ笑い含む） |

### 3-4. Flutter ↔ WebView（Three.js）ブリッジ仕様
1. **描画カメラ**：スマホ縦画面のバストアップ（胸上〜腰上）を基本にし、表情と口パクが見えやすい構図に固定する（足元の接地ズレ調整コストも削減）。
2. **ローカルアセット読込**：Android WebView の `file://` CORS 制限を避けるため、HTML/JS/VRM/VRMA はローカルアセットサーバーまたは `webview_flutter` のアセットハンドラ経由で読み込む。
3. **状態同期**：`CharacterStageController.toVrmBridgePayload()` が返す JSON を JS 関数 `window.oshikariVrm.applyState(payload)` へ渡す：
   ```json
   {
     "characterId": "companion_beta",
     "vrmAssetPath": "assets/vrm/companion.vrm",
     "motion": "nod",
     "expression": "gentle",
     "isSpeaking": true,
     "lipSyncLevel": 0.72
   }
   ```
4. **口パク（リップシンク）連動**：
   - 同梱WAV再生中は `CharacterStageController` の `lipSyncLevel`（0.0〜1.0）に連動し、VRMの母音 BlendShape（`aa` / `ih` / `ou` を擬似的に揺らす）をリアルタイム更新する。
   - **音声がない文字表示時間（自由テキストの余韻）**：相槌ボイスが終わったあとも、テキスト長に応じた短い余韻（例：1.2〜2.0秒）だけ控えめな口パクまたは頷きモーションを残してから `idle` に戻す。
5. **メモリ・負荷対策**：WebView の3Dステージはアプリ内画面（会話画面・新ホーム・チュートリアル）のみで起動し、他アプリ上に被せる **Androidオーバーレイ（`OverlayService`）は軽量の顔アイコン＋吹き出し** に留める。

---

## 4. LLM自由会話仕様（使用モデル・プロンプト・自己嫌悪防止ルール）

### 4-1. 採用モデルと接続構成
- **採用モデル**：**`gemini-3.5-flash-lite`**（軽量・高速・低コスト、構造化JSON出力に対応）
  - ※さらに高品質な寄り添いが必要になった場合でも、中継サーバー側の設定変更だけで `gemini-3.6-flash` 等へ差し替え可能な構成にする。
- **接続方式**：APIキーをアプリ内に直書きすると抜かれるため、**Flutter（`CompanionAiBackend` 実装） → 中継サーバー（Firebase Functions / Cloud Run） → Gemini API** の構成をとる。
- **モデルパラメータ制約**：
  - Thinking（思考トークン）はコストとレイテンシを抑えるため **OFF（または最小）** に設定する。
  - Structured Output（`response_mime_type: "application/json"`）で出力形式を厳格に固定する。

### 4-2. 「行動は止めるが、自己嫌悪を防ぐ」システムプロンプト設計

#### 核心ルール（人格の3トーン使い分け）
1人のキャラクターが状況に応じて **A・B・C の3トーン** を自然に切り替える。

| トーン | `CompanionTone` | 発動条件 | 振る舞いルール |
|---|---|---|---|
| **A：気楽な同棲彼女** | `dailyPartner` | 通常の呼びかけ・雑談・軽い超過 | 親しみやすいタメ口。肩をトントンと叩く温度感で現実に引き戻す。 |
| **B：包容力お姉さん** | `gentleSister` | ユーザーが「疲れた」「やりたくない」「だらだらしたい」「無理」等の弱音を出した時 | **厳しさ0：優しさ10**。正論で説教せず「それだけ頑張ってる証拠だよ」と感情を受け止め、自己嫌悪を中和する。 |
| **C：世話焼きツンデレ** | `caringTsun` | 延長を繰り返す時・あと一押しの時 | 愛のあるツッコミで引き戻す。**ただし「失望した」「ダメだね」等の人格否定・罰言葉は絶対禁止。** |

#### 自己嫌悪を防ぐための禁止事項・会話原則（プロンプトに明記）
1. **数字の裁判をしない**：「90分も見ました、30分オーバーです」と責めず、「90分かぁ、ちょっと現実から離れたくなった？」と背景に関心を向ける。
2. **返答は短文（40〜70文字・2〜3文以内）**：スマホの吹き出しで一瞬で読め、圧迫感を与えない。
3. **必ず「今の自分を肯定できる小さな着地」を差し出す**：「あと5分だけにして戻っておいで」「もうスマホ置いてお水一口飲めたら合格だよ」など、ハードルを極限まで下げる。
4. **止めた瞬間は100%褒める**：ユーザーが終了を選んだら、それまで何分見ていたかは一切蒸し返さない。

### 4-3. LLM入出力データ仕様（Structured Output）

#### リクエスト（Flutter → 中継サーバー → LLM）
```json
{
  "situation": {
    "trigger": "over_limit",
    "appName": "YouTube",
    "usageMinutes": 75,
    "limitMinutes": 60,
    "snoozeRemainingToday": 2,
    "hourOfDay": 22,
    "weeklyBond": 36,
    "affectionRank": 2
  },
  "history": [
    {"role": "assistant", "text": "ねぇ、YouTubeが75分だよ〜。ちょっと疲れてたりする？"},
    {"role": "user", "text": "いやでも疲れてるから勉強したくないんだよぉ、だらだらしたいんだよぉ"}
  ],
  "userMessage": "いやでも疲れてるから勉強したくないんだよぉ、だらだらしたいんだよぉ"
}
```
※会話履歴は **直近6ターン（3往復）まで** に制限し、入力トークン肥大を防ぐ。

#### レスポンス（LLM → 中継サーバー → Flutter）
```json
{
  "message": "毎日がんばってたら疲れちゃうよね。無理に気合入れなくていいから、まずはスマホ置いて深呼吸だけしよ？",
  "tone": "gentleSister",
  "expression": "gentle",
  "motion": "nod",
  "voiceId": "ack_gentle_sokka",
  "isClosing": false,
  "quickReplies": [
    "うん、深呼吸してみる",
    "あと5分だけ見たい…",
    "わかった、閉じて休む！"
  ]
}
```

---

## 5. 月1,000円以下に収めるコスト設計（試算と安全装置）

### 5-1. `gemini-3.5-flash-lite` ベースのコスト試算

Gemini API 公式料金表（Paid Tier / Standard）に基づく試算：
- **入力単価**：`$0.30 / 100万トークン`
- **出力単価**（Thinkingトークン含む）：`$2.50 / 100万トークン`
- **（参考）Free Tier**：初期検証の単体テスト時は無料枠（0円）も利用可能（※学習利用規定ありのため、テスター配布・本番前検証からは Paid Tier 推奨）。

#### 1ターンあたりのトークン見積もり
- **入力**：システムプロンプト（約350トークン）＋ 状況JSON（約100トークン）＋ 直近履歴最大6ターン（約350トークン）＝ **約800トークン**
- **出力**：構造化JSON（セリフ70文字＋各タグ＝約120〜150トークン、Thinking OFF設定）＝ **最大150トークン**

#### 1ターン・1人・10人あたりの月額費用（1ドル＝150円換算）
- **1ターンの原価**：
  `(800 × $0.30 + 150 × $2.50) / 1,000,000 = $0.00024 + $0.000375 = $0.000615`（**約0.092円／ターン**）
- **1日15ターン × 30日 ＝ 月450ターン使うヘビーテストユーザー1人あたり**：
  `450 × 0.092円 ≒ 約41.5円／月`
- **テストメンバー10人が全員毎日15ターン話した場合**：
  `約415円／月`（**月1,000円以下を余裕でクリア**）

### 5-2. 絶対に1,000円を超えさせない4つの安全装置（必須実装）

1. **音声代を完全に0円化する（ゲーム音声方式）**：動的TTS APIは呼ばず、事前同梱WAVのみを再生する。
2. **中継サーバー側での1日回数上限（Rate Limit）**：
   - Firestore / Firebase Auth の `uid` 単位で **1日あたり20ターンまで** に制限（上限到達時は自動的にローカルの `RuleBasedCompanionBackend` 応答へフォールバック）。
   - 1ユーザーメッセージは最大120文字でトリミング。
3. **LLM出力トークン上限と履歴ウィンドウ制限**：
   - `maxOutputTokens` を **220** 程度に制限し、暴走長文を防ぐ。
   - 送信する会話履歴は **直近6ターンのみ** に固定する。
4. **Google Cloud 予算アラート設定**：
   - 請求アカウント側で **月額500円・800円・1,000円** の予算アラート（メール通知）を設定し、テスト中に想定外消費があれば即検知する。

---

## 6. ゲーム音声方式の仕様 & 事前生成ボイス全30種リスト

### 6-1. ゲーム音声方式とは何か（なぜ自然で効果的なのか）
ペルソナシリーズやノベルゲームで使われる手法を応用する。

```text
[1ターン内の再生シーケンス]
 1. LLMから返答JSONを受信（message + voiceId + expression + motion）
 2. キャラクターが expression / motion に遷移し、同時に口パクを開始
 3. AudioPlayer が voiceId に対応する事前同梱WAVを即座に再生（遅延0ms）
    └─ 通常会話時：冒頭に「相槌・感情ボイス（0.6〜1.5秒）」が鳴る
    └─ 会話終了／合意時：「締めの決めボイス（2.0〜4.0秒）」が鳴る
 4. 吹き出しに LLMの自由テキストを表示（人間の脳が「声の感情＋口パク＋文章」を一体として知覚）
 5. 音声終了（＋テキスト長に応じた0.8〜1.5秒の余韻）後に口パクを止め、idle へ戻す
```

- **メリット**：①動的TTSのAPIコスト・待ち時間がゼロ、②最後の「締めボイス」をフルセリフで用意するため余韻が強い、③オフラインや回数制限フォールバック時にも同じ仕組みで動く。

### 6-2. 事前生成ボイス 全30種リスト（相槌24種 ＋ 締め6種）

保存先ディレクトリ案：`assets/audio/companion/`（`pubspec.yaml` に `- assets/audio/companion/` を登録）

#### カテゴリA：受け止め・共感の相槌（トーンB・自己嫌悪中和用：7種）

| # | `voiceId` | ファイル名 | セリフ例 | 秒数目安 | 連動表情 / 動き |
|---|---|---|---|---|---|
| 1 | `ack_gentle_sokka` | `ack_gentle_sokka.wav` | 「そっかぁ…」 | 0.9s | `gentle` / `nod` |
| 2 | `ack_gentle_unun` | `ack_gentle_unun.wav` | 「うんうん、なるほどね」 | 1.3s | `gentle` / `nod` |
| 3 | `ack_gentle_otsukare` | `ack_gentle_otsukare.wav` | 「毎日おつかれさま」 | 1.3s | `gentle` / `nod` |
| 4 | `ack_gentle_wakaru` | `ack_gentle_wakaru.wav` | 「わかるよ、そういう日もあるよね」 | 1.8s | `gentle` / `nod` |
| 5 | `ack_gentle_shindoi` | `ack_gentle_shindoi.wav` | 「それはしんどかったね…」 | 1.4s | `gentle` / `nod` |
| 6 | `ack_gentle_daijobu` | `ack_gentle_daijobu.wav` | 「大丈夫、焦らなくていいよ」 | 1.6s | `gentle` / `nod` |
| 7 | `ack_gentle_yoshiyoshi` | `ack_gentle_yoshiyoshi.wav` | 「よしよし、よく話してくれたね」 | 1.8s | `gentle` / `nod` |

#### カテゴリB：日常・親しみの相槌（トーンA・同棲彼女用：6種）

| # | `voiceId` | ファイル名 | セリフ例 | 秒数目安 | 連動表情 / 動き |
|---|---|---|---|---|---|
| 8 | `ack_daily_neenee` | `ack_daily_neenee.wav` | 「ねぇねぇ」 | 0.7s | `neutral` / `wave` |
| 9 | `ack_daily_okaeri` | `ack_daily_okaeri.wav` | 「おかえり〜！」 | 0.9s | `happy` / `wave` |
| 10 | `ack_daily_un` | `ack_daily_un.wav` | 「うんっ！」 | 0.5s | `happy` / `nod` |
| 11 | `ack_daily_e` | `ack_daily_e.wav` | 「えっ、ほんとに？」 | 1.0s | `neutral` / `nod` |
| 12 | `ack_daily_maamaa` | `ack_daily_maamaa.wav` | 「まぁまぁ、落ち着いて？」 | 1.3s | `gentle` / `nod` |
| 13 | `ack_daily_nanishiteru` | `ack_daily_nanishiteru.wav` | 「今なにしてるの〜？」 | 1.2s | `neutral` / `idle` |

#### カテゴリC：呼び止め・愛のあるツッコミ相槌（トーンC・ストッパー用：5種）

| # | `voiceId` | ファイル名 | セリフ例 | 秒数目安 | 連動表情 / 動き |
|---|---|---|---|---|---|
| 14 | `ack_tsun_chotto` | `ack_tsun_chotto.wav` | 「ちょっと、見すぎじゃない？」 | 1.4s | `tsun` / `tsun` |
| 15 | `ack_tsun_mata` | `ack_tsun_mata.wav` | 「あーあ、また開いてる〜」 | 1.4s | `tsun` / `tsun` |
| 16 | `ack_tsun_mou` | `ack_tsun_mou.wav` | 「も〜、しょうがないなぁ」 | 1.4s | `tsun` / `tsun` |
| 17 | `ack_tsun_honto` | `ack_tsun_honto.wav` | 「ほんとに〜？ 怪しいなぁ」 | 1.5s | `tsun` / `tsun` |
| 18 | `ack_tsun_yakusoku` | `ack_tsun_yakusoku.wav` | 「ほら、約束思い出しなよ」 | 1.5s | `tsun` / `tsun` |

#### カテゴリD：肯定・褒めリアクション（小さな勝ちの承認用：6種）

| # | `voiceId` | ファイル名 | セリフ例 | 秒数目安 | 連動表情 / 動き |
|---|---|---|---|---|---|
| 19 | `ack_happy_erai` | `ack_happy_erai.wav` | 「えらいっ！」 | 0.7s | `happy` / `happy` |
| 20 | `ack_happy_sugoi` | `ack_happy_sugoi.wav` | 「すごいじゃん！」 | 0.9s | `happy` / `happy` |
| 21 | `ack_happy_yatta` | `ack_happy_yatta.wav` | 「やったね！」 | 0.8s | `happy` / `happy` |
| 22 | `ack_happy_sasuga` | `ack_happy_sasuga.wav` | 「さすが、やればできるじゃん」 | 1.6s | `happy` / `happy` |
| 23 | `ack_happy_ureshi` | `ack_happy_ureshi.wav` | 「わぁ、それ嬉しいな」 | 1.3s | `happy` / `nod` |
| 24 | `ack_happy_hanamaru` | `ack_happy_hanamaru.wav` | 「今日はもう花丸だよ！」 | 1.5s | `happy` / `happy` |

#### カテゴリE：会話の締めの決め・応援ボイス（クロージング専用：6種）

| # | `voiceId` | ファイル名 | セリフ例 | 使うタイミング | 連動表情 / 動き |
|---|---|---|---|---|---|
| 25 | `close_encourage_ganbaro` | `close_encourage_ganbaro.wav` | 「まぁ辛いことあるよね。でも、ここから少しずつ頑張ろ？」 | 弱音を受け止めた後、前向きに切り替える締め | `gentle` / `nod` |
| 26 | `close_encourage_ippo` | `close_encourage_ippo.wav` | 「よし、まずは小さな一歩だけ！ 応援してるからね」 | 勉強・作業へ戻る決心がついた時の締め | `happy` / `happy` |
| 27 | `close_snooze_5min` | `close_snooze_5min.wav` | 「しょうがないなぁ、あと5分だけだよ？ 終わったら戻ってきてね」 | 「あと5分だけ」延長を合意した時 | `tsun` / `tsun` |
| 28 | `close_rest_today` | `close_rest_today.wav` | 「今日はもう十分頑張ったよ。スマホ置いて、ゆっくり休もうね」 | 深夜・疲労時に休む着地を選んだ時 | `gentle` / `nod` |
| 29 | `close_praise_stopped` | `close_praise_stopped.wav` | 「ちゃんと自分で止められたね！ そういうところが本当にえらいよ」 | 「わかった、閉じて休む」を押した瞬間 | `happy` / `happy` |
| 30 | `close_daily_checkin` | `close_daily_checkin.wav` | 「今日も会えて嬉しかった！ 無理しすぎないでね」 | 毎日のチェックイン会話の締め | `happy` / `wave` |

> **※既存仮ボイスとの差し替え注意**：現在 `RuleBasedCompanionBackend`（`lib/services/companion_dialogue_service.dart`）では暫定でマユカ（`秘書１`）の「失望させないでくれます？」（`叱り2.wav`）を参照している箇所があるため、上記30種が完成次第すべて新ボイスへ置き換える。

---

## 7. 省電力監視・介入・継続ループの接続設計

### 7-1. 省電力「予測アラーム監視」の仕組み
常時フォアグラウンドサービスでのポーリングを廃止し、`AlarmManager` と残り時間予測による省電力監視（`UsageLimitPredictionPolicy` / `UsageLimitMonitor` / `UsageLimitAlarmScheduler`）をメインとする。

1. **自動開始**：初回チュートリアル完了時および通常起動時（`RootScreen._checkUsagePermission`）に、`hasUsagePermission == true` かつユーザーが明示的に停止（`monitoring_user_disabled == true`）していなければ `MonitoringService.ensureAutoMonitoring()` で自動開始する。
2. **予測スリープ**：対象アプリの上限まで残り時間 $R$ がある場合は、$R$ に近いタイミングまでアラームを寝かせる（最小再チェック間隔 `MINIMUM_RECHECK_MS = 15,000ms`）。
3. **画面OFF時バックオフ**：`PowerManager.isInteractive == false` の間は `SCREEN_OFF_MINIMUM_RECHECK_MS`（15分）以上間隔を空け、スリープ中の無駄な起床と誤介入を防ぐ。
4. **スヌーズと当日解除**：
   - 「あと5分だけお願い」：`snoozeAppLimit(appKey, minutes: 5)`。論理日あたり **最大2回（`MAX_SNOOZES_PER_DAY = 2`）** まで許可し、5分後に再呼び止め。
   - 「わかった、閉じて休む」：`dismissOverLimitForToday(appKey)` で当日の再通知を抑制する。

### 7-2. 超過呼び止め（`OverlayService`）→ 会話への接続
YouTube等の対象アプリが上限に達した際、全面遮断ではなく「会話の入口」を表示する：
- **表示要素**：彼女の顔アイコン（軽量）＋ 一言メッセージ ＋ 3ボタン
  1. **「彼女と話す」**（メイン）：`MainActivity` を `open_conversation = true` 付きで起動し、`ConversationPage` を超過アプリ情報付きで開く。
  2. **「あと5分だけお願い」**：残り回数を表示し、残っていれば5分間スヌーズして閉じる（回数切れ時は「彼女と話す」へ誘導）。
  3. **「わかった、閉じて休む」**：対象アプリをやめる意思確認として当日抑制し、`WeeklyBondSeasonService.recordPromiseKept()` の導線へ繋ぐ。

---

## 8. 新3ステップ・チュートリアル仕様

現在 [tutorial_page.dart](lib/pages/tutorial_page.dart) に実装済みの3ステップ構成をベースとする。初回起動時（`tutorial_completed == false`）に `RootScreen` から自動起動する。

| ステップ | タイトル | 画面内容と完了条件 | 裏側の処理 |
|---|---|---|---|
| **Step 1** | **彼女との出会い** | `CharacterStageShell`（VRoidまたは2D代用）が大きく表示され、挨拶セリフ＋起動ボイス＋口パクを再生。「次へ」で進む。 | `CharacterModelConfig.resolve` でVRM有無を自動判定 |
| **Step 2** | **見守るアプリと上限の約束** | 対象アプリ（YouTube 60分 / Instagram 45分 / X 45分 / TikTok 45分 等）を選択し、ざっくり目安時間を決める。 | `limit_<appId>` を保存（ネイティブ監視側も参照） |
| **Step 3** | **権限許可 ＆ 監視スタート** | 「使用履歴アクセス（必須）」「通知」「オーバーレイ」の3権限を案内し、アプリ復帰時に自動再判定。「始める」押下で完了。 | `tutorial_completed = true` 保存 → `WeeklyBondSeasonService().syncSeason()` → `rescheduleUsageLimitMonitoring` → `MonitoringService.ensureAutoMonitoring()` |

---

## 9. 7日間チャレンジ代替設計：「週次・絆シーズン制」

### 9-1. 置き換えの背景と既存コードの扱い
- チームで決めた「7日間チャレンジ」の意図は **「1週間ごとにリセットされる張り合い」** と **「毎日キャラと会話が生まれること」**。
- ただし「〇勝〇敗の成功・失敗判定」は失敗した日に自己嫌悪を生みやすいため、**既存の7日間チャレンジコードは削除せず保持したまま**、表向きの体験を [weekly_bond_season_service.dart](lib/services/weekly_bond_season_service.dart) の「週次・絆シーズン制」へ切り替える。

### 9-2. 2階建てパラメータ仕様（加点のみ・減点なし）

| 項目 | 仕様 | 役割 |
|---|---|---|
| **今週の絆ゲージ** (`weeklyBond`: 0〜100) | 毎週月曜（論理日 `day_reset_minutes` 基準）に **0へリセット** | 毎週フレッシュな気持ちで始められる張り合い |
| **累計親愛ランク & XP** (`affectionRank`, `totalXp`) | リセットされず永続蓄積。必要XPは `100, 140, 180, ...`（ランクごとに+40） | 努力が無駄にならないソシャゲ的蓄積感 |
| **解放称号** (`unlockedTitles`) | ランク到達で自動解放（例：Lv.2「気兼ねない同居人」→ Lv.3「素直に弱音を吐ける関係」→ Lv.5「お互いを支え合う相棒」→ Lv.7「なんでも話せる特別な隣人」→ Lv.10「一心同体のベストパートナー」） | 関係性の深まりの可視化 |

### 9-3. 加点アクションと毎日の会話ループ
失敗による減点・連勝途切れペナルティは一切置かない。

1. **毎日の会話チェックイン（+12絆 / +12XP、1論理日1回）**：
   - `buildDailyPrompt` が曜日・日替わりの問いかけ（例：月曜「今週はどんなペースで付き合っていこっか？」、平日「今日のうちにこれだけはやれたら花丸ってことある？」等）を出し、返答すると加算。
2. **誘惑時の寄り添い会話（+8絆 / +8XP）**：
   - 超過呼び止めから弱音を吐いて対話するだけで加算（「見すぎたけど相談できた」を肯定）。
3. **約束達成（+16絆 / +16XP）**：
   - 「わかった、閉じて休む」を選んだ時に加算。
4. **週またぎボーナス**：
   - 新しい週に入ると、先週の `weeklyBond` に応じてボーナスXP（`10〜60`）が付与され、彼女からの労いメッセージとともにリセットダイアログが表示される。

---

## 10. 新ホーム画面UIの接続要件（β版での最小構成）

現在 [daily_home_redesign.dart](lib/pages/daily_home_redesign.dart) に残っている旧ダッシュボード（旧画像ボタン・7日チャレンジ展開カード・好感度%中心表示）から、β版で最低限繋ぐべき画面要件は以下の通り：

1. **主役エリア（画面中央）**：`CharacterStageShell`（VRoid 3D／未導入時は2D立ち絵）を大きく配置し、タップで今日のチェックイン会話や挨拶が返る。
2. **コンパクトなソシャゲ情報バー（画面上部）**：
   - 「今週の絆ゲージ（`weeklyBond / 100`）」＋「親愛ランク（`Lv.x` ＋ 現在の称号）」
   - 本日の対象アプリ見守り状況（例：`YouTube 42/60分`・監視ON/OFF状態）
3. **メイン導線ボタン（旧画像ボタンを廃止し統一UIへ）**：
   - **「彼女と話す」**：`ConversationPage` を開く（日常会話・弱音・日次チェックイン）
   - **「見守り設定」**：対象アプリ・上限時間・論理日リセット時刻・監視ON/OFF
   - **（開発・テスト用）超過呼び止めプレビュー導線**：設定画面等に「呼び止め体験をテスト」ボタンを残し、メンバー検証を容易にする。
