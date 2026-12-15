#!/usr/bin/env bash
# Task 5: the publisher behind the HealthzUp alarm in terraform/main.tf.
# Requests the Service's /healthz once and publishes HealthzUp: 1 for HTTP 200, 0 for anything else.
# Scheduled once a minute (cron: * * * * *), which is why the alarm's period is 60 seconds.
set -euo pipefail

URL="${1:-http://localhost:30080/healthz}"

code=$(curl -s -o /dev/null -m 5 -w '%{http_code}' "$URL" || true)
if [ "$code" = "200" ]; then value=1; else value=0; fi

aws cloudwatch put-metric-data \
  --namespace ACS730/FinalPractice \
  --metric-name HealthzUp \
  --dimensions Service=acs730-web \
  --value "$value"

echo "$(date -u +%FT%TZ) $URL -> HTTP $code, published HealthzUp=$value"
