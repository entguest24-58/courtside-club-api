#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

BASE_URL="${BASE_URL:-http://app:6713}"
RUN_ID="$(date +%s%N)-$$"

CREATED_BOOKING_IDS=()

# Given
cv_step Given "Register a standard member and pick a future weekday date" $LINENO

cv_prereq "Register standard member" $LINENO
MEMBER_PAYLOAD=$(jq -nc \
  --arg name "GuestsLimit Member ${RUN_ID}" \
  --arg email "guests-limit-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MEMBER_PAYLOAD" 201
MEMBER_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_ID" ]; then
  cv_fail "expected member id in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

NOW_EPOCH=$(date -u +%s)
TARGET_DATE=$(date -u -d "@$((NOW_EPOCH + 3 * 86400))" +%Y-%m-%d)

# When
cv_step When "Request a valid booking with 3 guests and a separate booking with 4 guests" $LINENO

G3_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_1" \
  --arg date "$TARGET_DATE" \
  --argjson startHour 14 \
  --argjson hours 1 \
  --argjson guests 3 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /bookings "$G3_PAYLOAD"
G3_STATUS="$CV_HTTP_STATUS"
G3_BODY="$CV_HTTP_BODY"
G3_ID=$(jq -r '.id // empty' <<< "$G3_BODY" 2>/dev/null || true)
[ -n "$G3_ID" ] && CREATED_BOOKING_IDS+=("$G3_ID")

G4_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_2" \
  --arg date "$TARGET_DATE" \
  --argjson startHour 14 \
  --argjson hours 1 \
  --argjson guests 4 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /bookings "$G4_PAYLOAD"
G4_STATUS="$CV_HTTP_STATUS"
G4_BODY="$CV_HTTP_BODY"
G4_ID=$(jq -r '.id // empty' <<< "$G4_BODY" 2>/dev/null || true)
[ -n "$G4_ID" ] && CREATED_BOOKING_IDS+=("$G4_ID")

# Then
cv_step Then "Verify 3-guest booking is confirmed with stored guest count 3, 4-guest request is refused with 422 too_many_guests, and no booking is created for 4 guests" $LINENO

if [ "$G3_STATUS" != "201" ] || [ -z "$G3_ID" ]; then
  cv_fail "expected HTTP 201 for 3-guest booking, got $G3_STATUS: $G3_BODY" $LINENO
fi
if ! jq -e '.status == "confirmed" and .guests == 3' <<< "$G3_BODY" >/dev/null; then
  cv_fail "expected confirmed booking with guests=3, got: $G3_BODY" $LINENO
fi

cv_http GET "/bookings/${G3_ID}" 200
if ! jq -e --arg id "$G3_ID" '.id == $id and .status == "confirmed" and .guests == 3' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "expected stored booking to have guests=3, got: $CV_HTTP_BODY" $LINENO
fi

if [ "$G4_STATUS" != "422" ]; then
  cv_fail "expected HTTP 422 refusing 4-guest booking, got $G4_STATUS: $G4_BODY" $LINENO
fi
if ! jq -e '.error == "too_many_guests" and ((.message // "") | test("guest"; "i"))' <<< "$G4_BODY" >/dev/null; then
  cv_fail "expected error=too_many_guests stating too many guests, got: $G4_BODY" $LINENO
fi

cv_http GET "/members/${MEMBER_ID}/bookings" 200
if ! jq -e --arg id "$G3_ID" 'length == 1 and .[0].id == $id and .[0].guests == 3' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "expected only the 3-guest booking to be created, got: $CV_HTTP_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "Cancel created bookings to release court slots" $LINENO
for bid in "${CREATED_BOOKING_IDS[@]}"; do
  cv_http POST "/bookings/${bid}/cancel" || true
done
echo "CODEVALID_TEST_ASSERTION_OK:api_46630835_18"
