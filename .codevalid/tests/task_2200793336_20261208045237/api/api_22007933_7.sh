#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

BASE_URL="${BASE_URL:-http://app:6713}"
RUN_ID="$(date +%s%N)-$$"

# Given
cv_step Given "Register a member, create an upcoming booking, and cancel it once" $LINENO

cv_prereq "Register standard member" $LINENO
MEMBER_PAYLOAD=$(jq -nc \
  --arg name "Double Cancel Member ${RUN_ID}" \
  --arg email "double-cancel-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MEMBER_PAYLOAD" 201
MEMBER_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_ID" ]; then
  cv_fail "expected member id in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

cv_prereq "Create an upcoming booking 3 days ahead" $LINENO
NOW_EPOCH=$(date -u +%s)
BOOKING_DATE=$(date -u -d "@$((NOW_EPOCH + 3 * 86400))" +%Y-%m-%d)
BOOKING_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_3" \
  --arg date "$BOOKING_DATE" \
  --argjson startHour 14 \
  --argjson hours 1 \
  --argjson guests 1 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /bookings "$BOOKING_PAYLOAD" 201
BOOKING_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
if [ -z "$BOOKING_ID" ]; then
  cv_fail "expected booking id in POST /bookings response, got: $CV_HTTP_BODY" $LINENO
fi

cv_prereq "Cancel the booking once and record the original refund" $LINENO
cv_http POST "/bookings/${BOOKING_ID}/cancel" 200
ORIGINAL_REFUND=$(jq -r '.refund // empty' <<< "$CV_HTTP_BODY")
ORIGINAL_CANCELLED_AT=$(jq -r '.cancelledAt // empty' <<< "$CV_HTTP_BODY")
if [ -z "$ORIGINAL_REFUND" ] || [ -z "$ORIGINAL_CANCELLED_AT" ]; then
  cv_fail "expected refund and cancelledAt from initial cancellation, got: $CV_HTTP_BODY" $LINENO
fi

# When
cv_step When "Attempt to cancel the already-cancelled booking a second time" $LINENO
cv_http POST "/bookings/${BOOKING_ID}/cancel"
SECOND_STATUS="$CV_HTTP_STATUS"
SECOND_BODY="$CV_HTTP_BODY"

# Then
cv_step Then "Verify second cancellation is refused as already cancelled and original refund is unchanged" $LINENO
if [ "$SECOND_STATUS" != "409" ]; then
  cv_fail "expected HTTP 409 refusing duplicate cancellation, got $SECOND_STATUS: $SECOND_BODY" $LINENO
fi
if ! jq -e '.error == "already_cancelled"' <<< "$SECOND_BODY" >/dev/null; then
  cv_fail "expected error=already_cancelled, got: $SECOND_BODY" $LINENO
fi

cv_http GET "/bookings/${BOOKING_ID}" 200
if ! jq -e \
  --argjson origRefund "$ORIGINAL_REFUND" \
  --arg origCancelledAt "$ORIGINAL_CANCELLED_AT" \
  '.status == "cancelled" and (.refund | type == "number") and .refund == $origRefund and .cancelledAt == $origCancelledAt' \
  <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "expected original refund ($ORIGINAL_REFUND) and cancelledAt ($ORIGINAL_CANCELLED_AT) unchanged, got: $CV_HTTP_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "Booking is already cancelled; in-memory store has no delete endpoint" $LINENO
echo "CODEVALID_TEST_ASSERTION_OK:api_22007933_7"
