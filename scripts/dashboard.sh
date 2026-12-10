#!/usr/bin/env bash
# Создаёт или обновляет дашборд Monium из monitoring/dashboard.json.
# Дашборды есть только в gRPC-API, поэтому используется grpcurl.
set -euo pipefail

cd "$(dirname "$0")/.."
mkdir -p .tmp

FOLDER_ID="${FOLDER_ID:-$(terraform output -raw folder_id 2>/dev/null || true)}"
if [[ -z "${FOLDER_ID}" ]]; then
  echo "FOLDER_ID не задан и не найден в terraform output" >&2
  exit 1
fi

if ! command -v grpcurl >/dev/null 2>&1; then
  echo "нужен grpcurl: https://github.com/fullstorydev/grpcurl" >&2
  exit 1
fi

PROTO_FLAGS=(--import-path monitoring/protos
  --proto yandex/cloud/monitoring/v3/dashboard_service.proto)
TARGET="monitoring.api.cloud.yandex.net:443"
SERVICE="yandex.cloud.monitoring.v3.DashboardService"
NAME="cookbook-overview"

TOKEN="$(yc iam create-token)"
AUTH="Authorization: Bearer ${TOKEN}"

# $1 — folder id для Create, $2 — dashboard id для Update (может быть пустым)
render() {
  python -c '
import json, sys
folder_id, dashboard_id = sys.argv[1], sys.argv[2]
with open("monitoring/dashboard.json", encoding="utf-8") as src:
    dashboard = json.load(src)
if not dashboard_id:
    dashboard["folder_id"] = folder_id
    print(json.dumps(dashboard, ensure_ascii=False))
else:
    print(json.dumps({
        "dashboard_id": dashboard_id,
        "name": dashboard.get("name", ""),
        "title": dashboard.get("title", ""),
        "description": dashboard.get("description", ""),
        "widgets": dashboard.get("widgets", []),
    }, ensure_ascii=False))
' "$1" "$2"
}

echo "→ ищем существующий дашборд ${NAME}"
EXISTING="$(grpcurl -rpc-header "${AUTH}" \
  -d "{\"folder_id\":\"${FOLDER_ID}\"}" \
  "${PROTO_FLAGS[@]}" "${TARGET}" "${SERVICE}.List" \
  | python -c 'import json,sys; d=json.load(sys.stdin); print(next((x["id"] for x in d.get("dashboards", []) if x.get("name")=="cookbook-overview"), ""))')"

if [[ -n "${EXISTING}" ]]; then
  echo "→ обновляем дашборд ${EXISTING}"
  render "${FOLDER_ID}" "${EXISTING}" > .tmp/dashboard.update.json
  grpcurl -rpc-header "${AUTH}" -d @ "${PROTO_FLAGS[@]}" "${TARGET}" "${SERVICE}.Update" \
    < .tmp/dashboard.update.json
else
  echo "→ создаём дашборд"
  render "${FOLDER_ID}" "" > .tmp/dashboard.create.json
  grpcurl -rpc-header "${AUTH}" -d @ "${PROTO_FLAGS[@]}" "${TARGET}" "${SERVICE}.Create" \
    < .tmp/dashboard.create.json
fi
