#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

BASE_URL="${BASE_URL:-http://app:6713}"
RUN_ID="$(date +%s%N)-$$"

# Given
cv_step Given "Register a member and create an upcoming booking 3 days ahead with guest fees and floodlights" $LINENO

cv_prereq "Register standard member" $LINENO
MEMBER_PAYLOAD=$(jq -nc \
  --arg name "Cancel Full Member ${RUN_ID}" \
  --arg email "cancel-full-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MEMBER_PAYLOAD" 201
MEMBER_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_ID" ]; then
  cv_fail "expected member id in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

cv_prereq "Create outdoor booking 3 days ahead during floodlight hours with 2 guests" $LINENO
NOW_EPOCH=$(date -u +%s)
BOOKING_DATE=$(date -u -d "@$((NOW_EPOCH + 3 * 86400))" +%Y-%m-%d)
BOOKING_HOUR=18
BOOKING_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_1" \
  --arg date "$BOOKING_DATE" \
  --argjson startHour "$BOOKING_HOUR" \
  --argjson hours 2 \
  --argjson guests 2 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /bookings "$BOOKING_PAYLOAD" 201
BOOKING_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
BOOKING_PRICE=$(jq -r '.price // empty' <<< "$CV_HTTP_BODY")
GUEST_FEE_AMOUNT=$(jq -r '.priceBreakdown.guestFee.amount // 0' <<< "$CV_HTTP_BODY")
FLOODLIGHT_AMOUNT=$(jq -r '.priceBreakdown.floodlights.amount // 0' <<< "$CV_HTTP_BODY")
if [ -z "$BOOKING_ID" ] || [ -z "$BOOKING_PRICE" ]; then
  cv_fail "expected booking id and price in POST /bookings response, got: $CV_HTTP_BODY" $LINENO
fi
if ! jq -e '.priceBreakdown.guestFee.amount > 0 and .priceBreakdown.floodlights.amount > 0 and .price == .priceBreakdown.total' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "expected booking price to include positive guest fee and floodlight charge (got guestFee=$GUEST_FEE_AMOUNT, floodlights=$FLOODLIGHT_AMOUNT, body=$CV_HTTP_BODY)" $LINENO
fi

# When
cv_step When "Cancel the booking 3 days before its start time" $LINENO
cv_http POST "/bookings/${BOOKING_ID}/cancel"
CANCEL_STATUS="$CV_HTTP_STATUS"
CANCEL_BODY="$CV_HTTP_BODY"

# Then
cv_step Then "Verify booking is marked cancelled with full refund including all guest fees and full floodlight charge" $LINENO
if [ "$CANCEL_STATUS" != "200" ]; then
  cv_fail "expected HTTP 200 from cancel, got $CANCEL_STATUS: $CANCEL_BODY" $LINENO
fi
if ! jq -e --argjson price "$BOOKING_PRICE" '.status == "cancelled" and (.refund | type == "number") and .refund == $price' <<< "$CANCEL_BODY" >/dev/null; then
  cv_fail "expected cancelled status and full refund ($BOOKING_PRICE incl. guest fees $GUEST_FEE_AMOUNT and floodlights $FLOODLIGHT_AMOUNT), got: $CANCEL_BODY" $LINENO
fi

cv_http GET "/bookings/${BOOKING_ID}" 200
if ! jq -e --argjson price "$BOOKING_PRICE" '.status == "cancelled" and (.refund | type == "number") and .refund == $price and (.cancelledAt | type == "string")' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "expected persisted booking status=cancelled and full refund=$BOOKING_PRICE, got: $CV_HTTP_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "Booking is already cancelled; in-memory store has no delete endpoint" $LINENO
echo "CODEVALID_TEST_ASSERTION_OK:api_22007933_1"
