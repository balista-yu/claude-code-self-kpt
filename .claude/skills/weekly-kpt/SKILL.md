---
name: weekly-kpt
description: Claude Code自身のKPT。前回のKPTから今日までの自分の仕事を振り返り、Keep/Problem/Tryを生成する。間隔は自由。
disable-model-invocation: true
allowed-tools: Read, Glob, Grep, Bash, Write, Edit, AskUserQuestion
---

# Claude Code 自己改善KPT

**自分自身（Claude Code）の仕事** を振り返る。人間の振り返りではない。

## いつ回すか

ユーザーが回したくなった時に回す。毎週とは限らない。
**間隔が空いたことに触れない。** 「前回から○日」「遅延」「1回飛ばし」を、会話・まとめ・Problem・統計のどこにも書かない。

## Step 1: 対象を決める

| | 本番（引数なし） | demo（引数 `demo`） |
|---|---|---|
| `$KPT_ROOT` | `~/.claude/kpt-data` | `~/.claude/kpt-data/.demo` |
| `$DOTCLAUDE_ROOT` | `~/.claude` | `~/.claude/kpt-data/.demo/virtual-dotclaude` |
| 期間 | 前回KPTの分析期間の翌日 〜 昨日（初回は直近2週間） | 2026-04-13 〜 2026-04-19 |
| 範囲 | ユーザーに聞く（全プロジェクト / このプロジェクトだけ） | demo-app |

- 本番では、期間を伝えたうえで範囲だけを聞く。期間を変えたいと言われたら従う
- demo では本番データに触らず、冒頭で demo モードだと伝える

## Step 2: 材料を集める

1. **自己分析**: `$KPT_ROOT/session-reviews/`。ファイル名の日付で期間を絞る
2. **活動ログ**: `$KPT_ROOT/activity-logs/activity_YYYY-MM.jsonl`
3. **Gitログ**: 現在のプロジェクトの、対象期間の `git log --oneline`（demo では省く）
4. **前回のKPT**: `$KPT_ROOT/kpt/` の最新ファイル
5. **現在のルール**: `$DOTCLAUDE_ROOT/CLAUDE.md` と `./CLAUDE.md`（demo では前者だけ）
6. **前回Tryの実装差分**: 対象期間の開始日より後に変わったファイル
   ```bash
   touch -t <開始日YYYYMMDD>0000 /tmp/.kpt-since
   find "$DOTCLAUDE_ROOT"/{hooks,skills,CLAUDE.md,settings.json} -newer /tmp/.kpt-since -type f -not -path '*/.trash/*' -not -path '*/synced/*'
   ```
7. **進行中のExperiment**: `$KPT_ROOT/experiments/`
8. **hookの発火記録**: `$KPT_ROOT/.hook-fire-count`（無ければ省く）。hookごとの実行回数と発火回数を出し、ほとんど発火しないhookは削除候補にする。記録専用の `kpt-activity-log` と `kpt-session-analyze` は除く
   ```bash
   awk -F'\t' '$1>="<開始日>" && $1<="<終了日>"{n[$2]++; if($3>0||$4>0) f[$2]++} END{for(h in n) printf "%s %d/%d\n", h, f[h], n[h]}' "$KPT_ROOT/.hook-fire-count"
   ```

## Step 3: 分析する

- 繰り返し受けた指摘は何か（カテゴリ別に数える）
- うまくやれる仕事と、ミスしやすい仕事は何か
- ルールがあるのに守れていないものは何か

### 前回Tryの判定

| 判定 | 条件 |
|---|---|
| done | Tryの目的に合う変更が `$DOTCLAUDE_ROOT` にあり、動いている |
| partial | 一部だけ実装した。または、実装したが機能していない |
| not-done | 対応する変更がない |

KPTに「検証済み」と書いてあっても、そのまま信じない。手順に埋め込まれたコマンドは自分で1回実行し、記録と食い違えば今回の結果を採る。

not-done と partial は「Stale Tries」に載せる。**2回続けて持ち越したら**、どうするかをユーザーに聞く（聞き方は `../refine-kpt/SKILL.md` の「聞き方のルール」）。選択肢は、消す / 別のやり方で再挑戦 / 別の改善で解決済み / もう一度持ち越す。聞かずに消さない。

### Experimentの判定

成功条件と実データを比べる。成功ならTryに昇格、失敗ならProblemに記録、判断できなければ継続とする。

## Step 4: KPTを書く

`$KPT_ROOT/kpt/YYYY-WXX.md`（実施した週の番号）に書く。同じ週のファイルが既にあれば、上書きしてよいかをユーザーに聞く。

