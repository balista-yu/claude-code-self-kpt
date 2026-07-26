#!/bin/bash
# =============================================================================
# activity-log の1行JSONL形式 / session-review の日付導出 の回帰テスト
# Usage: bash test/test-activity-log.sh
#
# 対象バグ:
#   1. kpt-activity-log.sh が `jq -n`（-c なし）で pretty print していたため、
#      1レコードが複数行にまたがり読み取り側が全件取りこぼしていた
#   2. kpt-session-analyze.sh がファイル名に SessionEnd 発火時刻を使っていたため、
#      セッションを開いたまま放置すると実作業日とズレて週次集計が誤っていた
#
# 日付導出テストは TZ を明示して環境非依存にしている。
# =============================================================================

set -u

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
ACTIVITY_HOOK="$SCRIPT_DIR/.claude/hooks/kpt-activity-log.sh"
SESSION_DATE_SH="$SCRIPT_DIR/.claude/hooks/kpt-session-date.sh"
MIGRATE_SH="$SCRIPT_DIR/.claude/scripts/migrate-activity-log.sh"
VIEWER_PY="$SCRIPT_DIR/.claude/scripts/kpt-viewer.py"
PASS=0
FAIL=0

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

assert_eq() {
  local name="$1" got="$2" expected="$3"
  if [ "$got" = "$expected" ]; then
    echo "PASS: $name"
    PASS=$((PASS+1))
  else
    echo "FAIL: $name"
    echo "  expected: $expected"
    echo "  got:      $got"
    FAIL=$((FAIL+1))
  fi
}

# -----------------------------------------------------------------------------
echo "=== kpt-activity-log.sh: 1行JSONL形式 ==="

# HOME をサンドボックスに向けて hook を実行する
run_activity_hook() {
  local msg="$1"
  printf '%s' "{\"session_id\":\"test-session-0001\",\"cwd\":\"/tmp/demo-app\",\"last_assistant_message\":$(printf '%s' "$msg" | jq -Rs .),\"stop_hook_active\":false}" \
    | HOME="$WORK" bash "$ACTIVITY_HOOK"
}

LOG_FILE="$WORK/.claude/kpt-data/activity-logs/activity_$(date +%Y-%m).jsonl"

run_activity_hook "1回目の応答"
assert_eq "1回の呼び出しで1行だけ書かれる" "$(grep -c '' "$LOG_FILE" 2>/dev/null || echo 0)" "1"

# 改行を含むメッセージでも1行に収まること（pretty print 退行の検出）
run_activity_hook "$(printf '複数行の応答\n## 見出し\n- 箇条書き')"
assert_eq "改行入りメッセージでも1行に収まる" "$(grep -c '' "$LOG_FILE" 2>/dev/null || echo 0)" "2"

# 行単位でパースできること = 読み取り側が取りこぼさないこと
PARSED=$(while IFS= read -r line; do
  [ -z "$line" ] && continue
  printf '%s' "$line" | jq -e . > /dev/null 2>&1 && echo x
done < "$LOG_FILE" | grep -c '')
assert_eq "全行が単独でJSONパース可能" "$PARSED" "2"

assert_eq "改行がエスケープされ本文が保持される" \
  "$(sed -n '2p' "$LOG_FILE" | jq -r '.message' | grep -c '')" "3"

# -----------------------------------------------------------------------------
echo ""
echo "=== kpt-session-date.sh: 実作業日時の導出 ==="

# UTC 23:11 は JST では翌日 08:11 → 跨日ケース。これが今回のバグの実例。
cat > "$WORK/transcript-cross-day.jsonl" << 'EOF'
{"type":"user","timestamp":"2026-07-23T22:44:08.050Z"}
{"type":"assistant","timestamp":"2026-07-23T22:45:20.792Z"}
{"type":"mode"}
{"type":"assistant","timestamp":"2026-07-23T23:05:41.534Z"}
{"type":"system","timestamp":"2026-07-23T23:11:17.515Z"}
EOF

assert_eq "JST: 最終イベントのローカル日時を返す（跨日）" \
  "$(TZ=Asia/Tokyo bash "$SESSION_DATE_SH" "$WORK/transcript-cross-day.jsonl")" \
  "2026-07-24 081117"

assert_eq "UTC: 同じ transcript でもTZに応じた日付になる" \
  "$(TZ=UTC bash "$SESSION_DATE_SH" "$WORK/transcript-cross-day.jsonl")" \
  "2026-07-23 231117"

