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
  --arg email "standard-q15-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MEMBER_PAYLOAD" 201
MEMBER_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
MEMBER_TIER=$(jq -r '.tier // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_ID" ] || [ "$MEMBER_TIER" != "standard" ]; then
  cv_fail "expected standard member in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

# When
cv_step When "Request a quote for outdoor court 1 on a Tuesday in December from 18:00 to 20:00 with no guests" $LINENO

QUOTE_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_1" \
  --arg date "2026-12-15" \
  --argjson startHour 18 \
  --argjson hours 2 \
  --argjson guests 0 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /quotes "$QUOTE_PAYLOAD"
QUOTE_STATUS="$CV_HTTP_STATUS"
QUOTE_BODY="$CV_HTTP_BODY"

# Then
cv_step Then "Verify both hours are peak at 28, Floodlights line is 8 (2 hours at 4), and total is 64" $LINENO

if [ "$QUOTE_STATUS" != "200" ]; then
  cv_fail "expected HTTP 200 from POST /quotes, got $QUOTE_STATUS: $QUOTE_BODY" $LINENO
fi

if ! jq -e '
  (.lines | length == 2) and
  .lines[0].hour == 18 and .lines[0].peak == true and .lines[0].rate == 28 and .lines[0].floodlight == 4 and
  .lines[1].hour == 19 and .lines[1].peak == true and .lines[1].rate == 28 and .lines[1].floodlight == 4 and
  .courtPrice == 56 and
  .discount == 0 and
  .guestFee.amount == 0 and
  .floodlights.label == "Floodlights" and .floodlights.hours == 2 and .floodlights.perHour == 4 and .floodlights.amount == 8 and
  .total == 64
' <<< "$QUOTE_BODY" >/dev/null; then
  cv_fail "expected 2 peak hours at 28, Floodlights 8 (2x4), total=64, got: $QUOTE_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "No bookings were created; nothing to clean up" $LINENO
echo "CODEVALID_TEST_ASSERTION_OK:api_25098108_15"
