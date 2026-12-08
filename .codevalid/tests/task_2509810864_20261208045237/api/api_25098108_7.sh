#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

BASE_URL="${BASE_URL:-http://app:6713}"
RUN_ID="$(date +%s%N)-$$"

find_next_weekday_hour() {
  local target_dow="$1"
  local target_hour="$2"
  local min_epoch="$3"
  local max_epoch="$4"
  local ts dow h
  ts=$(( ((min_epoch + 3599) / 3600) * 3600 ))
  while [ "$ts" -le "$max_epoch" ]; do
    dow=$((10#$(date -u -d "@$ts" +%u)))
    h=$((10#$(date -u -d "@$ts" +%H)))
    if [ "$dow" -eq "$target_dow" ] && [ "$h" -eq "$target_hour" ]; then
      SLOT_DATE=$(date -u -d "@$ts" +%Y-%m-%d)
      return 0
    fi
    ts=$((ts + 3600))
  done
  return 1
}

CREATED_BOOKING_ID=""

# Given
cv_step Given "Register two standard members and find an upcoming Monday 19:00 slot within the booking window" $LINENO

cv_prereq "Register Member A" $LINENO
MEMBER_A_PAYLOAD=$(jq -nc \
  --arg name "Member A ${RUN_ID}" \
  --arg email "member-a-q7-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MEMBER_A_PAYLOAD" 201
MEMBER_A_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_A_ID" ]; then
  cv_fail "expected Member A id in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

cv_prereq "Register Member B" $LINENO
MEMBER_B_PAYLOAD=$(jq -nc \
  --arg name "Member B ${RUN_ID}" \
  --arg email "member-b-q7-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MEMBER_B_PAYLOAD" 201
MEMBER_B_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_B_ID" ]; then
  cv_fail "expected Member B id in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

NOW_EPOCH=$(date -u +%s)
if ! find_next_weekday_hour 1 19 "$((NOW_EPOCH + 120))" "$((NOW_EPOCH + 7 * 86400 - 120))"; then
  cv_fail "could not find an upcoming Monday 19:00 UTC slot within 7 days from $(date -u -d "@$NOW_EPOCH" +%Y-%m-%dT%H:%M:%SZ)" $LINENO
fi
MONDAY_DATE="$SLOT_DATE"

# When
cv_step When "Member A requests a quote for court 2 on the upcoming Monday from 19:00 to 20:00" $LINENO

QUOTE_A_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_A_ID" \
  --arg courtId "court_2" \
  --arg date "$MONDAY_DATE" \
  --argjson startHour 19 \
  --argjson hours 1 \
  --argjson guests 0 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /quotes "$QUOTE_A_PAYLOAD"
QUOTE_A_STATUS="$CV_HTTP_STATUS"
QUOTE_A_BODY="$CV_HTTP_BODY"

# Then
cv_step Then "Verify no booking was recorded for Member A and Member B can still quote and book the same slot" $LINENO

if [ "$QUOTE_A_STATUS" != "200" ]; then
  cv_fail "expected HTTP 200 for Member A quote, got $QUOTE_A_STATUS: $QUOTE_A_BODY" $LINENO
fi

cv_http GET "/members/${MEMBER_A_ID}/bookings" 200
if ! jq -e 'length == 0' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "expected no reservations recorded for Member A after quoting, got: $CV_HTTP_BODY" $LINENO
fi

QUOTE_B_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_B_ID" \
  --arg courtId "court_2" \
  --arg date "$MONDAY_DATE" \
  --argjson startHour 19 \
  --argjson hours 1 \
  --argjson guests 0 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /quotes "$QUOTE_B_PAYLOAD" 200

BOOKING_B_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_B_ID" \
  --arg courtId "court_2" \
  --arg date "$MONDAY_DATE" \
  --argjson startHour 19 \
  --argjson hours 1 \
  --argjson guests 0 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /bookings "$BOOKING_B_PAYLOAD"
if [ "$CV_HTTP_STATUS" != "201" ]; then
  cv_fail "expected Member B to be able to book court_2 on ${MONDAY_DATE} 19:00 after Member A quoted it, got HTTP $CV_HTTP_STATUS: $CV_HTTP_BODY" $LINENO
fi
CREATED_BOOKING_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
if [ -z "$CREATED_BOOKING_ID" ] || ! jq -e --arg mid "$MEMBER_B_ID" --arg d "$MONDAY_DATE" '.status == "confirmed" and .memberId == $mid and .courtId == "court_2" and .date == $d and .startHour == 19 and .hours == 1' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "expected confirmed booking for Member B on court_2 ${MONDAY_DATE} 19:00, got: $CV_HTTP_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "Cancel Member B's booking to release court 2" $LINENO
if [ -n "$CREATED_BOOKING_ID" ]; then
  cv_http POST "/bookings/${CREATED_BOOKING_ID}/cancel" || true
fi
echo "CODEVALID_TEST_ASSERTION_OK:api_25098108_7"
