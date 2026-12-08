#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

BASE_URL="${BASE_URL:-http://app:6713}"
RUN_ID="$(date +%s%N)-$$"

find_next_december_tuesday_18() {
  local min_epoch="$1"
  local max_epoch="$2"
  local ts dow h m
  ts=$(( ((min_epoch + 3599) / 3600) * 3600 ))
  while [ "$ts" -le "$max_epoch" ]; do
    dow=$((10#$(date -u -d "@$ts" +%u)))
    h=$((10#$(date -u -d "@$ts" +%H)))
    m=$((10#$(date -u -d "@$ts" +%m)))
    if [ "$dow" -eq 2 ] && [ "$h" -eq 18 ] && [ "$m" -eq 12 ]; then
      SLOT_DATE=$(date -u -d "@$ts" +%Y-%m-%d)
      return 0
    fi
    ts=$((ts + 3600))
  done
  return 1
}

CREATED_BOOKING_ID=""

# Given
cv_step Given "Register a standard member, find an upcoming Tuesday in December 18:00 slot, and fetch its quote" $LINENO

cv_prereq "Register standard member" $LINENO
MEMBER_PAYLOAD=$(jq -nc \
  --arg name "Standard Member ${RUN_ID}" \
  --arg email "standard-q20-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MEMBER_PAYLOAD" 201
MEMBER_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
MEMBER_TIER=$(jq -r '.tier // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_ID" ] || [ "$MEMBER_TIER" != "standard" ]; then
  cv_fail "expected standard member in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

NOW_EPOCH=$(date -u +%s)
if ! find_next_december_tuesday_18 "$((NOW_EPOCH + 120))" "$((NOW_EPOCH + 7 * 86400 - 120))"; then
  cv_fail "could not find an upcoming Tuesday in December at 18:00 UTC within standard member 7-day booking window from $(date -u -d "@$NOW_EPOCH" +%Y-%m-%dT%H:%M:%SZ)" $LINENO
fi
TUE_DEC_DATE="$SLOT_DATE"

cv_prereq "Get baseline quote for the same slot" $LINENO
SLOT_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_1" \
  --arg date "$TUE_DEC_DATE" \
  --argjson startHour 18 \
  --argjson hours 2 \
  --argjson guests 1 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /quotes "$SLOT_PAYLOAD" 200
QUOTE_BODY="$CV_HTTP_BODY"

# When
cv_step When "Book outdoor court 1 on the Tuesday in December from 18:00 to 20:00 with one guest" $LINENO

cv_http POST /bookings "$SLOT_PAYLOAD"
BOOKING_STATUS="$CV_HTTP_STATUS"
BOOKING_BODY="$CV_HTTP_BODY"
CREATED_BOOKING_ID=$(jq -r '.id // empty' <<< "$BOOKING_BODY" 2>/dev/null || true)

# Then
cv_step Then "Verify booking priceBreakdown lists each hour with peak status, courtPrice 56, discount 0, guestFee 6, Floodlights 8, total 70, and matches the quote" $LINENO

if [ "$BOOKING_STATUS" != "201" ] || [ -z "$CREATED_BOOKING_ID" ]; then
  cv_fail "expected HTTP 201 and booking id from POST /bookings, got HTTP $BOOKING_STATUS: $BOOKING_BODY" $LINENO
fi

if ! jq -e --argjson quote "$QUOTE_BODY" '
  .status == "confirmed" and
  .price == 70 and
  .priceBreakdown == $quote and
  (.priceBreakdown.lines | length == 2) and
  .priceBreakdown.lines[0].hour == 18 and .priceBreakdown.lines[0].peak == true and .priceBreakdown.lines[0].rate == 28 and .priceBreakdown.lines[0].floodlight == 4 and
  .priceBreakdown.lines[1].hour == 19 and .priceBreakdown.lines[1].peak == true and .priceBreakdown.lines[1].rate == 28 and .priceBreakdown.lines[1].floodlight == 4 and
  .priceBreakdown.courtPrice == 56 and
  .priceBreakdown.discount == 0 and
  .priceBreakdown.guestFee.guests == 1 and .priceBreakdown.guestFee.perGuest == 6 and .priceBreakdown.guestFee.amount == 6 and
  .priceBreakdown.floodlights.label == "Floodlights" and .priceBreakdown.floodlights.hours == 2 and .priceBreakdown.floodlights.perHour == 4 and .priceBreakdown.floodlights.amount == 8 and
  .priceBreakdown.total == 70
' <<< "$BOOKING_BODY" >/dev/null; then
  cv_fail "expected booking priceBreakdown to match quote with courtPrice=56, discount=0, guestFee=6, Floodlights=8, total=70, got: $BOOKING_BODY" $LINENO
fi

cv_http GET "/bookings/${CREATED_BOOKING_ID}" 200
if ! jq -e '.status == "confirmed" and .price == 70' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "expected persisted booking status=confirmed and price=70, got: $CV_HTTP_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "Cancel the booking to release court 1" $LINENO
if [ -n "$CREATED_BOOKING_ID" ]; then
  cv_http POST "/bookings/${CREATED_BOOKING_ID}/cancel" || true
fi
echo "CODEVALID_TEST_ASSERTION_OK:api_25098108_20"
