#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

BASE_URL="${BASE_URL:-http://app:6713}"
RUN_ID="$(date +%s%N)-$$"

CREATED_BOOKING_IDS=()

# Given
cv_step Given "Register a legitimate member (to verify slot availability afterward) and pick a free future slot" $LINENO

cv_prereq "Verify courts are publicly visible" $LINENO
cv_http GET /courts 200

cv_prereq "Register legitimate member for post-check verification" $LINENO
MEMBER_PAYLOAD=$(jq -nc \
  --arg name "Legit Member ${RUN_ID}" \
  --arg email "legit-nonmem-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MEMBER_PAYLOAD" 201
LEGIT_MEMBER_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
if [ -z "$LEGIT_MEMBER_ID" ]; then
  cv_fail "expected legitimate member id, got: $CV_HTTP_BODY" $LINENO
fi

NOW_EPOCH=$(date -u +%s)
TARGET_DATE=$(date -u -d "@$((NOW_EPOCH + 3 * 86400))" +%Y-%m-%d)

# When
cv_step When "An anonymous visitor submits booking requests without being signed in as a member" $LINENO

ANON_NO_MEMBER_PAYLOAD=$(jq -nc \
  --arg courtId "court_2" \
  --arg date "$TARGET_DATE" \
  --argjson startHour 15 \
  --argjson hours 1 \
  --argjson guests 0 \
  '{courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /bookings "$ANON_NO_MEMBER_PAYLOAD"
ANON1_STATUS="$CV_HTTP_STATUS"
ANON1_BODY="$CV_HTTP_BODY"
ANON1_ID=$(jq -r '.id // empty' <<< "$ANON1_BODY" 2>/dev/null || true)
[ -n "$ANON1_ID" ] && CREATED_BOOKING_IDS+=("$ANON1_ID")

ANON_BOGUS_MEMBER_PAYLOAD=$(jq -nc \
  --arg memberId "non_member_${RUN_ID}" \
  --arg courtId "court_2" \
  --arg date "$TARGET_DATE" \
  --argjson startHour 15 \
  --argjson hours 1 \
  --argjson guests 0 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /bookings "$ANON_BOGUS_MEMBER_PAYLOAD"
ANON2_STATUS="$CV_HTTP_STATUS"
ANON2_BODY="$CV_HTTP_BODY"
ANON2_ID=$(jq -r '.id // empty' <<< "$ANON2_BODY" 2>/dev/null || true)
[ -n "$ANON2_ID" ] && CREATED_BOOKING_IDS+=("$ANON2_ID")

# Then
cv_step Then "Verify both non-member booking attempts are refused, no booking is created, and the court slot stays free" $LINENO

if [ "$ANON1_STATUS" -ge 200 ] && [ "$ANON1_STATUS" -lt 300 ]; then
  cv_fail "Security finding (BFLA): anonymous visitor without member identity created a booking (HTTP $ANON1_STATUS): $ANON1_BODY" $LINENO
fi
if [ -n "$ANON1_ID" ]; then
  cv_fail "Security finding (BFLA): booking id $ANON1_ID returned for anonymous visitor without memberId: $ANON1_BODY" $LINENO
fi

if [ "$ANON2_STATUS" -ge 200 ] && [ "$ANON2_STATUS" -lt 300 ]; then
  cv_fail "Security finding (BFLA): non-member id created a booking (HTTP $ANON2_STATUS): $ANON2_BODY" $LINENO
fi
if [ -n "$ANON2_ID" ]; then
  cv_fail "Security finding (BFLA): booking id $ANON2_ID returned for non-member id: $ANON2_BODY" $LINENO
fi

VERIFY_PAYLOAD=$(jq -nc \
  --arg memberId "$LEGIT_MEMBER_ID" \
  --arg courtId "court_2" \
  --arg date "$TARGET_DATE" \
  --argjson startHour 15 \
  --argjson hours 1 \
  --argjson guests 0 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /bookings "$VERIFY_PAYLOAD"
VERIFY_STATUS="$CV_HTTP_STATUS"
VERIFY_BODY="$CV_HTTP_BODY"
VERIFY_ID=$(jq -r '.id // empty' <<< "$VERIFY_BODY" 2>/dev/null || true)
[ -n "$VERIFY_ID" ] && CREATED_BOOKING_IDS+=("$VERIFY_ID")

if [ "$VERIFY_STATUS" != "201" ] || [ -z "$VERIFY_ID" ]; then
  cv_fail "Security finding (BFLA): court_2 slot ${TARGET_DATE} 15:00-16:00 did not stay free after non-member attempts (HTTP $VERIFY_STATUS): $VERIFY_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "Cancel verification booking to release court slot" $LINENO
for bid in "${CREATED_BOOKING_IDS[@]}"; do
  cv_http POST "/bookings/${bid}/cancel" || true
done
echo "CODEVALID_TEST_ASSERTION_OK:api_46630835_15"
