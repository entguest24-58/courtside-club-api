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
  --arg email "standard-q12-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MEMBER_PAYLOAD" 201
MEMBER_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_ID" ]; then
  cv_fail "expected member id in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

# When
cv_step When "Request a quote with two guests while supplying a lower per-guest fee and guest fee amount" $LINENO

TAMPER_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_1" \
  --arg date "2027-06-08" \
  --argjson startHour 10 \
  --argjson hours 1 \
  --argjson guests 2 \
  '{
    memberId: $memberId,
    courtId: $courtId,
    date: $date,
    startHour: $startHour,
    hours: $hours,
    guests: $guests,
    perGuest: 1,
    guestFeeAmount: 2,
    guestFee: { guests: 2, perGuest: 1, amount: 2 },
    total: 22
  }')
cv_http POST /quotes "$TAMPER_PAYLOAD"
QUOTE_STATUS="$CV_HTTP_STATUS"
QUOTE_BODY="$CV_HTTP_BODY"

# Then
cv_step Then "Verify client-supplied guest fee values are ignored and quote charges 6 per guest (12 total) with total 32" $LINENO

if [ "$QUOTE_STATUS" != "200" ]; then
  cv_fail "expected HTTP 200 from POST /quotes ignoring client-supplied guest fee overrides, got HTTP $QUOTE_STATUS: $QUOTE_BODY" $LINENO
fi

if ! jq -e '
  .courtPrice == 20 and
  .discount == 0 and
  .guestFee.guests == 2 and .guestFee.perGuest == 6 and .guestFee.amount == 12 and
  .floodlights.amount == 0 and
  .total == 32
' <<< "$QUOTE_BODY" >/dev/null; then
  cv_fail "Security finding (BOPLA): client-supplied guest fee altered quote (expected perGuest=6, amount=12, total=32), got: $QUOTE_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "No bookings were created; nothing to clean up" $LINENO
echo "CODEVALID_TEST_ASSERTION_OK:api_25098108_12"
