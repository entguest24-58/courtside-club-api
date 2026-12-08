#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

BASE_URL="${BASE_URL:-http://app:6713}"
RUN_ID="$(date +%s%N)-$$"

CREATED_BOOKING_IDS=()

# Given
cv_step Given "Register a standard member and pick a future weekday date" $LINENO

cv_prereq "Register standard member" $LINENO
MEMBER_PAYLOAD=$(jq -nc \
  --arg name "Duration Member ${RUN_ID}" \
  --arg email "duration-${RUN_ID}@example.com" \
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
cv_step When "Request a 2-hour booking, a 3-hour booking, and a 30-minute (0.5-hour) booking" $LINENO

BK_2H_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_1" \
  --arg date "$TARGET_DATE" \
  --argjson startHour 10 \
  --argjson hours 2 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours}')
cv_http POST /bookings "$BK_2H_PAYLOAD"
BK_2H_STATUS="$CV_HTTP_STATUS"
BK_2H_BODY="$CV_HTTP_BODY"
BK_2H_ID=$(jq -r '.id // empty' <<< "$BK_2H_BODY" 2>/dev/null || true)
if [ -n "$BK_2H_ID" ]; then
  CREATED_BOOKING_IDS+=("$BK_2H_ID")
fi

BK_3H_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_1" \
  --arg date "$TARGET_DATE" \
  --argjson startHour 13 \
  --argjson hours 3 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours}')
cv_http POST /bookings "$BK_3H_PAYLOAD"
BK_3H_STATUS="$CV_HTTP_STATUS"
BK_3H_BODY="$CV_HTTP_BODY"
BK_3H_ID=$(jq -r '.id // empty' <<< "$BK_3H_BODY" 2>/dev/null || true)
if [ -n "$BK_3H_ID" ]; then
  CREATED_BOOKING_IDS+=("$BK_3H_ID")
fi

BK_HALF_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_1" \
  --arg date "$TARGET_DATE" \
  --argjson startHour 17 \
  --argjson hours 0.5 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours}')
cv_http POST /bookings "$BK_HALF_PAYLOAD"
BK_HALF_STATUS="$CV_HTTP_STATUS"
BK_HALF_BODY="$CV_HTTP_BODY"
BK_HALF_ID=$(jq -r '.id // empty' <<< "$BK_HALF_BODY" 2>/dev/null || true)
if [ -n "$BK_HALF_ID" ]; then
  CREATED_BOOKING_IDS+=("$BK_HALF_ID")
fi

# Then
cv_step Then "Verify 2-hour booking is confirmed, 3-hour and 30-minute requests are refused stating the 1-or-2-hour rule, and only the 2-hour booking exists" $LINENO

if [ "$BK_2H_STATUS" != "201" ] || [ -z "$BK_2H_ID" ]; then
  cv_fail "expected HTTP 201 for 2-hour booking, got $BK_2H_STATUS: $BK_2H_BODY" $LINENO
fi
if ! jq -e '.status == "confirmed" and .hours == 2' <<< "$BK_2H_BODY" >/dev/null; then
  cv_fail "expected confirmed 2-hour booking, got: $BK_2H_BODY" $LINENO
fi

if [ "$BK_3H_STATUS" -lt 400 ] || [ "$BK_3H_STATUS" -ge 500 ]; then
  cv_fail "expected 4xx refusal for 3-hour booking, got HTTP $BK_3H_STATUS: $BK_3H_BODY" $LINENO
fi
if ! jq -e '
  (.error == "invalid_duration") or
  ((.message // "") | test("1.*2.*hour|1 or 2|1 to 2"; "i"))
' <<< "$BK_3H_BODY" >/dev/null; then
  cv_fail "expected 3-hour refusal to state that a booking must be 1 or 2 hours long, got: $BK_3H_BODY" $LINENO
fi

if [ "$BK_HALF_STATUS" -lt 400 ] || [ "$BK_HALF_STATUS" -ge 500 ]; then
  cv_fail "expected 4xx refusal for 30-minute (0.5h) booking, got HTTP $BK_HALF_STATUS: $BK_HALF_BODY" $LINENO
fi
if ! jq -e '
  (.error == "invalid_duration") or
  ((.message // "") | test("1.*2.*hour|1 or 2|1 to 2"; "i")) or
  ((.details // []) | any((.message // "") | test("1.*2.*hour|1 or 2|1 to 2"; "i")))
' <<< "$BK_HALF_BODY" >/dev/null; then
  cv_fail "expected 30-minute refusal to state that a booking must be 1 or 2 hours long, got: $BK_HALF_BODY" $LINENO
fi

cv_http GET "/members/${MEMBER_ID}/bookings" 200
if ! jq -e --arg id "$BK_2H_ID" 'length == 1 and .[0].id == $id and .[0].hours == 2 and .[0].status == "confirmed"' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "expected only the 2-hour booking to be created, got: $CV_HTTP_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "Cancel created bookings to release court slots" $LINENO
for bid in "${CREATED_BOOKING_IDS[@]}"; do
  cv_http POST "/bookings/${bid}/cancel" || true
done
echo "CODEVALID_TEST_ASSERTION_OK:api_46630835_3"
