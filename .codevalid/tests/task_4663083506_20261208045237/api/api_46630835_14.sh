#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

BASE_URL="${BASE_URL:-http://app:6713}"
RUN_ID="$(date +%s%N)-$$"

CREATED_BOOKING_IDS=()

# Given
cv_step Given "Register three members and book court 3 for 10:00-11:00 tomorrow" $LINENO

cv_prereq "Register Member A" $LINENO
MA_PAYLOAD=$(jq -nc \
  --arg name "Adjacent A ${RUN_ID}" \
  --arg email "adj-a-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MA_PAYLOAD" 201
MEMBER_A_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_A_ID" ]; then
  cv_fail "expected Member A id, got: $CV_HTTP_BODY" $LINENO
fi

cv_prereq "Register Member B" $LINENO
MB_PAYLOAD=$(jq -nc \
  --arg name "Adjacent B ${RUN_ID}" \
  --arg email "adj-b-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MB_PAYLOAD" 201
MEMBER_B_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_B_ID" ]; then
  cv_fail "expected Member B id, got: $CV_HTTP_BODY" $LINENO
fi

cv_prereq "Register Member C" $LINENO
MC_PAYLOAD=$(jq -nc \
  --arg name "Adjacent C ${RUN_ID}" \
  --arg email "adj-c-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MC_PAYLOAD" 201
MEMBER_C_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_C_ID" ]; then
  cv_fail "expected Member C id, got: $CV_HTTP_BODY" $LINENO
fi

NOW_EPOCH=$(date -u +%s)
TOMORROW_DATE=$(date -u -d "@$((NOW_EPOCH + 86400))" +%Y-%m-%d)

cv_prereq "Book court 3 for 10:00-11:00 tomorrow as Member A" $LINENO
ORIG_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_A_ID" \
  --arg courtId "court_3" \
  --arg date "$TOMORROW_DATE" \
  --argjson startHour 10 \
  --argjson hours 1 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours}')
cv_http POST /bookings "$ORIG_PAYLOAD" 201
ORIG_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
if [ -z "$ORIG_ID" ]; then
  cv_fail "expected original booking id, got: $CV_HTTP_BODY" $LINENO
fi
CREATED_BOOKING_IDS+=("$ORIG_ID")

# When
cv_step When "Member B books court 4 for 10:00-11:00 and Member C books court 3 for 11:00-12:00 tomorrow" $LINENO

OTHER_COURT_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_B_ID" \
  --arg courtId "court_4" \
  --arg date "$TOMORROW_DATE" \
  --argjson startHour 10 \
  --argjson hours 1 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours}')
cv_http POST /bookings "$OTHER_COURT_PAYLOAD"
OC_STATUS="$CV_HTTP_STATUS"
OC_BODY="$CV_HTTP_BODY"
OC_ID=$(jq -r '.id // empty' <<< "$OC_BODY" 2>/dev/null || true)
[ -n "$OC_ID" ] && CREATED_BOOKING_IDS+=("$OC_ID")

BACK_TO_BACK_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_C_ID" \
  --arg courtId "court_3" \
  --arg date "$TOMORROW_DATE" \
  --argjson startHour 11 \
  --argjson hours 1 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours}')
cv_http POST /bookings "$BACK_TO_BACK_PAYLOAD"
B2B_STATUS="$CV_HTTP_STATUS"
B2B_BODY="$CV_HTTP_BODY"
B2B_ID=$(jq -r '.id // empty' <<< "$B2B_BODY" 2>/dev/null || true)
[ -n "$B2B_ID" ] && CREATED_BOOKING_IDS+=("$B2B_ID")

# Then
cv_step Then "Verify both the same-time booking on court 4 and the back-to-back booking on court 3 are confirmed" $LINENO

if [ "$OC_STATUS" != "201" ] || [ -z "$OC_ID" ]; then
  cv_fail "expected HTTP 201 for court 4 at 10:00-11:00, got $OC_STATUS: $OC_BODY" $LINENO
fi
if ! jq -e --arg date "$TOMORROW_DATE" '.status == "confirmed" and .courtId == "court_4" and .date == $date and .startHour == 10 and .hours == 1' <<< "$OC_BODY" >/dev/null; then
  cv_fail "expected confirmed booking on court_4 10:00-11:00, got: $OC_BODY" $LINENO
fi

if [ "$B2B_STATUS" != "201" ] || [ -z "$B2B_ID" ]; then
  cv_fail "expected HTTP 201 for court 3 at 11:00-12:00, got $B2B_STATUS: $B2B_BODY" $LINENO
fi
if ! jq -e --arg date "$TOMORROW_DATE" '.status == "confirmed" and .courtId == "court_3" and .date == $date and .startHour == 11 and .hours == 1' <<< "$B2B_BODY" >/dev/null; then
  cv_fail "expected confirmed booking on court_3 11:00-12:00, got: $B2B_BODY" $LINENO
fi

cv_http GET "/bookings/${OC_ID}" 200
if ! jq -e '.status == "confirmed" and .courtId == "court_4" and .startHour == 10' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "expected persisted court_4 booking, got: $CV_HTTP_BODY" $LINENO
fi

cv_http GET "/bookings/${B2B_ID}" 200
if ! jq -e '.status == "confirmed" and .courtId == "court_3" and .startHour == 11' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "expected persisted back-to-back court_3 booking, got: $CV_HTTP_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "Cancel all created bookings to release court slots" $LINENO
for bid in "${CREATED_BOOKING_IDS[@]}"; do
  cv_http POST "/bookings/${bid}/cancel" || true
done
echo "CODEVALID_TEST_ASSERTION_OK:api_46630835_14"