# 最終イベントを選ぶ（ファイル内の出現順ではなく時刻の最大値）
cat > "$WORK/transcript-unordered.jsonl" << 'EOF'
{"type":"assistant","timestamp":"2026-07-23T23:11:17.515Z"}
{"type":"user","timestamp":"2026-07-23T22:44:08.050Z"}
EOF
assert_eq "出現順が逆でも最終イベントを選ぶ" \
  "$(TZ=Asia/Tokyo bash "$SESSION_DATE_SH" "$WORK/transcript-unordered.jsonl")" \
  "2026-07-24 081117"

# フォールバック: 現在時刻の日付が返る（時刻は比較しない）
NOW_DATE=$(date +%Y-%m-%d)
printf '{"type":"user"}\n' > "$WORK/transcript-no-ts.jsonl"
assert_eq "timestampが無ければ現在日付にフォールバック" \
  "$(bash "$SESSION_DATE_SH" "$WORK/transcript-no-ts.jsonl" | cut -d' ' -f1)" "$NOW_DATE"
assert_eq "存在しないパスは現在日付にフォールバック" \
  "$(bash "$SESSION_DATE_SH" "$WORK/nope.jsonl" | cut -d' ' -f1)" "$NOW_DATE"
assert_eq "引数なしは現在日付にフォールバック" \
  "$(bash "$SESSION_DATE_SH" | cut -d' ' -f1)" "$NOW_DATE"

# -----------------------------------------------------------------------------
echo ""
echo "=== migrate-activity-log.sh: 既存ログの変換 ==="

# pretty print されたレガシー形式（jq -n の出力を再現）
LEGACY="$WORK/activity_2026-04.jsonl"
jq -n '{timestamp:"2026-04-13T01:00:12Z",local_date:"2026-04-13",project:"demo-app",message:"one"}'   >  "$LEGACY"
jq -n '{timestamp:"2026-04-13T01:05:42Z",local_date:"2026-04-13",project:"demo-app",message:"two"}'   >> "$LEGACY"
jq -n '{timestamp:"2026-04-14T02:00:00Z",local_date:"2026-04-14",project:"demo-app",message:"three"}' >> "$LEGACY"

LEGACY_LINES=$(grep -c '' "$LEGACY")
assert_eq "レガシー形式は1レコードが複数行にまたがる" "$LEGACY_LINES" "18"

bash "$MIGRATE_SH" "$LEGACY" > /dev/null 2>&1
assert_eq "変換後は3レコード=3行になる" "$(grep -c '' "$LEGACY")" "3"
assert_eq "変換後は全行が単独でJSONパース可能" \
  "$(while IFS= read -r l; do printf '%s' "$l" | jq -e . >/dev/null 2>&1 && echo x; done < "$LEGACY" | grep -c '')" "3"
assert_eq "レコード内容が保持される" "$(jq -r '.message' "$LEGACY" | tr '\n' ',')" "one,two,three,"
assert_eq "バックアップが作られる" "$(ls "$WORK"/activity_2026-04.jsonl.bak.* 2>/dev/null | grep -c '')" "1"

# 冪等性: 2回目は変換せずスキップ
MIGRATE_2ND=$(bash "$MIGRATE_SH" "$LEGACY" 2>&1)
assert_eq "2回目の実行はスキップされる（冪等）" "$(printf '%s' "$MIGRATE_2ND" | grep -c 'SKIP')" "1"
assert_eq "冪等実行で行数が変わらない" "$(grep -c '' "$LEGACY")" "3"
assert_eq "冪等実行でバックアップが増えない" \
  "$(ls "$WORK"/activity_2026-04.jsonl.bak.* 2>/dev/null | grep -c '')" "1"

# -----------------------------------------------------------------------------
echo ""
echo "=== kpt-viewer.py: iter_json_records が新旧両形式を読める ==="

if command -v python3 > /dev/null 2>&1; then
  PRETTY="$WORK/pretty.jsonl"
  jq -n '{local_date:"2026-04-13",project:"demo-app",session_id:"s1",timestamp:"2026-04-13T01:00:12Z"}' >  "$PRETTY"
  jq -n '{local_date:"2026-04-14",project:"demo-app",session_id:"s1",timestamp:"2026-04-14T01:00:12Z"}' >> "$PRETTY"
  COMPACT="$WORK/compact.jsonl"
  jq -c . "$PRETTY" > "$COMPACT"

  READ_COUNTS=$(python3 - "$VIEWER_PY" "$PRETTY" "$COMPACT" << 'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("viewer", sys.argv[1])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
print(" ".join(str(sum(1 for _ in mod.iter_json_records(p))) for p in sys.argv[2:]))
PY
)
  assert_eq "pretty print / 1行JSONL どちらも2レコード読める" "$READ_COUNTS" "2 2"
else
  echo "SKIP: python3 が無いため viewer テストを省略"
fi

# -----------------------------------------------------------------------------
echo ""
echo "=== Result: $PASS passed, $FAIL failed ==="
[ "$FAIL" -eq 0 ]
