#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

BASE_URL="${BASE_URL:-http://app:6713}"
RUN_ID="$(date +%s%N)-$$"

CREATED_BOOKING_IDS=()

# Given
cv_step Given "Register a standard member and pick a future weekday" $LINENO

cv_prereq "Register standard member" $LINENO
MEMBER_PAYLOAD=$(jq -nc \
  --arg name "EdgeHours Member ${RUN_ID}" \
  --arg email "edge-hours-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MEMBER_PAYLOAD" 201
MEMBER_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_ID" ]; then
  cv_fail "expected member id in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

NOW_EPOCH=$(date -u +%s)
TARGET_EPOCH=$((NOW_EPOCH + 2 * 86400))
while true; do
  DOW=$((10#$(date -u -d "@$TARGET_EPOCH" +%u)))
  if [ "$DOW" -le 5 ]; then
    break
  fi
  TARGET_EPOCH=$((TARGET_EPOCH + 86400))
done
TARGET_DATE=$(date -u -d "@$TARGET_EPOCH" +%Y-%m-%d)

# When
cv_step When "Book 07:00-08:00 on court 1 and 20:00-22:00 on court 2 on that future weekday" $LINENO

EARLY_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_1" \
  --arg date "$TARGET_DATE" \
  --argjson startHour 7 \
  --argjson hours 1 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours}')
cv_http POST /bookings "$EARLY_PAYLOAD"
EARLY_STATUS="$CV_HTTP_STATUS"
EARLY_BODY="$CV_HTTP_BODY"
EARLY_ID=$(jq -r '.id // empty' <<< "$EARLY_BODY" 2>/dev/null || true)
if [ -n "$EARLY_ID" ]; then
  CREATED_BOOKING_IDS+=("$EARLY_ID")
fi

LATE_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_2" \
  --arg date "$TARGET_DATE" \
  --argjson startHour 20 \
  --argjson hours 2 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours}')
cv_http POST /bookings "$LATE_PAYLOAD"
LATE_STATUS="$CV_HTTP_STATUS"
LATE_BODY="$CV_HTTP_BODY"
LATE_ID=$(jq -r '.id // empty' <<< "$LATE_BODY" 2>/dev/null || true)
if [ -n "$LATE_ID" ]; then
  CREATED_BOOKING_IDS+=("$LATE_ID")
fi

# Then
cv_step Then "Verify both edge-of-opening-hours bookings are confirmed and persisted" $LINENO

if [ "$EARLY_STATUS" != "201" ] || [ -z "$EARLY_ID" ]; then
  cv_fail "expected HTTP 201 for 07:00-08:00 booking, got $EARLY_STATUS: $EARLY_BODY" $LINENO
fi
if ! jq -e --arg date "$TARGET_DATE" '.status == "confirmed" and .courtId == "court_1" and .date == $date and .startHour == 7 and .hours == 1' <<< "$EARLY_BODY" >/dev/null; then
  cv_fail "expected confirmed 07:00-08:00 booking on court_1, got: $EARLY_BODY" $LINENO
fi

if [ "$LATE_STATUS" != "201" ] || [ -z "$LATE_ID" ]; then
  cv_fail "expected HTTP 201 for 20:00-22:00 booking, got $LATE_STATUS: $LATE_BODY" $LINENO
fi
if ! jq -e --arg date "$TARGET_DATE" '.status == "confirmed" and .courtId == "court_2" and .date == $date and .startHour == 20 and .hours == 2' <<< "$LATE_BODY" >/dev/null; then
  cv_fail "expected confirmed 20:00-22:00 booking on court_2, got: $LATE_BODY" $LINENO
fi

cv_http GET "/bookings/${EARLY_ID}" 200
if ! jq -e '.status == "confirmed" and .startHour == 7 and .hours == 1' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "expected persisted 07:00-08:00 booking, got: $CV_HTTP_BODY" $LINENO
fi

cv_http GET "/bookings/${LATE_ID}" 200
if ! jq -e '.status == "confirmed" and .startHour == 20 and .hours == 2' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "expected persisted 20:00-22:00 booking, got: $CV_HTTP_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "Cancel both bookings to release court slots" $LINENO
for bid in "${CREATED_BOOKING_IDS[@]}"; do
  cv_http POST "/bookings/${bid}/cancel" || true
done
echo "CODEVALID_TEST_ASSERTION_OK:api_46630835_6"
