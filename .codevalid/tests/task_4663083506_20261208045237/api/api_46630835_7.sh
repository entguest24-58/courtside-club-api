#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

BASE_URL="${BASE_URL:-http://app:6713}"
RUN_ID="$(date +%s%N)-$$"

CREATED_BOOKING_IDS=()

# Given
cv_step Given "Register a standard member and pick a future weekday" $LINENO

cv_prereq "Register standard member" $LINENO
MEMBER_PAYLOAD=$(jq -nc \
  --arg name "OutsideHours Member ${RUN_ID}" \
  --arg email "outside-hours-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MEMBER_PAYLOAD" 201
MEMBER_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_ID" ]; then
  cv_fail "expected member id in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

NOW_EPOCH=$(date -u +%s)
TARGET_EPOCH=$((NOW_EPOCH + 2 * 86400))
while true; do
  DOW=$((10#$(date -u -d "@$TARGET_EPOCH" +%u)))
  if [ "$DOW" -le 5 ]; then
    break
  fi
  TARGET_EPOCH=$((TARGET_EPOCH + 86400))
done
TARGET_DATE=$(date -u -d "@$TARGET_EPOCH" +%Y-%m-%d)

# When
cv_step When "Request a booking starting at 06:00 and a 2-hour booking starting at 21:00" $LINENO

TOO_EARLY_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_1" \
  --arg date "$TARGET_DATE" \
  --argjson startHour 6 \
  --argjson hours 1 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours}')
cv_http POST /bookings "$TOO_EARLY_PAYLOAD"
EARLY_STATUS="$CV_HTTP_STATUS"
EARLY_BODY="$CV_HTTP_BODY"
EARLY_ID=$(jq -r '.id // empty' <<< "$EARLY_BODY" 2>/dev/null || true)
if [ -n "$EARLY_ID" ]; then
  CREATED_BOOKING_IDS+=("$EARLY_ID")
fi

TOO_LATE_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_2" \
  --arg date "$TARGET_DATE" \
  --argjson startHour 21 \
  --argjson hours 2 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours}')
cv_http POST /bookings "$TOO_LATE_PAYLOAD"
LATE_STATUS="$CV_HTTP_STATUS"
LATE_BODY="$CV_HTTP_BODY"
LATE_ID=$(jq -r '.id // empty' <<< "$LATE_BODY" 2>/dev/null || true)
if [ -n "$LATE_ID" ]; then
  CREATED_BOOKING_IDS+=("$LATE_ID")
fi

# Then
cv_step Then "Verify both requests are refused stating the opening-hours rule and no booking is created" $LINENO

if [ "$EARLY_STATUS" -lt 400 ] || [ "$EARLY_STATUS" -ge 500 ]; then
  cv_fail "expected 4xx refusal for 06:00 booking, got HTTP $EARLY_STATUS: $EARLY_BODY" $LINENO
fi
if ! jq -e '
  (.error == "outside_opening_hours") or
  ((.message // "") | test("opening|0?7:00|22:00"; "i"))
' <<< "$EARLY_BODY" >/dev/null; then
  cv_fail "expected 06:00 refusal to state opening-hours rule, got: $EARLY_BODY" $LINENO
fi

if [ "$LATE_STATUS" -lt 400 ] || [ "$LATE_STATUS" -ge 500 ]; then
  cv_fail "expected 4xx refusal for 21:00-23:00 booking, got HTTP $LATE_STATUS: $LATE_BODY" $LINENO
fi
if ! jq -e '
  (.error == "outside_opening_hours") or
  ((.message // "") | test("opening|0?7:00|22:00"; "i"))
' <<< "$LATE_BODY" >/dev/null; then
  cv_fail "expected 21:00-23:00 refusal to state opening-hours rule, got: $LATE_BODY" $LINENO
fi

cv_http GET "/members/${MEMBER_ID}/bookings" 200
if ! jq -e 'length == 0' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "expected no bookings to be created for outside-opening-hours requests, got: $CV_HTTP_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "Cancel any booking if accidentally created" $LINENO
for bid in "${CREATED_BOOKING_IDS[@]}"; do
  cv_http POST "/bookings/${bid}/cancel" || true
done
echo "CODEVALID_TEST_ASSERTION_OK:api_46630835_7"