```markdown
# Claude Code 自己改善KPT: YYYY年 第XX週

## ひと目でわかるまとめ

**今回**: （良くなったか悪くなったかと、その理由を1〜2文で）

**困りごと**
1. （何が起きて、ユーザーにどんな迷惑がかかったか。1文）

**決めてほしいこと**
1. （何をどう変えたいか。1文） → おすすめ: （選ぶと起きること）

---

## 分析期間
YYYY-MM-DD 〜 YYYY-MM-DD

## スコープ
- 対象: / セッション数: / うち指摘なし:

## 前回Tryの達成率
| Try項目 | 種別 | 実施状況 | 実装先 | 効果 |
|---------|------|---------|--------|------|

## Experiment結果
| Experiment | 仮説 | 結果 | 次アクション |
|------------|------|------|-------------|

## Keep（自分がうまくやれたこと）
### K1: （タイトル）
- 具体例:
- なぜうまくいったか:

## Problem（自分が繰り返し間違えたこと）
### P1: （タイトル）
- カテゴリ: / 発生回数:
- 具体例: （どんな指摘を受けたか）
- 根本原因:
- CLAUDE.mdにルールあるか: あり→守れてない / なし

## Try（次の自己改善アクション）
### T1: （タイトル）
- 種別: hook / skill / CLAUDE.mdルール / ワークフロー
- 適用先: グローバル / プロジェクト固有
- 具体的な実装内容:
- 対象Problem: P1
- 優先度: 高/中/低

## Stale Tries（持ち越しているTry）
| 初出 | Try項目 | 持ち越し回数 | 対応案 |
|------|---------|-------------|--------|

## 統計
- 指摘なし率 / 最頻出カテゴリ / Try達成率 / Experiment成功率（前回との比較つき）
```

- Tryは hook > skill > CLAUDE.mdルール の順に検討する。ルールがあるのに守れていないProblemには、hookを提案する
- `## Try` で始まる見出しと `### T1:` の形は、ダッシュボードが読むので変えない

### 「ひと目でわかるまとめ」の書き方

ユーザーが読むのはここだけ、という前提で最後に書く。

- 全体で20行以内。困りごとは影響の大きい順に3つまで
- 「決めてほしいこと」には、すべてのTryを1件1行で並べる
- 言葉づかいは `../refine-kpt/SKILL.md` の「使わない言葉」に従う。数字は件数か前回との比較だけにする
- 詳細に無いことは書かない。書くことが無い欄は「特になし」とする

## Step 5: Experimentの後片付け

判定したExperimentは、`experiments/` の `status` を更新し、判定日と根拠を書く。
CLAUDE.md の `<!-- FORWARD-KPT-EXPERIMENTS:START -->` 〜 `:END -->` は、継続するものだけ残して消す。

## Step 6: 伝える

ターミナルに「ひと目でわかるまとめ」とファイルのパスだけを出す。

## Step 7: 向き直り

Tryはミスを直すもの。ここでは、**困っていなくても、もっと良くなりそうなこと** を1つ試すか決める。
進行中のExperimentが2件あれば、この Step は飛ばす。

AskUserQuestion で「次のKPTまでに試したいこと、ある？」と1回だけ聞く。選択肢は、具体的な候補を1〜2件と「今回はなし」。

- 候補は、うまくいったやり方を別の仕事に広げる案か、長く触れていない領域から選ぶ
- 手順・道具・進め方を実際に変えるものにする。「気をつける」「〜を意識する」のような宣言は効かなかったので出さない
- 効いたかどうかを `session-reviews` か `activity-logs` で測れるものにする

「今回はなし」なら、理由を聞かずに終える。選ばれたら `$KPT_ROOT/experiments/experiment_YYYY-WXX.md` に書く（あれば追記）。

```markdown
# Experiments: YYYY年 第XX週

## E1: （短い名前）
- status: in_progress
- started: YYYY-MM-DD
- hypothesis: （何を変えると、どうなるはずか）
- success_criteria: （測れる数字で）
- measurement: session-reviews / activity-logs
- scope: （プロジェクト名 or global）
```

忘れないよう、`$DOTCLAUDE_ROOT/CLAUDE.md`（プロジェクト限定なら `./CLAUDE.md`。demo では常に前者）にも書く。

```markdown
<!-- FORWARD-KPT-EXPERIMENTS:START -->
## 進行中の Experiment
- **E1**: （何をするかを1行で） / 成功条件: （1行で）
<!-- FORWARD-KPT-EXPERIMENTS:END -->
```

最後に `/refine-kpt`（demo なら `/refine-kpt demo`）を案内する。
