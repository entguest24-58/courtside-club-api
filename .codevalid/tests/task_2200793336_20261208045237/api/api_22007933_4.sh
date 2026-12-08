#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

BASE_URL="${BASE_URL:-http://app:6713}"
RUN_ID="$(date +%s%N)-$$"

find_latest_slot_before() {
  local max_epoch="$1"
  local ts h
  ts=$(( (max_epoch / 3600) * 3600 ))
  while true; do
    h=$((10#$(date -u -d "@$ts" +%H)))
    if [ "$h" -ge 7 ] && [ "$h" -le 21 ]; then
      break
    fi
    ts=$((ts - 3600))
  done
  SLOT_DATE=$(date -u -d "@$ts" +%Y-%m-%d)
  SLOT_HOUR="$h"
  SLOT_EPOCH="$ts"
}

# Given
cv_step Given "Register a member and create a booking just under 24 hours before start with guest fees" $LINENO

cv_prereq "Register standard member" $LINENO
MEMBER_PAYLOAD=$(jq -nc \
  --arg name "Cancel Under 24h Member ${RUN_ID}" \
  --arg email "cancel-under24h-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MEMBER_PAYLOAD" 201
MEMBER_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_ID" ]; then
  cv_fail "expected member id in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

cv_prereq "Create booking at latest valid opening hour strictly less than 24 hours ahead with 2 guests" $LINENO
NOW_EPOCH=$(date -u +%s)
find_latest_slot_before "$((NOW_EPOCH + 24 * 3600 - 60))"
NOTICE_SECS=$((SLOT_EPOCH - NOW_EPOCH))
if [ "$NOTICE_SECS" -le 0 ] || [ "$NOTICE_SECS" -ge $((24 * 3600)) ]; then
  cv_fail "expected slot strictly in (0, 24h), got ${NOTICE_SECS}s (${SLOT_DATE}T${SLOT_HOUR}:00Z)" $LINENO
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
EXPECTED_REFUND=$(jq -n --argjson p "$BOOKING_PRICE" '(($p * 0.5) * 100 | round) / 100')

# When
cv_step When "Cancel the booking just under 24 hours before its start time" $LINENO
cv_http POST "/bookings/${BOOKING_ID}/cancel"
CANCEL_STATUS="$CV_HTTP_STATUS"
CANCEL_BODY="$CV_HTTP_BODY"

# Then
cv_step Then "Verify booking is marked cancelled with half the booking price refunded including half the guest fees" $LINENO
if [ "$CANCEL_STATUS" != "200" ]; then
  cv_fail "expected HTTP 200 from cancel, got $CANCEL_STATUS: $CANCEL_BODY" $LINENO
fi
if ! jq -e --argjson refund "$EXPECTED_REFUND" '.status == "cancelled" and (.refund | type == "number") and .refund == $refund' <<< "$CANCEL_BODY" >/dev/null; then
  cv_fail "expected status=cancelled and half refund ($EXPECTED_REFUND of $BOOKING_PRICE incl. guest fees $GUEST_FEE_AMOUNT), got: $CANCEL_BODY" $LINENO
fi

cv_http GET "/bookings/${BOOKING_ID}" 200
if ! jq -e --argjson refund "$EXPECTED_REFUND" '.status == "cancelled" and (.refund | type == "number") and .refund == $refund and (.cancelledAt | type == "string")' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "expected persisted booking status=cancelled and refund=$EXPECTED_REFUND, got: $CV_HTTP_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "Booking is already cancelled; in-memory store has no delete endpoint" $LINENO
echo "CODEVALID_TEST_ASSERTION_OK:api_22007933_4"
