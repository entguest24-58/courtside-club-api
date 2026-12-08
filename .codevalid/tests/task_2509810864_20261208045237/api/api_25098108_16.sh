#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

BASE_URL="${BASE_URL:-http://app:6713}"
RUN_ID="$(date +%s%N)-$$"

# Given
cv_step Given "Register a standard member" $LINENO

cv_prereq "Register standard member" $LINENO
MEMBER_PAYLOAD=$(jq -nc \
  --arg name "Standard Member ${RUN_ID}" \
  --arg email "standard-q16-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MEMBER_PAYLOAD" 201
MEMBER_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
MEMBER_TIER=$(jq -r '.tier // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_ID" ] || [ "$MEMBER_TIER" != "standard" ]; then
  cv_fail "expected standard member in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

# When
cv_step When "Request a quote for outdoor court 2 on a weekday in January from 16:00 to 18:00 with no guests" $LINENO

QUOTE_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_2" \
  --arg date "2027-01-13" \
  --argjson startHour 16 \
  --argjson hours 2 \
  --argjson guests 0 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /quotes "$QUOTE_PAYLOAD"
QUOTE_STATUS="$CV_HTTP_STATUS"
QUOTE_BODY="$CV_HTTP_BODY"

# Then
cv_step Then "Verify 16:00 is 20 with a 4 floodlight charge (January floodlights start at 16:00), 17:00 is 28 with a 4 floodlight charge, and total is 56" $LINENO

if [ "$QUOTE_STATUS" != "200" ]; then
  cv_fail "expected HTTP 200 from POST /quotes, got $QUOTE_STATUS: $QUOTE_BODY" $LINENO
fi

if ! jq -e '
  (.lines | length == 2) and
  .lines[0].hour == 16 and .lines[0].peak == false and .lines[0].rate == 20 and .lines[0].floodlight == 4 and
  .lines[1].hour == 17 and .lines[1].peak == true and .lines[1].rate == 28 and .lines[1].floodlight == 4 and
  .courtPrice == 48 and
  .discount == 0 and
  .guestFee.amount == 0 and
  .floodlights.label == "Floodlights" and .floodlights.hours == 2 and .floodlights.perHour == 4 and .floodlights.amount == 8 and
  .total == 56
' <<< "$QUOTE_BODY" >/dev/null; then
  cv_fail "expected 16:00 off-peak 20 (floodlight=4), 17:00 peak 28 (floodlight=4), Floodlights=8 (2h), total=56, got: $QUOTE_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "No bookings were created; nothing to clean up" $LINENO
echo "CODEVALID_TEST_ASSERTION_OK:api_25098108_16"
