#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

BASE_URL="${BASE_URL:-http://app:6713}"
RUN_ID="$(date +%s%N)-$$"

CREATED_BOOKING_IDS=()

# Given
cv_step Given "Register two members and book court 3 for 10:00-12:00 tomorrow" $LINENO

cv_prereq "Register Member A" $LINENO
MA_PAYLOAD=$(jq -nc \
  --arg name "Overlap Owner ${RUN_ID}" \
  --arg email "overlap-a-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MA_PAYLOAD" 201
MEMBER_A_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_A_ID" ]; then
  cv_fail "expected Member A id, got: $CV_HTTP_BODY" $LINENO
fi

cv_prereq "Register Member B" $LINENO
MB_PAYLOAD=$(jq -nc \
  --arg name "Overlap Contender ${RUN_ID}" \
  --arg email "overlap-b-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MB_PAYLOAD" 201
MEMBER_B_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_B_ID" ]; then
  cv_fail "expected Member B id, got: $CV_HTTP_BODY" $LINENO
fi

NOW_EPOCH=$(date -u +%s)
TOMORROW_DATE=$(date -u -d "@$((NOW_EPOCH + 86400))" +%Y-%m-%d)

cv_prereq "Book court 3 for 10:00-12:00 tomorrow as Member A" $LINENO
ORIG_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_A_ID" \
  --arg courtId "court_3" \
  --arg date "$TOMORROW_DATE" \
  --argjson startHour 10 \
  --argjson hours 2 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours}')
cv_http POST /bookings "$ORIG_PAYLOAD" 201
ORIG_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
if [ -z "$ORIG_ID" ]; then
  cv_fail "expected original booking id, got: $CV_HTTP_BODY" $LINENO
fi
CREATED_BOOKING_IDS+=("$ORIG_ID")

# When
cv_step When "Member B requests overlapping slots on court 3 for 11:00-12:00 and separately 10:00-11:00 tomorrow" $LINENO

OV1_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_B_ID" \
  --arg courtId "court_3" \
  --arg date "$TOMORROW_DATE" \
  --argjson startHour 11 \
  --argjson hours 1 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours}')
cv_http POST /bookings "$OV1_PAYLOAD"
OV1_STATUS="$CV_HTTP_STATUS"
OV1_BODY="$CV_HTTP_BODY"
OV1_ID=$(jq -r '.id // empty' <<< "$OV1_BODY" 2>/dev/null || true)
[ -n "$OV1_ID" ] && CREATED_BOOKING_IDS+=("$OV1_ID")

OV2_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_B_ID" \
  --arg courtId "court_3" \
  --arg date "$TOMORROW_DATE" \
  --argjson startHour 10 \
  --argjson hours 1 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours}')
cv_http POST /bookings "$OV2_PAYLOAD"
OV2_STATUS="$CV_HTTP_STATUS"
OV2_BODY="$CV_HTTP_BODY"
OV2_ID=$(jq -r '.id // empty' <<< "$OV2_BODY" 2>/dev/null || true)
[ -n "$OV2_ID" ] && CREATED_BOOKING_IDS+=("$OV2_ID")

# Then
cv_step Then "Verify both overlapping requests are refused stating the overlap rule, no booking is created for Member B, and the existing booking is unchanged" $LINENO

if [ "$OV1_STATUS" -lt 400 ] || [ "$OV1_STATUS" -ge 500 ]; then
  cv_fail "expected 4xx refusal for 11:00-12:00 overlap on court_3, got HTTP $OV1_STATUS: $OV1_BODY" $LINENO
fi
if ! jq -e '
  (.error == "court_taken") or
  ((.message // "") | test("already booked|overlap|taken"; "i"))
' <<< "$OV1_BODY" >/dev/null; then
  cv_fail "expected 11:00-12:00 refusal to state overlap rule, got: $OV1_BODY" $LINENO
fi

if [ "$OV2_STATUS" -lt 400 ] || [ "$OV2_STATUS" -ge 500 ]; then
  cv_fail "expected 4xx refusal for 10:00-11:00 overlap on court_3, got HTTP $OV2_STATUS: $OV2_BODY" $LINENO
fi
if ! jq -e '
  (.error == "court_taken") or
  ((.message // "") | test("already booked|overlap|taken"; "i"))
' <<< "$OV2_BODY" >/dev/null; then
  cv_fail "expected 10:00-11:00 refusal to state overlap rule, got: $OV2_BODY" $LINENO
fi

cv_http GET "/bookings/${ORIG_ID}" 200
if ! jq -e \
  --arg id "$ORIG_ID" \
  --arg memberId "$MEMBER_A_ID" \
  --arg date "$TOMORROW_DATE" \
  '.id == $id and .memberId == $memberId and .courtId == "court_3" and .date == $date and .startHour == 10 and .hours == 2 and .status == "confirmed"' \
  <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "expected original booking to remain unchanged, got: $CV_HTTP_BODY" $LINENO
fi

cv_http GET "/members/${MEMBER_B_ID}/bookings" 200
if ! jq -e 'length == 0' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "expected Member B to have 0 bookings, got: $CV_HTTP_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "Cancel created bookings to release court slots" $LINENO
for bid in "${CREATED_BOOKING_IDS[@]}"; do
  cv_http POST "/bookings/${bid}/cancel" || true
done
echo "CODEVALID_TEST_ASSERTION_OK:api_46630835_13"
