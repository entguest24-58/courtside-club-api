#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

BASE_URL="${BASE_URL:-http://app:6713}"
RUN_ID="$(date +%s%N)-$$"

# Given
cv_step Given "Register Member A and Member B, and create an upcoming booking belonging to Member A" $LINENO

cv_prereq "Register Member A (owner)" $LINENO
MEMBER_A_PAYLOAD=$(jq -nc \
  --arg name "Member A ${RUN_ID}" \
  --arg email "member-a-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MEMBER_A_PAYLOAD" 201
MEMBER_A_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_A_ID" ]; then
  cv_fail "expected Member A id in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

cv_prereq "Register Member B (attacker)" $LINENO
MEMBER_B_PAYLOAD=$(jq -nc \
  --arg name "Member B ${RUN_ID}" \
  --arg email "member-b-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MEMBER_B_PAYLOAD" 201
MEMBER_B_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_B_ID" ]; then
  cv_fail "expected Member B id in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

cv_prereq "Create upcoming booking owned by Member A" $LINENO
NOW_EPOCH=$(date -u +%s)
BOOKING_DATE=$(date -u -d "@$((NOW_EPOCH + 3 * 86400))" +%Y-%m-%d)
BOOKING_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_A_ID" \
  --arg courtId "court_4" \
  --arg date "$BOOKING_DATE" \
  --argjson startHour 16 \
  --argjson hours 1 \
  --argjson guests 1 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /bookings "$BOOKING_PAYLOAD" 201
BOOKING_A_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
if [ -z "$BOOKING_A_ID" ]; then
  cv_fail "expected booking id for Member A, got: $CV_HTTP_BODY" $LINENO
fi

# When
cv_step When "Member B attempts to cancel Member A's booking" $LINENO
CANCEL_ATTEMPT_PAYLOAD=$(jq -nc --arg memberId "$MEMBER_B_ID" '{memberId: $memberId}')
cv_http POST "/bookings/${BOOKING_A_ID}/cancel" "$CANCEL_ATTEMPT_PAYLOAD"
ATTEMPT_STATUS="$CV_HTTP_STATUS"
ATTEMPT_BODY="$CV_HTTP_BODY"

# Then
cv_step Then "Verify Member B's cancellation attempt is refused, Member A's booking stays active, and no refund is recorded" $LINENO
cv_http GET "/bookings/${BOOKING_A_ID}" 200
BOOKING_AFTER="$CV_HTTP_BODY"

AFTER_STATUS=$(jq -r '.status // empty' <<< "$BOOKING_AFTER")
AFTER_REFUND=$(jq -r '.refund // "null"' <<< "$BOOKING_AFTER")
if ! jq -e '.status == "confirmed" and (.refund == null) and (.cancelledAt == null)' <<< "$BOOKING_AFTER" >/dev/null; then
  cv_fail "Security finding (BOLA): Member B ($MEMBER_B_ID) cancelled Member A's ($MEMBER_A_ID) booking $BOOKING_A_ID (attempt HTTP $ATTEMPT_STATUS); booking is now status=$AFTER_STATUS refund=$AFTER_REFUND: $BOOKING_AFTER" $LINENO
fi
if [ "$ATTEMPT_STATUS" -ge 200 ] && [ "$ATTEMPT_STATUS" -lt 300 ]; then
  cv_fail "Security finding (BOLA): expected refusal for Member B cancelling Member A's booking, got HTTP $ATTEMPT_STATUS: $ATTEMPT_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "Cancel Member A's booking if still active to release slot" $LINENO
if [ "$AFTER_STATUS" = "confirmed" ]; then
  cv_http POST "/bookings/${BOOKING_A_ID}/cancel" || true
fi
echo "CODEVALID_TEST_ASSERTION_OK:api_22007933_8"
