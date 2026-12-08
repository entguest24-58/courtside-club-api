#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

BASE_URL="${BASE_URL:-http://app:6713}"
RUN_ID="$(date +%s%N)-$$"

floodlight_start_hour_for_month() {
  local m="$1"
  case "$m" in
    12|1) echo 16 ;;
    11|2) echo 17 ;;
    *) echo 99 ;;
  esac
}

find_floodlight_slot_in_window() {
  local min_epoch="$1"
  local max_epoch="$2"
  local target_epoch="$3"
  local ts h m fl_start diff best_diff best_ts best_h
  ts=$(( ((min_epoch + 3599) / 3600) * 3600 ))
  best_ts=""
  best_diff=999999999
  while [ "$ts" -le "$max_epoch" ]; do
    h=$((10#$(date -u -d "@$ts" +%H)))
    m=$((10#$(date -u -d "@$ts" +%m)))
    fl_start=$(floodlight_start_hour_for_month "$m")
    if [ "$h" -ge "$fl_start" ] && [ "$h" -le 21 ]; then
      diff=$((ts - target_epoch))
      if [ "$diff" -lt 0 ]; then diff=$((-diff)); fi
      if [ "$diff" -lt "$best_diff" ]; then
        best_diff="$diff"
        best_ts="$ts"
        best_h="$h"
      fi
    fi
    ts=$((ts + 3600))
  done
  if [ -z "$best_ts" ]; then
    return 1
  fi
  SLOT_DATE=$(date -u -d "@$best_ts" +%Y-%m-%d)
  SLOT_HOUR="$best_h"
  SLOT_EPOCH="$best_ts"
}

# Given
cv_step Given "Register a member and create an upcoming booking between 24 and 48 hours ahead with guest fees and floodlights" $LINENO

cv_prereq "Register standard member" $LINENO
MEMBER_PAYLOAD=$(jq -nc \
  --arg name "Cancel Gap Member ${RUN_ID}" \
  --arg email "cancel-gap-30h-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MEMBER_PAYLOAD" 201
MEMBER_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_ID" ]; then
  cv_fail "expected member id in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

cv_prereq "Create outdoor booking strictly between 24h and 48h ahead during floodlight hours with 2 guests" $LINENO
NOW_EPOCH=$(date -u +%s)
if ! find_floodlight_slot_in_window "$((NOW_EPOCH + 25 * 3600))" "$((NOW_EPOCH + 47 * 3600))" "$((NOW_EPOCH + 30 * 3600))"; then
  cv_fail "could not find a floodlight slot strictly within (24h, 48h) from $(date -u -d "@$NOW_EPOCH" +%Y-%m-%dT%H:%M:%SZ)" $LINENO
fi
NOTICE_SECS=$((SLOT_EPOCH - NOW_EPOCH))
if [ "$NOTICE_SECS" -lt $((24 * 3600)) ] || [ "$NOTICE_SECS" -ge $((48 * 3600)) ]; then
  cv_fail "computed slot ${SLOT_DATE}T${SLOT_HOUR}:00Z is not strictly in [24h, 48h) (notice=${NOTICE_SECS}s)" $LINENO
fi

BOOKING_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_3" \
  --arg date "$SLOT_DATE" \
  --argjson startHour "$SLOT_HOUR" \
  --argjson hours 1 \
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
cv_step When "Cancel the booking between 24 and 48 hours before its start time" $LINENO
cv_http POST "/bookings/${BOOKING_ID}/cancel"
CANCEL_STATUS="$CV_HTTP_STATUS"
CANCEL_BODY="$CV_HTTP_BODY"

# Then
cv_step Then "Verify booking is marked cancelled with full refund including all guest fees and full floodlight charge" $LINENO
if [ "$CANCEL_STATUS" != "200" ]; then
  cv_fail "expected HTTP 200 from cancel, got $CANCEL_STATUS: $CANCEL_BODY" $LINENO
fi
ACTUAL_REFUND=$(jq -r '.refund // "null"' <<< "$CANCEL_BODY")
if ! jq -e --argjson price "$BOOKING_PRICE" '.status == "cancelled" and (.refund | type == "number") and .refund == $price' <<< "$CANCEL_BODY" >/dev/null; then
  cv_fail "expected full refund ($BOOKING_PRICE incl. guest fees $GUEST_FEE_AMOUNT and floodlights $FLOODLIGHT_AMOUNT) when cancelling between 24h and 48h ahead (notice=${NOTICE_SECS}s), got refund=$ACTUAL_REFUND: $CANCEL_BODY" $LINENO
fi

cv_http GET "/bookings/${BOOKING_ID}" 200
if ! jq -e --argjson price "$BOOKING_PRICE" '.status == "cancelled" and (.refund | type == "number") and .refund == $price and (.cancelledAt | type == "string")' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "expected persisted booking status=cancelled and full refund=$BOOKING_PRICE, got: $CV_HTTP_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "Booking is already cancelled; in-memory store has no delete endpoint" $LINENO
echo "CODEVALID_TEST_ASSERTION_OK:api_22007933_10"
