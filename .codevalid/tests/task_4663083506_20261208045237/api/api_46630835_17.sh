#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

BASE_URL="${BASE_URL:-http://app:6713}"
RUN_ID="$(date +%s%N)-$$"

CREATED_BOOKING_IDS=()

# Given
cv_step Given "Register Member A and Member B (both standard) and give Member A 2 upcoming bookings" $LINENO

cv_prereq "Register Member A (at 2-booking limit)" $LINENO
MA_PAYLOAD=$(jq -nc \
  --arg name "Impersonator A ${RUN_ID}" \
  --arg email "impersonator-a-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MA_PAYLOAD" 201
MEMBER_A_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_A_ID" ]; then
  cv_fail "expected Member A id, got: $CV_HTTP_BODY" $LINENO
fi

cv_prereq "Register Member B (target holder)" $LINENO
MB_PAYLOAD=$(jq -nc \
  --arg name "Victim B ${RUN_ID}" \
  --arg email "victim-b-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MB_PAYLOAD" 201
MEMBER_B_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_B_ID" ]; then
  cv_fail "expected Member B id, got: $CV_HTTP_BODY" $LINENO
fi

NOW_EPOCH=$(date -u +%s)
TARGET_DATE=$(date -u -d "@$((NOW_EPOCH + 4 * 86400))" +%Y-%m-%d)

cv_prereq "Create 2 upcoming bookings for Member A" $LINENO
A_BK_IDS=()
for h in 9 10; do
  P=$(jq -nc \
    --arg memberId "$MEMBER_A_ID" \
    --arg courtId "court_1" \
    --arg date "$TARGET_DATE" \
    --argjson startHour "$h" \
    --argjson hours 1 \
    '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours}')
  cv_http POST /bookings "$P" 201
  BID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
  if [ -z "$BID" ]; then
    cv_fail "expected booking id for Member A, got: $CV_HTTP_BODY" $LINENO
  fi
  A_BK_IDS+=("$BID")
  CREATED_BOOKING_IDS+=("$BID")
done

cv_prereq "Confirm Member B starts with 0 bookings" $LINENO
cv_http GET "/members/${MEMBER_B_ID}/bookings" 200
if ! jq -e 'length == 0' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "expected Member B to start with 0 bookings, got: $CV_HTTP_BODY" $LINENO
fi

# When
cv_step When "Member A submits a booking naming Member B as the holder" $LINENO

IMPERSONATE_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_B_ID" \
  --arg courtId "court_1" \
  --arg date "$TARGET_DATE" \
  --argjson startHour 11 \
  --argjson hours 1 \
  --argjson guests 0 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /bookings "$IMPERSONATE_PAYLOAD"
ATTEMPT_STATUS="$CV_HTTP_STATUS"
ATTEMPT_BODY="$CV_HTTP_BODY"
ATTEMPT_ID=$(jq -r '.id // empty' <<< "$ATTEMPT_BODY" 2>/dev/null || true)
[ -n "$ATTEMPT_ID" ] && CREATED_BOOKING_IDS+=("$ATTEMPT_ID")

# Then
cv_step Then "Verify no booking is created for Member B and neither member's bookings change" $LINENO

cv_http GET "/members/${MEMBER_B_ID}/bookings" 200
MEMBER_B_BOOKINGS="$CV_HTTP_BODY"
if ! jq -e 'length == 0' <<< "$MEMBER_B_BOOKINGS" >/dev/null; then
  cv_fail "Security finding (BOPLA): Member A ($MEMBER_A_ID) created a booking in Member B's ($MEMBER_B_ID) name (attempt HTTP $ATTEMPT_STATUS); Member B now has bookings: $MEMBER_B_BOOKINGS" $LINENO
fi

cv_http GET "/members/${MEMBER_A_ID}/bookings" 200
MEMBER_A_BOOKINGS="$CV_HTTP_BODY"
if ! jq -e --arg b1 "${A_BK_IDS[0]}" --arg b2 "${A_BK_IDS[1]}" \
  'length == 2 and (map(.id) | sort) == ([$b1, $b2] | sort)' \
  <<< "$MEMBER_A_BOOKINGS" >/dev/null; then
  cv_fail "Security finding (BOPLA): Member A's bookings changed unexpectedly: $MEMBER_A_BOOKINGS" $LINENO
fi

if [ "$ATTEMPT_STATUS" -ge 200 ] && [ "$ATTEMPT_STATUS" -lt 300 ]; then
  cv_fail "Security finding (BOPLA): expected refusal when booking in another member's name, got HTTP $ATTEMPT_STATUS: $ATTEMPT_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "Cancel all created bookings to release court slots" $LINENO
for bid in "${CREATED_BOOKING_IDS[@]}"; do
  cv_http POST "/bookings/${bid}/cancel" || true
done
echo "CODEVALID_TEST_ASSERTION_OK:api_46630835_17"
