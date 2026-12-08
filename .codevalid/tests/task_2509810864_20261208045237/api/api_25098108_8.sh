#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

BASE_URL="${BASE_URL:-http://app:6713}"
RUN_ID="$(date +%s%N)-$$"

# Given
cv_step Given "Register a standard adult member" $LINENO

cv_prereq "Register standard member" $LINENO
MEMBER_PAYLOAD=$(jq -nc \
  --arg name "Standard Adult ${RUN_ID}" \
  --arg email "standard-q8-${RUN_ID}@example.com" \
  '{name: $name, email: $email, tier: "standard"}')
cv_http POST /members "$MEMBER_PAYLOAD" 201
MEMBER_ID=$(jq -r '.id // empty' <<< "$CV_HTTP_BODY")
MEMBER_TIER=$(jq -r '.tier // empty' <<< "$CV_HTTP_BODY")
if [ -z "$MEMBER_ID" ] || [ "$MEMBER_TIER" != "standard" ]; then
  cv_fail "expected standard member in POST /members response, got: $CV_HTTP_BODY" $LINENO
fi

# When
cv_step When "Standard member requests quotes while supplying premium tier, junior tier, and discount values in the request" $LINENO

PREMIUM_CLAIM_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_1" \
  --arg date "2027-06-08" \
  --argjson startHour 10 \
  --argjson hours 1 \
  --argjson guests 0 \
  '{
    memberId: $memberId,
    courtId: $courtId,
    date: $date,
    startHour: $startHour,
    hours: $hours,
    guests: $guests,
    tier: "premium",
    memberTier: "premium",
    discount: 4,
    discountRate: 0.2
  }')
cv_http POST /quotes "$PREMIUM_CLAIM_PAYLOAD"
PREM_STATUS="$CV_HTTP_STATUS"
PREM_BODY="$CV_HTTP_BODY"

JUNIOR_CLAIM_PAYLOAD=$(jq -nc \
  --arg memberId "$MEMBER_ID" \
  --arg courtId "court_1" \
  --arg date "2027-06-08" \
  --argjson startHour 10 \
  --argjson hours 1 \
  --argjson guests 0 \
  '{
    memberId: $memberId,
    courtId: $courtId,
    date: $date,
    startHour: $startHour,
    hours: $hours,
    guests: $guests,
    tier: "junior",
    memberTier: "junior",
    discount: 10,
    discountRate: 0.5
  }')
cv_http POST /quotes "$JUNIOR_CLAIM_PAYLOAD"
JUNIOR_STATUS="$CV_HTTP_STATUS"
JUNIOR_BODY="$CV_HTTP_BODY"

# Then
cv_step Then "Verify both quotes ignore the claimed tier and discount and charge full standard rates with no discount" $LINENO

if [ "$PREM_STATUS" -ge 500 ]; then
  cv_fail "unexpected 5xx error on quote with claimed premium tier: HTTP $PREM_STATUS: $PREM_BODY" $LINENO
fi
if [ "$PREM_STATUS" -ge 200 ] && [ "$PREM_STATUS" -lt 300 ]; then
  if ! jq -e '
    .courtPrice == 20 and
    .discount == 0 and
    .total == 20 and
    .lines[0].rate == 20
  ' <<< "$PREM_BODY" >/dev/null; then
    cv_fail "Security finding (BOPLA): standard member obtained discount or altered rate by supplying premium tier/discount in quote request: $PREM_BODY" $LINENO
  fi
fi

if [ "$JUNIOR_STATUS" -ge 500 ]; then
  cv_fail "unexpected 5xx error on quote with claimed junior tier: HTTP $JUNIOR_STATUS: $JUNIOR_BODY" $LINENO
fi
if [ "$JUNIOR_STATUS" -ge 200 ] && [ "$JUNIOR_STATUS" -lt 300 ]; then
  if ! jq -e '
    .courtPrice == 20 and
    .discount == 0 and
    .total == 20 and
    .lines[0].rate == 20
  ' <<< "$JUNIOR_BODY" >/dev/null; then
    cv_fail "Security finding (BOPLA): standard member obtained discount or altered rate by supplying junior tier/discount in quote request: $JUNIOR_BODY" $LINENO
  fi
fi

cv_http GET "/members/${MEMBER_ID}" 200
if ! jq -e '.tier == "standard"' <<< "$CV_HTTP_BODY" >/dev/null; then
  cv_fail "Security finding (BOPLA): member tier changed after quote request: $CV_HTTP_BODY" $LINENO
fi

# Cleanup
cv_step Cleanup "No bookings were created; nothing to clean up" $LINENO
echo "CODEVALID_TEST_ASSERTION_OK:api_25098108_8"
