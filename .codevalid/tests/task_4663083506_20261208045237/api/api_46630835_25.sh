#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

BASE_URL="${BASE_URL:-http://app:6713}"
RUN_ID="$(date +%s%N)-$$"

CREATED_BOOKING_IDS=()

find_next_saturday_10() {
  local min_epoch="$1"
  local ts dow h
  ts=$(( ((min_epoch + 3599) / 3600) * 3600 ))
  while true; do
    dow=$((10#$(date -u -d "@$ts" +%u)))
    h=$((10#$(date -u -d "@$ts" +%H)))
    if [ "$dow" -eq 6 ] && [ "$h" -eq 10 ]; then
      SATURDAY_DATE=$(date -u -d "@$ts" +%Y-%m-%d)
      return 0
    fi
    ts=$((ts + 3600))
  done
}

# Given
cv_step Given "Register a standard member and find an upcoming Saturday at 10:00 within 7 days" $LINENO

cv_prereq "Register standard member" $LINENO
MEMBER_PAYLOAD=$(jq -nc \
  --arg name "StandardPeak Member ${RUN_ID}" \
  --arg email "std-peak-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MEMBER_PAYLOAD" 201
MEMBER_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
MEMBER_TIER=$(jq -r '.tier // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_ID" ] || [ "$MEMBER_TIER" != "standard" ]; then
  cv_fail "expected standard member in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

NOW_EPOCH=$(date -u +%s)
find_next_saturday_10 "$((NOW_EPOCH + 3600))"

# When
cv_step When "Standard member requests a Saturday booking at 10:00-11:00" $LINENO

BOOKING_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_3" \
  --arg date "$SATURDAY_DATE" \
  --argjson startHour 10 \
  --argjson hours 1 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours}')
cv_http POST /bookings "$BOOKING_PAYLOAD"
BOOK_STATUS="$CV_HTTP_STATUS"
BOOK_BODY="$CV_HTTP_BODY"
BOOKING_ID=$(jq -r '.id // empty' <<< "$BOOK_BODY" 2>/dev/null || true)
[ -n "$BOOKING_ID" ] && CREATED_BOOKING_IDS+=("$BOOKING_ID")

# Then
cv_step Then "Verify the standard member's Saturday peak-hour booking is confirmed and stored" $LINENO

if [ "$BOOK_STATUS" != "201" ] || [ -z "$BOOKING_ID" ]; then
  cv_fail "expected HTTP 201 confirming standard member Saturday 10:00-11:00 booking, got $BOOK_STATUS: $BOOK_BODY" $LINENO
fi
if ! jq -e --arg date "$SATURDAY_DATE" '.status == "confirmed" and .date == $date and .startHour == 10 and .hours == 1 and .priceBreakdown.lines[0].peak == true' <<< "$BOOK_BODY" >/dev/null; then
  cv_fail "expected confirmed peak-hour Saturday booking, got: $BOOK_BODY" $LINENO
fi

cv_http GET "/bookings/${BOOKING_ID}" 200
if ! jq -e --arg id "$BOOKING_ID" --arg date "$SATURDAY_DATE" '.id == $id and .status == "confirmed" and .date == $date and .startHour == 10 and .hours == 1' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "expected persisted confirmed Saturday booking, got: $CV_HTTP_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "Cancel created booking to release court slot" $LINENO
for bid in "${CREATED_BOOKING_IDS[@]}"; do
  cv_http POST "/bookings/${bid}/cancel" || true
done
echo "CODEVALID_TEST_ASSERTION_OK:api_46630835_25"
