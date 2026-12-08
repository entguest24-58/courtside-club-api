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
  --arg email "standard-q3-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MEMBER_PAYLOAD" 201
MEMBER_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
MEMBER_TIER=$(jq -r '.tier // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_ID" ] || [ "$MEMBER_TIER" != "standard" ]; then
  cv_fail "expected standard member in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

# When
cv_step When "Request quotes for outdoor court 3 at 08:00 on a Saturday and a Sunday in June with no guests" $LINENO

SAT_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_3" \
  --arg date "2027-06-05" \
  --argjson startHour 8 \
  --argjson hours 1 \
  --argjson guests 0 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /quotes "$SAT_PAYLOAD"
SAT_STATUS="$CV_HTTP_STATUS"
SAT_BODY="$CV_HTTP_BODY"

SUN_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_3" \
  --arg date "2027-06-06" \
  --argjson startHour 8 \
  --argjson hours 1 \
  --argjson guests 0 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /quotes "$SUN_PAYLOAD"
SUN_STATUS="$CV_HTTP_STATUS"
SUN_BODY="$CV_HTTP_BODY"

# Then
cv_step Then "Verify both Saturday and Sunday 08:00 hours are marked peak and priced at 28" $LINENO

if [ "$SAT_STATUS" != "200" ]; then
  cv_fail "expected HTTP 200 for Saturday quote, got $SAT_STATUS: $SAT_BODY" $LINENO
fi
if ! jq -e '
  (.lines | length == 1) and
  .lines[0].hour == 8 and .lines[0].peak == true and .lines[0].rate == 28 and .lines[0].floodlight == 0 and
  .courtPrice == 28 and .discount == 0 and .guestFee.amount == 0 and .floodlights.amount == 0 and .total == 28
' <<< "$SAT_BODY" >/dev/null; then
  cv_fail "expected Saturday 08:00 to be peak at 28, got: $SAT_BODY" $LINENO
fi

if [ "$SUN_STATUS" != "200" ]; then
  cv_fail "expected HTTP 200 for Sunday quote, got $SUN_STATUS: $SUN_BODY" $LINENO
fi
if ! jq -e '
  (.lines | length == 1) and
  .lines[0].hour == 8 and .lines[0].peak == true and .lines[0].rate == 28 and .lines[0].floodlight == 0 and
  .courtPrice == 28 and .discount == 0 and .guestFee.amount == 0 and .floodlights.amount == 0 and .total == 28
' <<< "$SUN_BODY" >/dev/null; then
  cv_fail "expected Sunday 08:00 to be peak at 28, got: $SUN_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "No bookings were created; nothing to clean up" $LINENO
echo "CODEVALID_TEST_ASSERTION_OK:api_25098108_3"
