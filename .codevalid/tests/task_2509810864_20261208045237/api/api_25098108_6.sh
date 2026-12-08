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
  --arg email "premium-q6-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "premium"}')
cv_http POST /members "$MEMBER_PAYLOAD" 201
MEMBER_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
MEMBER_TIER=$(jq -r '.tier // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_ID" ] || [ "$MEMBER_TIER" != "premium" ]; then
  cv_fail "expected premium member in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

# When
cv_step When "Request a quote for indoor court 4 on a Friday from 18:00 to 19:00 with no guests" $LINENO

QUOTE_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_4" \
  --arg date "2027-06-11" \
  --argjson startHour 18 \
  --argjson hours 1 \
  --argjson guests 0 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /quotes "$QUOTE_PAYLOAD"
QUOTE_STATUS="$CV_HTTP_STATUS"
QUOTE_BODY="$CV_HTTP_BODY"

# Then
cv_step Then "Verify court price 33, premium discount 6.60, and total 26.40" $LINENO

if [ "$QUOTE_STATUS" != "200" ]; then
  cv_fail "expected HTTP 200 from POST /quotes, got $QUOTE_STATUS: $QUOTE_BODY" $LINENO
fi

if ! jq -e '
  (.lines | length == 1) and
  .lines[0].hour == 18 and .lines[0].peak == true and .lines[0].rate == 33 and .lines[0].floodlight == 0 and
  .courtPrice == 33 and
  .discount == 6.6 and
  .guestFee.amount == 0 and
  .floodlights.amount == 0 and
  .total == 26.4
' <<< "$QUOTE_BODY" >/dev/null; then
  cv_fail "expected courtPrice=33, discount=6.6, total=26.4, got: $QUOTE_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "No bookings were created; nothing to clean up" $LINENO
echo "CODEVALID_TEST_ASSERTION_OK:api_25098108_6"
