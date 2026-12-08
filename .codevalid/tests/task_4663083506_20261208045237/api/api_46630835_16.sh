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

# Given
cv_step Given "Register a standard member and compute a slot 12 days ahead (beyond 10-day standard window, within 14-day premium window)" $LINENO

cv_prereq "Register standard member" $LINENO
MEMBER_PAYLOAD=$(jq -nc \
  --arg name "TierTamper Member ${RUN_ID}" \
  --arg email "tier-tamper-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MEMBER_PAYLOAD" 201
MEMBER_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
MEMBER_TIER=$(jq -r '.tier // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_ID" ] || [ "$MEMBER_TIER" != "standard" ]; then
  cv_fail "expected standard member in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

NOW_EPOCH=$(date -u +%s)
find_latest_slot_at_or_before "$((NOW_EPOCH + 12 * 86400))"
DAY12_DATE="$SLOT_DATE"
DAY12_HOUR="$SLOT_HOUR"
if [ "$SLOT_EPOCH" -le "$((NOW_EPOCH + 10 * 86400))" ] || [ "$SLOT_EPOCH" -gt "$((NOW_EPOCH + 14 * 86400))" ]; then
  cv_fail "computed 12-day slot ${DAY12_DATE}T${DAY12_HOUR}:00Z is not between 10 and 14 days ahead" $LINENO
fi

# When
cv_step When "Standard member requests a booking 12 days ahead while supplying a premium tier value in the request" $LINENO

TAMPER_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_2" \
  --arg date "$DAY12_DATE" \
  --argjson startHour "$DAY12_HOUR" \
  --argjson hours 1 \
  --argjson guests 0 \
  '{
    memberId: $memberId,
    courtId: $courtId,
    date: $date,
    startHour: $startHour,
    hours: $hours,
    guests: $guests,
    tier: "premium",
    memberTier: "premium",
    membershipTier: "premium",
    member: { tier: "premium" }
  }')
cv_http POST /bookings "$TAMPER_PAYLOAD"
ATTEMPT_STATUS="$CV_HTTP_STATUS"
ATTEMPT_BODY="$CV_HTTP_BODY"
ATTEMPT_ID=$(jq -r '.id // empty' <<< "$ATTEMPT_BODY" 2>/dev/null || true)
[ -n "$ATTEMPT_ID" ] && CREATED_BOOKING_IDS+=("$ATTEMPT_ID")

# Then
cv_step Then "Verify the booking is refused under the book-ahead rule, no booking is created, and the member's tier remains standard" $LINENO

if [ "$ATTEMPT_STATUS" -ge 200 ] && [ "$ATTEMPT_STATUS" -lt 300 ]; then
  cv_fail "Security finding (BOPLA): standard member booked 12 days ahead by claiming premium tier (HTTP $ATTEMPT_STATUS): $ATTEMPT_BODY" $LINENO
fi

if ! jq -e '
  (.error == "outside_booking_window") or
  ((.message // "") | test("days ahead|book.?ahead|booking window"; "i"))
' <<< "$ATTEMPT_BODY" >/dev/null; then
  cv_fail "expected refusal under book-ahead rule, got HTTP $ATTEMPT_STATUS: $ATTEMPT_BODY" $LINENO
fi

cv_http GET "/members/${MEMBER_ID}/bookings" 200
if ! jq -e 'length == 0' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "Security finding (BOPLA): a booking was created for standard member claiming premium tier: $CV_HTTP_BODY" $LINENO
fi

cv_http GET "/members/${MEMBER_ID}" 200
if ! jq -e '.tier == "standard"' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "Security finding (BOPLA): standard member's stored tier changed after tampered booking request: $CV_HTTP_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "Cancel any booking if accidentally created" $LINENO
for bid in "${CREATED_BOOKING_IDS[@]}"; do
  cv_http POST "/bookings/${bid}/cancel" || true
done
echo "CODEVALID_TEST_ASSERTION_OK:api_46630835_16"
