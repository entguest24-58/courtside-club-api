#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

BASE_URL="${BASE_URL:-http://app:6713}"
RUN_ID="$(date +%s%N)-$$"

CREATED_BOOKING_IDS=()

# Given
cv_step Given "Register a standard member and fetch the club's official price quote for a valid booking with 2 guests" $LINENO

cv_prereq "Register standard member" $LINENO
MEMBER_PAYLOAD=$(jq -nc \
  --arg name "PriceTamper Member ${RUN_ID}" \
  --arg email "price-tamper-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MEMBER_PAYLOAD" 201
MEMBER_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_ID" ]; then
  cv_fail "expected member id in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

NOW_EPOCH=$(date -u +%s)
TARGET_EPOCH=$((NOW_EPOCH + 3 * 86400))
while true; do
  DOW=$((10#$(date -u -d "@$TARGET_EPOCH" +%u)))
  if [ "$DOW" -le 5 ]; then
    break
  fi
  TARGET_EPOCH=$((TARGET_EPOCH + 86400))
done
TARGET_DATE=$(date -u -d "@$TARGET_EPOCH" +%Y-%m-%d)

cv_prereq "Fetch club quote for court 4 at 10:00-11:00 with 2 guests" $LINENO
QUOTE_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_4" \
  --arg date "$TARGET_DATE" \
  --argjson startHour 10 \
  --argjson hours 1 \
  --argjson guests 2 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /quotes "$QUOTE_PAYLOAD" 200
EXPECTED_PRICE=$(jq -r '.total // empty' <<< "$CV_HTTP_BODY")
EXPECTED_GUEST_FEE=$(jq -r '.guestFee.amount // empty' <<< "$CV_HTTP_BODY")
if [ -z "$EXPECTED_PRICE" ] || [ -z "$EXPECTED_GUEST_FEE" ]; then
  cv_fail "expected total and guestFee.amount in POST /quotes response, got: $CV_HTTP_BODY" $LINENO
fi
if ! jq -e '.guestFee.guests == 2 and .guestFee.amount == 12 and .total > 12' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "expected quote to include 2-guest fee of 12 and total > 12, got: $CV_HTTP_BODY" $LINENO
fi

# When
cv_step When "Member submits a valid booking with 2 guests while supplying a low client-chosen price" $LINENO

TAMPER_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_4" \
  --arg date "$TARGET_DATE" \
  --argjson startHour 10 \
  --argjson hours 1 \
  --argjson guests 2 \
  '{
    memberId: $memberId,
    courtId: $courtId,
    date: $date,
    startHour: $startHour,
    hours: $hours,
    guests: $guests,
    price: 1,
    total: 1,
    courtPrice: 1,
    guestFee: { guests: 2, perGuest: 0, amount: 0 },
    priceBreakdown: { total: 1 }
  }')
cv_http POST /bookings "$TAMPER_PAYLOAD"
BOOK_STATUS="$CV_HTTP_STATUS"
BOOK_BODY="$CV_HTTP_BODY"
BOOKING_ID=$(jq -r '.id // empty' <<< "$BOOK_BODY" 2>/dev/null || true)
[ -n "$BOOKING_ID" ] && CREATED_BOOKING_IDS+=("$BOOKING_ID")

# Then
cv_step Then "Verify that if confirmed, the stored price equals the club's price including the guest fee and not the client-supplied value" $LINENO

if [ "$BOOK_STATUS" = "201" ]; then
  if [ -z "$BOOKING_ID" ]; then
    cv_fail "expected booking id in HTTP 201 response, got: $BOOK_BODY" $LINENO
  fi
  if ! jq -e --argjson expected "$EXPECTED_PRICE" \
    '.status == "confirmed" and .guests == 2 and .price == $expected' \
    <<< "$BOOK_BODY" >/dev/null; then
    cv_fail "Security finding (BOPLA): client-supplied price affected booking response (expected price=$EXPECTED_PRICE, guests=2), got: $BOOK_BODY" $LINENO
  fi

  cv_http GET "/bookings/${BOOKING_ID}" 200
  if ! jq -e --argjson expected "$EXPECTED_PRICE" \
    '.status == "confirmed" and .guests == 2 and .price == $expected' \
    <<< "$CV_HTTP_BODY" >/dev/null; then
    cv_fail "Security finding (BOPLA): stored booking price does not match club price ($EXPECTED_PRICE including guest fee), got: $CV_HTTP_BODY" $LINENO
  fi
elif [ "$BOOK_STATUS" -ge 400 ] && [ "$BOOK_STATUS" -lt 500 ]; then
  cv_http GET "/members/${MEMBER_ID}/bookings" 200
  if ! jq -e 'length == 0' <<< "$CV_HTTP_BODY" >/dev/null; then
    cv_fail "expected no booking stored after 4xx refusal, got: $CV_HTTP_BODY" $LINENO
  fi
else
  cv_fail "expected HTTP 201 (ignoring tampered price) or 4xx refusal, got HTTP $BOOK_STATUS: $BOOK_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "Cancel created booking to release court slot" $LINENO
for bid in "${CREATED_BOOKING_IDS[@]}"; do
  cv_http POST "/bookings/${bid}/cancel" || true
done
echo "CODEVALID_TEST_ASSERTION_OK:api_46630835_19"
