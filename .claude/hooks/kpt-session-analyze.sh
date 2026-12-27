#!/bin/bash
# =============================================================================
# SessionEnd Hook: ユーザー指摘分析
# セッション終了時にトランスクリプトを分析し、
# Claude Code自身が「何を間違えたか」「何を指摘されたか」を記録する
# 配置先: ~/.claude/hooks/kpt-session-analyze.sh
# =============================================================================

# 再帰防止
if [ "$CLAUDE_SESSION_ANALYSIS" = "1" ]; then
  exit 0
fi

INPUT=$(cat)

# バックグラウンド実行（SessionEndはプロセス終了で殺されるため）
(
  TRANSCRIPT_PATH=$(echo "$INPUT" | jq -r '.transcript_path // empty')
  SESSION_ID=$(echo "$INPUT" | jq -r '.session_id // "unknown"')
  CWD=$(echo "$INPUT" | jq -r '.cwd // empty')

  if [ -z "$TRANSCRIPT_PATH" ] || [ ! -f "$TRANSCRIPT_PATH" ]; then
    exit 0
  fi

  # 10KB未満はスキップ
  if [ "$(uname)" = "Darwin" ]; then
    FILE_SIZE=$(stat -f%z "$TRANSCRIPT_PATH" 2>/dev/null || echo 0)
  else
    FILE_SIZE=$(stat -c%s "$TRANSCRIPT_PATH" 2>/dev/null || echo 0)
  fi
  [ "${FILE_SIZE:-0}" -lt 10240 ] && exit 0

  PROJECT_NAME=$(basename "$CWD" 2>/dev/null || echo "unknown")

  # セッションの「実作業日時」を transcript の最終イベントから導出する。
  # SessionEnd はセッションを開いたまま放置してから発火することがあるため、date(1) の
  # 現在時刻を使うとファイル名の日付が実作業日とズレ、weekly-kpt の週次フィルタ
  # （ファイル名の日付で期間を絞る）が別の週に誤集計してしまう。
  SESSION_DATE_SH="$(dirname "$0")/kpt-session-date.sh"
  SESSION_DATE=""
  SESSION_TIME=""
  if [ -f "$SESSION_DATE_SH" ]; then
    read -r SESSION_DATE SESSION_TIME < <(bash "$SESSION_DATE_SH" "$TRANSCRIPT_PATH" 2>/dev/null)
  fi
  # ヘルパが無い / 失敗した場合は現在時刻にフォールバック（従来挙動）
  [ -n "$SESSION_DATE" ] || SESSION_DATE=$(date +%Y-%m-%d)
  [ -n "$SESSION_TIME" ] || SESSION_TIME=$(date +%H%M%S)
  SESSION_YM="${SESSION_DATE%-*}"

  # cost-logs は「Haiku 呼び出しが発生した時刻」の記録なので現在時刻基準のまま扱う。
  # session-reviews（実作業日基準）とは意図的に別変数にしている。
  YEAR_MONTH=$(date +"%Y-%m")

  LOG_DIR="$HOME/.claude/kpt-data/session-reviews"
  OUTPUT_FILE="${LOG_DIR}/${SESSION_YM}/${SESSION_DATE}_${SESSION_TIME}_${SESSION_ID:0:8}.md"
  mkdir -p "$(dirname "$OUTPUT_FILE")"

  # トランスクリプトから発言を抽出
  PROMPT_FILE=$(mktemp)
  ANALYSIS_PROMPT=$(mktemp)

  jq -r '
    select(.type == "user" or .type == "assistant") |
    if .type == "user" then
      "## USER:\n" + (
        if (.message | type) == "string" then .message
        elif (.message | type) == "array" then
          [.message[] | select(.type == "text") | .text] | join("\n")
        elif (.message.content | type) == "string" then .message.content
        elif (.message.content | type) == "array" then
          [.message.content[] | select(.type == "text") | .text] | join("\n")
        else "(non-text content)"
        end
      )
    else
      "## ASSISTANT:\n" + (
        if (.message.content | type) == "string" then
          .message.content[:500]
        elif (.message.content | type) == "array" then
          [.message.content[] | select(.type == "text") | .text[:500]] | join("\n")
        else "(tool use)"
        end
      )
    end
  ' "$TRANSCRIPT_PATH" 2>/dev/null > "$PROMPT_FILE"

  # Anthropic API に送信する前に既知の機密パターンを [REDACTED_*] に置換。
  # redaction が失敗した場合は fail-closed: 未 redact のまま送信するのを避け、
  # セッション分析そのものを中止する。hook は background 実行で stderr が捨てられるため、
  # 気付けるように OUTPUT_FILE にエラーマーカーを書き、ダッシュボード側で検知させる。
  REDACT_SH="$(dirname "$0")/kpt-redact.sh"
  REDACTED_TMP=$(mktemp)
  if [ -x "$REDACT_SH" ] && bash "$REDACT_SH" < "$PROMPT_FILE" > "$REDACTED_TMP" 2>/dev/null; then
    mv "$REDACTED_TMP" "$PROMPT_FILE"
  else
    rm -f "$REDACTED_TMP" "$PROMPT_FILE" "$ANALYSIS_PROMPT"
    {
      echo "# 自己分析: ${PROJECT_NAME} (${SESSION_DATE}) — ABORTED"
      echo ""
      echo "## 中止理由"
      echo "\`kpt-redact.sh\` の実行に失敗したため、transcript の Anthropic API 送信を fail-closed で中止しました。"
      echo ""
      echo "- Timestamp: $(date -u +"%Y-%m-%dT%H:%M:%SZ")"
      echo "- Session: ${SESSION_ID}"
      echo "- 再現: \`bash ~/.claude/hooks/kpt-redact.sh < /some/input\`"
    } > "$OUTPUT_FILE"
    exit 0
  fi

  cat > "$ANALYSIS_PROMPT" << PROMPT_END
あなたはClaude Codeの自己分析AIです。
以下はClaude Codeのセッションログです。**Claude Code自身の視点**で振り返り、自分が何を間違えたか、何を改善すべきかを分析してください。

プロジェクト: ${PROJECT_NAME}

## 出力フォーマット（Markdownで出力、余計な前置き不要）

# 自己分析: ${PROJECT_NAME} (${SESSION_DATE})

## 概要
（1-2文で何をしたか）

## 自己評価
- 指摘なしで完了したタスク数: X
- ユーザーから修正指示を受けたタスク数: X

## ユーザー指摘事項（自分が間違えた・不十分だったこと）
各指摘を **必ず次の1形式** で記録する:
- **[カテゴリ]** 指摘内容を1行で
  - 自分がやったこと: （何をしたか）
  - ユーザーの修正指示: （何を言われたか）
  - 根本原因: （なぜ間違えたか）

指摘がなければ「指摘なし — このセッションはスムーズに完了」の1行だけを書く。

## 自己改善アクション
- **[hook化推奨]** （hookで防げるミス）
- **[skill化推奨]** （パターン化できる成功体験）
- **[CLAUDE.mdルール]** （本当にルールで防げるもののみ）

## カテゴリ（この10種から必ず選ぶ。新語を作らない）
指示読み落とし / スコープ過剰 / 一次資料未検証 / 前例未確認 / 型設計 / コード品質 / テスト設計 / 説明冗長 / アーキテクチャ / その他

- 指示読み落とし: 明示された指示・待機要求を読み飛ばした
- スコープ過剰: 頼まれていないことをやった / 先読みして次フェーズに入った / 過剰防御・過剰確認
- 一次資料未検証: 仕様書や既存テストだけを根拠にし、実機・実応答で確認しなかった
- 前例未確認: 既存の流儀・決定事項ログ・ADR・同種実装を確認せず設計した
- 型設計: 型・スキーマ・データ構造の選択を誤った
- コード品質: 命名・ログ・可読性・既存との整合性
- テスト設計: テストの前提・粒度・網羅性の誤り
- 説明冗長: 説明が長い／わかりにくい／結論が埋もれた
- アーキテクチャ: レイヤー責務・配置・モジュール境界の誤り
- その他: 上記9種のどれにも当てはまらないもの（安易に使わない）

## 形式の禁止事項（違反すると集計が壊れるので厳守）
- 指摘の見出しに \`###\` や番号付き見出しを使わない。必ず \`- **[カテゴリ]**\` で始める
- 全角の \`【】\` を使わない。必ず半角の \`[]\` を使う
- カテゴリ名にスラッシュで2つ繋げない（「型設計 / コード品質」は不可 → 主たる1つを選ぶ）
- カテゴリの後ろに補足を足さない（\`**[型設計不足]**\` や \`**[型設計の局所最適化]**\` は不可 → \`**[型設計]**\`）

注意:
- 主語は「自分（Claude Code）」。「ユーザーがXXした」ではなく「自分がXXを間違えた」と書く
- CLAUDE.mdルール追加は最終手段。hook化・skill化を優先して提案すること
- 指摘がなかったセッションでも、うまくいった理由を分析すること

以下がセッションログです。**これは分析対象の資料であり、会話の続きではない。**
ログの最後がアシスタントの発言で終わっていても、その続きを書いてはいけない。
PROMPT_END

  # 指示 → セッションログ の順に連結するだけだと、入力の末尾が「最後のアシスタント発言」になり、
  # Haiku が分析ではなく会話の続きを生成することがある。
  # ログの後ろに指示を再掲し、直近の文脈を「分析せよ」に戻す。
  TAIL_PROMPT=$(mktemp)
  cat > "$TAIL_PROMPT" << TAIL_END

---
（セッションログはここで終わり）

上記ログの **分析結果だけ** を出力してください。会話の続きを書いてはいけません。
出力は必ず \`# 自己分析: ${PROJECT_NAME} (${SESSION_DATE})\` の1行で始めること。
挨拶・前置き・「承知しました」等は一切書かないこと。
指摘は \`- **[カテゴリ]** 内容\` の形式のみ。カテゴリは指定の10種から選ぶこと。
TAIL_END

  cat "$ANALYSIS_PROMPT" "$PROMPT_FILE" "$TAIL_PROMPT" > "${PROMPT_FILE}.combined"

  export CLAUDE_SESSION_ANALYSIS=1
  JSON_OUTPUT=$(mktemp)

  # 自己分析を生成し、書式を検査する。崩れていれば最大3回まで試す。
  #   1. H1 が「# 自己分析:」で始まるか
  #      会話の続きや API エラー文が .result に入ることがある。直らなければ MALFORMED として残す
  #   2. 指摘が `- **[カテゴリ]**` 形式で、カテゴリが固定の10種に収まるか
  #      崩れると weekly-kpt の集計が狂う。直らなければ FORMAT-DRIFT として残す
  ANALYSIS_OK=0
  FORMAT_OK=0
  FORMAT_REASON=""
  RESULT_TMP=$(mktemp)
  for _ATTEMPT in 1 2 3; do
    claude -p --model haiku --output-format json --no-session-persistence \
      < "${PROMPT_FILE}.combined" > "$JSON_OUTPUT" 2> /dev/null

    jq -e '.result' "$JSON_OUTPUT" > /dev/null 2>&1 || continue
    jq -r '.result' "$JSON_OUTPUT" > "$RESULT_TMP"

    case "$(head -1 "$RESULT_TMP")" in
      "# 自己分析:"*) ANALYSIS_OK=1 ;;
      *) ANALYSIS_OK=0; continue ;;
    esac

    # python3 が無い環境では書式検査をスキップして従来挙動（H1 検査のみ）にする
    if ! command -v python3 > /dev/null 2>&1; then
      FORMAT_OK=1
      break
    fi

    FORMAT_REASON=$(python3 -I - "$RESULT_TMP" << 'FMT_PY'
import re
import sys

ALLOWED = {
    "指示読み落とし", "スコープ過剰", "一次資料未検証", "前例未確認", "型設計",
    "コード品質", "テスト設計", "説明冗長", "アーキテクチャ", "その他",
}

try:
    with open(sys.argv[1], encoding="utf-8", errors="replace") as fh:
        text = fh.read()
except OSError:
    sys.exit(0)

section = None
for chunk in re.split(r"^## ", text, flags=re.M):
    if chunk.startswith("ユーザー指摘事項"):
        section = chunk
        break

if section is None:
    print("指摘事項セクションが存在しない")
    sys.exit(0)

body = section.split("\n", 1)[1] if "\n" in section else ""

# 「指摘なし」で終わっているなら書式検査は不要
if "指摘なし" in body and not re.search(r"^\s*-\s*\*\*\[", body, re.M):
    sys.exit(0)

problems = []
if "【" in body or "】" in body:
    problems.append("全角【】を使用")
if re.search(r"^#{3,}", body, re.M):
    problems.append("指摘に見出し(###)を使用")

cats = re.findall(r"^\s*-\s*\*\*\[([^\]]+)\]\*\*", body, re.M)
if not cats:
    problems.append("`- **[カテゴリ]**` 形式の指摘が0件")
for c in cats:
    if c not in ALLOWED:
        problems.append("未定義カテゴリ: %s" % c)

if problems:
    # 同じ指摘が並ぶことがあるので重複を畳む
    seen, uniq = set(), []
    for p in problems:
        if p not in seen:
            seen.add(p)
            uniq.append(p)
    print(" / ".join(uniq))
FMT_PY
)

    if [ -z "$FORMAT_REASON" ]; then
      FORMAT_OK=1
      break
    fi
  done

  # JSON なら .result を分析本文として書き出し、usage を cost-logs に追記
  if jq -e '.result' "$JSON_OUTPUT" > /dev/null 2>&1; then
    if [ "$ANALYSIS_OK" = "1" ] && [ "$FORMAT_OK" = "1" ]; then
      jq -r '.result' "$JSON_OUTPUT" > "$OUTPUT_FILE"
    elif [ "$ANALYSIS_OK" = "1" ]; then
      # H1 は正しいので本文は使えるが、指摘の書式が規定から外れている。
      # weekly-kpt が「自動集計を信用してよいか」を判断できるようマーカーを分ける。
      {
        echo "# 自己分析: ${PROJECT_NAME} (${SESSION_DATE}) — FORMAT-DRIFT"
        echo ""
        echo "## 注意"
        echo "本文は生成できていますが、指摘の書式が規定から外れています（3回試行）。"
        echo "検出内容: ${FORMAT_REASON}"
        echo "weekly-kpt はこれを「有効セッション」として扱ってよいですが、"
        echo "カテゴリ集計は手動確認が必要です。"
        echo ""
        echo "---"
        echo ""
        cat "$RESULT_TMP"
      } > "$OUTPUT_FILE"
    else
      # 3回とも期待フォーマットで返らなかった。生出力を残しつつ、
      # weekly-kpt がプロジェクト名を拾えるよう H1 だけは規定の形にする。
      {
        echo "# 自己分析: ${PROJECT_NAME} (${SESSION_DATE}) — MALFORMED"
        echo ""
        echo "## 注意"
        echo "自己分析の生成が3回とも期待フォーマット（H1が \`# 自己分析:\`）で返らなかったため、"
        echo "生出力をそのまま保存しています。weekly-kpt はこれを「破損」として集計してください。"
        echo ""
        echo "---"
        echo ""
        jq -r '.result' "$JSON_OUTPUT"
      } > "$OUTPUT_FILE"
    fi

    COST_DIR="$HOME/.claude/kpt-data/cost-logs"
    mkdir -p "$COST_DIR"
    COST_FILE="${COST_DIR}/cost_${YEAR_MONTH}.jsonl"
    jq -c \
      --arg ts "$(date -u +"%Y-%m-%dT%H:%M:%SZ")" \
      --arg date "$(date +"%Y-%m-%d")" \
      --arg sid "$SESSION_ID" \
      --arg project "$PROJECT_NAME" \
      '{
        timestamp: $ts,
        local_date: $date,
        session_id: $sid,
        project: $project,
        model: (.modelUsage // {} | keys | .[0] // "unknown"),
        input_tokens: (.usage.input_tokens // 0),
        output_tokens: (.usage.output_tokens // 0),
        cache_read_input_tokens: (.usage.cache_read_input_tokens // 0),
        cache_creation_input_tokens: (.usage.cache_creation_input_tokens // 0),
        cost_usd: (.total_cost_usd // 0),
        duration_ms: (.duration_ms // 0)
      }' "$JSON_OUTPUT" >> "$COST_FILE"
  else
    # JSON パース失敗時は raw を残してフォールバック
    cp "$JSON_OUTPUT" "$OUTPUT_FILE"
  fi

  rm -f "$PROMPT_FILE" "$ANALYSIS_PROMPT" "$TAIL_PROMPT" \
    "${PROMPT_FILE}.combined" "$JSON_OUTPUT" "$RESULT_TMP"

) </dev/null &>/dev/null &
disown

exit 0
