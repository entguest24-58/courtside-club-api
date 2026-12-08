#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

BASE_URL="${BASE_URL:-http://app:6713}"
RUN_ID="$(date +%s%N)-$$"
JAN_2027_EPOCH=1798761600

CREATED_BOOKING_IDS=()

find_next_sunday_20() {
  local min_epoch="$1"
  local ts dow h
  ts=$(( ((min_epoch + 3599) / 3600) * 3600 ))
  while true; do
    dow=$((10#$(date -u -d "@$ts" +%u)))
    h=$((10#$(date -u -d "@$ts" +%H)))
    if [ "$dow" -eq 7 ] && [ "$h" -eq 20 ]; then
      SUNDAY_DATE=$(date -u -d "@$ts" +%Y-%m-%d)
      return 0
    fi
    ts=$((ts + 3600))
  done
}

# Given
cv_step Given "Verify current date is before 1 January 2027, register a member, and find an upcoming Sunday at 20:00" $LINENO

NOW_EPOCH=$(date -u +%s)
if [ "$NOW_EPOCH" -ge "$JAN_2027_EPOCH" ]; then
  cv_fail "cannot make bookings before 1 January 2027 in Given: server clock is $(date -u -d "@$NOW_EPOCH" +%Y-%m-%dT%H:%M:%SZ)" $LINENO
fi

cv_prereq "Register standard member" $LINENO
MEMBER_PAYLOAD=$(jq -nc \
  --arg name "SundayPre2027 Member ${RUN_ID}" \
  --arg email "sunday-pre2027-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MEMBER_PAYLOAD" 201
MEMBER_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_ID" ]; then
  cv_fail "expected member id in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

find_next_sunday_20 "$((NOW_EPOCH + 3600))"

# When
cv_step When "Book a Sunday slot of 20:00-22:00 before 1 January 2027" $LINENO

BOOKING_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_1" \
  --arg date "$SUNDAY_DATE" \
  --argjson startHour 20 \
  --argjson hours 2 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours}')
cv_http POST /bookings "$BOOKING_PAYLOAD"
BOOK_STATUS="$CV_HTTP_STATUS"
BOOK_BODY="$CV_HTTP_BODY"
BOOKING_ID=$(jq -r '.id // empty' <<< "$BOOK_BODY" 2>/dev/null || true)
[ -n "$BOOKING_ID" ] && CREATED_BOOKING_IDS+=("$BOOKING_ID")

# Then
cv_step Then "Verify the Sunday 20:00-22:00 booking made before 1 January 2027 is confirmed" $LINENO

if [ "$BOOK_STATUS" != "201" ] || [ -z "$BOOKING_ID" ]; then
  cv_fail "expected HTTP 201 confirming Sunday 20:00-22:00 booking before 1 Jan 2027, got $BOOK_STATUS: $BOOK_BODY" $LINENO
fi
if ! jq -e --arg date "$SUNDAY_DATE" '.status == "confirmed" and .date == $date and .startHour == 20 and .hours == 2' <<< "$BOOK_BODY" >/dev/null; then
  cv_fail "expected confirmed Sunday 20:00-22:00 booking, got: $BOOK_BODY" $LINENO
fi

cv_http GET "/bookings/${BOOKING_ID}" 200
if ! jq -e --arg id "$BOOKING_ID" --arg date "$SUNDAY_DATE" '.id == $id and .status == "confirmed" and .date == $date and .startHour == 20 and .hours == 2' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "expected persisted confirmed Sunday 20:00-22:00 booking, got: $CV_HTTP_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "Cancel created booking to release court slot" $LINENO
for bid in "${CREATED_BOOKING_IDS[@]}"; do
  cv_http POST "/bookings/${bid}/cancel" || true
done
echo "CODEVALID_TEST_ASSERTION_OK:api_46630835_21"
