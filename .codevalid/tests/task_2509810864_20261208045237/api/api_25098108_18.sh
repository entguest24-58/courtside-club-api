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
  --arg email "standard-q18-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MEMBER_PAYLOAD" 201
MEMBER_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
MEMBER_TIER=$(jq -r '.tier // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_ID" ] || [ "$MEMBER_TIER" != "standard" ]; then
  cv_fail "expected standard member in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

# When
cv_step When "Request quotes for outdoor court 3 from 18:00 to 19:00 on 31 October, 1 November, 28 February, and 1 March" $LINENO

OCT31_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_3" \
  --arg date "2026-10-31" \
  --argjson startHour 18 \
  --argjson hours 1 \
  --argjson guests 0 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /quotes "$OCT31_PAYLOAD"
OCT31_STATUS="$CV_HTTP_STATUS"
OCT31_BODY="$CV_HTTP_BODY"

NOV01_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_3" \
  --arg date "2026-11-01" \
  --argjson startHour 18 \
  --argjson hours 1 \
  --argjson guests 0 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /quotes "$NOV01_PAYLOAD"
NOV01_STATUS="$CV_HTTP_STATUS"
NOV01_BODY="$CV_HTTP_BODY"

FEB28_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_3" \
  --arg date "2027-02-28" \
  --argjson startHour 18 \
  --argjson hours 1 \
  --argjson guests 0 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /quotes "$FEB28_PAYLOAD"
FEB28_STATUS="$CV_HTTP_STATUS"
FEB28_BODY="$CV_HTTP_BODY"

MAR01_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_3" \
  --arg date "2027-03-01" \
  --argjson startHour 18 \
  --argjson hours 1 \
  --argjson guests 0 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /quotes "$MAR01_PAYLOAD"
MAR01_STATUS="$CV_HTTP_STATUS"
MAR01_BODY="$CV_HTTP_BODY"

# Then
cv_step Then "Verify only 1 November and 28 February include the 4 Floodlights charge while 31 October and 1 March have none" $LINENO

if [ "$OCT31_STATUS" != "200" ]; then
  cv_fail "expected HTTP 200 for 31 October quote, got $OCT31_STATUS: $OCT31_BODY" $LINENO
fi
if ! jq -e '
  .lines[0].floodlight == 0 and
  .floodlights.label == "Floodlights" and .floodlights.hours == 0 and .floodlights.amount == 0 and
  .courtPrice == 28 and .total == 28
' <<< "$OCT31_BODY" >/dev/null; then
  cv_fail "expected no floodlights on 31 October (total=28), got: $OCT31_BODY" $LINENO
fi

if [ "$NOV01_STATUS" != "200" ]; then
  cv_fail "expected HTTP 200 for 1 November quote, got $NOV01_STATUS: $NOV01_BODY" $LINENO
fi
if ! jq -e '
  .lines[0].floodlight == 4 and
  .floodlights.label == "Floodlights" and .floodlights.hours == 1 and .floodlights.perHour == 4 and .floodlights.amount == 4 and
  .courtPrice == 28 and .total == 32
' <<< "$NOV01_BODY" >/dev/null; then
  cv_fail "expected 4 Floodlights charge on 1 November (total=32), got: $NOV01_BODY" $LINENO
fi

if [ "$FEB28_STATUS" != "200" ]; then
  cv_fail "expected HTTP 200 for 28 February quote, got $FEB28_STATUS: $FEB28_BODY" $LINENO
fi
if ! jq -e '
  .lines[0].floodlight == 4 and
  .floodlights.label == "Floodlights" and .floodlights.hours == 1 and .floodlights.perHour == 4 and .floodlights.amount == 4 and
  .courtPrice == 28 and .total == 32
' <<< "$FEB28_BODY" >/dev/null; then
  cv_fail "expected 4 Floodlights charge on 28 February (total=32), got: $FEB28_BODY" $LINENO
fi

if [ "$MAR01_STATUS" != "200" ]; then
  cv_fail "expected HTTP 200 for 1 March quote, got $MAR01_STATUS: $MAR01_BODY" $LINENO
fi
if ! jq -e '
  .lines[0].floodlight == 0 and
  .floodlights.label == "Floodlights" and .floodlights.hours == 0 and .floodlights.amount == 0 and
  .courtPrice == 28 and .total == 28
' <<< "$MAR01_BODY" >/dev/null; then
  cv_fail "expected no floodlights on 1 March (total=28), got: $MAR01_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "No bookings were created; nothing to clean up" $LINENO
echo "CODEVALID_TEST_ASSERTION_OK:api_25098108_18"
