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
  --arg email "standard-q9-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MEMBER_PAYLOAD" 201
MEMBER_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_ID" ]; then
  cv_fail "expected member id in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

# When
cv_step When "Request a December 18:00 quote on outdoor court 1 while supplying off-peak flags, a lower price, and zero floodlights" $LINENO

TAMPER_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_1" \
  --arg date "2026-12-15" \
  --argjson startHour 18 \
  --argjson hours 1 \
  --argjson guests 0 \
  '{
    memberId: $memberId,
    courtId: $courtId,
    date: $date,
    startHour: $startHour,
    hours: $hours,
    guests: $guests,
    peak: false,
    isPeak: false,
    offPeak: true,
    rate: 10,
    courtPrice: 10,
    floodlight: 0,
    floodlights: { label: "Floodlights", hours: 0, perHour: 0, amount: 0 },
    total: 10
  }')
cv_http POST /quotes "$TAMPER_PAYLOAD"
QUOTE_STATUS="$CV_HTTP_STATUS"
QUOTE_BODY="$CV_HTTP_BODY"

# Then
cv_step Then "Verify client-supplied peak, price, and floodlight overrides are ignored and quote returns peak 28, Floodlights 4, total 32" $LINENO

if [ "$QUOTE_STATUS" != "200" ]; then
  cv_fail "expected HTTP 200 from POST /quotes ignoring client-supplied pricing overrides, got HTTP $QUOTE_STATUS: $QUOTE_BODY" $LINENO
fi

if ! jq -e '
  (.lines | length == 1) and
  .lines[0].hour == 18 and .lines[0].peak == true and .lines[0].rate == 28 and .lines[0].floodlight == 4 and
  .courtPrice == 28 and
  .discount == 0 and
  .guestFee.amount == 0 and
  .floodlights.label == "Floodlights" and .floodlights.hours == 1 and .floodlights.perHour == 4 and .floodlights.amount == 4 and
  .total == 32
' <<< "$QUOTE_BODY" >/dev/null; then
  cv_fail "Security finding (BOPLA): client-supplied peak/price/floodlight fields affected quote (expected peak=true, rate=28, floodlights=4, total=32), got: $QUOTE_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "No bookings were created; nothing to clean up" $LINENO
echo "CODEVALID_TEST_ASSERTION_OK:api_25098108_9"
