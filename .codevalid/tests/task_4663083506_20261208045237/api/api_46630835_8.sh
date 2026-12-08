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
cv_step Given "Register a standard member and compute slots 10 days ahead and 11 days ahead" $LINENO

cv_prereq "Register standard member" $LINENO
MEMBER_PAYLOAD=$(jq -nc \
  --arg name "StdWindow10 Member ${RUN_ID}" \
  --arg email "std-win10-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MEMBER_PAYLOAD" 201
MEMBER_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_ID" ]; then
  cv_fail "expected member id in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

NOW_EPOCH=$(date -u +%s)
find_latest_slot_at_or_before "$((NOW_EPOCH + 10 * 86400 - 300))"
DAY10_DATE="$SLOT_DATE"
DAY10_HOUR="$SLOT_HOUR"
if [ "$SLOT_EPOCH" -le "$((NOW_EPOCH + 9 * 86400))" ] || [ "$SLOT_EPOCH" -gt "$((NOW_EPOCH + 10 * 86400))" ]; then
  cv_fail "computed 10-day slot ${DAY10_DATE}T${DAY10_HOUR}:00Z not in (9d, 10d]" $LINENO
fi

find_earliest_slot_at_or_after "$((NOW_EPOCH + 10 * 86400 + 3600))"
DAY11_DATE="$SLOT_DATE"
DAY11_HOUR="$SLOT_HOUR"
if [ "$SLOT_EPOCH" -le "$((NOW_EPOCH + 10 * 86400))" ]; then
  cv_fail "computed 11-day slot ${DAY11_DATE}T${DAY11_HOUR}:00Z is not > 10 days ahead" $LINENO
fi

# When
cv_step When "Standard member requests a slot 10 days ahead and then a slot 11 days ahead" $LINENO

BK10_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_1" \
  --arg date "$DAY10_DATE" \
  --argjson startHour "$DAY10_HOUR" \
  --argjson hours 1 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours}')
cv_http POST /bookings "$BK10_PAYLOAD"
BK10_STATUS="$CV_HTTP_STATUS"
BK10_BODY="$CV_HTTP_BODY"
BK10_ID=$(jq -r '.id // empty' <<< "$BK10_BODY" 2>/dev/null || true)
if [ -n "$BK10_ID" ]; then
  CREATED_BOOKING_IDS+=("$BK10_ID")
fi

BK11_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_2" \
  --arg date "$DAY11_DATE" \
  --argjson startHour "$DAY11_HOUR" \
  --argjson hours 1 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours}')
cv_http POST /bookings "$BK11_PAYLOAD"
BK11_STATUS="$CV_HTTP_STATUS"
BK11_BODY="$CV_HTTP_BODY"
BK11_ID=$(jq -r '.id // empty' <<< "$BK11_BODY" 2>/dev/null || true)
if [ -n "$BK11_ID" ]; then
  CREATED_BOOKING_IDS+=("$BK11_ID")
fi

# Then
cv_step Then "Verify the 10-day booking is confirmed and the 11-day request is refused stating the book-ahead limit" $LINENO

if [ "$BK10_STATUS" != "201" ] || [ -z "$BK10_ID" ]; then
  cv_fail "expected HTTP 201 for standard booking 10 days ahead (${DAY10_DATE}T${DAY10_HOUR}:00Z), got HTTP $BK10_STATUS: $BK10_BODY" $LINENO
fi
if ! jq -e '.status == "confirmed"' <<< "$BK10_BODY" >/dev/null; then
  cv_fail "expected confirmed status for 10-day booking, got: $BK10_BODY" $LINENO
fi

if [ "$BK11_STATUS" -lt 400 ] || [ "$BK11_STATUS" -ge 500 ]; then
  cv_fail "expected 4xx refusal for standard booking 11 days ahead (${DAY11_DATE}T${DAY11_HOUR}:00Z), got HTTP $BK11_STATUS: $BK11_BODY" $LINENO
fi
if ! jq -e '
  (.error == "outside_booking_window") or
  ((.message // "") | test("days ahead|book.?ahead|booking window"; "i"))
' <<< "$BK11_BODY" >/dev/null; then
  cv_fail "expected 11-day refusal to state the book-ahead limit, got: $BK11_BODY" $LINENO
fi

cv_http GET "/members/${MEMBER_ID}/bookings" 200
if ! jq -e --arg id "$BK10_ID" 'length == 1 and .[0].id == $id and .[0].status == "confirmed"' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "expected only the 10-day booking to exist, got: $CV_HTTP_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "Cancel created bookings to release court slots" $LINENO
for bid in "${CREATED_BOOKING_IDS[@]}"; do
  cv_http POST "/bookings/${bid}/cancel" || true
done
echo "CODEVALID_TEST_ASSERTION_OK:api_46630835_8"
