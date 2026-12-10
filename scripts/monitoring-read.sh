#!/usr/bin/env bash
# Читает метрики приложения из Monitoring API за последние 15 минут.
set -euo pipefail

cd "$(dirname "$0")/.."

FOLDER_ID="${FOLDER_ID:-$(terraform output -raw folder_id 2>/dev/null || true)}"
: "${FOLDER_ID:?FOLDER_ID не задан и не найден в terraform output}"

TOKEN="$(yc iam create-token)"
FROM="$(date -u -d '-15 min' +%Y-%m-%dT%H:%M:%SZ)"
TO="$(date -u -d '+1 min' +%Y-%m-%dT%H:%M:%SZ)"

for metric in urfu.api.requests urfu.api.responses_5xx urfu.api.latency_ms; do
  echo "== ${metric}"
  curl -s -m 30 -X POST \
    -H "Authorization: Bearer ${TOKEN}" \
    -H 'Content-Type: application/json' \
    "https://monitoring.api.cloud.yandex.net/monitoring/v2/data/read?folderId=${FOLDER_ID}" \
    -d "{\"query\":\"${metric}{}\",\"fromTime\":\"${FROM}\",\"toTime\":\"${TO}\"}" \
    | python -c 'import json,sys; d=json.load(sys.stdin); [print(" ", m["name"], "точек:", len(m["timeseries"]["timestamps"])) for m in d.get("metrics", [])] or print("  нет данных")'
done
