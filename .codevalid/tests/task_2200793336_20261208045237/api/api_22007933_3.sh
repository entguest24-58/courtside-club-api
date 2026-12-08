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
cv_step Given "Register a member and create a booking at the 24-hour full-refund boundary with guest fees" $LINENO

cv_prereq "Register standard member" $LINENO
MEMBER_PAYLOAD=$(jq -nc \
  --arg name "Cancel Boundary 24h Member ${RUN_ID}" \
  --arg email "cancel-24h-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MEMBER_PAYLOAD" 201
MEMBER_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_ID" ]; then
  cv_fail "expected member id in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

cv_prereq "Create booking at earliest valid opening hour at least 24 hours ahead (and under 48 hours) with 2 guests" $LINENO
NOW_EPOCH=$(date -u +%s)
find_earliest_slot_from "$((NOW_EPOCH + 24 * 3600 + 60))"
NOTICE_SECS=$((SLOT_EPOCH - NOW_EPOCH))
if [ "$NOTICE_SECS" -lt $((24 * 3600)) ] || [ "$NOTICE_SECS" -ge $((48 * 3600)) ]; then
  cv_fail "expected slot notice at least 24h and under 48h, got ${NOTICE_SECS}s (${SLOT_DATE}T${SLOT_HOUR}:00Z)" $LINENO
fi

BOOKING_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_2" \
  --arg date "$SLOT_DATE" \
  --argjson startHour "$SLOT_HOUR" \
  --argjson hours 1 \
  --argjson guests 2 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /bookings "$BOOKING_PAYLOAD" 201
BOOKING_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
BOOKING_PRICE=$(jq -r '.price // empty' <<< "$CV_HTTP_BODY")
GUEST_FEE_AMOUNT=$(jq -r '.priceBreakdown.guestFee.amount // 0' <<< "$CV_HTTP_BODY")
if [ -z "$BOOKING_ID" ] || [ -z "$BOOKING_PRICE" ]; then
  cv_fail "expected booking id and price in POST /bookings response, got: $CV_HTTP_BODY" $LINENO
fi
if ! jq -e '.priceBreakdown.guestFee.amount > 0 and .price == .priceBreakdown.total' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "expected booking price to include positive guest fee (got guestFee=$GUEST_FEE_AMOUNT, body=$CV_HTTP_BODY)" $LINENO
fi

# When
cv_step When "Cancel the booking at least 24 hours before its start time" $LINENO
cv_http POST "/bookings/${BOOKING_ID}/cancel"
CANCEL_STATUS="$CV_HTTP_STATUS"
CANCEL_BODY="$CV_HTTP_BODY"

# Then
cv_step Then "Verify booking is marked cancelled with a full refund including all guest fees" $LINENO
if [ "$CANCEL_STATUS" != "200" ]; then
  cv_fail "expected HTTP 200 from cancel, got $CANCEL_STATUS: $CANCEL_BODY" $LINENO
fi
ACTUAL_REFUND=$(jq -r '.refund // "null"' <<< "$CANCEL_BODY")
if ! jq -e --argjson price "$BOOKING_PRICE" '.status == "cancelled" and (.refund | type == "number") and .refund == $price' <<< "$CANCEL_BODY" >/dev/null; then
  cv_fail "expected full refund ($BOOKING_PRICE including guest fees $GUEST_FEE_AMOUNT) when cancelling at least 24h before start (notice=${NOTICE_SECS}s), got refund=$ACTUAL_REFUND: $CANCEL_BODY" $LINENO
fi

cv_http GET "/bookings/${BOOKING_ID}" 200
if ! jq -e --argjson price "$BOOKING_PRICE" '.status == "cancelled" and (.refund | type == "number") and .refund == $price and (.cancelledAt | type == "string")' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "expected persisted booking status=cancelled and full refund=$BOOKING_PRICE, got: $CV_HTTP_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "Booking is already cancelled; in-memory store has no delete endpoint" $LINENO
echo "CODEVALID_TEST_ASSERTION_OK:api_22007933_3"
