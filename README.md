# Claude Code Self-Improvement KPT

Claude Codeが **自分自身の仕事** をKPTで振り返り、**自分で改善を実装する** システム。

## 流れ

| | いつ | 何をする |
|---|---|---|
| 記録 | 自動 | 応答ごとの活動ログと、セッションごとの自己分析（ユーザーに直された点）を残す |
| `/weekly-kpt` | 好きな時 | 前回から今日までを振り返り、Keep / Problem / Try を出す。前回のTryを実装したかも判定する |
| `/refine-kpt` | KPTの後 | Tryをやるかどうか、1件ずつ決める |
| `/apply-kpt` | 決めた後 | 「やる」と決めたTryを hook / skill / CLAUDE.md に実装する |
| `/forward-kpt` | 任意 | 次のKPTまでに試す実験を仕込む |

間隔は毎週でなくてよい。期間は自動で前回の続きになり、間隔が空いても催促しない。
KPTの先頭には、人間が読む用のまとめ（20行以内）が付く。

## インストール

依存: `jq`（`brew install jq` / `sudo apt install jq`）と `claude` CLI

```bash
git clone https://github.com/balista-yu/claude-code-self-kpt.git
cd claude-code-self-kpt
./install.sh
```

`~/.claude/` に hook・skill・ダッシュボードを置き、`settings.json` と `CLAUDE.md` に設定を足す。この2ファイルは、変更前に `~/.claude/backup-<日時>/` へ退避する。

- 同名の hook と skill は、退避せずに上書きする
- `settings.json` に Stop / SessionEnd の hook が既にある場合、その分は追加しない。`.claude/settings.json` を見て手で足す

```bash
./uninstall.sh                 # 設定とファイルを削除（データは残す）
./uninstall.sh --purge-data    # データも含めて全削除
```

## demo

同梱のダミーデータで、実データや `~/.claude/` の設定に触れずに試せる。

```bash
./demo/seed.sh           # ~/.claude/kpt-data/.demo/ に展開
/weekly-kpt demo
/refine-kpt demo
/apply-kpt demo          # ./demo/out/<日時>/ に書き出すだけ
./demo/seed.sh --clean   # 後片付け
```

## ダッシュボード

```bash
python3 ~/.claude/scripts/kpt-viewer.py   # http://localhost:8765
```

指摘の傾向、Experiment、Tryの実装状況、自己分析のコスト、過去のKPTを見られる。

## データ

すべて `~/.claude/kpt-data/` に置く。

| 場所 | 中身 |
|---|---|
| `activity-logs/activity_YYYY-MM.jsonl` | 応答ごとの活動ログ |
| `session-reviews/YYYY-MM/*.md` | セッションの自己分析。ファイル名の日付は、最後に作業した日時 |
| `cost-logs/cost_YYYY-MM.jsonl` | 自己分析にかかったトークンとコスト |
| `kpt/YYYY-WXX.md` | KPT |
| `experiments/experiment_YYYY-WXX.md` | Experiment |

古い版の活動ログは、1レコードが複数行に分かれている。ダッシュボードはそのまま読める。`grep` などで1行ずつ扱いたい場合だけ、`bash ~/.claude/scripts/migrate-activity-log.sh` で変換する（変換前に退避する。`--dry-run` で確認できる）。

## 外部への送信とコスト

- セッション終了時に、会話の抜粋を **Claude Haiku に送って** 自己分析する。活動ログの記録では何も送信しない
- 送信と保存の前に、APIキーやトークンなど既知の形式の機密情報を伏せ字にする。伏せ字に失敗したら送信しない。独自形式のキーや短いパスワードは見逃すため、ディスクの暗号化も併用する
- コストはAPI単価での換算値で、定額プランの請求額ではない
- 自己分析を止めるには、`~/.claude/settings.json` の `hooks.SessionEnd` から `kpt-session-analyze.sh` を外す
