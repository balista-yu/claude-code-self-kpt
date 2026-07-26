#!/usr/bin/env bash
# =============================================================================
# activity-log マイグレーション: pretty print JSON → 1行JSONL
#
# kpt-activity-log.sh は当初 `jq -n`（-c なし）でレコードを書き出していたため、
# 1レコードが複数行にまたがった「JSONLではないファイル」が生成されていた。
# 行単位でパースする読み取り側は全レコードを取りこぼす。
# このスクリプトは既存ログを1行JSONLへ変換して過去データを救出する。
#
# 冪等: すでに1行JSONLのファイルは変換せずスキップする。
# 安全: 変換前にバックアップを取り、レコード数が一致しない場合は書き換えを中止する。
#
# Usage:
#   migrate-activity-log.sh              # ~/.claude/kpt-data/activity-logs/activity_*.jsonl
#   migrate-activity-log.sh FILE...      # 対象ファイルを明示指定
#   migrate-activity-log.sh --dry-run    # 変換せず判定結果だけ表示
# =============================================================================

set -euo pipefail

DRY_RUN=0
TARGETS=()

for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    -h|--help)
      sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *) TARGETS+=("$arg") ;;
  esac
done

if ! command -v jq > /dev/null 2>&1; then
  echo "ERROR: jq が見つかりません" >&2
  exit 1
fi

if [ ${#TARGETS[@]} -eq 0 ]; then
  ACTIVITY_DIR="${HOME}/.claude/kpt-data/activity-logs"
  while IFS= read -r f; do
    [ -n "$f" ] && TARGETS+=("$f")
  done < <(find "$ACTIVITY_DIR" -maxdepth 1 -name 'activity_*.jsonl' -type f 2>/dev/null | sort)
fi

if [ ${#TARGETS[@]} -eq 0 ]; then
  echo "対象ファイルなし"
  exit 0
fi

# 行数カウント。最終行に改行がないファイルでも正しく数えるため grep -c '' を使う
count_lines() {
  grep -c '' "$1" 2>/dev/null || echo 0
}

CONVERTED=0
SKIPPED=0
FAILED=0

for f in "${TARGETS[@]}"; do
  if [ ! -f "$f" ]; then
    echo "SKIP  $f (ファイルが存在しない)"
    SKIPPED=$((SKIPPED + 1))
    continue
  fi

  if [ ! -s "$f" ]; then
    echo "SKIP  $f (空ファイル)"
    SKIPPED=$((SKIPPED + 1))
    continue
  fi

  # JSON ストリームとしてのレコード数
  if ! RECORDS=$(jq -c . "$f" 2>/dev/null | grep -c ''); then
    echo "FAIL  $f (JSON として解析できない)"
    FAILED=$((FAILED + 1))
    continue
  fi

  LINES=$(count_lines "$f")

  if [ "$RECORDS" -eq "$LINES" ]; then
    echo "SKIP  $f (すでに1行JSONL: ${RECORDS}件)"
    SKIPPED=$((SKIPPED + 1))
    continue
  fi

  if [ "$DRY_RUN" -eq 1 ]; then
    echo "DRY   $f (${LINES}行 → ${RECORDS}行に変換予定 / ${RECORDS}レコード)"
    CONVERTED=$((CONVERTED + 1))
    continue
  fi

  TMP=$(mktemp)
  if ! jq -c . "$f" > "$TMP" 2>/dev/null; then
    rm -f "$TMP"
    echo "FAIL  $f (変換中にエラー)"
    FAILED=$((FAILED + 1))
    continue
  fi

  # 変換後のレコード数が一致しなければ書き換えない（データ欠損の防止）
  AFTER=$(count_lines "$TMP")
  if [ "$AFTER" -ne "$RECORDS" ]; then
    rm -f "$TMP"
    echo "FAIL  $f (レコード数不一致: 期待 ${RECORDS} / 実際 ${AFTER}) — 書き換えを中止"
    FAILED=$((FAILED + 1))
    continue
  fi

  BACKUP="${f}.bak.$(date +%Y%m%d%H%M%S)"
  cp "$f" "$BACKUP"
  mv "$TMP" "$f"
  chmod 644 "$f"
  echo "OK    $f (${LINES}行 → ${AFTER}行 / ${RECORDS}レコード) backup: $(basename "$BACKUP")"
  CONVERTED=$((CONVERTED + 1))
done

echo ""
if [ "$DRY_RUN" -eq 1 ]; then
  echo "dry-run 完了: 変換対象 ${CONVERTED} / スキップ ${SKIPPED} / 失敗 ${FAILED}"
else
  echo "完了: 変換 ${CONVERTED} / スキップ ${SKIPPED} / 失敗 ${FAILED}"
fi

[ "$FAILED" -gt 0 ] && exit 1
exit 0
