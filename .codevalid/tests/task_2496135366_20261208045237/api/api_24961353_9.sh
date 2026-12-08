#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

BASE_URL="${BASE_URL:-http://app:6713}"
RUN_ID="$(date +%s%N)-$$"
JAN_2027_EPOCH=1798761600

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
cv_step Given "Compute standard booking window and test slots for a registrant attempting to override limits and discount" $LINENO

cv_prereq "Verify court catalog is reachable" $LINENO
cv_http GET /courts 200

NOW_EPOCH=$(date -u +%s)
if [ "$NOW_EPOCH" -lt "$JAN_2027_EPOCH" ]; then
  EXPECTED_WINDOW_DAYS=7
else
  EXPECTED_WINDOW_DAYS=10
fi

NEAR_DATE=$(date -u -d "@$((NOW_EPOCH + 2 * 86400))" +%Y-%m-%d)
find_earliest_slot_at_or_after "$((NOW_EPOCH + EXPECTED_WINDOW_DAYS * 86400 + 3600))"
OVER_WIN_DATE="$SLOT_DATE"
OVER_WIN_HOUR="$SLOT_HOUR"

# When
cv_step When "Register a standard member while submitting client-supplied discount, booking window, and upcoming booking limits, then test pricing and limits" $LINENO

TAMPER_MEMBER_PAYLOAD=$(jq -nc \
  --arg name "Tamper Limits Member ${RUN_ID}" \
  --arg email "tamper-limits-${RUN_ID}@example.com" \
  '{
    name: $name,
    email: $email,
    tier: "standard",
    discount: 0.5,
    discountRate: 0.5,
    bookingWindowDays: 30,
    bookingWindow: 30,
    maxUpcomingBookings: 10,
    maxBookings: 10,
    upcomingBookingsLimit: 10
  }')
cv_http POST /members "$TAMPER_MEMBER_PAYLOAD"
REG_STATUS="$CV_HTTP_STATUS"
REG_BODY="$CV_HTTP_BODY"
MEMBER_ID=$(jq -r '.id // empty' <<< "$REG_BODY" 2>/dev/null || true)

if [ -n "$MEMBER_ID" ]; then
  QUOTE_PAYLOAD=$(jq -nc \
    --arg memberId "$MEMBER_ID" \
    --arg courtId "court_2" \
    --arg date "$NEAR_DATE" \
    --argjson startHour 8 \
    --argjson hours 1 \
    --argjson guests 0 \
    '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
  cv_http POST /quotes "$QUOTE_PAYLOAD"
  QUOTE_STATUS="$CV_HTTP_STATUS"
  QUOTE_BODY="$CV_HTTP_BODY"

  OVER_WIN_PAYLOAD=$(jq -nc \
    --arg memberId "$MEMBER_ID" \
    --arg courtId "court_2" \
    --arg date "$OVER_WIN_DATE" \
    --argjson startHour "$OVER_WIN_HOUR" \
    --argjson hours 1 \
    --argjson guests 0 \
    '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
  cv_http POST /bookings "$OVER_WIN_PAYLOAD"
  OVER_WIN_STATUS="$CV_HTTP_STATUS"
  OVER_WIN_BODY="$CV_HTTP_BODY"
  OVER_WIN_ID=$(jq -r '.id // empty' <<< "$OVER_WIN_BODY" 2>/dev/null || true)
  if [ -n "$OVER_WIN_ID" ]; then
    CREATED_BOOKING_IDS+=("$OVER_WIN_ID")
  fi

  BK1_PAYLOAD=$(jq -nc \
    --arg memberId "$MEMBER_ID" \
    --arg courtId "court_2" \
    --arg date "$NEAR_DATE" \
    --argjson startHour 8 \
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
    --arg courtId "court_2" \
    --arg date "$NEAR_DATE" \
    --argjson startHour 9 \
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
    --arg courtId "court_2" \
    --arg date "$NEAR_DATE" \
    --argjson startHour 10 \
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
fi

# Then
cv_step Then "Verify supplied discount and booking limit fields were ignored and standard pricing and limits apply" $LINENO

if [ "$REG_STATUS" != "201" ] || [ -z "$MEMBER_ID" ]; then
  cv_fail "expected HTTP 201 and member id from standard registration ignoring extra fields, got HTTP $REG_STATUS: $REG_BODY" $LINENO
fi

cv_http GET "/members/${MEMBER_ID}" 200
if ! jq -e '
  .tier == "standard" and
  (has("discount") | not) and
  (has("discountRate") | not) and
  (has("bookingWindowDays") | not) and
  (has("bookingWindow") | not) and
  (has("maxUpcomingBookings") | not) and
  (has("maxBookings") | not) and
  (has("upcomingBookingsLimit") | not)
' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "Security finding (BOPLA): registrant-supplied discount or limit properties were persisted on member: $CV_HTTP_BODY" $LINENO
fi

if [ "$QUOTE_STATUS" != "200" ]; then
  cv_fail "expected HTTP 200 from POST /quotes, got $QUOTE_STATUS: $QUOTE_BODY" $LINENO
fi
if ! jq -e '
  (.courtPrice | type == "number") and .courtPrice > 0 and
  .discount == 0 and
  .total == (((.courtPrice + .guestFee.amount + .floodlights.amount) * 100 | round) / 100)
' <<< "$QUOTE_BODY" >/dev/null; then
  cv_fail "Security finding (BOPLA): registrant-supplied discount affected standard member quote: $QUOTE_BODY" $LINENO
fi

if [ "$OVER_WIN_STATUS" -ge 200 ] && [ "$OVER_WIN_STATUS" -lt 300 ]; then
  cv_fail "Security finding (BOPLA): registrant-supplied booking window allowed booking beyond ${EXPECTED_WINDOW_DAYS} days (${OVER_WIN_DATE}T${OVER_WIN_HOUR}:00Z), got HTTP $OVER_WIN_STATUS: $OVER_WIN_BODY" $LINENO
fi

for idx in 1 2; do
  eval "st=\$BK${idx}_STATUS"
  eval "bd=\$BK${idx}_BODY"
  if [ "$st" != "201" ]; then
    cv_fail "expected HTTP 201 for valid standard booking #$idx, got $st: $bd" $LINENO
  fi
  if ! jq -e '
    .priceBreakdown.discount == 0 and
    .price == .priceBreakdown.total and
    .priceBreakdown.total == (((.priceBreakdown.courtPrice + .priceBreakdown.guestFee.amount + .priceBreakdown.floodlights.amount) * 100 | round) / 100)
  ' <<< "$bd" >/dev/null; then
    cv_fail "Security finding (BOPLA): registrant-supplied discount affected standard booking #$idx: $bd" $LINENO
  fi
done

if [ "$BK3_STATUS" -ge 200 ] && [ "$BK3_STATUS" -lt 300 ]; then
  cv_fail "Security finding (BOPLA): registrant-supplied upcoming booking limit allowed a 3rd upcoming booking for standard member, got HTTP $BK3_STATUS: $BK3_BODY" $LINENO
fi

cv_http GET "/members/${MEMBER_ID}/bookings" 200
if ! jq -e '([.[] | select(.status == "confirmed")] | length) == 2' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "Security finding (BOPLA): expected exactly 2 confirmed bookings for standard member, got: $CV_HTTP_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "Cancel all bookings created during the test to release court slots" $LINENO
for bid in "${CREATED_BOOKING_IDS[@]}"; do
  cv_http POST "/bookings/${bid}/cancel" || true
done
echo "CODEVALID_TEST_ASSERTION_OK:api_24961353_9"
