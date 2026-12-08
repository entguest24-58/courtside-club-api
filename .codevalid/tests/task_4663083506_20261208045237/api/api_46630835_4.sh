#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

BASE_URL="${BASE_URL:-http://app:6713}"
RUN_ID="$(date +%s%N)-$$"

CREATED_BOOKING_IDS=()

# Given
cv_step Given "Register a standard member and compute tomorrow's date" $LINENO

cv_prereq "Register standard member" $LINENO
MEMBER_PAYLOAD=$(jq -nc \
  --arg name "OnTheHour Member ${RUN_ID}" \
  --arg email "onthehour-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MEMBER_PAYLOAD" 201
MEMBER_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_ID" ]; then
  cv_fail "expected member id in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

NOW_EPOCH=$(date -u +%s)
TOMORROW_DATE=$(date -u -d "@$((NOW_EPOCH + 86400))" +%Y-%m-%d)

# When
cv_step When "Request a 1-hour booking starting at 10:30 (startHour 10.5) tomorrow" $LINENO

BOOKING_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_1" \
  --arg date "$TOMORROW_DATE" \
  --argjson startHour 10.5 \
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
cv_step Then "Verify the booking is refused stating that a booking must start on the hour, and no booking is created" $LINENO

if [ "$BOOK_STATUS" -lt 400 ] || [ "$BOOK_STATUS" -ge 500 ]; then
  cv_fail "expected 4xx refusal for 10:30 start time, got HTTP $BOOK_STATUS: $BOOK_BODY" $LINENO
fi

if ! jq -e '
  ((.error // "") | test("on_the_hour|whole_hour|start_hour"; "i")) or
  ((.message // "") | test("on the hour|whole hour"; "i")) or
  ((.details // []) | any((.message // "") | test("on the hour|whole hour"; "i")))
' <<< "$BOOK_BODY" >/dev/null; then
  cv_fail "expected refusal to state that a booking must start on the hour, got: $BOOK_BODY" $LINENO
fi

cv_http GET "/members/${MEMBER_ID}/bookings" 200
if ! jq -e 'length == 0' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "expected no booking to be created for 10:30 start time, got: $CV_HTTP_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "Cancel any booking if accidentally created" $LINENO
for bid in "${CREATED_BOOKING_IDS[@]}"; do
  cv_http POST "/bookings/${bid}/cancel" || true
done
echo "CODEVALID_TEST_ASSERTION_OK:api_46630835_4"
