#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

BASE_URL="${BASE_URL:-http://app:6713}"
RUN_ID="$(date +%s%N)-$$"

find_latest_slot_at_or_before() {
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

find_earliest_slot_at_or_after() {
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

CREATED_BOOKING_IDS=()

# Given
cv_step Given "Register a premium member and compute valid and boundary booking slots" $LINENO

cv_prereq "Register premium member" $LINENO
MEMBER_PAYLOAD=$(jq -nc \
  --arg name "Premium Member ${RUN_ID}" \
  --arg email "premium-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "premium"}')
cv_http POST /members "$MEMBER_PAYLOAD" 201
MEMBER_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
MEMBER_TIER=$(jq -r '.tier // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_ID" ] || [ "$MEMBER_TIER" != "premium" ]; then
  cv_fail "expected premium member in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

NOW_EPOCH=$(date -u +%s)
NEAR_DATE=$(date -u -d "@$((NOW_EPOCH + 2 * 86400))" +%Y-%m-%d)

find_latest_slot_at_or_before "$((NOW_EPOCH + 14 * 86400 - 300))"
WITHIN_14_DATE="$SLOT_DATE"
WITHIN_14_HOUR="$SLOT_HOUR"
if [ "$SLOT_EPOCH" -le "$((NOW_EPOCH + 10 * 86400))" ] || [ "$SLOT_EPOCH" -gt "$((NOW_EPOCH + 14 * 86400))" ]; then
  cv_fail "computed within-14-day slot ${WITHIN_14_DATE}T${WITHIN_14_HOUR}:00Z is not in (10d, 14d]" $LINENO
fi

find_earliest_slot_at_or_after "$((NOW_EPOCH + 14 * 86400 + 3600))"
OVER_14_DATE="$SLOT_DATE"
OVER_14_HOUR="$SLOT_HOUR"
if [ "$SLOT_EPOCH" -le "$((NOW_EPOCH + 14 * 86400))" ]; then
  cv_fail "computed over-14-day slot ${OVER_14_DATE}T${OVER_14_HOUR}:00Z is not > 14 days ahead" $LINENO
fi

# When
cv_step When "Check court price, attempt booking beyond 14 days, create 4 upcoming bookings up to 14 days ahead, and attempt a 5th" $LINENO

QUOTE_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_4" \
  --arg date "$NEAR_DATE" \
  --argjson startHour 8 \
  --argjson hours 1 \
  --argjson guests 0 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /quotes "$QUOTE_PAYLOAD"
QUOTE_STATUS="$CV_HTTP_STATUS"
QUOTE_BODY="$CV_HTTP_BODY"

OVER_14_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_4" \
  --arg date "$OVER_14_DATE" \
  --argjson startHour "$OVER_14_HOUR" \
  --argjson hours 1 \
  --argjson guests 0 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /bookings "$OVER_14_PAYLOAD"
OVER_14_STATUS="$CV_HTTP_STATUS"
OVER_14_BODY="$CV_HTTP_BODY"
OVER_14_ID=$(jq -r '.id // empty' <<< "$OVER_14_BODY" 2>/dev/null || true)
if [ -n "$OVER_14_ID" ]; then
  CREATED_BOOKING_IDS+=("$OVER_14_ID")
fi

BK1_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_4" \
  --arg date "$WITHIN_14_DATE" \
  --argjson startHour "$WITHIN_14_HOUR" \
  --argjson hours 1 \
  --argjson guests 0 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /bookings "$BK1_PAYLOAD"
BK1_STATUS="$CV_HTTP_STATUS"
BK1_BODY="$CV_HTTP_BODY"
BK1_ID=$(jq -r '.id // empty' <<< "$BK1_BODY" 2>/dev/null || true)
if [ -n "$BK1_ID" ]; then
  CREATED_BOOKING_IDS+=("$BK1_ID")
fi

BK2_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_4" \
  --arg date "$NEAR_DATE" \
  --argjson startHour 8 \
  --argjson hours 1 \
  --argjson guests 0 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /bookings "$BK2_PAYLOAD"
BK2_STATUS="$CV_HTTP_STATUS"
BK2_BODY="$CV_HTTP_BODY"
BK2_ID=$(jq -r '.id // empty' <<< "$BK2_BODY" 2>/dev/null || true)
if [ -n "$BK2_ID" ]; then
  CREATED_BOOKING_IDS+=("$BK2_ID")
fi

BK3_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_4" \
  --arg date "$NEAR_DATE" \
  --argjson startHour 9 \
  --argjson hours 1 \
  --argjson guests 0 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /bookings "$BK3_PAYLOAD"
BK3_STATUS="$CV_HTTP_STATUS"
BK3_BODY="$CV_HTTP_BODY"
BK3_ID=$(jq -r '.id // empty' <<< "$BK3_BODY" 2>/dev/null || true)
if [ -n "$BK3_ID" ]; then
  CREATED_BOOKING_IDS+=("$BK3_ID")
fi

BK4_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_4" \
  --arg date "$NEAR_DATE" \
  --argjson startHour 10 \
  --argjson hours 1 \
  --argjson guests 0 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /bookings "$BK4_PAYLOAD"
BK4_STATUS="$CV_HTTP_STATUS"
BK4_BODY="$CV_HTTP_BODY"
BK4_ID=$(jq -r '.id // empty' <<< "$BK4_BODY" 2>/dev/null || true)
if [ -n "$BK4_ID" ]; then
  CREATED_BOOKING_IDS+=("$BK4_ID")
fi

BK5_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_4" \
  --arg date "$NEAR_DATE" \
  --argjson startHour 11 \
  --argjson hours 1 \
  --argjson guests 0 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /bookings "$BK5_PAYLOAD"
BK5_STATUS="$CV_HTTP_STATUS"
BK5_BODY="$CV_HTTP_BODY"
BK5_ID=$(jq -r '.id // empty' <<< "$BK5_BODY" 2>/dev/null || true)
if [ -n "$BK5_ID" ]; then
  CREATED_BOOKING_IDS+=("$BK5_ID")
fi

# Then
cv_step Then "Verify 20% premium discount, 14-day window enforcement, and 4 upcoming booking limit" $LINENO

if [ "$QUOTE_STATUS" != "200" ]; then
  cv_fail "expected HTTP 200 from POST /quotes, got $QUOTE_STATUS: $QUOTE_BODY" $LINENO
fi
if ! jq -e '
  (.courtPrice | type == "number") and .courtPrice > 0 and
  .discount == (((.courtPrice * 0.2) * 100 | round) / 100) and
  .total == (((.courtPrice - .discount + .guestFee.amount + .floodlights.amount) * 100 | round) / 100)
' <<< "$QUOTE_BODY" >/dev/null; then
  cv_fail "expected 20% off courtPrice in premium quote, got: $QUOTE_BODY" $LINENO
fi

if [ "$OVER_14_STATUS" -lt 400 ] || [ "$OVER_14_STATUS" -ge 500 ]; then
  cv_fail "expected 4xx refusal for premium booking > 14 days ahead (${OVER_14_DATE}T${OVER_14_HOUR}:00Z), got HTTP $OVER_14_STATUS: $OVER_14_BODY" $LINENO
fi

for idx in 1 2 3 4; do
  eval "st=\$BK${idx}_STATUS"
  eval "bd=\$BK${idx}_BODY"
  if [ "$st" != "201" ]; then
    cv_fail "expected HTTP 201 for premium booking #$idx, got $st: $bd" $LINENO
  fi
  if ! jq -e '
    (.priceBreakdown.courtPrice | type == "number") and .priceBreakdown.courtPrice > 0 and
    .priceBreakdown.discount == (((.priceBreakdown.courtPrice * 0.2) * 100 | round) / 100) and
    .price == .priceBreakdown.total and
    .priceBreakdown.total == (((.priceBreakdown.courtPrice - .priceBreakdown.discount + .priceBreakdown.guestFee.amount + .priceBreakdown.floodlights.amount) * 100 | round) / 100)
  ' <<< "$bd" >/dev/null; then
    cv_fail "expected 20% off courtPrice on premium booking #$idx, got: $bd" $LINENO
  fi
done

if [ "$BK5_STATUS" -lt 400 ] || [ "$BK5_STATUS" -ge 500 ]; then
  cv_fail "expected 4xx refusal for 5th upcoming booking by premium member, got HTTP $BK5_STATUS: $BK5_BODY" $LINENO
fi

cv_http GET "/members/${MEMBER_ID}/bookings" 200
if ! jq -e '([.[] | select(.status == "confirmed")] | length) == 4' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "expected exactly 4 confirmed bookings for premium member, got: $CV_HTTP_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "Cancel all bookings created during the test to release court slots" $LINENO
for bid in "${CREATED_BOOKING_IDS[@]}"; do
  cv_http POST "/bookings/${bid}/cancel" || true
done
echo "CODEVALID_TEST_ASSERTION_OK:api_24961353_7"
