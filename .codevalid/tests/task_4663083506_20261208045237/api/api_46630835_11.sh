#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

BASE_URL="${BASE_URL:-http://app:6713}"
RUN_ID="$(date +%s%N)-$$"

CREATED_BOOKING_IDS=()

# Given
cv_step Given "Register a premium member and create 3 upcoming bookings" $LINENO

cv_prereq "Register premium member" $LINENO
MEMBER_PAYLOAD=$(jq -nc \
  --arg name "Premium Limit Member ${RUN_ID}" \
  --arg email "prem-limit-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "premium"}')
cv_http POST /members "$MEMBER_PAYLOAD" 201
MEMBER_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
MEMBER_TIER=$(jq -r '.tier // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_ID" ] || [ "$MEMBER_TIER" != "premium" ]; then
  cv_fail "expected premium member in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

NOW_EPOCH=$(date -u +%s)
TARGET_DATE=$(date -u -d "@$((NOW_EPOCH + 3 * 86400))" +%Y-%m-%d)

cv_prereq "Create 3 upcoming bookings for premium member" $LINENO
for h in 9 10 11; do
  P=$(jq -nc \
    --arg memberId "$MEMBER_ID" \
    --arg courtId "court_1" \
    --arg date "$TARGET_DATE" \
    --argjson startHour "$h" \
    --argjson hours 1 \
    '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours}')
  cv_http POST /bookings "$P" 201
  BID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
  [ -n "$BID" ] && CREATED_BOOKING_IDS+=("$BID")
done

# When
cv_step When "Premium member books a fourth upcoming slot and then requests a fifth valid upcoming slot" $LINENO

BK4_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_1" \
  --arg date "$TARGET_DATE" \
  --argjson startHour 12 \
  --argjson hours 1 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours}')
cv_http POST /bookings "$BK4_PAYLOAD"
BK4_STATUS="$CV_HTTP_STATUS"
BK4_BODY="$CV_HTTP_BODY"
BK4_ID=$(jq -r '.id // empty' <<< "$BK4_BODY" 2>/dev/null || true)
[ -n "$BK4_ID" ] && CREATED_BOOKING_IDS+=("$BK4_ID")

BK5_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_1" \
  --arg date "$TARGET_DATE" \
  --argjson startHour 13 \
  --argjson hours 1 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours}')
cv_http POST /bookings "$BK5_PAYLOAD"
BK5_STATUS="$CV_HTTP_STATUS"
BK5_BODY="$CV_HTTP_BODY"
BK5_ID=$(jq -r '.id // empty' <<< "$BK5_BODY" 2>/dev/null || true)
[ -n "$BK5_ID" ] && CREATED_BOOKING_IDS+=("$BK5_ID")

# Then
cv_step Then "Verify the fourth booking is confirmed, the fifth is refused stating the upcoming-bookings limit, and 4 bookings are held" $LINENO

if [ "$BK4_STATUS" != "201" ] || [ -z "$BK4_ID" ]; then
  cv_fail "expected HTTP 201 for 4th upcoming booking by premium member, got $BK4_STATUS: $BK4_BODY" $LINENO
fi
if ! jq -e '.status == "confirmed"' <<< "$BK4_BODY" >/dev/null; then
  cv_fail "expected 4th booking to be confirmed, got: $BK4_BODY" $LINENO
fi

if [ "$BK5_STATUS" -lt 400 ] || [ "$BK5_STATUS" -ge 500 ]; then
  cv_fail "expected 4xx refusal for 5th upcoming booking by premium member, got HTTP $BK5_STATUS: $BK5_BODY" $LINENO
fi
if ! jq -e '
  (.error == "too_many_upcoming_bookings") or
  ((.message // "") | test("upcoming|hold.*4|limit"; "i"))
' <<< "$BK5_BODY" >/dev/null; then
  cv_fail "expected 5th booking refusal to state upcoming-bookings limit, got: $BK5_BODY" $LINENO
fi

cv_http GET "/members/${MEMBER_ID}/bookings" 200
if ! jq -e '([.[] | select(.status == "confirmed")] | length) == 4' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "expected premium member to hold exactly 4 confirmed bookings, got: $CV_HTTP_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "Cancel all created bookings to release court slots" $LINENO
for bid in "${CREATED_BOOKING_IDS[@]}"; do
  cv_http POST "/bookings/${bid}/cancel" || true
done
echo "CODEVALID_TEST_ASSERTION_OK:api_46630835_11"
