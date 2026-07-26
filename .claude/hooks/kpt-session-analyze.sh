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
各指摘を以下の形式で記録:
- **[カテゴリ]** 指摘内容
  - 自分がやったこと: （何をしたか）
  - ユーザーの修正指示: （何を言われたか）
  - 根本原因: （なぜ間違えたか）

カテゴリ例: コード品質 / 仕様理解 / テスト / コミット / PR / 命名規則 / アーキテクチャ / スコープ逸脱 / 指示の読み落とし

指摘がなければ「指摘なし — このセッションはスムーズに完了」と記載。

## 自己改善アクション
- **[hook化推奨]** （hookで防げるミス）
- **[skill化推奨]** （パターン化できる成功体験）
- **[CLAUDE.mdルール]** （本当にルールで防げるもののみ）

注意:
- 主語は「自分（Claude Code）」。「ユーザーがXXした」ではなく「自分がXXを間違えた」と書く
- CLAUDE.mdルール追加は最終手段。hook化・skill化を優先して提案すること
- 指摘がなかったセッションでも、うまくいった理由を分析すること

以下がセッションログです:
PROMPT_END

  cat "$ANALYSIS_PROMPT" "$PROMPT_FILE" > "${PROMPT_FILE}.combined"

  export CLAUDE_SESSION_ANALYSIS=1
  JSON_OUTPUT=$(mktemp)
  claude -p --model haiku --output-format json --no-session-persistence \
    < "${PROMPT_FILE}.combined" > "$JSON_OUTPUT" 2>/dev/null

  # JSON なら .result を分析本文として書き出し、usage を cost-logs に追記
  if jq -e '.result' "$JSON_OUTPUT" > /dev/null 2>&1; then
    jq -r '.result' "$JSON_OUTPUT" > "$OUTPUT_FILE"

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

  rm -f "$PROMPT_FILE" "$ANALYSIS_PROMPT" "${PROMPT_FILE}.combined" "$JSON_OUTPUT"

) </dev/null &>/dev/null &
disown

exit 0
