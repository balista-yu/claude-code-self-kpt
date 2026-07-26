#!/bin/bash
# =============================================================================
# transcript から「セッションの実作業日時」を導出する
#
# SessionEnd hook はセッションを開いたまま放置してから発火することがあるため、
# date(1) の現在時刻でファイル名を付けると実作業日とズレる。weekly-kpt は
# session-reviews のファイル名の日付で対象期間を絞るため、ズレると別の週に
# 誤集計される（実例: 07-24 の作業が 2026-07-25_170401_*.md として保存された）。
#
# transcript の最終イベントの timestamp（UTC ISO8601）をローカル時刻に変換して
# 「YYYY-MM-DD HHMMSS」の2値をスペース区切りで stdout に出力する。
# 導出できない場合は現在時刻にフォールバックする（常に exit 0）。
#
# Usage:
#   kpt-session-date.sh /path/to/transcript.jsonl
#   → 2026-07-24 081117
# =============================================================================

set -u

TRANSCRIPT_PATH="${1:-}"

fallback() {
  printf '%s %s\n' "$(date +%Y-%m-%d)" "$(date +%H%M%S)"
  exit 0
}

[ -n "$TRANSCRIPT_PATH" ] && [ -f "$TRANSCRIPT_PATH" ] || fallback
command -v jq > /dev/null 2>&1 || fallback

# timestamp を持つイベントのうち最大のもの（= 最終イベント）を取る。
# UTC ISO8601 はゼロ埋め固定長なので辞書順ソートで時系列順になる。
LAST_EVENT_TS=$(jq -r 'select(.timestamp) | .timestamp' "$TRANSCRIPT_PATH" 2>/dev/null | sort | tail -1)
[ -n "$LAST_EVENT_TS" ] || fallback

# 2026-07-23T23:11:17.515Z → 2026-07-23T23:11:17（秒精度に丸めて Z を除去）
TS_SEC="${LAST_EVENT_TS%%.*}"
TS_SEC="${TS_SEC%Z}"

SESSION_DATE=""
SESSION_TIME=""
if [ "$(uname)" = "Darwin" ]; then
  EPOCH=$(date -j -u -f "%Y-%m-%dT%H:%M:%S" "$TS_SEC" +%s 2>/dev/null)
  if [ -n "$EPOCH" ]; then
    SESSION_DATE=$(date -r "$EPOCH" +%Y-%m-%d 2>/dev/null)
    SESSION_TIME=$(date -r "$EPOCH" +%H%M%S 2>/dev/null)
  fi
else
  SESSION_DATE=$(date -d "${TS_SEC}Z" +%Y-%m-%d 2>/dev/null)
  SESSION_TIME=$(date -d "${TS_SEC}Z" +%H%M%S 2>/dev/null)
fi

[ -n "$SESSION_DATE" ] && [ -n "$SESSION_TIME" ] || fallback

printf '%s %s\n' "$SESSION_DATE" "$SESSION_TIME"
exit 0
