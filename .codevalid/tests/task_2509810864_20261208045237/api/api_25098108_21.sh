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
  --arg email "standard-q21-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MEMBER_PAYLOAD" 201
MEMBER_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
MEMBER_TIER=$(jq -r '.tier // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_ID" ] || [ "$MEMBER_TIER" != "standard" ]; then
  cv_fail "expected standard member in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

# When
cv_step When "Request quotes for outdoor court 1 in December for evening hours from 17:00 onwards on weekday and weekend" $LINENO

WKDAY17_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_1" \
  --arg date "2026-12-15" \
  --argjson startHour 17 \
  --argjson hours 1 \
  --argjson guests 0 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /quotes "$WKDAY17_PAYLOAD"
WKDAY17_STATUS="$CV_HTTP_STATUS"
WKDAY17_BODY="$CV_HTTP_BODY"

WKEND17_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_1" \
  --arg date "2026-12-12" \
  --argjson startHour 17 \
  --argjson hours 1 \
  --argjson guests 0 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /quotes "$WKEND17_PAYLOAD"
WKEND17_STATUS="$CV_HTTP_STATUS"
WKEND17_BODY="$CV_HTTP_BODY"

WKDAY21_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_1" \
  --arg date "2026-12-15" \
  --argjson startHour 21 \
  --argjson hours 1 \
  --argjson guests 0 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /quotes "$WKDAY21_PAYLOAD"
WKDAY21_STATUS="$CV_HTTP_STATUS"
WKDAY21_BODY="$CV_HTTP_BODY"

# Then
cv_step Then "Verify every December evening hour from 17:00 on outdoor court 1 shows exactly 4 in the Floodlights line" $LINENO

if [ "$WKDAY17_STATUS" != "200" ]; then
  cv_fail "expected HTTP 200 for weekday 17:00 quote, got $WKDAY17_STATUS: $WKDAY17_BODY" $LINENO
fi
if ! jq -e '
  (.lines | length == 1) and
  .lines[0].hour == 17 and .lines[0].floodlight == 4 and
  .floodlights.label == "Floodlights" and .floodlights.hours == 1 and .floodlights.perHour == 4 and .floodlights.amount == 4 and
  .total == (.courtPrice - .discount + .guestFee.amount + 4)
' <<< "$WKDAY17_BODY" >/dev/null; then
  cv_fail "expected exactly 4 Floodlights charge for weekday 17:00 in December, got: $WKDAY17_BODY" $LINENO
fi

if [ "$WKEND17_STATUS" != "200" ]; then
  cv_fail "expected HTTP 200 for weekend 17:00 quote, got $WKEND17_STATUS: $WKEND17_BODY" $LINENO
fi
if ! jq -e '
  (.lines | length == 1) and
  .lines[0].hour == 17 and .lines[0].floodlight == 4 and
  .floodlights.label == "Floodlights" and .floodlights.hours == 1 and .floodlights.perHour == 4 and .floodlights.amount == 4 and
  .total == (.courtPrice - .discount + .guestFee.amount + 4)
' <<< "$WKEND17_BODY" >/dev/null; then
  cv_fail "expected exactly 4 Floodlights charge for weekend 17:00 in December, got: $WKEND17_BODY" $LINENO
fi

if [ "$WKDAY21_STATUS" != "200" ]; then
  cv_fail "expected HTTP 200 for weekday 21:00 quote, got $WKDAY21_STATUS: $WKDAY21_BODY" $LINENO
fi
if ! jq -e '
  (.lines | length == 1) and
  .lines[0].hour == 21 and .lines[0].floodlight == 4 and
  .floodlights.label == "Floodlights" and .floodlights.hours == 1 and .floodlights.perHour == 4 and .floodlights.amount == 4 and
  .total == (.courtPrice - .discount + .guestFee.amount + 4)
' <<< "$WKDAY21_BODY" >/dev/null; then
  cv_fail "expected exactly 4 Floodlights charge for weekday 21:00 in December, got: $WKDAY21_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "No bookings were created; nothing to clean up" $LINENO
echo "CODEVALID_TEST_ASSERTION_OK:api_25098108_21"
