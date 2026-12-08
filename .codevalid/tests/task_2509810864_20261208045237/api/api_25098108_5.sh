#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

BASE_URL="${BASE_URL:-http://app:6713}"
RUN_ID="$(date +%s%N)-$$"

# Given
cv_step Given "Register a premium member" $LINENO

cv_prereq "Register premium member" $LINENO
MEMBER_PAYLOAD=$(jq -nc \
  --arg name "Premium Member ${RUN_ID}" \
  --arg email "premium-q5-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "premium"}')
cv_http POST /members "$MEMBER_PAYLOAD" 201
MEMBER_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
MEMBER_TIER=$(jq -r '.tier // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_ID" ] || [ "$MEMBER_TIER" != "premium" ]; then
  cv_fail "expected premium member in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

# When
cv_step When "Request a quote for outdoor court 1 on a Saturday in June from 10:00 to 11:00 with two guests" $LINENO

QUOTE_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_1" \
  --arg date "2027-06-05" \
  --argjson startHour 10 \
  --argjson hours 1 \
  --argjson guests 2 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /quotes "$QUOTE_PAYLOAD"
QUOTE_STATUS="$CV_HTTP_STATUS"
QUOTE_BODY="$CV_HTTP_BODY"

# Then
cv_step Then "Verify peak court price 28, premium discount 5.60, undiscounted guest fee 12 (2x6), and total 34.40" $LINENO

if [ "$QUOTE_STATUS" != "200" ]; then
  cv_fail "expected HTTP 200 from POST /quotes, got $QUOTE_STATUS: $QUOTE_BODY" $LINENO
fi

if ! jq -e '
  (.lines | length == 1) and
  .lines[0].hour == 10 and .lines[0].peak == true and .lines[0].rate == 28 and .lines[0].floodlight == 0 and
  .courtPrice == 28 and
  .discount == 5.6 and
  .guestFee.guests == 2 and .guestFee.perGuest == 6 and .guestFee.amount == 12 and
  .floodlights.label == "Floodlights" and .floodlights.amount == 0 and
  .total == 34.4
' <<< "$QUOTE_BODY" >/dev/null; then
  cv_fail "expected courtPrice=28, discount=5.6, guestFee=12 (2x6), total=34.4, got: $QUOTE_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "No bookings were created; nothing to clean up" $LINENO
echo "CODEVALID_TEST_ASSERTION_OK:api_25098108_5"
