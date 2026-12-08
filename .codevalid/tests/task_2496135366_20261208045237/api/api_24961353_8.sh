#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

BASE_URL="${BASE_URL:-http://app:6713}"
RUN_ID="$(date +%s%N)-$$"
JAN_2027_EPOCH=1798761600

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
cv_step Given "Register a standard member and compute window boundary slots for the current date" $LINENO

cv_prereq "Register standard member" $LINENO
MEMBER_PAYLOAD=$(jq -nc \
  --arg name "Standard Member ${RUN_ID}" \
  --arg email "standard-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MEMBER_PAYLOAD" 201
MEMBER_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
MEMBER_TIER=$(jq -r '.tier // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_ID" ] || [ "$MEMBER_TIER" != "standard" ]; then
  cv_fail "expected standard member in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

NOW_EPOCH=$(date -u +%s)
if [ "$NOW_EPOCH" -lt "$JAN_2027_EPOCH" ]; then
  EXPECTED_WINDOW_DAYS=7
  MIN_BOUNDARY_DAYS=5
else
  EXPECTED_WINDOW_DAYS=10
  MIN_BOUNDARY_DAYS=7
fi

NEAR_DATE=$(date -u -d "@$((NOW_EPOCH + 2 * 86400))" +%Y-%m-%d)

find_latest_slot_at_or_before "$((NOW_EPOCH + EXPECTED_WINDOW_DAYS * 86400 - 300))"
WITHIN_WIN_DATE="$SLOT_DATE"
WITHIN_WIN_HOUR="$SLOT_HOUR"
if [ "$SLOT_EPOCH" -le "$((NOW_EPOCH + MIN_BOUNDARY_DAYS * 86400))" ] || [ "$SLOT_EPOCH" -gt "$((NOW_EPOCH + EXPECTED_WINDOW_DAYS * 86400))" ]; then
  cv_fail "computed within-window slot ${WITHIN_WIN_DATE}T${WITHIN_WIN_HOUR}:00Z is not in (${MIN_BOUNDARY_DAYS}d, ${EXPECTED_WINDOW_DAYS}d]" $LINENO
fi

find_earliest_slot_at_or_after "$((NOW_EPOCH + EXPECTED_WINDOW_DAYS * 86400 + 3600))"
OVER_WIN_DATE="$SLOT_DATE"
OVER_WIN_HOUR="$SLOT_HOUR"
if [ "$SLOT_EPOCH" -le "$((NOW_EPOCH + EXPECTED_WINDOW_DAYS * 86400))" ]; then
  cv_fail "computed over-window slot ${OVER_WIN_DATE}T${OVER_WIN_HOUR}:00Z is not > ${EXPECTED_WINDOW_DAYS} days ahead" $LINENO
fi

# When
cv_step When "Check court price, attempt booking beyond standard window, create 2 upcoming bookings, and attempt a 3rd" $LINENO

QUOTE_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_3" \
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
  --arg courtId "court_3" \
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
  --arg courtId "court_3" \
  --arg date "$WITHIN_WIN_DATE" \
  --argjson startHour "$WITHIN_WIN_HOUR" \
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
  --arg courtId "court_3" \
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
  --arg courtId "court_3" \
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

# Then
cv_step Then "Verify full court price, booking window limit (${EXPECTED_WINDOW_DAYS}d), and 2 upcoming booking limit" $LINENO

if [ "$QUOTE_STATUS" != "200" ]; then
  cv_fail "expected HTTP 200 from POST /quotes, got $QUOTE_STATUS: $QUOTE_BODY" $LINENO
fi
if ! jq -e '
  (.courtPrice | type == "number") and .courtPrice > 0 and
  .discount == 0 and
  .total == (((.courtPrice + .guestFee.amount + .floodlights.amount) * 100 | round) / 100)
' <<< "$QUOTE_BODY" >/dev/null; then
  cv_fail "expected full court price (discount=0) in standard quote, got: $QUOTE_BODY" $LINENO
fi

if [ "$OVER_WIN_STATUS" -lt 400 ] || [ "$OVER_WIN_STATUS" -ge 500 ]; then
  cv_fail "expected 4xx refusal for standard booking > ${EXPECTED_WINDOW_DAYS} days ahead (${OVER_WIN_DATE}T${OVER_WIN_HOUR}:00Z), got HTTP $OVER_WIN_STATUS: $OVER_WIN_BODY" $LINENO
fi

for idx in 1 2; do
  eval "st=\$BK${idx}_STATUS"
  eval "bd=\$BK${idx}_BODY"
  if [ "$st" != "201" ]; then
    cv_fail "expected HTTP 201 for standard booking #$idx, got $st: $bd" $LINENO
  fi
  if ! jq -e '
    (.priceBreakdown.courtPrice | type == "number") and .priceBreakdown.courtPrice > 0 and
    .priceBreakdown.discount == 0 and
    .price == .priceBreakdown.total and
    .priceBreakdown.total == (((.priceBreakdown.courtPrice + .priceBreakdown.guestFee.amount + .priceBreakdown.floodlights.amount) * 100 | round) / 100)
  ' <<< "$bd" >/dev/null; then
    cv_fail "expected full court price (discount=0) on standard booking #$idx, got: $bd" $LINENO
  fi
done

if [ "$BK3_STATUS" -lt 400 ] || [ "$BK3_STATUS" -ge 500 ]; then
  cv_fail "expected 4xx refusal for 3rd upcoming booking by standard member, got HTTP $BK3_STATUS: $BK3_BODY" $LINENO
fi

cv_http GET "/members/${MEMBER_ID}/bookings" 200
if ! jq -e '([.[] | select(.status == "confirmed")] | length) == 2' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "expected exactly 2 confirmed bookings for standard member, got: $CV_HTTP_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "Cancel all bookings created during the test to release court slots" $LINENO
for bid in "${CREATED_BOOKING_IDS[@]}"; do
  cv_http POST "/bookings/${bid}/cancel" || true
done
echo "CODEVALID_TEST_ASSERTION_OK:api_24961353_8"
