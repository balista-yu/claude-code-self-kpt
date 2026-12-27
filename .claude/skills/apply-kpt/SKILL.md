---
name: apply-kpt
description: 最新KPTで「やる」と決めた改善案（Try）を、hook/skill/CLAUDE.mdに実装する。
disable-model-invocation: true
allowed-tools: Read, Glob, Grep, Bash, Write, Edit, AskUserQuestion
---

# Tryの実装

ユーザーへの質問と報告は `../refine-kpt/SKILL.md` の「聞き方のルール」に従う。

## Step 1: 実装するものを決める

`$KPT_ROOT/kpt/` の最新ファイルを読む（本番は `~/.claude/kpt-data`、引数 `demo` なら `~/.claude/kpt-data/.demo`）。

| Tryの記録 | 扱い |
|---|---|
| `[🎯 refined ... 採用 ...]` | 実装する |
| `[🎯 refined ... 形を変える→<種別> ...]` | 矢印の後の種別で実装する |
| `[🎯 refined ... 保留 / 却下 ...]` | 飛ばす |
| 記録なし | 飛ばし、まだ決めていないと伝える |

- **1件も決まっていない**ときは、先に `/refine-kpt` で決めるか（おすすめ）、決めずに全部実装するか、やめるかを聞く
- 実装対象が2件以上なら、内容を1件1行で示し、全部やるか選ぶかを聞く。1件なら聞かずに進む

## Step 2: 実装する

| 種別 | 本番の書き込み先 | demo の書き出し先（`./demo/out/<YYYY-MM-DD_HHMMSS>/`） |
|---|---|---|
| hook | `~/.claude/hooks/` か `.claude/hooks/` + `settings.json` | `hooks/<name>.sh`、`settings.json.diff` |
| skill | `~/.claude/skills/<name>/` か `.claude/skills/<name>/` | `skills/<name>/SKILL.md` |
| CLAUDE.mdルール | `~/.claude/CLAUDE.md` か `./CLAUDE.md` | `CLAUDE.md.diff` |

demo では実ファイルを変えず、書き出したものの一覧を `summary.md` に残す。

- **hook**: `CLAUDE_SESSION_ANALYSIS=1` なら何もしない（再帰防止）。Stop は軽くする。SessionEnd の重い処理はバックグラウンドで動かす。PreToolUse は `exit 0` で許可、`exit 2` で停止する
- **skill**: 手動専用なら `disable-model-invocation: true` を付ける
- **CLAUDE.mdルール**: 既存ルールとの重複を確かめる。追加した理由をコメントで添える

## Step 3: 動かして確かめる

記録する前に、必ず次を済ませる。

1. 構文チェック（`bash -n` など）
2. 反応すべき入力と、反応してはいけない入力の両方を流す（PreToolUse なら `exit 0` と `exit 2` の両方を見る）
3. 発火条件を変えたら、対象期間の実データに流して発火率を測る。本番で動くコードそのもので測る
4. 手順にコマンドを埋め込んだら、実データで1回実行する
5. 既存のhookを変えたら、元の動きが壊れていないことを確かめる

**実行していないことを「検証済み」と書かない。** 成功基準を満たせないと分かったら、測った結果を伝えて、続けるかをユーザーに決めてもらう。

## Step 4: 記録して報告する

KPTの `[🎯 refined ...]` の次の行に足す（demo では demo 側のKPTに書く）:

```markdown
[✅ 実装済み YYYY-MM-DD]
検証(hook本体): 13ケース全pass / 検証(埋め込んだコマンド): 実データ139件で実行し、該当94件
```

基準に届かなければ `[⚠️ 実装したが基準未達 YYYY-MM-DD: <実測値と理由>]` とする。

ユーザーには、何が変わったかを1件1文で伝え、変更したファイルと、いつから効くかを添える（hookは次のセッションから、skillは `/名前` で、CLAUDE.mdは次のセッションから）。
