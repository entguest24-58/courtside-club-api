#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

BASE_URL="${BASE_URL:-http://app:6713}"
RUN_ID="$(date +%s%N)-$$"

CREATED_BOOKING_IDS=()

find_latest_slot_at_or_before() {
  local max_epoch="$1"
  local ts h
  ts=$(( (max_epoch / 3600) * 3600 ))
  while true; do
    h=$((10#$(date -u -d "@$ts" +%H)))
    if [ "$h" -ge 7 ] && [ "$h" -le 19 ]; then
      break
    fi
    ts=$((ts - 3600))
  done
  SLOT_DATE=$(date -u -d "@$ts" +%Y-%m-%d)
  SLOT_HOUR="$h"
  SLOT_EPOCH="$ts"
}

find_earliest_slot_at_or_after() {
  local min_epoch="$1"
  local ts h
  ts=$(( ((min_epoch + 3599) / 3600) * 3600 ))
  while true; do
    h=$((10#$(date -u -d "@$ts" +%H)))
    if [ "$h" -ge 7 ] && [ "$h" -le 19 ]; then
      break
    fi
    ts=$((ts + 3600))
  done
  SLOT_DATE=$(date -u -d "@$ts" +%Y-%m-%d)
  SLOT_HOUR="$h"
  SLOT_EPOCH="$ts"
}

# Given
cv_step Given "Register a premium member and compute slots 14 days ahead and 15 days ahead" $LINENO

cv_prereq "Register premium member" $LINENO
MEMBER_PAYLOAD=$(jq -nc \
  --arg name "PremWindow14 Member ${RUN_ID}" \
  --arg email "prem-win14-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "premium"}')
cv_http POST /members "$MEMBER_PAYLOAD" 201
MEMBER_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
MEMBER_TIER=$(jq -r '.tier // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_ID" ] || [ "$MEMBER_TIER" != "premium" ]; then
  cv_fail "expected premium member in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

NOW_EPOCH=$(date -u +%s)
find_latest_slot_at_or_before "$((NOW_EPOCH + 14 * 86400 - 300))"
DAY14_DATE="$SLOT_DATE"
DAY14_HOUR="$SLOT_HOUR"
if [ "$SLOT_EPOCH" -le "$((NOW_EPOCH + 13 * 86400))" ] || [ "$SLOT_EPOCH" -gt "$((NOW_EPOCH + 14 * 86400))" ]; then
  cv_fail "computed 14-day slot ${DAY14_DATE}T${DAY14_HOUR}:00Z not in (13d, 14d]" $LINENO
fi

find_earliest_slot_at_or_after "$((NOW_EPOCH + 14 * 86400 + 3600))"
DAY15_DATE="$SLOT_DATE"
DAY15_HOUR="$SLOT_HOUR"
if [ "$SLOT_EPOCH" -le "$((NOW_EPOCH + 14 * 86400))" ]; then
  cv_fail "computed 15-day slot ${DAY15_DATE}T${DAY15_HOUR}:00Z is not > 14 days ahead" $LINENO
fi

# When
cv_step When "Premium member requests a slot 14 days ahead and then a slot 15 days ahead" $LINENO

BK14_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_1" \
  --arg date "$DAY14_DATE" \
  --argjson startHour "$DAY14_HOUR" \
  --argjson hours 1 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours}')
cv_http POST /bookings "$BK14_PAYLOAD"
BK14_STATUS="$CV_HTTP_STATUS"
BK14_BODY="$CV_HTTP_BODY"
BK14_ID=$(jq -r '.id // empty' <<< "$BK14_BODY" 2>/dev/null || true)
if [ -n "$BK14_ID" ]; then
  CREATED_BOOKING_IDS+=("$BK14_ID")
fi

BK15_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_2" \
  --arg date "$DAY15_DATE" \
  --argjson startHour "$DAY15_HOUR" \
  --argjson hours 1 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours}')
cv_http POST /bookings "$BK15_PAYLOAD"
BK15_STATUS="$CV_HTTP_STATUS"
BK15_BODY="$CV_HTTP_BODY"
BK15_ID=$(jq -r '.id // empty' <<< "$BK15_BODY" 2>/dev/null || true)
if [ -n "$BK15_ID" ]; then
  CREATED_BOOKING_IDS+=("$BK15_ID")
fi

# Then
cv_step Then "Verify the 14-day booking is confirmed and the 15-day request is refused stating the book-ahead limit" $LINENO

if [ "$BK14_STATUS" != "201" ] || [ -z "$BK14_ID" ]; then
  cv_fail "expected HTTP 201 for premium booking 14 days ahead (${DAY14_DATE}T${DAY14_HOUR}:00Z), got HTTP $BK14_STATUS: $BK14_BODY" $LINENO
fi
if ! jq -e '.status == "confirmed"' <<< "$BK14_BODY" >/dev/null; then
  cv_fail "expected confirmed status for 14-day booking, got: $BK14_BODY" $LINENO
fi

if [ "$BK15_STATUS" -lt 400 ] || [ "$BK15_STATUS" -ge 500 ]; then
  cv_fail "expected 4xx refusal for premium booking 15 days ahead (${DAY15_DATE}T${DAY15_HOUR}:00Z), got HTTP $BK15_STATUS: $BK15_BODY" $LINENO
fi
if ! jq -e '
  (.error == "outside_booking_window") or
  ((.message // "") | test("days ahead|book.?ahead|booking window"; "i"))
' <<< "$BK15_BODY" >/dev/null; then
  cv_fail "expected 15-day refusal to state the book-ahead limit, got: $BK15_BODY" $LINENO
fi

cv_http GET "/members/${MEMBER_ID}/bookings" 200
if ! jq -e --arg id "$BK14_ID" 'length == 1 and .[0].id == $id and .[0].status == "confirmed"' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "expected only the 14-day booking to exist, got: $CV_HTTP_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "Cancel created bookings to release court slots" $LINENO
for bid in "${CREATED_BOOKING_IDS[@]}"; do
  cv_http POST "/bookings/${bid}/cancel" || true
done
echo "CODEVALID_TEST_ASSERTION_OK:api_46630835_9"
