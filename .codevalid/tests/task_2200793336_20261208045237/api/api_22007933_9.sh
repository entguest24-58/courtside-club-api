#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

BASE_URL="${BASE_URL:-http://app:6713}"
RUN_ID="$(date +%s%N)-$$"

find_earliest_slot_from() {
  local min_epoch="$1"
  local ts h
  ts=$(( ((min_epoch + 3599) / 3600) * 3600 ))
  while true; do
    h=$((10#$(date -u -d "@$ts" +%H)))
    if [ "$h" -ge 7 ] && [ "$h" -le 21 ]; then
      break
    fi
    ts=$((ts + 3600))
  done
  SLOT_DATE=$(date -u -d "@$ts" +%Y-%m-%d)
  SLOT_HOUR="$h"
  SLOT_EPOCH="$ts"
}

# Given
cv_step Given "Register a member and create an upcoming booking less than 24 hours ahead" $LINENO

cv_prereq "Register standard member" $LINENO
MEMBER_PAYLOAD=$(jq -nc \
  --arg name "Refund Tamper Member ${RUN_ID}" \
  --arg email "refund-tamper-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MEMBER_PAYLOAD" 201
MEMBER_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_ID" ]; then
  cv_fail "expected member id in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

cv_prereq "Create upcoming booking less than 24 hours ahead with 2 guests" $LINENO
NOW_EPOCH=$(date -u +%s)
find_earliest_slot_from "$((NOW_EPOCH + 5 * 3600))"
if [ "$SLOT_EPOCH" -ge "$((NOW_EPOCH + 24 * 3600))" ]; then
  cv_fail "computed slot ${SLOT_DATE}T${SLOT_HOUR}:00Z is not less than 24 hours ahead" $LINENO
fi

BOOKING_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_4" \
  --arg date "$SLOT_DATE" \
  --argjson startHour "$SLOT_HOUR" \
  --argjson hours 1 \
  --argjson guests 2 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /bookings "$BOOKING_PAYLOAD" 201
BOOKING_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
BOOKING_PRICE=$(jq -r '.price // empty' <<< "$CV_HTTP_BODY")
if [ -z "$BOOKING_ID" ] || [ -z "$BOOKING_PRICE" ]; then
  cv_fail "expected booking id and price in POST /bookings response, got: $CV_HTTP_BODY" $LINENO
fi
EXPECTED_HALF_REFUND=$(jq -n --argjson p "$BOOKING_PRICE" '(($p * 0.5) * 100 | round) / 100')

# When
cv_step When "Cancel the late booking while supplying a client-chosen refund equal to the full booking price" $LINENO
TAMPER_PAYLOAD=$(jq -nc --argjson refund "$BOOKING_PRICE" '{refund: $refund}')
cv_http POST "/bookings/${BOOKING_ID}/cancel" "$TAMPER_PAYLOAD"
CANCEL_STATUS="$CV_HTTP_STATUS"
CANCEL_BODY="$CV_HTTP_BODY"

# Then
cv_step Then "Verify supplied refund is ignored and booking is cancelled with half the booking price refunded" $LINENO
if [ "$CANCEL_STATUS" != "200" ]; then
  cv_fail "expected HTTP 200 from cancel with ignored refund field, got $CANCEL_STATUS: $CANCEL_BODY" $LINENO
fi
ACTUAL_REFUND=$(jq -r '.refund // "null"' <<< "$CANCEL_BODY")
if ! jq -e --argjson expected "$EXPECTED_HALF_REFUND" '.status == "cancelled" and (.refund | type == "number") and .refund == $expected' <<< "$CANCEL_BODY" >/dev/null; then
  cv_fail "Security finding (BOPLA): expected server-computed half refund ($EXPECTED_HALF_REFUND) ignoring client refund ($BOOKING_PRICE), got refund=$ACTUAL_REFUND: $CANCEL_BODY" $LINENO
fi

cv_http GET "/bookings/${BOOKING_ID}" 200
if ! jq -e --argjson expected "$EXPECTED_HALF_REFUND" '.status == "cancelled" and (.refund | type == "number") and .refund == $expected' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "expected persisted booking status=cancelled and refund=$EXPECTED_HALF_REFUND, got: $CV_HTTP_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "Booking is already cancelled; in-memory store has no delete endpoint" $LINENO
echo "CODEVALID_TEST_ASSERTION_OK:api_22007933_9"
