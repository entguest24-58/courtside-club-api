#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

BASE_URL="${BASE_URL:-http://app:6713}"
RUN_ID="$(date +%s%N)-$$"

CREATED_BOOKING_IDS=()

# Given
cv_step Given "Register a standard member with no upcoming bookings and pick tomorrow (or next weekday) at 10:00" $LINENO

cv_prereq "Register standard member" $LINENO
MEMBER_PAYLOAD=$(jq -nc \
  --arg name "Standard Member ${RUN_ID}" \
  --arg email "std-book-1h-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MEMBER_PAYLOAD" 201
MEMBER_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
MEMBER_TIER=$(jq -r '.tier // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_ID" ] || [ "$MEMBER_TIER" != "standard" ]; then
  cv_fail "expected standard member in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

cv_prereq "Confirm member has no upcoming bookings" $LINENO
cv_http GET "/members/${MEMBER_ID}/bookings" 200
if ! jq -e 'length == 0' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "expected new member to have 0 bookings, got: $CV_HTTP_BODY" $LINENO
fi

NOW_EPOCH=$(date -u +%s)
TARGET_EPOCH=$((NOW_EPOCH + 86400))
while true; do
  DOW=$((10#$(date -u -d "@$TARGET_EPOCH" +%u)))
  if [ "$DOW" -le 5 ]; then
    break
  fi
  TARGET_EPOCH=$((TARGET_EPOCH + 86400))
done
TARGET_DATE=$(date -u -d "@$TARGET_EPOCH" +%Y-%m-%d)

# When
cv_step When "Request court 2 for one hour on the target weekday at 10:00 without stating guests" $LINENO

BOOKING_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_2" \
  --arg date "$TARGET_DATE" \
  --argjson startHour 10 \
  --argjson hours 1 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours}')
cv_http POST /bookings "$BOOKING_PAYLOAD"
BOOK_STATUS="$CV_HTTP_STATUS"
BOOK_BODY="$CV_HTTP_BODY"
BOOKING_ID=$(jq -r '.id // empty' <<< "$BOOK_BODY" 2>/dev/null || true)
if [ -n "$BOOKING_ID" ]; then
  CREATED_BOOKING_IDS+=("$BOOKING_ID")
fi

# Then
cv_step Then "Verify the booking is confirmed and stored for that member, court, time, and 0 guests" $LINENO

if [ "$BOOK_STATUS" != "201" ]; then
  cv_fail "expected HTTP 201 confirming booking, got $BOOK_STATUS: $BOOK_BODY" $LINENO
fi

if [ -z "$BOOKING_ID" ]; then
  cv_fail "expected booking id in POST /bookings response, got: $BOOK_BODY" $LINENO
fi

if ! jq -e \
  --arg memberId "$MEMBER_ID" \
  --arg date "$TARGET_DATE" \
  '.status == "confirmed" and .memberId == $memberId and .courtId == "court_2" and .date == $date and .startHour == 10 and .hours == 1 and .guests == 0' \
  <<< "$BOOK_BODY" >/dev/null; then
  cv_fail "expected confirmed booking for member=$MEMBER_ID court=court_2 date=$TARGET_DATE 10:00 1h guests=0, got: $BOOK_BODY" $LINENO
fi

cv_http GET "/bookings/${BOOKING_ID}" 200
if ! jq -e \
  --arg id "$BOOKING_ID" \
  --arg memberId "$MEMBER_ID" \
  --arg date "$TARGET_DATE" \
  '.id == $id and .status == "confirmed" and .memberId == $memberId and .courtId == "court_2" and .date == $date and .startHour == 10 and .hours == 1 and .guests == 0' \
  <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "expected stored booking to match confirmed details with guests=0, got: $CV_HTTP_BODY" $LINENO
fi

cv_http GET "/members/${MEMBER_ID}/bookings" 200
if ! jq -e --arg id "$BOOKING_ID" 'length == 1 and .[0].id == $id and .[0].guests == 0 and .[0].status == "confirmed"' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "expected member bookings to contain only the new confirmed booking, got: $CV_HTTP_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "Cancel created booking to release court slot" $LINENO
for bid in "${CREATED_BOOKING_IDS[@]}"; do
  cv_http POST "/bookings/${bid}/cancel" || true
done
echo "CODEVALID_TEST_ASSERTION_OK:api_46630835_2"
