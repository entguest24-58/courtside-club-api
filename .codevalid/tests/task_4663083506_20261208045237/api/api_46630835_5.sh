#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

BASE_URL="${BASE_URL:-http://app:6713}"
RUN_ID="$(date +%s%N)-$$"

CREATED_BOOKING_IDS=()

find_latest_past_opening_slot() {
  local max_epoch="$1"
  local ts h
  ts=$(( (max_epoch / 3600) * 3600 ))
  while true; do
    h=$((10#$(date -u -d "@$ts" +%H)))
    if [ "$h" -ge 7 ] && [ "$h" -le 21 ]; then
      break
    fi
    ts=$((ts - 3600))
  done
  PAST_DATE=$(date -u -d "@$ts" +%Y-%m-%d)
  PAST_HOUR="$h"
}

# Given
cv_step Given "Register a standard member and compute a valid opening-hour slot whose start time has already passed" $LINENO

cv_prereq "Register standard member" $LINENO
MEMBER_PAYLOAD=$(jq -nc \
  --arg name "PastStart Member ${RUN_ID}" \
  --arg email "past-start-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MEMBER_PAYLOAD" 201
MEMBER_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_ID" ]; then
  cv_fail "expected member id in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

NOW_EPOCH=$(date -u +%s)
find_latest_past_opening_slot "$((NOW_EPOCH - 3600))"

# When
cv_step When "Request a 1-hour booking whose start time has already passed" $LINENO

BOOKING_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_1" \
  --arg date "$PAST_DATE" \
  --argjson startHour "$PAST_HOUR" \
  --argjson hours 1 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours}')
cv_http POST /bookings "$BOOKING_PAYLOAD"
BOOK_STATUS="$CV_HTTP_STATUS"
BOOK_BODY="$CV_HTTP_BODY"
BOOKING_ID=$(jq -r '.id // empty' <<< "$BOOK_BODY" 2>/dev/null || true)
if [ -n "$BOOKING_ID" ]; then
  CREATED_BOOKING_IDS+=("$BOOKING_ID")
fi

# Then
cv_step Then "Verify the past-start booking is refused stating that a booking must start in the future, and no booking is created" $LINENO

if [ "$BOOK_STATUS" -lt 400 ] || [ "$BOOK_STATUS" -ge 500 ]; then
  cv_fail "expected 4xx refusal for past start time (${PAST_DATE}T${PAST_HOUR}:00Z), got HTTP $BOOK_STATUS: $BOOK_BODY" $LINENO
fi

if ! jq -e '
  (.error == "start_in_past") or
  ((.message // "") | test("future|past"; "i"))
' <<< "$BOOK_BODY" >/dev/null; then
  cv_fail "expected refusal to state that a booking must start in the future, got: $BOOK_BODY" $LINENO
fi

cv_http GET "/members/${MEMBER_ID}/bookings" 200
if ! jq -e 'length == 0' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "expected no booking to be created for past start time, got: $CV_HTTP_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "Cancel any booking if accidentally created" $LINENO
for bid in "${CREATED_BOOKING_IDS[@]}"; do
  cv_http POST "/bookings/${bid}/cancel" || true
done
echo "CODEVALID_TEST_ASSERTION_OK:api_46630835_5"
