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
  --arg email "standard-q11-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MEMBER_PAYLOAD" 201
MEMBER_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
MEMBER_TIER=$(jq -r '.tier // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_ID" ] || [ "$MEMBER_TIER" != "standard" ]; then
  cv_fail "expected standard member in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

# When
cv_step When "Request a 1-hour quote (10:00-11:00) and a 3-hour quote (10:00-13:00) on outdoor court 1 on a Tuesday in June, each with two guests" $LINENO

QUOTE_1H_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_1" \
  --arg date "2027-06-08" \
  --argjson startHour 10 \
  --argjson hours 1 \
  --argjson guests 2 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /quotes "$QUOTE_1H_PAYLOAD"
Q1_STATUS="$CV_HTTP_STATUS"
Q1_BODY="$CV_HTTP_BODY"

QUOTE_3H_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_1" \
  --arg date "2027-06-08" \
  --argjson startHour 10 \
  --argjson hours 3 \
  --argjson guests 2 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /quotes "$QUOTE_3H_PAYLOAD"
Q3_STATUS="$CV_HTTP_STATUS"
Q3_BODY="$CV_HTTP_BODY"

# Then
cv_step Then "Verify both quotes charge a flat guest fee of 12 (2x6) with totals of 32 and 72" $LINENO

if [ "$Q1_STATUS" != "200" ]; then
  cv_fail "expected HTTP 200 for 1-hour quote, got $Q1_STATUS: $Q1_BODY" $LINENO
fi
if ! jq -e '
  (.lines | length == 1) and
  .courtPrice == 20 and
  .discount == 0 and
  .guestFee.guests == 2 and .guestFee.perGuest == 6 and .guestFee.amount == 12 and
  .floodlights.label == "Floodlights" and .floodlights.amount == 0 and
  .total == 32
' <<< "$Q1_BODY" >/dev/null; then
  cv_fail "expected 1-hour quote with 2 guests to have guestFee=12 and total=32, got: $Q1_BODY" $LINENO
fi

if [ "$Q3_STATUS" != "200" ]; then
  cv_fail "expected HTTP 200 for 3-hour quote, got $Q3_STATUS: $Q3_BODY" $LINENO
fi
if ! jq -e '
  (.lines | length == 3) and
  .courtPrice == 60 and
  .discount == 0 and
  .guestFee.guests == 2 and .guestFee.perGuest == 6 and .guestFee.amount == 12 and
  .floodlights.label == "Floodlights" and .floodlights.amount == 0 and
  .total == 72
' <<< "$Q3_BODY" >/dev/null; then
  cv_fail "expected 3-hour quote with 2 guests to have guestFee=12 and total=72, got: $Q3_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "No bookings were created; nothing to clean up" $LINENO
echo "CODEVALID_TEST_ASSERTION_OK:api_25098108_11"
