#!/usr/bin/env bash
# Ask the site if it is alive. Used by the pipeline after every deployment.
#   ./scripts/smoke-test.sh http://my-alb-123.us-east-1.elb.amazonaws.com
set -euo pipefail

URL="${1:?usage: smoke-test.sh <base-url>}"
ATTEMPTS=12
WAIT=5

echo "Smoke testing ${URL}"

for i in $(seq 1 "${ATTEMPTS}"); do
  CODE=$(curl -s -o /dev/null -w "%{http_code}" "${URL}/health" || echo "000")

  if [ "${CODE}" = "200" ]; then
    echo "Attempt ${i}: healthy (HTTP 200)"
    curl -s "${URL}/api/info"
    echo

    # Monitoring is part of the deployment: if /metrics is gone, every
    # dashboard and alert goes quietly blank. Fail the deploy instead.
    METRICS=$(curl -s -o /dev/null -w "%{http_code}" "${URL}/metrics" || echo "000")
    if [ "${METRICS}" != "200" ]; then
      echo "SMOKE TEST FAILED - ${URL}/metrics returned HTTP ${METRICS}"
      exit 1
    fi
    echo "/metrics is being served (HTTP 200)"

    echo "SMOKE TEST PASSED"
    exit 0
  fi

  echo "Attempt ${i}/${ATTEMPTS}: got HTTP ${CODE}, retrying in ${WAIT}s..."
  sleep "${WAIT}"
done

echo "SMOKE TEST FAILED - ${URL}/health never returned 200"
exit 1
