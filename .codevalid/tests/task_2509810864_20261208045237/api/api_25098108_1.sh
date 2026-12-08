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
  --arg email "standard-q1-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MEMBER_PAYLOAD" 201
MEMBER_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
MEMBER_TIER=$(jq -r '.tier // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_ID" ] || [ "$MEMBER_TIER" != "standard" ]; then
  cv_fail "expected standard member in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

# When
cv_step When "Request a quote for outdoor court 1 on a Tuesday in June from 10:00 to 12:00 with one guest" $LINENO

QUOTE_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_1" \
  --arg date "2027-06-08" \
  --argjson startHour 10 \
  --argjson hours 2 \
  --argjson guests 1 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /quotes "$QUOTE_PAYLOAD"
QUOTE_STATUS="$CV_HTTP_STATUS"
QUOTE_BODY="$CV_HTTP_BODY"

# Then
cv_step Then "Verify two off-peak hours at 20 each, no discount or floodlights, guest fee of 6, and total of 46" $LINENO

if [ "$QUOTE_STATUS" != "200" ]; then
  cv_fail "expected HTTP 200 from POST /quotes, got $QUOTE_STATUS: $QUOTE_BODY" $LINENO
fi

if ! jq -e '
  (.lines | length == 2) and
  .lines[0].hour == 10 and .lines[0].peak == false and .lines[0].rate == 20 and .lines[0].floodlight == 0 and
  .lines[1].hour == 11 and .lines[1].peak == false and .lines[1].rate == 20 and .lines[1].floodlight == 0 and
  .courtPrice == 40 and
  .discount == 0 and
  .guestFee.guests == 1 and .guestFee.perGuest == 6 and .guestFee.amount == 6 and
  .floodlights.label == "Floodlights" and .floodlights.hours == 0 and .floodlights.perHour == 4 and .floodlights.amount == 0 and
  .total == 46
' <<< "$QUOTE_BODY" >/dev/null; then
  cv_fail "expected 2 off-peak hours at 20, courtPrice=40, discount=0, guestFee=6 (1x6), floodlights=0, total=46, got: $QUOTE_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "No bookings were created; nothing to clean up" $LINENO
echo "CODEVALID_TEST_ASSERTION_OK:api_25098108_1"
