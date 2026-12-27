---
name: forward-kpt
description: Claude Code自身の「向き直り」。過去の反省ではなく、次のKPTまでに試す実験（Experiment）を仕込む。成功したものは次回KPTでTryに昇格する。
disable-model-invocation: true
allowed-tools: Read, Glob, Grep, Bash, Write, AskUserQuestion
---

# Claude Code 向き直り

`/weekly-kpt` は過去の反省、こちらは **次に何を試すか** を決める。主語は自分（Claude Code）。
Tryは確実に実装する改善、Experimentは効くか分からない仮説の検証。混同しない。

## Step 1: 空きを確かめる

`~/.claude/kpt-data/experiments/` で `status: in_progress` を数える。**同時に進めるのは2件まで。** 埋まっていれば、先に `/weekly-kpt` で判定するよう伝えて終わる。

## Step 2: 候補を出す

試す範囲（現在のプロジェクト / グローバル）を聞き、3〜5件の候補から1〜2件を選んでもらう。候補の出どころは次の3つ。

- 最近のKPTで未解決のProblemに対する、新しいやり方
- `activity-logs/` を見て、長く触れていない領域
- ユーザーが挑戦したいこと

## Step 3: 定義して保存する

内容をユーザーに確認し、`experiments/experiment_YYYY-WXX.md` に書く。同じ週のファイルがあれば追記する。
成功条件は、`session-reviews` か `activity-logs` で測れる数字にする。測れない実験は作らない。

```markdown
# Experiments: YYYY年 第XX週

## E1: （短い名前）
- status: in_progress
- started: YYYY-MM-DD
- duration: 次のKPTまで
- hypothesis: （何を試すと、どうなるはずか）
- success_criteria: （例: 同じカテゴリの指摘が前回比50%以上減る）
- measurement: session-reviews / activity-logs
- risk: （失敗したときの副作用）
- scope: （プロジェクト名 or global）
```

## Step 4: CLAUDE.mdに載せる

実験中に忘れないよう、範囲に合わせて `~/.claude/CLAUDE.md` か `./CLAUDE.md` に書く。既存のブロックは上書きする。`/weekly-kpt` が判定後に消すので、囲みのコメントは変えない。

```markdown
<!-- FORWARD-KPT-EXPERIMENTS:START -->
## 進行中の Experiment
- **E1**: （仮説を1行で）
  - 成功条件: （1行で）
<!-- FORWARD-KPT-EXPERIMENTS:END -->
```

最後に、実験の内容・成功条件・保存先を伝える。
