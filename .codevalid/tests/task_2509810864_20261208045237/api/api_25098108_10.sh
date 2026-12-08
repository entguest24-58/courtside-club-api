#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

BASE_URL="${BASE_URL:-http://app:6713}"
RUN_ID="$(date +%s%N)-$$"

# Given
cv_step Given "Register a premium member (victim) and a standard member (requesting member)" $LINENO

cv_prereq "Register premium member" $LINENO
PREMIUM_EMAIL="premium-victim-q10-${RUN_ID}@example.com"
PREMIUM_NAME="Premium Victim ${RUN_ID}"
PREMIUM_PAYLOAD=$(jq -nc \
  --arg name "$PREMIUM_NAME" \
  --arg email "$PREMIUM_EMAIL" \
  '{name: $name, email: $email, tier: "premium"}')
cv_http POST /members "$PREMIUM_PAYLOAD" 201
PREMIUM_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
PREMIUM_TIER=$(jq -r '.tier // empty' <<< "$CV_HTTP_BODY")
if [ -z "$PREMIUM_ID" ] || [ "$PREMIUM_TIER" != "premium" ]; then
  cv_fail "expected premium member in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

cv_prereq "Register standard member" $LINENO
STANDARD_PAYLOAD=$(jq -nc \
  --arg name "Standard Attacker ${RUN_ID}" \
  --arg email "standard-attacker-q10-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$STANDARD_PAYLOAD" 201
STANDARD_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
STANDARD_TIER=$(jq -r '.tier // empty' <<< "$CV_HTTP_BODY")
if [ -z "$STANDARD_ID" ] || [ "$STANDARD_TIER" != "standard" ]; then
  cv_fail "expected standard member in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

# When
cv_step When "Standard member requests a quote referencing the premium member's account ID" $LINENO

QUOTE_PAYLOAD=$(jq -nc \
  --arg memberId "$PREMIUM_ID" \
  --arg courtId "court_1" \
  --arg date "2027-06-08" \
  --argjson startHour 10 \
  --argjson hours 1 \
  --argjson guests 0 \
  '{memberId: $memberId, courtId: $courtId, date: $date, startHour: $startHour, hours: $hours, guests: $guests}')
cv_http POST /quotes "$QUOTE_PAYLOAD"
ATTEMPT_STATUS="$CV_HTTP_STATUS"
ATTEMPT_BODY="$CV_HTTP_BODY"

# Then
cv_step Then "Verify the premium member's tier discount and data are not used or revealed to the standard member" $LINENO

if [ "$ATTEMPT_STATUS" -ge 500 ]; then
  cv_fail "unexpected 5xx error on cross-member quote attempt: HTTP $ATTEMPT_STATUS: $ATTEMPT_BODY" $LINENO
fi

if grep -Fq "$PREMIUM_EMAIL" <<< "$ATTEMPT_BODY" || grep -Fq "$PREMIUM_NAME" <<< "$ATTEMPT_BODY"; then
  cv_fail "Security finding (BOLA): quote response revealed victim member data: $ATTEMPT_BODY" $LINENO
fi

if [ "$ATTEMPT_STATUS" -ge 200 ] && [ "$ATTEMPT_STATUS" -lt 300 ]; then
  if ! jq -e '
    .courtPrice == 20 and
    .discount == 0 and
    .total == 20
  ' <<< "$ATTEMPT_BODY" >/dev/null; then
    cv_fail "Security finding (BOLA): standard member ($STANDARD_ID) requested a quote using premium member ($PREMIUM_ID) and received the premium member's discount instead of standard pricing or refusal (HTTP $ATTEMPT_STATUS): $ATTEMPT_BODY" $LINENO
  fi
fi

# Cleanup
cv_step Cleanup "No bookings were created; nothing to clean up" $LINENO
echo "CODEVALID_TEST_ASSERTION_OK:api_25098108_10"
